import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';

import '../api/models.dart';
import '../platform.dart';
import 'dj.dart';
import 'downloads.dart';
import 'session.dart';
import 'system.dart';

enum PlayMode { ordered, shuffle, dj }

extension PlayModeLabel on PlayMode {
  String get label => switch (this) {
        PlayMode.ordered => 'En orden',
        PlayMode.shuffle => 'Aleatorio',
        PlayMode.dj => 'Aleatorio DJ',
      };
}

/// Reproductor con transición (crossfade) entre canciones.
///
/// Usa dos reproductores: cuando a la canción actual le quedan
/// [Session.crossfade] segundos, la siguiente empieza en el otro reproductor
/// y los volúmenes se cruzan. También publica el estado al sistema
/// (notificación, pantalla de bloqueo, Bluetooth del carro).
class Player extends ChangeNotifier {
  final Session session;
  final Downloads downloads;
  late final _Handler _handler;

  final AudioPlayer _a = AudioPlayer();
  final AudioPlayer _b = AudioPlayer();
  late AudioPlayer _active = _a;
  AudioPlayer get _other => identical(_active, _a) ? _b : _a;

  List<Song> _items = [];
  List<int> _order = [];
  int _pos = 0;

  PlayMode mode = PlayMode.shuffle;
  bool get shuffle => mode != PlayMode.ordered;
  bool _queueHasGain = false;
  LoopMode loopMode = LoopMode.all;

  String? _preloadedId; // canción ya cargada en _other
  int? _preloadingPos;
  bool _fading = false;
  Timer? _fadeTimer;
  Timer? _ticker;
  String? _scrobbledId;
  final List<StreamSubscription> _subs = [];

  Player._(this.session, this.downloads);

  static Future<Player> create(Session session, Downloads downloads) async {
    final p = Player._(session, downloads);
    // En la PC no hay notificación ni servicio de Android: el mismo manejador
    // se usa sin registrarlo (solo guarda el estado).
    p._handler = isDesktop
        ? _Handler(p)
        : await AudioService.init(
            builder: () => _Handler(p),
            config: const AudioServiceConfig(
              androidNotificationChannelId: 'com.casa.musica_casa.audio',
              androidNotificationChannelName: 'Reproducción',
              androidNotificationOngoing: true,
              androidStopForegroundOnPause: true,
            ),
          );
    p._init();
    unawaited(p._restore()); // sin esperar: la app abre al instante
    return p;
  }

  void _init() {
    for (final pl in [_a, _b]) {
      _subs.add(pl.playerStateStream.listen((st) {
        if (!identical(pl, _active)) return;
        if (st.processingState == ProcessingState.completed) _onEnded();
        _broadcast();
        notifyListeners();
      }));
      _subs.add(pl.durationStream.listen((d) {
        if (identical(pl, _active) && d != null) _publishMediaItem();
      }));
    }
    _ticker = Timer.periodic(const Duration(milliseconds: 250), (_) => _tick());
    session.addListener(_broadcast); // refresca el corazón de la notificación
    session.addListener(_carTextChanged);
    // al conectar/desconectar el carro, mandar título y artista en el orden que entiende
    _btSub = SystemBridge.bluetooth.listen((_) => _carTextChanged());
  }

  // ---------------- Estado público ----------------
  Song? get current =>
      _order.isEmpty || _pos >= _order.length ? null : _items[_order[_pos]];
  List<Song> get queue => [for (final i in _order) _items[i]];
  int get currentQueuePosition => _pos;
  int get queueLength => _order.length;
  Song queueAt(int i) => _items[_order[i]];
  bool get hasQueue => _order.isNotEmpty;
  bool get playing => _active.playing;
  bool get buffering =>
      _active.processingState == ProcessingState.loading ||
      _active.processingState == ProcessingState.buffering;
  Duration get position => _active.position;
  Duration get bufferedPosition => _active.bufferedPosition;
  Duration get duration =>
      _active.duration ?? Duration(seconds: current?.duration ?? 0);
  bool get hasNext => _nextPos() != null;

