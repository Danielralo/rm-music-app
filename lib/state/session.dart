import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/models.dart';
import '../api/subsonic.dart';

/// Sesión del usuario: servidor, credenciales, ajustes y "Me gusta".
class Session extends ChangeNotifier {
  SubsonicClient? client;
  int maxBitRate = 0; // 0 = calidad original
  int crossfade = 6; // segundos de transición entre canciones (0 = sin transición)
  bool autoDownloadLikes = false;
  bool lyricsFromInternet = false;
  bool normalizeVolume = true;

  /// Nombres Bluetooth del carro: al conectarse se abre el modo carro.
  Set<String> carDevices = {};

  /// Escuchar "Versachi" en modo carro.
  bool handsFree = false;

  /// Ver la letra sincronizada (que se va marcando) en vez de la normal.
  bool syncedLyrics = false;

  /// Algunos estéreos muestran el título y el artista al revés: se mandan invertidos.
  bool swapCarText = false;
  bool canDelete = false; // admin con la papelera instalada

  /// Volumen de la app en la PC (0..1). En el teléfono se usa el del sistema.
  double desktopVolume = 1;

  /// Canciones con "Me gusta", la más reciente primero.
  List<Song> liked = [];
  final Set<String> _likedIds = {};
  late SharedPreferences _prefs;

  bool get loggedIn => client != null;

  /// Identifica servidor+usuario (para cachés separadas por persona).
  String get userKey {
    final c = client;
    if (c == null) return '';
    return md5.convert(utf8.encode('${c.baseUrl}|${c.username}')).toString().substring(0, 12);
  }

  Future<void> load() async {
    _prefs = await SharedPreferences.getInstance();
    final url = _prefs.getString('url');
    final user = _prefs.getString('user');
    final token = _prefs.getString('token');
    final salt = _prefs.getString('salt');
    maxBitRate = _prefs.getInt('maxBitRate') ?? 0;
    desktopVolume = _prefs.getDouble('desktopVolume') ?? 1;
    crossfade = _prefs.getInt('crossfade') ?? 6;
    autoDownloadLikes = _prefs.getBool('autoDownloadLikes') ?? false;
    lyricsFromInternet = _prefs.getBool('lyricsFromInternet') ?? false;
    normalizeVolume = _prefs.getBool('normalizeVolume') ?? true;
    carDevices = (_prefs.getStringList('carDevices') ?? const []).toSet();
    handsFree = _prefs.getBool('handsFree') ?? false;
    syncedLyrics = _prefs.getBool('syncedLyrics') ?? false;
    swapCarText = _prefs.getBool('swapCarText') ?? false;
    if (url != null && user != null && token != null && salt != null) {
      client = SubsonicClient(baseUrl: url, username: user, token: token, salt: salt);
      _loadLikedCache();
      refreshLiked();
      _checkDelete();
    }
  }

  String get lastUrl => _prefs.getString('url') ?? '';
  String get lastUser => _prefs.getString('user') ?? '';

  Future<void> login(String url, String user, String password) async {
    final c = SubsonicClient.withPassword(url, user, password);
    await c.ping();
    client = c;
    await _prefs.setString('url', c.baseUrl);
    await _prefs.setString('user', c.username);
    await _prefs.setString('token', c.token);
    await _prefs.setString('salt', c.salt);
    _loadLikedCache();
    notifyListeners();
    _checkDelete();
    await refreshLiked();
  }

  Future<void> _checkDelete() async {
    canDelete = await client?.canDelete() ?? false;
    notifyListeners();
  }

  /// Quita la canción de "Me gusta" localmente (tras eliminarla del servidor).
  void forgetSong(String id) {
    if (_likedIds.remove(id)) {
      liked.removeWhere((s) => s.id == id);
      _saveLikedCache();
      notifyListeners();
    }
  }

  Future<void> logout() async {
    canDelete = false;
    client = null;
    liked = [];
    _likedIds.clear();
    await _prefs.remove('token');
    await _prefs.remove('salt');
    notifyListeners();
  }

  Future<void> setMaxBitRate(int v) async {
    maxBitRate = v;
    await _prefs.setInt('maxBitRate', v);
    notifyListeners();
  }

  Future<void> setCrossfade(int v) async {
    crossfade = v;
    await _prefs.setInt('crossfade', v);
    notifyListeners();
  }

  Future<void> setAutoDownloadLikes(bool v) async {
    autoDownloadLikes = v;
    await _prefs.setBool('autoDownloadLikes', v);
    notifyListeners();
  }

  Future<void> setSwapCarText(bool v) async {
    swapCarText = v;
    await _prefs.setBool('swapCarText', v);
    notifyListeners();
  }

  Future<void> setSyncedLyrics(bool v) async {
    syncedLyrics = v;
    await _prefs.setBool('syncedLyrics', v);
    notifyListeners();
  }

  Future<void> setHandsFree(bool v) async {
    handsFree = v;
    await _prefs.setBool('handsFree', v);
    notifyListeners();
  }

  Future<void> setCarDevice(String name, bool isCar) async {
    isCar ? carDevices.add(name) : carDevices.remove(name);
    await _prefs.setStringList('carDevices', carDevices.toList());
    notifyListeners();
  }

  Future<void> setDesktopVolume(double v) async {
    desktopVolume = v.clamp(0.0, 1.0);
    notifyListeners();
    await _prefs.setDouble('desktopVolume', desktopVolume);
  }

  Future<void> setNormalizeVolume(bool v) async {
    normalizeVolume = v;
    await _prefs.setBool('normalizeVolume', v);
    notifyListeners();
  }

  Future<void> setLyricsFromInternet(bool v) async {
    lyricsFromInternet = v;
    await _prefs.setBool('lyricsFromInternet', v);
    notifyListeners();
  }

  // ---------------- Me gusta ----------------
  String get _likedKey => 'liked_$userKey';

  void _loadLikedCache() {
    final raw = _prefs.getString(_likedKey);
    if (raw == null) return;
    try {
      liked = (jsonDecode(raw) as List)
          .map((e) => Song.fromJson(e as Map<String, dynamic>))
          .toList();
      _likedIds
        ..clear()
        ..addAll(liked.map((s) => s.id));
    } catch (_) {}
  }

  Future<void> _saveLikedCache() =>
      _prefs.setString(_likedKey, jsonEncode(liked.map((s) => s.toJson()).toList()));

  Future<void> refreshLiked() async {
    final c = client;
    if (c == null) return;
    try {
      final s = await c.starred();
      final songs = [...s.songs]..sort((a, b) => b.starred.compareTo(a.starred));
      liked = songs;
      _likedIds
        ..clear()
        ..addAll(songs.map((e) => e.id));
      await _saveLikedCache();
      notifyListeners();
    } catch (_) {
      // sin conexión: se usa la copia guardada
    }
  }

  bool isLiked(String songId) => _likedIds.contains(songId);

  Future<void> toggleLike(Song song) async {
    final c = client!;
    final was = _likedIds.contains(song.id);
    void apply(bool like) {
      if (like) {
        _likedIds.add(song.id);
        liked.removeWhere((s) => s.id == song.id);
        liked.insert(0, song);
      } else {
        _likedIds.remove(song.id);
        liked.removeWhere((s) => s.id == song.id);
      }
      notifyListeners();
    }

    apply(!was);
    try {
      was ? await c.unstar(song.id) : await c.star(song.id);
      await _saveLikedCache();
    } catch (e) {
      apply(was);
      rethrow;
    }
  }
}
