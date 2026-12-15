import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/models.dart';
import '../platform.dart';
import 'session.dart';

enum SongSort { az, artist, similar, recent, mostPlayed }

extension SongSortLabel on SongSort {
  String get label => switch (this) {
        SongSort.az => 'Nombre (A-Z)',
        SongSort.artist => 'Artista',
        SongSort.similar => 'Música similar',
        SongSort.recent => 'Añadidas recientemente',
        SongSort.mostPlayed => 'Más reproducidas',
      };
}

/// Todas las canciones del servidor, guardadas en el teléfono para que la
/// lista abra al instante y funcione sin conexión.
class Library extends ChangeNotifier {
  final Session session;
  Library(this.session) {
    session.addListener(_onSession);
    _loadSort();
  }

  List<Song> songs = [];
  bool loading = false;
  int progress = 0;
  String? error;
  // Por defecto, las canciones que agregaste al último salen primero.
  SongSort sort = SongSort.recent;
  String _loadedFor = '';
  final Map<SongSort, List<Song>> _sortedCache = {};

  /// Bibliotecas de Navidrome que ve este usuario. Si son varias (el admin),
  /// la lista principal es solo la suya y las demás (de otros familiares) se abren
  /// aparte, cada una como un álbum.
  List<MusicFolder> folders = [];
  String? mainFolderId;
  List<MusicFolder> get otherFolders =>
      folders.where((f) => f.id != mainFolderId).toList();
  final Map<String, List<Song>> _folderSongs = {};

  /// La biblioteca principal: la "1" de Navidrome (la que trae de fábrica),
  /// o la primera si esa no está.
  static String? _pickMain(List<MusicFolder> f) {
    if (f.length < 2) return null; // con una sola no hace falta filtrar
    return f.any((x) => x.id == '1') ? '1' : f.first.id;
  }

  Future<File> _file() async {
    final docs = await appDataDir();
    return File('${docs.path}/library_${session.userKey}.json');
  }

  void _onSession() {
    if (session.userKey != _loadedFor) load();
  }

  Future<void> load() async {
    _loadedFor = session.userKey;
    songs = [];
    _sortedCache.clear();
    folders = [];
    mainFolderId = null;
    _folderSongs.clear();
    if (!session.loggedIn) {
      notifyListeners();
      return;
    }
    try {
      final f = await _file();
      if (await f.exists()) {
        final list = jsonDecode(await f.readAsString()) as List;
        songs = list.map((e) => Song.fromJson(e as Map<String, dynamic>)).toList();
      }
      final saved = (await SharedPreferences.getInstance())
          .getString('folders_${session.userKey}');
      if (saved != null) {
        folders = (jsonDecode(saved) as List)
            .map((e) => MusicFolder.fromJson(e as Map<String, dynamic>))
            .toList();
        mainFolderId = _pickMain(folders);
      }
    } catch (_) {}
    notifyListeners();
    refresh();
  }

  /// Lo que está pasando al actualizar ("Navidrome revisando archivos…"), o null.
  String? stage;

  /// Actualiza todo y devuelve el resultado para mostrarlo.
  /// [scan]: primero pedir a Navidrome que revise los archivos (admin).
  Future<String> update({bool scan = false}) async {
    final c = session.client;
    if (c == null) return 'No hay sesión';
    if (stage != null) return 'Ya se está actualizando';
    final before = songs.length;
    try {
      if (scan) {
        stage = 'Navidrome está revisando los archivos…';
        notifyListeners();
        var scanned = false;
        try {
          await c.startScan();
          scanned = true;
        } catch (_) {}
        if (scanned) {
          final until = DateTime.now().add(const Duration(minutes: 30));
          await Future.delayed(const Duration(seconds: 2));
          while (DateTime.now().isBefore(until)) {
            final (running, count) = await c.scanStatus();
            if (!running) break;
            stage = 'Navidrome está revisando los archivos… $count';
            notifyListeners();
            await Future.delayed(const Duration(seconds: 2));
          }
        }
      }
      stage = 'Descargando la lista de canciones…';
      notifyListeners();
      while (loading) {
        await Future.delayed(const Duration(milliseconds: 300));
      }
      await refresh();
      if (error != null) return 'No se pudo actualizar: $error';
      final diff = songs.length - before;
      final change = diff > 0
          ? ' (+$diff nuevas)'
          : diff < 0
              ? ' (${-diff} menos)'
              : '';
      return '✓ Biblioteca actualizada: ${songs.length} canciones$change';
    } catch (e) {
      return 'No se pudo actualizar: $e';
    } finally {
      stage = null;
      notifyListeners();
    }
  }