  Stream<Duration> get positionStream =>
      Stream.periodic(const Duration(milliseconds: 250), (_) => _active.position);

  // ---------------- Fuentes ----------------
  AudioSource _source(Song s) {
    final local = downloads.localPath(s.id);
    if (local != null) return AudioSource.file(local);
    return AudioSource.uri(
        session.client!.streamUri(s.id, maxBitRate: session.maxBitRate));
  }

  int? _nextPos() {
    if (_order.isEmpty) return null;
    if (_pos + 1 < _order.length) return _pos + 1;
    if (loopMode == LoopMode.all) return 0;
    return null;
  }

  // ---------------- Reproducir ----------------
  /// Reproduce [songs] empezando en [index] según el modo (en orden,
  /// aleatorio o DJ). Si [index] es null y hay aleatorio, empieza al azar.
  Future<void> playSongs(List<Song> songs,
      {int? index, bool? shuffle, PlayMode? mode}) async {
    if (songs.isEmpty) return;
    if (mode != null) {
      this.mode = mode;
    } else if (shuffle != null) {
      this.mode = shuffle ? PlayMode.shuffle : PlayMode.ordered;
    }
    _items = List.of(songs);
    _userQueueEnd = -1;
    _queueHasGain = _items.any((s) => s.trackGain != null);
    final n = songs.length;
    final start = index ?? (this.mode == PlayMode.ordered ? 0 : Random().nextInt(n));
    switch (this.mode) {
      case PlayMode.ordered:
        _order = List.generate(n, (i) => i);
        await _playPos(start);
      case PlayMode.shuffle:
        final rest = [for (var i = 0; i < n; i++) if (i != start) i]..shuffle();
        _order = [start, ...rest];
        await _playPos(0);
      case PlayMode.dj:
        // la primera suena de inmediato; el resto del mix se arma en segundo plano
        _order = [start];
        final play = _playPos(0);
        final items = _items;
        final order = await Isolate.run(() => DjMix.order(items, start));
        if (identical(items, _items) && mode == PlayMode.dj && _order.length == 1) {
          _order = order;
          _publishMediaItem();
          notifyListeners();
        }
        await play;
    }
  }

  /// Volumen final: igualación (ReplayGain) × bajada del modo dormir.
  double _gainFor(Song s) => _baseGain(s) * _sleepFactor();

  /// Volumen para igualar canciones fuertes y suaves (ReplayGain).
  double _baseGain(Song s) {
    if (!session.normalizeVolume || !_queueHasGain) return 1;
    final g = s.trackGain ?? s.albumGain ?? -7.0; // sin dato: una canción típica
    return pow(10, (g + 4) / 20).toDouble().clamp(0.25, 1.0);
  }

  /// Segundos de mezcla entre [a] y [b]. Las canciones seguidas de un mismo
  /// álbum no se mezclan (suelen estar hechas para sonar una tras otra).
  Duration _fadeFor(Song a, Song b) {
    if (session.crossfade <= 0) return Duration.zero;
    final sameAlbumNext =
        a.albumId.isNotEmpty && a.albumId == b.albumId && b.track == a.track + 1;
    if (sameAlbumNext) return Duration.zero;
    var secs = session.crossfade.toDouble();
    // nunca más de una cuarta parte de la canción más corta
    final shortest = [a.duration, b.duration].where((d) => d > 0).fold<int>(9999, min);
    secs = min(secs, shortest / 4);
    return Duration(milliseconds: (secs * 1000).round());
  }

