import 'dart:math';

import '../api/models.dart';

/// "Aleatorio DJ": ordena las canciones para que cada una combine con la
/// anterior (mismo género, mismo artista o álbum, época parecida, BPM
/// cercano), sin dejar de sorprender y sin repetir.
///
/// Evita poner un álbum completo seguido: como mucho 2 del mismo álbum y
/// 2 del mismo artista en fila.
class DjMix {
  static final _rnd = Random();

  /// Devuelve el orden (índices de [songs]) empezando por [start].
  static List<int> order(List<Song> songs, int start) {
    final n = songs.length;
    final left = List<int>.generate(n, (i) => i)..remove(start);
    left.shuffle(_rnd);
    final out = <int>[start];
    final genres = [for (final s in songs) _norm(s.genre)];
    final artists = [for (final s in songs) _norm(s.artist)];

    while (left.isNotEmpty) {
      final prev = out.last;
      // revisar una muestra al azar (rápido aunque haya miles de canciones)
      final sample = left.length <= 250 ? left.length : 250;
      final candidates = <(int pos, double score)>[];
      for (var k = 0; k < sample; k++) {
        final pos = left.length <= 250 ? k : _rnd.nextInt(left.length);
        final c = left[pos];
        candidates.add((pos, _score(songs, genres, artists, out, prev, c)));
      }
      candidates.sort((a, b) => b.$2.compareTo(a.$2));
      // elegir al azar entre las 4 mejores para que no sea predecible
      final top = candidates.take(4).toList();
      final pick = top[_rnd.nextInt(top.length)];
      out.add(left[pick.$1]);
      left.removeAt(pick.$1);
    }
    return out;
  }

  static double _score(List<Song> s, List<String> genres, List<String> artists,
      List<int> out, int prev, int c) {
    final a = s[prev], b = s[c];
    var score = _rnd.nextDouble() * 0.8; // un poco de sorpresa

    // género: lo más importante para que "fluya"
    if (genres[prev].isNotEmpty && genres[prev] == genres[c]) {
      score += 4;
    } else if (genres[prev].isNotEmpty && genres[c].isNotEmpty &&
        (genres[prev].contains(genres[c]) || genres[c].contains(genres[prev]))) {
      score += 2.5; // p. ej. "rock" y "rock alternativo"
    }

    // mismo artista / álbum: suma, pero sin hacer racha
    final sameArtist = artists[prev].isNotEmpty && artists[prev] == artists[c];
    final sameAlbum = a.albumId.isNotEmpty && a.albumId == b.albumId;
    if (sameAlbum) score += 1.5;
    if (sameArtist) score += 2;
    final last2 = out.length >= 2 ? out[out.length - 2] : -1;
    if (sameArtist && last2 >= 0 && artists[last2] == artists[c]) score -= 6;
    if (sameAlbum && last2 >= 0 && s[last2].albumId == b.albumId) score -= 6;
    // no volver a un artista que sonó hace muy poco (salvo justo antes)
    for (var i = max(0, out.length - 8); i < out.length - 1; i++) {
      if (artists[out[i]] == artists[c] && artists[c].isNotEmpty) score -= 1.5;
    }

    // época parecida
    if (a.year > 0 && b.year > 0) {
      final d = (a.year - b.year).abs();
      if (d <= 3) {
        score += 1.5;
      } else if (d <= 8) {
        score += 0.7;
      } else if (d > 20) {
        score -= 0.5;
      }
    }

    // ritmo parecido (si los archivos tienen BPM)
    if (a.bpm > 0 && b.bpm > 0) {
      final d = (a.bpm - b.bpm).abs();
      if (d <= 6) {
        score += 1.5;
      } else if (d <= 15) {
        score += 0.6;
      } else if (d > 40) {
        score -= 0.8;
      }
    }
    return score;
  }

  static String _norm(String s) => s.trim().toLowerCase();
}
