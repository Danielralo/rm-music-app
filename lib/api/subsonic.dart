import 'dart:io';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import 'models.dart';

class SubsonicException implements Exception {
  final String message;
  SubsonicException(this.message);
  @override
  String toString() => message;
}

/// Cliente mínimo de la API Subsonic (Navidrome).
/// Guarda el token (md5(password+salt)) en lugar de la contraseña.
class SubsonicClient {
  final String baseUrl;
  final String username;
  final String token;
  final String salt;
  static const _client = 'MusicaCasa';
  static const _version = '1.16.1';

  SubsonicClient({
    required String baseUrl,
    required this.username,
    required this.token,
    required this.salt,
  }) : baseUrl = _normalize(baseUrl);

  factory SubsonicClient.withPassword(
      String baseUrl, String username, String password) {
    final rnd = Random.secure();
    final salt = List.generate(12, (_) => rnd.nextInt(16).toRadixString(16)).join();
    final token = md5.convert(utf8.encode(password + salt)).toString();
    return SubsonicClient(
        baseUrl: baseUrl, username: username, token: token, salt: salt);
  }

  static String _normalize(String url) {
    var u = url.trim();
    if (!u.startsWith('http://') && !u.startsWith('https://')) u = 'http://$u';
    while (u.endsWith('/')) {
      u = u.substring(0, u.length - 1);
    }
    return u;
  }

  Map<String, String> get _auth => {
        'u': username,
        't': token,
        's': salt,
        'v': _version,
        'c': _client,
        'f': 'json',
      };

  Uri _uri(String method, [Map<String, dynamic> params = const {}]) {
    final q = <String, dynamic>{..._auth};
    params.forEach((k, v) {
      if (v == null) return;
      q[k] = v is List ? v.map((e) => '$e').toList() : '$v';
    });
    return Uri.parse('$baseUrl/rest/$method').replace(queryParameters: q);
  }

  Future<Map<String, dynamic>> _get(String method,
      [Map<String, dynamic> params = const {}]) async {
    final http.Response res;
    try {
      res = await http
          .get(_uri(method, params))
          .timeout(const Duration(seconds: 15));
    } catch (e) {
      throw SubsonicException(
          'No se pudo conectar al servidor. ¿Está encendido Tailscale?');
    }
    if (res.statusCode != 200) {
      throw SubsonicException('Error del servidor (${res.statusCode})');
    }
    final body = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
    final r = body['subsonic-response'] as Map<String, dynamic>;
    if (r['status'] != 'ok') {
      final err = r['error'] as Map<String, dynamic>?;
      final code = err?['code'];
      if (code == 40) throw SubsonicException('Usuario o contraseña incorrectos');
      throw SubsonicException(err?['message']?.toString() ?? 'Error desconocido');
    }
    return r;
  }

  // ---------- URLs ----------
  Uri streamUri(String id, {int maxBitRate = 0}) => _uri('stream', {
        'id': id,
        if (maxBitRate > 0) 'maxBitRate': maxBitRate,
        if (maxBitRate > 0) 'format': 'mp3',
      });

  Uri downloadUri(String id) => _uri('download', {'id': id});

  Uri? coverUri(String coverArt, {int size = 300}) =>
      coverArt.isEmpty ? null : _uri('getCoverArt', {'id': coverArt, 'size': size});

  // ---------- Métodos ----------
  Future<void> ping() => _get('ping');

  Future<List<Song>> randomSongs({int size = 50}) async {
    final r = await _get('getRandomSongs', {'size': size});
    return _songs(r['randomSongs']?['song']);
  }

  Future<List<Album>> albumList(String type,
      {int size = 20, int offset = 0}) async {
    final r = await _get(
        'getAlbumList2', {'type': type, 'size': size, 'offset': offset});
    return ((r['albumList2']?['album'] as List?) ?? [])
        .map((e) => Album.fromJson(e))
        .toList();
  }

  Future<Album> album(String id) async {
    final r = await _get('getAlbum', {'id': id});
    return Album.fromJson(r['album']);
  }

  Future<List<Artist>> artists() async {
    final r = await _get('getArtists');
    final idx = (r['artists']?['index'] as List?) ?? [];
    return [
      for (final i in idx)
        for (final a in (i['artist'] as List? ?? [])) Artist.fromJson(a)
    ];
  }

  Future<Artist> artist(String id) async {
    final r = await _get('getArtist', {'id': id});
    return Artist.fromJson(r['artist']);
  }

  Future<SearchResult> search(String query) async {
    final r = await _get('search3', {
      'query': query,
      'artistCount': 10,
      'albumCount': 20,
      'songCount': 50,
    });
    final s = r['searchResult3'] as Map<String, dynamic>? ?? {};
    return SearchResult(
      ((s['artist'] as List?) ?? []).map((e) => Artist.fromJson(e)).toList(),
      ((s['album'] as List?) ?? []).map((e) => Album.fromJson(e)).toList(),
      _songs(s['song']),
    );
  }