  Future<void> _playPos(int pos) async {
    if (pos < 0 || pos >= _order.length) return;
    _cancelFade();
    final song = _items[_order[pos]];
    if (pos > _userQueueEnd) _userQueueEnd = -1;
    _pos = pos;
    _scrobbledId = null;
    if (_preloadedId == song.id && _preloadingPos == pos) {
      // ya estaba cargada en el otro reproductor: cambio instantáneo
      final old = _active;
      _active = _other;
      unawaited(old.stop());
    } else {
      unawaited(_other.stop());
      try {
        await _active.setAudioSource(_source(song));
      } catch (e) {
        debugPrint('No se pudo cargar ${song.title}: $e');
      }
    }
    _preloadedId = null;
    _preloadingPos = null;
    await _active.setVolume(_gainFor(song));
    await _active.setLoopMode(loopMode == LoopMode.one ? LoopMode.one : LoopMode.off);
    _publishMediaItem();
    _nowPlaying(song);
    notifyListeners();
    _broadcast();
    unawaited(_active.play());
  }

  /// Cada 250 ms: precarga la siguiente, inicia la transición y registra escuchas.
  int _ticks = 0;

  void _tick() {
    // cada 10 s guardar en qué minuto vas, por si se cierra la app
    if (++_ticks % 40 == 0 && _active.playing) _persist();
    final s = current;
    if (s == null || !_active.playing) return;
    final dur = duration;
    final pos = _active.position;
    if (dur.inSeconds <= 0) return;

    // registrar la escucha a la mitad de la canción
    if (_scrobbledId != s.id && (pos.inSeconds > dur.inSeconds / 2 || pos.inSeconds > 240)) {
      _scrobbledId = s.id;
      session.client?.scrobble(s.id).catchError((_) {});
    }

    if (loopMode == LoopMode.one || _fading) return;
    final next = _nextPos();
    if (next == null) return;
    final remaining = dur - pos;
    final fade = _fadeFor(s, _items[_order[next]]);

    if (_preloadingPos != next && remaining < fade + const Duration(seconds: 20)) {
      _preload(next);
    }
    if (fade > Duration.zero &&
        remaining <= fade &&
        _preloadingPos == next &&
        _preloadedId != null) {
      _crossfadeTo(next, remaining);
    }
  }

  Future<void> _preload(int pos) async {
    final song = _items[_order[pos]];
    _preloadingPos = pos;
    _preloadedId = null;
    if (!_artFiles.containsKey(song.coverArt)) unawaited(_fetchArt(song));
    try {
      await _other.setVolume(0);
      await _other.setAudioSource(_source(song));
      if (_preloadingPos == pos) _preloadedId = song.id;
    } catch (e) {
      debugPrint('Precarga fallida: $e');
    }
  }

  void _crossfadeTo(int pos, Duration remaining) {
    _fading = true;
    final old = _active;
    final neu = _other;
    // volúmenes sin el modo dormir; esa bajada se aplica en cada paso
    final f0 = _sleepFactor();
    final oldVol = f0 > 0.01 ? old.volume / f0 : (current != null ? _baseGain(current!) : 1.0);
    final newVol = _baseGain(_items[_order[pos]]);
    _active = neu;
    if (pos > _userQueueEnd) _userQueueEnd = -1;
    _pos = pos;
    _scrobbledId = null;
    _preloadedId = null;
    _preloadingPos = null;
    neu.setVolume(0);
    neu.setLoopMode(LoopMode.off);
    neu.play();
    _publishMediaItem();
    _nowPlaying(current!);
    notifyListeners();
    _broadcast();

    final totalMs = max(500, remaining.inMilliseconds);
    final start = DateTime.now();
    _fadeTimer = Timer.periodic(const Duration(milliseconds: 50), (t) {
      final x = (DateTime.now().difference(start).inMilliseconds / totalMs).clamp(0.0, 1.0);
      // la nueva entra rápido (llega a su volumen al 70 %) y la anterior se
      // apaga suave hasta el final: se escucha como una mezcla, no un hueco
      final xin = (x / 0.7).clamp(0.0, 1.0);
      final f = _sleepFactor();
      old.setVolume((oldVol * f * cos(x * pi / 2)).clamp(0.0, 1.0));
      neu.setVolume((newVol * f * sin(xin * pi / 2)).clamp(0.0, 1.0));
      if (x >= 1) _finishFade(old);
    });
  }

