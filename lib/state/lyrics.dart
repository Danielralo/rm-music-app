import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../api/models.dart';
import '../platform.dart';
import 'library.dart';
import 'session.dart';

class LyricMatch {
  final Song song;
  final String snippet;
  const LyricMatch(this.song, this.snippet);
}

/// Letras de las canciones guardadas en el teléfono para poder buscar por letra.
///
/// Primero se piden a Navidrome (archivos .lrc o letras dentro del archivo).
/// Si el usuario lo activa, las que falten se buscan en LRCLIB (lrclib.net),
/// una base de datos pública y gratuita de letras.
class Lyrics extends ChangeNotifier {
  final Session session;
  final Library library;
  Lyrics(this.session, this.library);

  final Map<String, String> _texts = {}; // id -> letra ('' = no encontrada)
  final Map<String, String> _norm = {}; // id -> letra normalizada
  File? _file;
  bool indexing = false;
  bool _stop = false;
  int done = 0;

  int get withLyrics => _texts.values.where((t) => t.isNotEmpty).length;
  int get checked => _texts.length;
  String? cached(String id) => _texts[id];

  Future<void> load() async {
    final docs = await appDataDir();
    _file = File('${docs.path}/lyrics.json');
    try {
      if (await _file!.exists()) {
        final m = jsonDecode(await _file!.readAsString()) as Map<String, dynamic>;
        m.forEach((k, v) => _put(k, '$v'));
      }
    } catch (_) {}
    notifyListeners();
  }

  void _put(String id, String text) {
    _texts[id] = text;
    if (text.isNotEmpty) _norm[id] = normalize(text);
  }

  Future<void> _save() async {
    await _file?.writeAsString(jsonEncode(_texts));
  }

  /// Letra de una canción (la descarga si aún no se tiene).
  Future<String> get(Song s) async {
    final c = _texts[s.id];
    if (c != null && c.isNotEmpty) return c;
    final t = await _fetch(s);
    if (t != null) {
      _put(s.id, t);
      await _save();
      notifyListeners();
    }
    return t ?? '';
  }

  /// null = error de red (se reintenta más tarde); '' = no hay letra.
  Future<String?> _fetch(Song s) async {
    final client = session.client;
    if (client == null) return null;
    var text = await client.lyrics(s);
    if (text.isEmpty && session.lyricsFromInternet) {
      final t = await _lrclib(s);
      if (t == null) return null;
      text = t;
    }
    return _stripTimestamps(text);
  }

  final Map<String, List<LyricLine>> _synced = {};

  /// Letra con tiempos: del servidor, o de LRCLIB si está permitido.
  Future<List<LyricLine>> synced(Song s) async {
    final hit = _synced[s.id];
    if (hit != null) return hit;
    final client = session.client;
    if (client == null) return const [];
    var lines = await client.syncedLyrics(s);
    if (lines.isEmpty && session.lyricsFromInternet) {
      final lrc = await _lrclib(s, synced: true);
      if (lrc != null && lrc.isNotEmpty) lines = LyricLine.parseLrc(lrc);
    }
    _synced[s.id] = lines;
    return lines;
  }

  Future<String?> _lrclib(Song s, {bool synced = false}) async {
    final uri = Uri.https('lrclib.net', '/api/get', {
      'track_name': s.title,
      'artist_name': s.artist,
      if (s.album.isNotEmpty) 'album_name': s.album,
      if (s.duration > 0) 'duration': '${s.duration}',
    });
    try {
      final r = await http
          .get(uri, headers: {'User-Agent': 'MusicaCasa/1.0 (app personal)'})
          .timeout(const Duration(seconds: 15));
      if (r.statusCode == 404) return '';
      if (r.statusCode != 200) return null;
      final j = jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
      if (synced) return '${j['syncedLyrics'] ?? ''}';
      return '${j['plainLyrics'] ?? j['syncedLyrics'] ?? ''}';
    } catch (_) {
      return null;
    }
  }

  static final _ts = RegExp(r'\[[0-9:.]+\]');
  String _stripTimestamps(String t) =>
      t.split('\n').map((l) => l.replaceAll(_ts, '').trim()).join('\n').trim();

  /// Descarga las letras que falten de toda la biblioteca.
  Future<void> indexAll() async {
    if (indexing) return;
    indexing = true;
    _stop = false;
    done = 0;
    notifyListeners();
    var errors = 0;
    try {
      final pending = library.songs.where((s) => !_texts.containsKey(s.id)).toList();
      for (final s in pending) {
        if (_stop) break;
        final t = await _fetch(s);
        if (t == null) {
          if (++errors > 20) break; // sin conexión: se detiene
          continue;
        }
        _put(s.id, t);
        done++;
        if (done % 25 == 0) {
          await _save();
          notifyListeners();
        }
      }
    } finally {
      indexing = false;
      await _save();
      notifyListeners();
    }
  }

  void stop() => _stop = true;

  /// Olvida las canciones sin letra para volver a buscarlas (p. ej. tras activar LRCLIB).
  Future<void> retryMissing() async {
    _texts.removeWhere((_, v) => v.isEmpty);
    await _save();
    notifyListeners();
  }

  /// Busca un fragmento de letra. Ignora acentos, mayúsculas y signos.
  List<LyricMatch> search(String query, {int limit = 50}) {
    final q = normalize(query);
    if (q.length < 3) return [];
    final byId = {for (final s in library.songs) s.id: s};
    final out = <LyricMatch>[];
    for (final e in _norm.entries) {
      final i = e.value.indexOf(q);
      if (i < 0) continue;
      final song = byId[e.key];
      if (song == null) continue;
      out.add(LyricMatch(song, _snippet(e.value, i, q.length)));
      if (out.length >= limit) break;
    }
    return out;
  }

  String _snippet(String text, int i, int len) {
    var a = (i - 40).clamp(0, text.length);
    var b = (i + len + 50).clamp(0, text.length);
    while (a > 0 && text[a - 1] != ' ') {
      a--;
    }
    while (b < text.length && text[b] != ' ') {
      b++;
    }
    return '${a > 0 ? '…' : ''}${text.substring(a, b)}${b < text.length ? '…' : ''}';
  }
}
