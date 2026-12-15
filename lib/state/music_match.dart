import 'dart:math';

import '../api/models.dart';
import 'library.dart';

/// Lo que encontró una búsqueda por voz.
class VoiceHit {
  final String? artist; // si es un artista: todas sus canciones
  final List<Song> songs;
  final Song? song; // si es una canción en particular
  const VoiceHit.artist(this.artist, this.songs) : song = null;
  const VoiceHit.song(Song this.song)
      : artist = null,
        songs = const [];
}

/// Busca un artista o una canción tolerando lo que el reconocimiento de voz
/// entiende mal ("neto vega" → Neton Vega), colaboraciones ("Neton Vega, Rey
/// Quinto") y frases como "la obsesión de yeyo" (canción de artista).
class MusicMatch {
  final List<Song> songs;
  late final Map<String, List<Song>> _byArtist = _index();
  late final Map<String, String> _display = {};
  late final List<(String, Song)> _titles = [for (final s in songs) (normalize(s.title), s)];

  MusicMatch(this.songs);

  static final _split = RegExp(r'\s*(?:,|&|/|;|\bfeat\.?|\bft\.?|\bfeaturing\b|\bx\b|\by\b|\bcon\b)\s*');

  /// Cada artista por separado (las colaboraciones cuentan para todos).
  static List<String> artistsOf(String artist) => [
        for (final a in artist.split(_split))
          if (normalize(a).length >= 2) normalize(a),
      ];

  Map<String, List<Song>> _index() {
    final m = <String, List<Song>>{};
    for (final s in songs) {
      final full = normalize(s.artist);
      if (full.isEmpty) continue;
      final names = {full, ...artistsOf(s.artist)};
      for (final n in names) {
        (m[n] ??= []).add(s);
        _display.putIfAbsent(n, () => n == full ? s.artist : _pretty(s.artist, n));
      }
    }
    return m;
  }

  static String _pretty(String original, String norm) {
    for (final a in original.split(_split)) {
      if (normalize(a) == norm) return a.trim();
    }
    return norm;
  }

  /// Sin "grupo", "banda", "los"… al inicio: "grupo firme" ≈ "firme".
  static String core(String n) =>
      n.replaceFirst(RegExp(r'^(grupo|banda|conjunto|los|las|el|la|dj)\s+'), '').trim();

  /// 0..1: qué tanto se parecen (1 = igual).
  static double similarity(String a, String b) {
    if (a == b) return 1;
    if (a.isEmpty || b.isEmpty) return 0;
    final d = _lev(a, b);
    return 1 - d / max(a.length, b.length);
  }

  static double _score(String q, String name) => max(
        similarity(q, name),
        core(name).length >= 4 ? similarity(core(q), core(name)) : 0,
      );

  static int _lev(String a, String b) {
    var prev = List<int>.generate(b.length + 1, (i) => i);
    for (var i = 1; i <= a.length; i++) {
      final cur = List<int>.filled(b.length + 1, 0)..[0] = i;
      for (var j = 1; j <= b.length; j++) {
        cur[j] = min(min(cur[j - 1] + 1, prev[j] + 1), prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1));
      }
      prev = cur;
    }
    return prev[b.length];
  }

  VoiceHit _artistHit(String name) => VoiceHit.artist(_display[name] ?? name, _byArtist[name]!);

  /// El artista que más se parece a [q] (o null si ninguno se parece bastante).
  String? bestArtist(String q, {double min = 0.8}) {
    String? best;
    var bestScore = 0.0;
    for (final name in _byArtist.keys) {
      final slack = max(4, q.length ~/ 2);
      if ((name.length - q.length).abs() > slack && (core(name).length - core(q).length).abs() > slack) continue;
      final s = _score(q, name);
      if (s > bestScore || (s == bestScore && best != null && _byArtist[name]!.length > _byArtist[best]!.length)) {
        bestScore = s;
        best = name;
      }
    }
    return bestScore >= min ? best : null;
  }

  Song? _bestTitle(String q, Iterable<(String, Song)> titles, double min) {
    Song? best;
    var bestScore = 0.0;
    for (final (t, s) in titles) {
      final sc = _score(q, t);
      if (sc > bestScore) {
        bestScore = sc;
        best = s;
      }
    }
    return bestScore >= min ? best : null;
  }

  VoiceHit? find(String q) {
    q = normalize(q);
    if (q.length < 2) return null;

    // 1) artista exacto (o exacto sin "grupo/los/la…")
    if (_byArtist.containsKey(q)) return _artistHit(q);
    // 2) título exacto
    for (final (t, s) in _titles) {
      if (t == q) return VoiceHit.song(s);
    }
    // 3) "canción de artista": "la obsesion de yeyo"
    final parts = q.split(' de ');
    for (var i = 1; i < parts.length; i++) {
      final title = parts.sublist(0, i).join(' de ');
      final artist = parts.sublist(i).join(' de ');
      final a = bestArtist(artist, min: 0.75);
      if (a == null) continue;
      final hit = _bestTitle(title, [for (final s in _byArtist[a]!) (normalize(s.title), s)], 0.7);
      if (hit != null) return VoiceHit.song(hit);
    }
    // 4) artista parecido (lo que la voz entendió mal)
    final a = bestArtist(q);
    if (a != null) return _artistHit(a);
    // 4b) nombre corto de un artista largo: "la adictiva" → La Adictiva Banda San José…
    if (q.length >= 5) {
      String? pre;
      for (final name in _byArtist.keys) {
        if (name.startsWith('$q ') || core(name).startsWith('${core(q)} ')) {
          if (pre == null || _byArtist[name]!.length > _byArtist[pre]!.length) pre = name;
        }
      }
      if (pre != null) return _artistHit(pre);
    }
    // 5) la frase menciona a un artista: "algo de grupo firme por favor"
    String? inside;
    for (final name in _byArtist.keys) {
      if (name.length >= 5 && RegExp('\\b${RegExp.escape(name)}\\b').hasMatch(q)) {
        if (inside == null || name.length > inside.length) inside = name;
      }
    }
    if (inside != null) return _artistHit(inside);
    // 6) título que contiene lo dicho, o parecido
    for (final (t, s) in _titles) {
      if (q.length >= 4 && t.contains(q)) return VoiceHit.song(s);
    }
    final t = _bestTitle(q, _titles, 0.82);
    if (t != null) return VoiceHit.song(t);
    return null;
  }
}