  void _finishFade(AudioPlayer old) {
    _fadeTimer?.cancel();
    _fadeTimer = null;
    if (!_fading) return;
    _fading = false;
    old.stop();
    final s = current;
    if (s != null) _active.setVolume(_gainFor(s));
  }

  void _cancelFade() {
    if (_fading) _finishFade(_other);
  }

  void _onEnded() {
    if (_fading) return;
    final next = _nextPos();
    if (next == null) {
      _active.pause();
      _active.seek(Duration.zero);
    } else {
      _playPos(next);
    }
  }

  void _nowPlaying(Song s) {
    session.client?.scrobble(s.id, submission: false).catchError((_) {});
  }

  // ---------------- Modo dormir ----------------
  /// Tiempo que falta para que se pause la música (null = apagado).
  final ValueNotifier<Duration?> sleepLeft = ValueNotifier(null);
  DateTime? _sleepEnd;
  Duration _sleepTotal = Duration.zero;
  Timer? _sleepTimer;

  /// Pausa la música en [d], bajando el volumen poco a poco hasta entonces.
  void startSleep(Duration d) {
    _sleepTotal = d;
    _sleepEnd = DateTime.now().add(d);
    _sleepTimer?.cancel();
    _sleepTimer = Timer.periodic(const Duration(milliseconds: 500), (_) => _sleepTick());
    _sleepTick();
  }

  /// Suma tiempo al temporizador (y sube un poco el volumen de nuevo).
  void addSleep(Duration d) {
    final left = sleepLeft.value;
    if (left == null) return startSleep(d);
    final newLeft = left + d;
    // conservar la proporción: más tiempo restante = más volumen
    _sleepTotal = _sleepTotal + d;
    _sleepEnd = DateTime.now().add(newLeft);
    _sleepTick();
  }

  void cancelSleep() {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    _sleepEnd = null;
    sleepLeft.value = null;
    _applyVolume();
  }

  /// 1 = volumen normal; baja suave (en decibeles, como lo percibe el oído)
  /// hasta casi silencio justo al terminar el tiempo.
  double _sleepFactor() {
    final end = _sleepEnd;
    if (end == null || _sleepTotal.inMilliseconds <= 0) return _duck * _appVolume;
    final left = end.difference(DateTime.now()).inMilliseconds;
    final r = (left / _sleepTotal.inMilliseconds).clamp(0.0, 1.0);
    final db = -36 * pow(1 - r, 1.6); // 0 dB al inicio → −36 dB al final
    return pow(10, db / 20).toDouble() * _duck * _appVolume;
  }

  // ---- Volumen propio de la app (solo en la PC) ----
  /// En curva, como el fader del sonidero: así la barra se siente pareja.
  double get _appVolume => isDesktop ? session.desktopVolume * session.desktopVolume : 1;

  /// Volumen de la app en la PC (0..1).
  double get volume => isDesktop ? session.desktopVolume : 1;

  /// Cambia el volumen de la app en la PC (0..1).
  Future<void> setAppVolume(double v) async {
    final saving = session.setDesktopVolume(v); // el valor cambia al instante
    _applyVolume();
    notifyListeners();
    await saving;
  }

  // ---- Modo sonidero: la música se baja y se sube a mano o al hablar ----
  double _duck = 1;
  Timer? _duckTimer;

  /// Volumen de la música en modo sonidero (1 = normal, 0 = callada).
  final duckLevel = ValueNotifier<double>(1);

