import 'dart:math';

import '../api/models.dart';
import 'library.dart';
import 'music_match.dart';
import 'lyrics.dart';
import 'player.dart';
import 'session.dart';
import 'system.dart';

/// Entiende frases como "siguiente", "súbele", "pon Grupo Firme" o un pedazo
/// de letra, y las ejecuta. Devuelve lo que hizo, para mostrarlo en pantalla.
class VoiceCommands {
  final Player player;
  final Library library;
  final Lyrics lyrics;
  final Session session;
  VoiceCommands(this.player, this.library, this.lyrics, this.session);

  Future<String> run(List<String> heard) async {
    if (heard.isEmpty) return 'No te escuché';
    // primero buscar una orden clara en cualquiera de las opciones que entendió
    for (final h in heard) {
      final r = await _command(_clean(h));
      if (r != null) return r;
    }
    // si no era una orden: buscar música
    for (final h in heard) {
      final q = _query(_clean(h));
      var r = await _play(q);
      // "la obsesión" → si no hay una canción que se llame así, buscar "obsesión"
      final bare = q.replaceFirst(RegExp(r'^(la|el|los|las|un|una)\b ?'), '').trim();
      if (r == null && bare != q) r = await _play(bare);
      if (r != null) return r;
    }
    return 'No encontré "${heard.first}"';
  }

  /// "Versachi" (y como lo suele escribir el reconocedor: Versace, versaci,
  /// bersachi, ver sachi…).
  static final wakeWord = RegExp(r'(^| )(oye |hey |ey )?[bv]e?r ?[sz]a(ch|sh|c|s|z|ts)(i|e|y|is|ies)( |$)');

  /// Si [text] trae "Versachi", lo que viene después (puede ser vacío).
  /// null si no lo dijo.
  static String? afterWake(String text) {
    final t = normalize(text);
    final m = wakeWord.firstMatch(t);
    if (m == null) return null;
    return t.substring(m.end).trim();
  }

  /// Sin acentos, minúsculas y sin la palabra de arranque ("teléfono…").
  String _clean(String s) {
    var t = normalize(s);
    t = t.replaceFirst(RegExp(r'^(oye |ok |hey )?(telefono|celular|cel|rm music|musica)\b ?'), '');
    return t.trim();
  }

  bool _has(String t, List<String> words) =>
      words.any((w) => RegExp('(^| )$w( |\$)').hasMatch(t));

