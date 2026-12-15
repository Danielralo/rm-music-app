import 'dart:io' show Directory, Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:path_provider/path_provider.dart';

/// true en la PC (la app de escritorio, hecha para Windows).
/// En la PC no hay modo carro, modo baño, modo sonidero ni actualizaciones por APK.
final bool isDesktop = !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);

/// "en el teléfono" o "en la PC", para los textos de lo guardado sin conexión.
String get enDevice => isDesktop ? 'en la PC' : 'en el teléfono';

/// "del teléfono" o "de la PC".
String get delDevice => isDesktop ? 'de la PC' : 'del teléfono';

/// Carpeta donde la app guarda sus datos (biblioteca, letras, música sin conexión).
/// En la PC va en AppData (Roaming) y no en Documentos, para no llenarlos.
Future<Directory> appDataDir() =>
    isDesktop ? getApplicationSupportDirectory() : getApplicationDocumentsDirectory();