  /// Lleva la música a [to] (0..1) en [over], con curva suave como un fader.
  void fadeMusicTo(double to, {Duration over = const Duration(milliseconds: 400)}) {
    _duckTimer?.cancel();
    to = to.clamp(0.0, 1.0);
    final from = _duck;
    if (over <= Duration.zero || (from - to).abs() < 0.001) {
      _setDuck(to);
      return;
    }
    final start = DateTime.now();
    _duckTimer = Timer.periodic(const Duration(milliseconds: 20), (t) {
      final x = (DateTime.now().difference(start).inMilliseconds / over.inMilliseconds).clamp(0.0, 1.0);
      final e = x * x * (3 - 2 * x); // entra y sale suave
      _setDuck(from + (to - from) * e);
      if (x >= 1) t.cancel();
    });
  }

  void _setDuck(double v) {
    // en el oído el fader se siente parejo si va en curva (no lineal)
    _duck = v * v;
    duckLevel.value = v;
    _applyVolume();
  }

  void _sleepTick() {
    final end = _sleepEnd;
    if (end == null) return;
    final left = end.difference(DateTime.now());
    if (left <= Duration.zero) {
      _sleepTimer?.cancel();
      _sleepTimer = null;
      _sleepEnd = null;
      sleepLeft.value = null;
      // pausar y dejar el volumen normal para la próxima vez
      pause().then((_) => _applyVolume());
      return;
    }
    sleepLeft.value = Duration(seconds: (left.inMilliseconds / 1000).ceil());
    _applyVolume();
  }

  void _applyVolume() {
    if (_fading) return;
    final s = current;
    if (s != null) _active.setVolume(_gainFor(s));
  }

  // ---------------- Controles ----------------
  Future<void> play() async {
    if (current == null) return;
    // cola retomada que no se pudo cargar (p. ej. sin señal al abrir)
    if (_active.processingState == ProcessingState.idle) return _playPos(_pos);
    await _active.play();
  }

  Future<void> pause() async {
    _cancelFade();
    await _active.pause();
  }

  void togglePlay() => playing ? pause() : play();

  Future<void> next() async {
    final n = _nextPos() ?? (_order.isEmpty ? null : 0);
    if (n != null) await _playPos(n);
  }

  Future<void> previous() async {
    if (_active.position.inSeconds > 3 || _order.isEmpty) {
      await seek(Duration.zero);
    } else {
      await _playPos(_pos > 0 ? _pos - 1 : (loopMode == LoopMode.all ? _order.length - 1 : 0));
    }
  }

  Future<void> seek(Duration d) async {
    _cancelFade();
    await _active.seek(d);
    _broadcast();
  }

  Future<void> playNext(List<Song> songs) async {
    if (!hasQueue) return playSongs(songs, index: 0);
    final base = _items.length;
    _items.addAll(songs);
    _order.insertAll(_pos + 1, List.generate(songs.length, (i) => base + i));
    _edits++;
    _invalidatePreload();
    _publishMediaItem();
    notifyListeners();
  }

  /// Hasta dónde llega lo que mandaste a la cola (para respetar tu orden).
  int _userQueueEnd = -1;

  /// "Añadir a la cola": suena después de la actual y de lo que ya mandaste,
  /// antes del resto (si no, en una cola de miles de canciones nunca llegaría).
  /// Devuelve cuántas canciones faltan para que suene la primera.
  Future<int> addToQueue(List<Song> songs) async {
    if (songs.isEmpty) return 0;
    if (!hasQueue) {
      await playSongs(songs, index: 0, mode: PlayMode.ordered);
      return 0;
    }
    final at = max(_pos, _userQueueEnd.clamp(-1, _order.length - 1)) + 1;
    final base = _items.length;
    _items.addAll(songs);
    _order.insertAll(at, List.generate(songs.length, (i) => base + i));
    _userQueueEnd = at + songs.length - 1;
    _edits++;
    _invalidatePreload();
    _publishMediaItem();
    notifyListeners();
    return at - _pos - 1;
  }

  Future<void> jumpToQueuePosition(int i) => _playPos(i);

