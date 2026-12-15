import 'dart:async';

import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:flutter/services.dart';

/// Volumen del teléfono (0..max).
class Volume {
  final int cur, max;
  const Volume(this.cur, this.max);
  double get fraction => max == 0 ? 0 : cur / max;
  static Volume _from(dynamic m) {
    final map = Map<String, dynamic>.from(m as Map);
    return Volume(map['cur'] as int, map['max'] as int);
  }
}

/// Un aparato de audio Bluetooth (bocina, audífonos o el estéreo del carro).
class BtEvent {
  final String name;
  final bool connected;
  const BtEvent(this.name, this.connected);
}

/// Puente con Android: volumen, dictado por voz y Bluetooth.
class SystemBridge {
  static const _ch = MethodChannel('rm/system');
  static final _bt = StreamController<BtEvent>.broadcast();
  static final _heard = StreamController<Heard>.broadcast();
  static final _handsErr = StreamController<String>.broadcast();

  /// Lo que va escuchando el micrófono en modo manos libres.
  static Stream<Heard> get heard => _heard.stream;
  static Stream<String> get handsFreeErrors => _handsErr.stream;
  static final Set<String> connectedBt = {};

  /// Avisos de conexión/desconexión de audio Bluetooth.
  static Stream<BtEvent> get bluetooth => _bt.stream;

  static void init() {
    _ch.setMethodCallHandler((call) async {
      if (call.method == 'btAudio') {
        final m = Map<String, dynamic>.from(call.arguments as Map);
        final e = BtEvent(m['name'] as String, m['connected'] as bool);
        e.connected ? connectedBt.add(e.name) : connectedBt.remove(e.name);
        _bt.add(e);
      } else if (call.method == 'heard') {
        final m = Map<String, dynamic>.from(call.arguments as Map);
        _heard.add(Heard(List<String>.from(m['texts'] as List), m['final'] as bool));
      } else if (call.method == 'micLevel') {
        micLevel.value = (call.arguments as num).toDouble();
      } else if (call.method == 'sonideroReady') {
        _sonideroReady.add(call.arguments as bool);
      } else if (call.method == 'handsFreeError') {
        _handsErr.add(call.arguments as String);
      }
      return null;
    });
  }

  /// Nivel de la voz en modo sonidero (0..1), para el medidor.
  static final micLevel = ValueNotifier<double>(0);
  static final _sonideroReady = StreamController<bool>.broadcast();

  /// Prende/apaga el micrófono en vivo. Devuelve false si primero pide permiso;
  /// la respuesta del permiso llega después por [sonideroReady].
  static Future<bool> sonidero(bool on) async =>
      await _ch.invokeMethod<bool>('sonidero', {'on': on}) ?? false;
  static Stream<bool> get sonideroReady => _sonideroReady.stream;

  /// [open]: la voz sale (si no, silencio). [gain]: volumen de la voz. [echo]: eco.
  static Future<void> sonideroSet({bool? open, double? gain, bool? echo}) =>
      _ch.invokeMethod('sonideroSet', {
        if (open != null) 'open': open,
        if (gain != null) 'gain': gain,
        if (echo != null) 'echo': echo,
      });

  static Future<Volume> getVolume() async => Volume._from(await _ch.invokeMethod('getVolume'));

  /// Sube (+) o baja (−) el volumen [steps] rayitas.
  static Future<Volume> changeVolume(int steps) async =>
      Volume._from(await _ch.invokeMethod('volume', {'steps': steps}));

  static Future<Volume> setVolume(double fraction) async =>
      Volume._from(await _ch.invokeMethod('setVolume', {'fraction': fraction}));

  static Future<List<String>> btDevices() async {
    final l = await _ch.invokeListMethod<String>('btDevices') ?? const [];
    connectedBt
      ..clear()
      ..addAll(l);
    return l;
  }

  /// Micrófono siempre abierto (solo mientras la app está en pantalla).
  /// Devuelve false si primero tuvo que pedir el permiso.
  static Future<bool> handsFree(bool on) async =>
      await _ch.invokeMethod<bool>('handsFree', {'on': on}) ?? false;

  /// Versión instalada: {code, name, apk (ruta del APK instalado)}.
  static Future<Map<String, dynamic>> appInfo() async =>
      Map<String, dynamic>.from(await _ch.invokeMethod('appInfo') as Map);

  /// Abre el instalador. "permiso" si antes hay que permitir instalar apps.
  static Future<String> installApk(String path) async =>
      await _ch.invokeMethod<String>('installApk', {'path': path}) ?? 'error';

  /// Abre la lista de Android para elegir dónde suena (bocina, audífonos…).
  /// Devuelve "ok", "bluetooth" (se abrió Ajustes de Bluetooth) o "error".
  static Future<String> openOutputSwitcher() async =>
      await _ch.invokeMethod<String>('outputSwitcher') ?? 'error';

  /// Abre el dictado de Google; devuelve lo que entendió (o null si se canceló).
  static Future<List<String>?> listen() => _ch.invokeListMethod<String>('listen');
}

class Heard {
  final List<String> texts;
  final bool isFinal;
  const Heard(this.texts, this.isFinal);
}