  /// Las bibliotecas que este usuario puede ver (Navidrome 0.58+).
  Future<List<MusicFolder>> musicFolders() async {
    final r = await _get('getMusicFolders');
    final l = (r['musicFolders']?['musicFolder'] as List?) ?? [];
    return l.map((e) => MusicFolder.fromJson(e as Map<String, dynamic>)).toList();
  }

  /// Todas las canciones de la biblioteca (Navidrome acepta búsqueda vacía).
  /// [folderId]: solo las de esa biblioteca; null = todas las que ves.
  Future<List<Song>> allSongs(
      {String? folderId, void Function(int)? onProgress}) async {
    final out = <Song>[];
    const page = 500;
    var query = '';
    while (true) {
      final r = await _get('search3', {
        'query': query,
        'artistCount': 0,
        'albumCount': 0,
        'songCount': page,
        'songOffset': out.length,
        'musicFolderId': folderId,
      });
      final songs = _songs(r['searchResult3']?['song']);
      if (songs.isEmpty && out.isEmpty && query.isEmpty) {
        query = '""'; // algunas versiones esperan comillas vacías
        continue;
      }
      out.addAll(songs);
      onProgress?.call(out.length);
      if (songs.length < page) break;
    }
    return out;
  }

  /// Letra con tiempos (para seguirla mientras suena). Vacía si no hay.
  Future<List<LyricLine>> syncedLyrics(Song s) async {
    try {
      final r = await _get('getLyricsBySongId', {'id': s.id});
      final list = (r['lyricsList']?['structuredLyrics'] as List?) ?? [];
      for (final l in list) {
        if (l['synced'] != true) continue;
        final offset = (l['offset'] as num?)?.toInt() ?? 0;
        final lines = [
          for (final x in (l['line'] as List? ?? []))
            if (x['start'] != null)
              LyricLine((x['start'] as num).toInt() + offset, '${x['value'] ?? ''}'.trim()),
        ];
        if (lines.isNotEmpty) return lines;
      }
    } catch (_) {}
    return const [];
  }

  /// Letra guardada en el servidor (archivo .lrc o etiqueta del archivo).
  Future<String> lyrics(Song s) async {
    try {
      final r = await _get('getLyricsBySongId', {'id': s.id});
      final list = (r['lyricsList']?['structuredLyrics'] as List?) ?? [];
      if (list.isNotEmpty) {
        final lines = (list.first['line'] as List?) ?? [];
        final text = lines.map((l) => '${l['value'] ?? ''}').join('\n').trim();
        if (text.isNotEmpty) return text;
      }
    } catch (_) {
      // servidor sin OpenSubsonic: se intenta el método clásico
    }
    try {
      final r = await _get('getLyrics', {'artist': s.artist, 'title': s.title});
      return '${r['lyrics']?['value'] ?? ''}'.trim();
    } catch (_) {
      return '';
    }
  }

  // Favoritos
  Future<({List<Song> songs, List<Album> albums})> starred() async {
    final r = await _get('getStarred2');
    final s = r['starred2'] as Map<String, dynamic>? ?? {};
    return (
      songs: _songs(s['song']),
      albums: ((s['album'] as List?) ?? []).map((e) => Album.fromJson(e)).toList(),
    );
  }

  Future<void> star(String id) => _get('star', {'id': id});
  Future<void> unstar(String id) => _get('unstar', {'id': id});
  Future<void> starAlbum(String id) => _get('star', {'albumId': id});
  Future<void> unstarAlbum(String id) => _get('unstar', {'albumId': id});

  // Playlists
  Future<List<Playlist>> playlists() async {
    final r = await _get('getPlaylists');
    return ((r['playlists']?['playlist'] as List?) ?? [])
        .map((e) => Playlist.fromJson(e))
        .toList();
  }

  Future<Playlist> playlist(String id) async {
    final r = await _get('getPlaylist', {'id': id});
    return Playlist.fromJson(r['playlist']);
  }

  Future<void> createPlaylist(String name, {List<String> songIds = const []}) =>
      _get('createPlaylist', {'name': name, 'songId': songIds});

  Future<void> addToPlaylist(String playlistId, List<String> songIds) =>
      _get('updatePlaylist',
          {'playlistId': playlistId, 'songIdToAdd': songIds});

  Future<void> removeFromPlaylist(String playlistId, int index) =>
      _get('updatePlaylist',
          {'playlistId': playlistId, 'songIndexToRemove': index});

  Future<void> renamePlaylist(String playlistId, String name) =>
      _get('updatePlaylist', {'playlistId': playlistId, 'name': name});