  /// Mueve una canción de la cola (solo las que todavía no suenan).
  void moveInQueue(int from, int to) {
    if (from <= _pos || to <= _pos || from >= _order.length) return;
    to = to.clamp(_pos + 1, _order.length - 1);
    if (from == to) return;
    final x = _order.removeAt(from);
    _order.insert(to, x);
    _edits++;
    _invalidatePreload();
    notifyListeners();
  }

  Future<void> removeFromQueuePosition(int i) async {
    if (i == _pos || i < 0 || i >= _order.length) return;
    _order.removeAt(i);
    if (i < _pos) _pos--;
    _edits++;
    _invalidatePreload();
    notifyListeners();
  }

  /// Quita todas las apariciones de una canción de la cola.
  Future<void> removeSong(String id) async {
    _edits++;
    if (current?.id == id) {
      if (_order.length <= 1) return stop();
      final wasPos = _pos;
      _order.removeAt(wasPos);
      if (_pos >= _order.length) _pos = 0;
      await _playPos(_pos);
    }
    for (var i = _order.length - 1; i >= 0; i--) {
      if (_items[_order[i]].id == id && i != _pos) {
        _order.removeAt(i);
        if (i < _pos) _pos--;
      }
    }
    _invalidatePreload();
    notifyListeners();
  }

  void _invalidatePreload() {
    if (_fading) return;
    _preloadedId = null;
    _preloadingPos = null;
    _other.stop();
  }

  /// Cambia entre Aleatorio → Aleatorio DJ → En orden.
  Future<void> cycleMode() => setMode(switch (mode) {
        PlayMode.shuffle => PlayMode.dj,
        PlayMode.dj => PlayMode.ordered,
        PlayMode.ordered => PlayMode.shuffle,
      });

  Future<void> setMode(PlayMode m) async {
    mode = m;
    if (_order.isNotEmpty) {
      final cur = _order[_pos];
      switch (m) {
        case PlayMode.ordered:
          _order = List.generate(_items.length, (i) => i);
          _pos = cur;
        case PlayMode.shuffle:
          final rest = [for (var i = 0; i < _items.length; i++) if (i != cur) i]..shuffle();
          _order = [cur, ...rest];
          _pos = 0;
        case PlayMode.dj:
          final items = _items;
          final order = await Isolate.run(() => DjMix.order(items, cur));
          if (!identical(items, _items) || mode != PlayMode.dj) return;
          _order = order;
          _pos = 0;
      }
      _invalidatePreload();
      _publishMediaItem();
    }
    notifyListeners();
  }

  Future<void> cycleLoop() async {
    loopMode = switch (loopMode) {
      LoopMode.off => LoopMode.all,
      LoopMode.all => LoopMode.one,
      LoopMode.one => LoopMode.off,
    };
    await _active.setLoopMode(loopMode == LoopMode.one ? LoopMode.one : LoopMode.off);
    _invalidatePreload();
    notifyListeners();
  }

  Future<void> toggleLikeCurrent() async {
    final s = current;
    if (s == null) return;
    try {
      await session.toggleLike(s);
    } catch (_) {}
  }

  Future<void> stop() async {
    _cancelFade();
    _edits++;
    await _a.stop();
    await _b.stop();
    _items = [];
    _order = [];
    _pos = 0;
    _handler.mediaItem.add(null);
    _broadcast();
    notifyListeners();
  }

  // ---------------- Retomar donde te quedaste ----------------
  int _edits = 0; // cambios a la cola hechos "en su lugar"
  String _savedSig = '';
  Timer? _saveTimer;

  @override
  void notifyListeners() {
    super.notifyListeners();
    _persist();
  }

