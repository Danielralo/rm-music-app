import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'session.dart';
import 'system.dart';

/// Actualizaciones sin WhatsApp: el teléfono del admin publica su versión en
/// la laptop y los demás la descargan desde la app.
class Updater extends ChangeNotifier {
  final Session session;
  Updater(this.session);

  int myCode = 0;
  String myName = '';
  String _apkPath = '';
  int remoteCode = 0;
  String remoteName = '';
  String remoteNotes = '';
  double? progress; // descargando: 0..1
  String? status;
  bool _checking = false;

  bool get available => remoteCode > myCode && myCode > 0;

  /// Revisa la versión de la laptop; si soy admin y tengo una más nueva, la publico.
  Future<void> check() async {
    final c = session.client;
    if (c == null || _checking) return;
    _checking = true;
    try {
      final info = await SystemBridge.appInfo();
      myCode = (info['code'] as num).toInt();
      myName = '${info['name']}';
      _apkPath = '${info['apk']}';
      final v = await c.appVersion();
      remoteCode = (v['code'] as num?)?.toInt() ?? 0;
      remoteName = '${v['name'] ?? ''}';
      remoteNotes = '${v['notes'] ?? ''}';
      if (myCode > remoteCode && await c.canDelete()) {
        status = 'Publicando la versión $myName para los demás…';
        notifyListeners();
        await c.uploadApk(File(_apkPath), myCode, myName);
        remoteCode = myCode;
        remoteName = myName;
        status = 'Versión $myName publicada';
      }
    } catch (e) {
      debugPrint('Actualizaciones: $e');
    } finally {
      _checking = false;
      notifyListeners();
    }
  }

  /// Descarga la versión nueva y abre el instalador.
  Future<String> download() async {
    final c = session.client;
    if (c == null || progress != null) return 'ocupado';
    progress = 0;
    status = null;
    notifyListeners();
    try {
      final dir = Directory('${(await getTemporaryDirectory()).path}/actualizaciones');
      await dir.create(recursive: true);
      final file = File('${dir.path}/RM-Music.apk');
      final r = await http.Client().send(http.Request('GET', c.apkUri));
      if (r.statusCode != 200) throw 'La laptop respondió ${r.statusCode}';
      final total = r.contentLength ?? 0;
      var got = 0;
      final sink = file.openWrite();
      await for (final chunk in r.stream) {
        sink.add(chunk);
        got += chunk.length;
        if (total > 0) {
          progress = got / total;
          notifyListeners();
        }
      }
      await sink.close();
      progress = null;
      notifyListeners();
      final res = await SystemBridge.installApk(file.path);
      if (res == 'permiso') {
        status = 'Permite "Instalar apps desconocidas" para RM Music y vuelve a tocar Actualizar';
        notifyListeners();
      }
      return res;
    } catch (e) {
      progress = null;
      status = 'No se pudo descargar: $e';
      notifyListeners();
      return 'error';
    }
  }
}