  /// Compartida: los demás perfiles la ven y la escuchan, pero no la editan.
  Future<void> sharePlaylist(String id, bool shared) =>
      _get('updatePlaylist', {'playlistId': id, 'public': shared});

  Future<void> deletePlaylist(String id) => _get('deletePlaylist', {'id': id});

  // ---------- Papelera (servicio en el servidor, puerto 4534) ----------
  Uri _helper(String path, [Map<String, String> extra = const {}]) {
    final base = Uri.parse(baseUrl);
    return base.replace(
      port: 4534,
      path: path,
      queryParameters: {'u': username, 't': token, 's': salt, ...extra},
    );
  }

  /// true si la papelera está instalada y este usuario es administrador.
  Future<bool> canDelete() async {
    try {
      final r = await http.get(_helper('/can-delete')).timeout(const Duration(seconds: 5));
      if (r.statusCode != 200) return false;
      return (jsonDecode(r.body) as Map)['admin'] == true;
    } catch (_) {
      return false;
    }
  }

  /// Llama al servicio de apoyo de la laptop (papelera, "De los dos", updates).
  Future<dynamic> _helperCall(String path,
      {Map<String, String> params = const {}, bool post = false, Duration? timeout}) async {
    final http.Response r;
    try {
      final uri = _helper(path, params);
      r = await (post ? http.post(uri) : http.get(uri)).timeout(timeout ?? const Duration(seconds: 20));
    } catch (_) {
      throw SubsonicException('No se pudo conectar con el servicio de la laptop');
    }
    final body = utf8.decode(r.bodyBytes);
    if (r.statusCode != 200) {
      String msg = 'Error ${r.statusCode}';
      try {
        msg = '${(jsonDecode(body) as Map)['error']}';
      } catch (_) {}
      throw SubsonicException(msg);
    }
    return jsonDecode(body);
  }

  /// Mueve la canción a la papelera del servidor (30 días).
  Future<void> deleteSong(Song s) =>
      _helperCall('/delete', post: true, params: {'id': s.id, 'title': s.title, 'artist': s.artist});

  /// Lo que hay en la papelera (solo admin).
  Future<List<TrashItem>> trash() async {
    final r = await _helperCall('/trash') as Map;
    return [for (final j in (r['items'] as List? ?? [])) TrashItem.fromJson(j as Map<String, dynamic>)];
  }

  Future<void> restoreTrash(String item) => _helperCall('/restore', post: true, params: {'item': item});

  /// "De los dos": la playlist que todos pueden editar.
  Future<List<TogetherEntry>> together() async {
    final r = await _helperCall('/together') as Map;
    return [for (final j in (r['songs'] as List? ?? [])) TogetherEntry.fromJson(j as Map<String, dynamic>)];
  }

  Future<int> togetherAdd(List<String> ids) async {
    final r = await _helperCall('/together/add', post: true, params: {'ids': ids.join(',')}) as Map;
    return r['added'] as int? ?? 0;
  }

  Future<void> togetherRemove(String id) =>
      _helperCall('/together/remove', post: true, params: {'id': id});

  /// Última versión publicada de la app: {code, name} (vacío si no hay).
  Future<Map<String, dynamic>> appVersion() async =>
      Map<String, dynamic>.from(await _helperCall('/app/version', timeout: const Duration(seconds: 8)) as Map);

  Uri get apkUri => _helper('/app/apk');

  /// Publica el APK de este teléfono para los demás (solo admin).
  Future<void> uploadApk(File apk, int code, String name) async {
    final req = http.StreamedRequest('POST', _helper('/app/upload', {'code': '$code', 'name': name}));
    req.contentLength = await apk.length();
    req.headers['Content-Type'] = 'application/vnd.android.package-archive';
    final send = req.send();
    await req.sink.addStream(apk.openRead());
    await req.sink.close();
    final r = await send.timeout(const Duration(minutes: 5));
    if (r.statusCode != 200) {
      throw SubsonicException('No se pudo publicar la versión (${r.statusCode})');
    }
  }

  /// Pide a Navidrome revisar los archivos (solo admin).
  Future<void> startScan() => _get('startScan');

  /// (¿sigue revisando?, canciones revisadas).
  Future<(bool, int)> scanStatus() async {
    final r = await _get('getScanStatus');
    final s = (r['scanStatus'] as Map?) ?? const {};
    return (s['scanning'] == true, (s['count'] as num?)?.toInt() ?? 0);
  }

  Future<void> scrobble(String id, {bool submission = true}) =>
      _get('scrobble', {'id': id, 'submission': submission});

  List<Song> _songs(dynamic list) =>
      ((list as List?) ?? []).map((e) => Song.fromJson(e)).toList();
}