  /// Guarda (poco después, para no escribir a cada rato) la cola y el minuto.
  void _persist() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(seconds: 2), _save);
  }

  Future<File> _stateFile(String what) async {
    final docs = await appDataDir();
    return File('${docs.path}/${what}_${session.userKey}.json');
  }

  Future<void> _save() async {
    if (!session.loggedIn) return;
    try {
      // la cola completa solo cuando cambió (puede ser toda la biblioteca)
      final sig = '${identityHashCode(_items)}-${identityHashCode(_order)}-${_order.length}-$_edits';
      if (sig != _savedSig) {
        final f = await _stateFile('cola');
        if (_order.isEmpty) {
          if (await f.exists()) await f.delete();
        } else {
          await f.writeAsString(jsonEncode({
            'mode': mode.name,
            'songs': [for (final i in _order) _items[i].toJson()],
          }));
        }
        _savedSig = sig;
      }
      final pf = await _stateFile('posicion');
      await pf.writeAsString(jsonEncode({
        'pos': _pos,
        'ms': _active.position.inMilliseconds,
      }));
    } catch (e) {
      debugPrint('No se pudo guardar la cola: $e');
    }
  }

  /// Al abrir la app: deja lista la última cola, en pausa, en el mismo minuto.
  Future<void> _restore() async {
    if (!session.loggedIn) return;
    try {
      final f = await _stateFile('cola');
      if (!await f.exists()) return;
      final q = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
      final songs = [
        for (final j in q['songs'] as List) Song.fromJson(j as Map<String, dynamic>)
      ];
      if (songs.isEmpty) return;
      var pos = 0, ms = 0;
      final pf = await _stateFile('posicion');
      if (await pf.exists()) {
        final p = jsonDecode(await pf.readAsString()) as Map<String, dynamic>;
        pos = (p['pos'] as int? ?? 0).clamp(0, songs.length - 1);
        ms = p['ms'] as int? ?? 0;
      }
      mode = PlayMode.values.firstWhere((m) => m.name == q['mode'], orElse: () => PlayMode.shuffle);
      _items = songs;
      _queueHasGain = _items.any((s) => s.trackGain != null);
      _order = List.generate(songs.length, (i) => i);
      _pos = pos;
      _savedSig = '${identityHashCode(_items)}-${identityHashCode(_order)}-${_order.length}-$_edits';
      final song = songs[pos];
      await _active.setAudioSource(_source(song), initialPosition: Duration(milliseconds: ms));
      await _active.setVolume(_gainFor(song));
      _publishMediaItem();
      super.notifyListeners();
      _broadcast();
    } catch (e) {
      debugPrint('No se pudo retomar la cola: $e');
    }
  }

  // ---------------- Sistema (notificación / Bluetooth) ----------------
  void _publishMediaItem() {
    final s = current;
    if (s == null) return;
    final local = _artFiles[s.coverArt];
    final swap = _swapForCar;
    _swapped = swap;
    _handler.mediaItem.add(MediaItem(
      id: s.id,
      title: swap ? s.artist : s.title,
      artist: swap ? s.title : s.artist,
      album: s.album,
      duration: duration > Duration.zero ? duration : null,
      // portada desde un archivo local: así la notificación nunca muestra
      // la de otra canción mientras descarga
      artUri: local != null ? Uri.file(local) : null,
    ));
    if (local == null && s.coverArt.isNotEmpty) _fetchArt(s);
  }

  StreamSubscription? _btSub;
  bool _swapped = false;

  /// ¿Mandar título y artista invertidos? Solo con el carro conectado.
  bool get _swapForCar {
    if (!session.swapCarText) return false;
    final bt = SystemBridge.connectedBt;
    if (bt.isEmpty) return false;
    final cars = session.carDevices;
    return cars.isEmpty || bt.any(cars.contains);
  }

  void _carTextChanged() {
    if (_swapForCar != _swapped) _publishMediaItem();
  }

  final Map<String, String> _artFiles = {};
  final Set<String> _artLoading = {};

  Future<void> _fetchArt(Song s) async {
    final key = s.coverArt;
    final uri = session.client?.coverUri(key, size: 500);
    if (uri == null || !_artLoading.add(key)) return;
    try {
      final dir = await getTemporaryDirectory();
      final f = File('${dir.path}/art_${key.replaceAll(RegExp(r'[^\w-]'), '_')}.jpg');
      if (!await f.exists() || await f.length() == 0) {
        final r = await http.get(uri).timeout(const Duration(seconds: 15));
        if (r.statusCode != 200) {
          debugPrint('RM art: HTTP ${r.statusCode} para $key');
          return;
        }
        await f.writeAsBytes(r.bodyBytes);
      }
      _artFiles[key] = f.path;
      debugPrint('RM art: lista $key (${await f.length()} bytes)');
      if (current?.coverArt == key) _publishMediaItem();
    } catch (e) {
      debugPrint('RM art: error $key: $e');
    } finally {
      _artLoading.remove(key);
    }
  }

  void _broadcast() {
    final s = current;
    final liked = s != null && session.isLiked(s.id);
    final st = _active.processingState;
    _handler.playbackState.add(PlaybackState(
      // MIUI y Android 12 muestran los primeros botones: anterior, pausa, siguiente.
      // El corazón va al final (visible al expandir la notificación).
      controls: [
        MediaControl.skipToPrevious,
        playing ? MediaControl.pause : MediaControl.play,
        MediaControl.skipToNext,
        MediaControl.custom(
          androidIcon: liked ? 'drawable/ic_heart' : 'drawable/ic_heart_outline',
          label: liked ? 'Quitar me gusta' : 'Me gusta',
          name: 'like',
        ),
      ],
      systemActions: const {
        MediaAction.seek,
        MediaAction.seekForward,
        MediaAction.seekBackward,
        MediaAction.playPause,
        MediaAction.skipToNext,
        MediaAction.skipToPrevious,
      },
      androidCompactActionIndices: const [0, 1, 2],
      // Con una canción en la cola nunca se reporta "idle" ni "loading": en
      // Android 13+ (y la pantalla de bloqueo de HyperOS/MIUI) esos estados
      // esconden los botones de anterior/siguiente, y si una canción no
      // cargaba (sin señal, Tailscale apagado) ya no había cómo saltarla.
      processingState: s == null
          ? AudioProcessingState.idle
          : switch (st) {
              ProcessingState.idle => AudioProcessingState.ready,
              ProcessingState.loading => AudioProcessingState.buffering,
              ProcessingState.buffering => AudioProcessingState.buffering,
              ProcessingState.ready => AudioProcessingState.ready,
              ProcessingState.completed => AudioProcessingState.ready,
            },
      playing: playing,
      updatePosition: _active.position,
      bufferedPosition: _active.bufferedPosition,
      queueIndex: s == null ? null : _pos,
    ));
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _ticker?.cancel();
    _sleepTimer?.cancel();
    _saveTimer?.cancel();
    _btSub?.cancel();
    _fadeTimer?.cancel();
    session.removeListener(_broadcast);
    _a.dispose();
    _b.dispose();
    super.dispose();
  }
}

/// Puente entre los controles del sistema (notificación, auriculares,
/// Bluetooth del carro) y el [Player].
class _Handler extends BaseAudioHandler with SeekHandler {
  final Player p;
  _Handler(this.p);

  @override
  Future<void> play() => p.play();
  @override
  Future<void> pause() => p.pause();
  @override
  Future<void> stop() => p.pause();
  @override
  Future<void> skipToNext() => p.next();
  @override
  Future<void> skipToPrevious() => p.previous();
  @override
  Future<void> seek(Duration position) => p.seek(position);
  @override
  Future<void> skipToQueueItem(int index) => p.jumpToQueuePosition(index);
  @override
  Future<dynamic> customAction(String name, [Map<String, dynamic>? extras]) async {
    if (name == 'like') await p.toggleLikeCurrent();
  }
}
