import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../platform.dart';
import 'player.dart';

/// Un botón de la botonera: nombre y el audio (copiado a la carpeta de la app).
class Pad {
  final String id;
  String name;
  final String file; // nombre del archivo dentro de la carpeta "botonera"
  Pad({required this.id, required this.name, required this.file});

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'file': file};
  static Pad fromJson(Map<String, dynamic> j) => Pad(
    id: j['id'] as String,
    name: j['name'] as String,
    file: j['file'] as String,
  );
}

/// La botonera del modo sonidero: tus propios audios (frases, efectos), que
/// suenan encima de la música mientras la música baja un poco. Los audios se
/// copian a la carpeta de la app, así que funcionan aunque borres el original.
/// Se guarda en el dispositivo (cada teléfono o PC tiene la suya).
class Botonera extends ChangeNotifier {
  Botonera._();
  static final Botonera instance = Botonera._();

  static const _key = 'botonera_pads';
  static const _underKey = 'botonera_under';
  static const maxBytes =
      25 * 1024 * 1024; // un audio de botón no debería pesar más

  final List<Pad> pads = [];
  bool loaded = false;

  /// Cuánto se oye la música mientras suena un botón (0 = nada, 1 = igual).
  double under = 0.35;

  /// El botón que está sonando ahora (o null).
  String? playing;

  AudioPlayer? _audio;
  StreamSubscription<PlayerState>? _sub;
  Player? _player;
  double _before = 1; // nivel de la música antes del botón
  Directory? _dir;

  Future<Directory> _folder() async {
    if (_dir != null) return _dir!;
    final base = await appDataDir();
    final d = Directory('${base.path}${Platform.pathSeparator}botonera');
    if (!await d.exists()) await d.create(recursive: true);
    return _dir = d;
  }

  Future<String> pathOf(Pad pad) async =>
      '${(await _folder()).path}${Platform.pathSeparator}${pad.file}';

  Future<void> load() async {
    if (loaded) return;
    final p = await SharedPreferences.getInstance();
    under = p.getDouble(_underKey) ?? under;
    final raw = p.getString(_key);
    if (raw != null) {
      try {
        final list = jsonDecode(raw) as List;
        pads
          ..clear()
          ..addAll(
            list.map((e) => Pad.fromJson(Map<String, dynamic>.from(e as Map))),
          );
      } catch (_) {
        // si el guardado se dañó, la botonera arranca vacía en lugar de tronar
      }
    }
    loaded = true;
    notifyListeners();
  }

  Future<void> _save() async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_key, jsonEncode(pads.map((e) => e.toJson()).toList()));
  }

  Future<void> setUnder(double v) async {
    under = v.clamp(0.0, 1.0);
    notifyListeners();
    final p = await SharedPreferences.getInstance();
    await p.setDouble(_underKey, under);
  }

  /// Abre el selector de archivos. Devuelve el archivo elegido o null si se canceló.
  Future<PlatformFile?> pickAudio() => FilePicker.pickFile(
    dialogTitle: 'Elige el audio del botón',
    type: FileType.audio,
  );

  /// Nombre sugerido para el botón a partir del nombre del archivo.
  static String suggestName(PlatformFile f) {
    var n = f.name;
    final dot = n.lastIndexOf('.');
    if (dot > 0) n = n.substring(0, dot);
    n = n.replaceAll(RegExp(r'[_\-]+'), ' ').trim();
    return n.length > 30 ? n.substring(0, 30).trim() : n;
  }

  /// Copia el audio a la carpeta de la app y agrega el botón al final.
  Future<void> add(PlatformFile f, String name) async {
    final size = f.lengthSync() ?? await f.length();
    if (size != null && size > maxBytes) {
      throw 'Ese audio pesa más de 25 MB; usa uno más corto';
    }
    final id = DateTime.now().microsecondsSinceEpoch.toString();
    final ext = (f.extension ?? 'mp3').toLowerCase();
    final pad = Pad(
      id: id,
      name: name.trim().isEmpty ? 'Botón' : name.trim(),
      file: '$id.$ext',
    );
    final out = File(await pathOf(pad));
    final sink = out.openWrite();
    try {
      await sink.addStream(f.readAsByteStream());
      await sink.close();
    } catch (e) {
      await sink.close();
      if (await out.exists()) await out.delete();
      throw 'No pude copiar el audio: $e';
    }
    pads.add(pad);
    notifyListeners();
    await _save();
  }

  Future<void> rename(Pad pad, String name) async {
    if (name.trim().isEmpty) return;
    pad.name = name.trim();
    notifyListeners();
    await _save();
  }

  /// Mueve un botón (para el modo ordenar, con la lógica de ReorderableListView).
  Future<void> move(int from, int to) async {
    if (to > from) to -= 1;
    if (from == to || from < 0 || from >= pads.length) return;
    final p = pads.removeAt(from);
    pads.insert(to.clamp(0, pads.length), p);
    notifyListeners();
    await _save();
  }

  /// Quita el botón y borra su copia del audio (el archivo original no se toca).
  Future<void> remove(Pad pad) async {
    if (playing == pad.id) await stop();
    pads.removeWhere((p) => p.id == pad.id);
    notifyListeners();
    await _save();
    try {
      final f = File(await pathOf(pad));
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  /// Toca un botón: suena encima de la música, que baja y regresa al terminar.
  /// Tocar el mismo botón mientras suena lo detiene; otro botón lo reemplaza.
  Future<void> tap(Pad pad, Player player) async {
    if (playing == pad.id) {
      await stop();
      return;
    }
    final wasPlaying = playing != null;
    _player = player;
    if (!wasPlaying) _before = player.duckLevel.value;
    playing = pad.id;
    notifyListeners();
    // baja rápido para que la frase se oiga desde el principio
    player.fadeMusicTo(
      under.clamp(0.0, _before),
      over: const Duration(milliseconds: 250),
    );
    try {
      final audio = _audio ??= AudioPlayer(
        handleInterruptions: false,
        handleAudioSessionActivation: false,
      );
      _sub ??= audio.playerStateStream.listen((s) {
        if (s.processingState == ProcessingState.completed) stop();
      });
      await audio.stop();
      // en la PC respeta el volumen de la app (en el teléfono manda el volumen del sistema)
      await audio.setVolume(isDesktop ? player.volume * player.volume : 1);
      await audio.setFilePath(await pathOf(pad));
      if (playing != pad.id) return; // otro botón llegó mientras cargaba
      await audio.seek(Duration.zero);
      unawaited(audio.play());
    } catch (e) {
      await stop();
      throw 'No pude reproducir "${pad.name}"';
    }
  }

  /// Detiene el botón que suena y regresa la música con calma.
  Future<void> stop() async {
    if (playing == null) return;
    playing = null;
    notifyListeners();
    _player?.fadeMusicTo(_before, over: const Duration(milliseconds: 900));
    try {
      await _audio?.stop();
    } catch (_) {}
  }
}
