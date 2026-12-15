import 'package:flutter/foundation.dart';

import '../api/models.dart';
import 'library.dart';
import 'session.dart';

/// "De los dos": una playlist compartida que cualquiera de la casa puede
/// editar. Vive en el servicio de la laptop (Navidrome solo deja editar una
/// playlist a su dueño).
class Together extends ChangeNotifier {
  final Session session;
  final Library library;
  Together(this.session, this.library) {
    library.addListener(notifyListeners); // para resolver canciones nuevas
  }

  List<TogetherEntry> _entries = [];
  bool loading = false;
  bool loaded = false;
  String? error;

  /// Canciones más recientes primero, con quién las agregó.
  List<(Song, TogetherEntry)> get items {
    final byId = {for (final s in library.songs) s.id: s};
    return [
      for (final e in _entries.reversed)
        if (byId[e.id] != null) (byId[e.id]!, e),
    ];
  }

  List<Song> get songs => [for (final (s, _) in items) s];
  bool contains(String id) => _entries.any((e) => e.id == id);

  Future<void> refresh() async {
    final c = session.client;
    if (c == null || loading) return;
    loading = true;
    error = null;
    notifyListeners();
    try {
      _entries = await c.together();
      loaded = true;
    } catch (e) {
      error = '$e';
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  /// Agrega canciones; devuelve cuántas eran nuevas.
  Future<int> add(List<Song> songs) async {
    final n = await session.client!.togetherAdd([for (final s in songs) s.id]);
    await refresh();
    return n;
  }

  Future<void> remove(String id) async {
    _entries = _entries.where((e) => e.id != id).toList();
    notifyListeners();
    await session.client!.togetherRemove(id);
  }
}
