import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../api/models.dart';
import '../platform.dart';
import 'session.dart';

/// Descargas para escuchar sin conexión.
/// Los archivos van en `documentos/music/id.ext` y un índice JSON.
class Downloads extends ChangeNotifier {
  final Session session;
  Downloads(this.session) {
    session.addListener(_syncLikes);
  }

  /// Si está activado, guarda en el teléfono todo lo que tenga "Me gusta".
  void _syncLikes() {
    if (!_loaded || !session.autoDownloadLikes || session.client == null) return;
    final missing = session.liked
        .where((s) => !isDownloaded(s.id) && !isPending(s.id))
        .toList();
    if (missing.isNotEmpty) enqueue(missing);
  }

  late Directory _dir;
  late File _index;
  final Map<String, Song> _songs = {};
  final Map<String, double> progress = {}; // id -> 0..1
  final List<Song> _queue = [];
  bool _running = false;
  bool _loaded = false;

  List<Song> get songs => _songs.values.toList().reversed.toList();
  bool isDownloaded(String id) => _songs.containsKey(id);
  bool isPending(String id) =>
      progress.containsKey(id) || _queue.any((s) => s.id == id);

  Future<void> load() async {
    final docs = await appDataDir();
    _dir = Directory('${docs.path}/music');
    await _dir.create(recursive: true);
    _index = File('${_dir.path}/index.json');
    if (await _index.exists()) {
      try {
        final list = jsonDecode(await _index.readAsString()) as List;
        for (final j in list) {
          final s = Song.fromJson(j as Map<String, dynamic>);
          if (await File(_path(s)).exists()) _songs[s.id] = s;
        }
      } catch (_) {}
    }
    _loaded = true;
    notifyListeners();
    _syncLikes();
  }

  String _path(Song s) => '${_dir.path}/${s.id}.${s.suffix}';

  String? localPath(String id) {
    final s = _songs[id];
    return s == null ? null : _path(s);
  }

  int get totalBytes {
    var t = 0;
    for (final s in _songs.values) {
      final f = File(_path(s));
      if (f.existsSync()) t += f.lengthSync();
    }
    return t;
  }

  Future<void> _save() async {
    await _index.writeAsString(
        jsonEncode(_songs.values.map((s) => s.toJson()).toList()));
  }

  void enqueue(List<Song> songs) {
    for (final s in songs) {
      if (!isDownloaded(s.id) && !isPending(s.id)) _queue.add(s);
    }
    notifyListeners();
    _run();
  }

  Future<void> _run() async {
    if (_running) return;
    _running = true;
    while (_queue.isNotEmpty) {
      final s = _queue.removeAt(0);
      await _download(s);
    }
    _running = false;
  }

  Future<void> _download(Song s) async {
    final c = session.client;
    if (c == null) return;
    progress[s.id] = 0;
    notifyListeners();
    final tmp = File('${_path(s)}.part');
    try {
      final req = http.Request('GET', c.downloadUri(s.id));
      final res = await http.Client().send(req);
      if (res.statusCode != 200) throw Exception('HTTP ${res.statusCode}');
      final total = res.contentLength ?? s.size;
      var got = 0;
      final sink = tmp.openWrite();
      var lastNotify = DateTime.now();
      await for (final chunk in res.stream) {
        sink.add(chunk);
        got += chunk.length;
        if (total > 0 &&
            DateTime.now().difference(lastNotify).inMilliseconds > 300) {
          progress[s.id] = got / total;
          lastNotify = DateTime.now();
          notifyListeners();
        }
      }
      await sink.close();
      await tmp.rename(_path(s));
      _songs[s.id] = s;
      await _save();
    } catch (e) {
      if (await tmp.exists()) await tmp.delete();
      debugPrint('Descarga fallida ${s.title}: $e');
    } finally {
      progress.remove(s.id);
      notifyListeners();
    }
  }

  Future<void> remove(String id) async {
    final s = _songs.remove(id);
    if (s != null) {
      final f = File(_path(s));
      if (await f.exists()) await f.delete();
      await _save();
      notifyListeners();
    }
  }

  Future<void> removeAll() async {
    for (final id in _songs.keys.toList()) {
      await remove(id);
    }
  }
}