  Future<void> refresh() async {
    final c = session.client;
    if (c == null || loading) return;
    loading = true;
    error = null;
    progress = 0;
    notifyListeners();
    try {
      try {
        folders = await c.musicFolders();
        mainFolderId = _pickMain(folders);
        _folderSongs.clear();
        SharedPreferences.getInstance()
            .then((p) => p.setString('folders_${session.userKey}',
                jsonEncode(folders.map((f) => f.toJson()).toList())))
            .ignore();
      } catch (_) {
        // servidor viejo sin bibliotecas: se queda como estaba
      }
      final all = await c.allSongs(folderId: mainFolderId, onProgress: (n) {
        progress = n;
        notifyListeners();
      });
      songs = all;
      _sortedCache.clear();
      final f = await _file();
      await f.writeAsString(jsonEncode(all.map((s) => s.toJson()).toList()));
    } catch (e) {
      error = '$e';
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  /// Las canciones de otra biblioteca (de otros familiares). Primero lo guardado en
  /// el teléfono; [fresh] las vuelve a pedir al servidor.
  Future<List<Song>> folderSongs(String folderId, {bool fresh = false}) async {
    if (!fresh && _folderSongs[folderId] != null) return _folderSongs[folderId]!;
    final docs = await appDataDir();
    final f = File('${docs.path}/library_${session.userKey}_f$folderId.json');
    if (!fresh && await f.exists()) {
      try {
        final list = jsonDecode(await f.readAsString()) as List;
        final cached = list.map((e) => Song.fromJson(e as Map<String, dynamic>)).toList();
        _folderSongs[folderId] = cached;
        // de fondo, trae lo nuevo para la próxima vez
        folderSongs(folderId, fresh: true).ignore();
        return cached;
      } catch (_) {}
    }
    final c = session.client;
    if (c == null) throw Exception('No hay sesión');
    final all = await c.allSongs(folderId: folderId);
    _folderSongs[folderId] = all;
    try {
      await f.writeAsString(jsonEncode(all.map((s) => s.toJson()).toList()));
    } catch (_) {}
    return all;
  }

  /// Quita una canción de la lista guardada (tras eliminarla del servidor).
  Future<void> removeSong(String id) => removeSongs([id]);

  Future<void> removeSongs(List<String> ids) async {
    if (ids.isEmpty) return;
    final gone = ids.toSet();
    songs = songs.where((s) => !gone.contains(s.id)).toList();
    _folderSongs.updateAll((_, l) => l.where((s) => !gone.contains(s.id)).toList());
    _sortedCache.clear();
    notifyListeners();
    try {
      final f = await _file();
      await f.writeAsString(jsonEncode(songs.map((s) => s.toJson()).toList()));
    } catch (_) {}
  }

  /// El orden que elegiste se recuerda al cerrar la app.
  Future<void> _loadSort() async {
    try {
      final name = (await SharedPreferences.getInstance()).getString('songSort');
      final saved = SongSort.values.where((s) => s.name == name);
      if (saved.isNotEmpty && saved.first != sort) {
        sort = saved.first;
        notifyListeners();
      }
    } catch (_) {}
  }

  void setSort(SongSort s) {
    sort = s;
    notifyListeners();
    SharedPreferences.getInstance().then((p) => p.setString('songSort', s.name)).ignore();
  }

  List<Song> get sorted => _sortedCache.putIfAbsent(sort, () {
        final l = List.of(songs);
        int byTitle(Song a, Song b) => normalize(a.title).compareTo(normalize(b.title));
        switch (sort) {
          case SongSort.az:
            l.sort(byTitle);
          case SongSort.artist:
            l.sort((a, b) {
              final c = normalize(a.artist).compareTo(normalize(b.artist));
              return c != 0 ? c : byTitle(a, b);
            });
          case SongSort.similar:
            // grupos por género (los más grandes primero); dentro, cada
            // artista junto y sus canciones por año, para que fluyan
            final group = {for (final s in l) s.id: genreGroup(s)};
            final artist = {for (final s in l) s.id: normalize(s.artist)};
            final title = {for (final s in l) s.id: normalize(s.title)};
            final size = <String, int>{};
            for (final g in group.values) {
              size[g] = (size[g] ?? 0) + 1;
            }
            int rank(String g) => g == noGenre ? -1 : size[g]!;
            l.sort((a, b) {
              final ga = group[a.id]!, gb = group[b.id]!;
              if (ga != gb) {
                final r = rank(gb).compareTo(rank(ga));
                return r != 0 ? r : ga.compareTo(gb);
              }
              final c = artist[a.id]!.compareTo(artist[b.id]!);
              if (c != 0) return c;
              final y = a.year.compareTo(b.year);
              return y != 0 ? y : title[a.id]!.compareTo(title[b.id]!);
            });
          case SongSort.recent:
            l.sort((a, b) => b.created.compareTo(a.created));
          case SongSort.mostPlayed:
            l.sort((a, b) => b.playCount.compareTo(a.playCount));
        }
        return l;
      });
}

const noGenre = 'Sin género';

/// Género principal "limpio" de una canción: el primero si trae varios
/// ("Pop; Latin" → "Pop") y sin diferencias de acentos o mayúsculas.
String genreGroup(Song s) => _groupCache.putIfAbsent(s.genre, () => _group(s.genre));
final Map<String, String> _groupCache = {};

String _group(String genre) {
  final raw = genre.split(RegExp(r'[;,/|]')).first.trim();
  if (raw.isEmpty) return noGenre;
  final n = normalize(raw);
  if (n.isEmpty) return noGenre;
  return _genreNames.putIfAbsent(n, () => raw[0].toUpperCase() + raw.substring(1));
}

final Map<String, String> _genreNames = {};

/// Minúsculas, sin acentos ni signos; un solo espacio entre palabras.
String normalize(String s) {
  final b = StringBuffer();
  var lastSpace = true;
  for (final ch in s.toLowerCase().split('')) {
    final c = _plain(ch);
    if (c == ' ') {
      if (!lastSpace) b.write(' ');
      lastSpace = true;
    } else {
      b.write(c);
      lastSpace = false;
    }
  }
  return b.toString().trimRight();
}

const _accents = {
  'á': 'a', 'à': 'a', 'ä': 'a', 'â': 'a', 'ã': 'a',
  'é': 'e', 'è': 'e', 'ë': 'e', 'ê': 'e',
  'í': 'i', 'ì': 'i', 'ï': 'i', 'î': 'i',
  'ó': 'o', 'ò': 'o', 'ö': 'o', 'ô': 'o', 'õ': 'o',
  'ú': 'u', 'ù': 'u', 'ü': 'u', 'û': 'u',
  'ñ': 'n', 'ç': 'c',
};

String _plain(String ch) {
  final a = _accents[ch];
  if (a != null) return a;
  final u = ch.codeUnitAt(0);
  final isAlnum = (u >= 48 && u <= 57) || (u >= 97 && u <= 122) || u > 127;
  return isAlnum ? ch : ' ';
}