  Future<String?> _command(String t) async {
    if (t.isEmpty) return null;

    if (_has(t, ['bluetooth', 'blutu', 'bluetut'])) {
      return 'Android no deja que las apps apaguen el Bluetooth. '
          'Di "Ok Google, apaga el Bluetooth".';
    }

    // volumen a un número: "volumen 50", "volumen al 80 por ciento"
    final num = RegExp(r'volumen (al |a |en )?(\d{1,3})').firstMatch(t);
    if (num != null) {
      final v = int.parse(num.group(2)!).clamp(0, 100);
      await SystemBridge.setVolume(v / 100);
      return 'Volumen al $v %';
    }
    if (_has(t, ['al maximo', 'a todo', 'volumen maximo'])) {
      await SystemBridge.setVolume(1);
      return 'Volumen al máximo';
    }
    final mucho = _has(t, ['mucho', 'bastante', 'harto', 'un buen']);
    if (_has(t, ['sube', 'subele', 'subir', 'subelo', 'aumenta', 'mas fuerte', 'mas volumen', 'mas alto'])) {
      final v = await SystemBridge.changeVolume(mucho ? 4 : 2);
      return 'Volumen ${(v.fraction * 100).round()} %';
    }
    if (_has(t, ['baja', 'bajale', 'bajar', 'bajalo', 'disminuye', 'mas bajo', 'menos volumen', 'mas despacio', 'mas quedito'])) {
      final v = await SystemBridge.changeVolume(mucho ? -4 : -2);
      return 'Volumen ${(v.fraction * 100).round()} %';
    }

    if (_has(t, ['siguiente', 'cambia', 'cambiale', 'cambiar', 'cambiala', 'otra', 'salta', 'saltala',
        'adelante', 'next', 'skip', 'quita esta', 'quitala'])) {
      if (!player.hasQueue) return _shuffleAll();
      await player.next();
      return 'Siguiente canción';
    }
    if (_has(t, ['anterior', 'atras', 'regresa', 'regresale', 'la de antes', 'pasada'])) {
      await player.previous();
      return 'Canción anterior';
    }
    // "para" solo cuenta al inicio ("para la música"), no en "pon algo para bailar"
    if (t == 'para' || t.startsWith('para la') || t.startsWith('parale') ||
        _has(t, ['pausa', 'pausar', 'pausala', 'deten', 'detente', 'detener',
            'callate', 'silencio', 'stop', 'apaga la musica'])) {
      await player.pause();
      return 'En pausa';
    }
    if (_has(t, ['me gusta', 'like', 'guardala', 'me encanta', 'corazon', 'favorita'])) {
      final s = player.current;
      if (s == null) return 'No hay nada sonando';
      if (!session.isLiked(s.id)) await session.toggleLike(s);
      return '♥ ${s.title}';
    }
    if (_has(t, ['dj', 'modo dj', 'mezcla', 'mezclala'])) return _start(PlayMode.dj);
    if (_has(t, ['aleatorio', 'random', 'revuelve', 'lo que sea', 'cualquiera', 'sorprendeme'])) {
      return _shuffleAll();
    }
    // "reproduce", "dale", "sigue"… solos = quitar pausa
    final rest = t.replaceAll(
        RegExp(r'\b(reproduce|reproducir|play|dale|sigue|continua|continuar|reanuda|quita la pausa|ponle|musica|la)\b'), '').trim();
    if (rest.isEmpty) {
      if (!player.hasQueue) return _shuffleAll();
      await player.play();
      return 'Reproduciendo';
    }
    return null;
  }

  Future<String> _shuffleAll() => _start(PlayMode.shuffle);

  Future<String> _start(PlayMode mode) async {
    final songs = library.songs;
    if (songs.isEmpty) return 'La biblioteca está vacía';
    await player.playSongs(songs, mode: mode);
    return mode == PlayMode.dj ? 'Modo DJ' : 'Aleatorio';
  }

  /// Quita "pon", "quiero escuchar", "canciones de"… y deja lo que se busca.
  String _query(String t) => t
      .replaceFirst(RegExp(r'^(pon(me|le)?|reproduce|toca|quiero (escuchar|oir)|escuchar|busca|play)\b ?'), '')
      .replaceFirst(RegExp(r'^(algo|musica|canciones|cancion|la cancion|el tema|la de|las de|lo de|unas?)\b ?'), '')
      .replaceFirst(RegExp(r'^(de|del|que dice)\b ?'), '')
      .trim();

  Future<String?> _play(String q) async {
    if (q.length < 2) return null;
    final songs = library.songs;
    if (songs.isEmpty) return null;

    // artista o canción, aunque la voz lo haya entendido un poco mal
    final found = MusicMatch(songs).find(q);
    if (found != null && found.song == null) {
      final list = found.songs;
      if (list.length >= 2) {
        await player.playSongs(list, mode: PlayMode.shuffle);
        return '${found.artist} · ${list.length} canciones';
      }
    }
    Song? hit = found?.song ?? (found != null ? found.songs.first : null);
    // un pedazo de la letra
    if (hit == null && q.length >= 6) {
      final m = lyrics.search(q);
      if (m.isNotEmpty) hit = m.first.song;
    }
    if (hit == null) return null;
    final id = hit.id;
    final index = max(0, songs.indexWhere((s) => s.id == id));
    await player.playSongs(songs, index: index, mode: PlayMode.dj);
    return '${hit.title} · ${hit.artist}';
  }
}
