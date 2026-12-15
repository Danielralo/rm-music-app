import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../api/models.dart';
import '../platform.dart';
import '../state/downloads.dart';
import '../state/library.dart';
import '../state/player.dart';
import '../state/session.dart';
import '../state/together.dart';
import 'pages.dart';
import 'look.dart';

void showMsg(BuildContext context, String msg) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(msg), duration: const Duration(seconds: 2)));
}

/// Portada con caché en disco (funciona sin conexión si ya se vio).
class Cover extends StatelessWidget {
  final String coverArt;
  final double size;
  final double radius;
  final IconData placeholder;
  const Cover(this.coverArt,
      {super.key, this.size = 48, this.radius = 10, this.placeholder = Icons.music_note});

  @override
  Widget build(BuildContext context) {
    final client = context.read<Session>().client;
    final px = (size * MediaQuery.devicePixelRatioOf(context)).round();
    final s = px > 300 ? 600 : 300;
    final uri = client?.coverUri(coverArt, size: s);
    final scheme = Theme.of(context).colorScheme;
    final ph = Container(
      width: size,
      height: size,
      color: scheme.surfaceContainerHighest,
      child: Icon(placeholder, size: size * 0.45, color: scheme.onSurfaceVariant),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: uri == null
          ? ph
          : CachedNetworkImage(
              imageUrl: uri.toString(),
              // la clave no incluye el token, así sobrevive a cambios de sesión
              cacheKey: 'cover-$coverArt-$s',
              width: size,
              height: size,
              fit: BoxFit.cover,
              fadeInDuration: const Duration(milliseconds: 150),
              placeholder: (_, _) => ph,
              errorWidget: (_, _, _) => ph,
            ),
    );
  }
}

/// Corazón de "Me gusta": un toque lo pone o lo quita.
class LikeButton extends StatelessWidget {
  final Song song;
  final double size;
  const LikeButton({super.key, required this.song, this.size = 24});

  @override
  Widget build(BuildContext context) {
    final session = context.watch<Session>();
    final liked = session.isLiked(song.id);
    final scheme = Theme.of(context).colorScheme;
    return IconButton(
      iconSize: size,
      tooltip: liked ? 'Quitar me gusta' : 'Me gusta',
      onPressed: () async {
        HapticFeedback.lightImpact();
        try {
          await session.toggleLike(song);
        } catch (e) {
          if (context.mounted) showMsg(context, '$e');
        }
      },
      icon: AnimatedSwitcher(
        duration: const Duration(milliseconds: 180),
        transitionBuilder: (c, a) => ScaleTransition(scale: a, child: c),
        child: Icon(
          liked ? Icons.favorite : Icons.favorite_border,
          key: ValueKey(liked),
          color: liked ? scheme.tertiary : scheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

/// Texto para "añadida a la cola": [n] = canciones antes de que suene.
String queuedMessage(int n) => n <= 0
    ? 'Sonará a continuación'
    : 'Sonará después de ${n == 1 ? '1 canción' : '$n canciones'}';

/// Fila de canción: portada, título, artista, corazón y menú.
class SongTile extends StatelessWidget {
  final Song song;
  final VoidCallback onTap;
  final String? subtitleOverride;
  final List<PopupMenuEntry<String>> extraActions;
  final void Function(String action)? onExtraAction;

  const SongTile({
    super.key,
    required this.song,
    required this.onTap,
    this.subtitleOverride,
    this.extraActions = const [],
    this.onExtraAction,
  });

  @override
  Widget build(BuildContext context) {
    final isCurrent = context.select<Player, bool>((p) => p.current?.id == song.id);
    final dl = context.watch<Downloads>();
    final scheme = Theme.of(context).colorScheme;
    final p = dl.progress[song.id];
    final sel = SongSelection.maybeOf(context);
    final selecting = sel?.active ?? false;
    final checked = sel?.contains(song.id) ?? false;

    final tile = ListTile(
      // en la PC, Ctrl+clic marca la canción (como en el explorador de archivos)
      onTap: selecting || (isDesktop && sel != null && HardwareKeyboard.instance.isControlPressed)
          ? () => sel!.toggle(song)
          : onTap,
      onLongPress: sel == null ? null : () => sel.toggle(song),
      selected: checked,
      selectedTileColor: scheme.primaryContainer.withValues(alpha: 0.45),
      contentPadding: EdgeInsets.only(left: 16, right: selecting ? 12 : 0),
      leading: Stack(children: [
        Cover(song.coverArt, size: 48),
        if (checked)
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: scheme.primary.withValues(alpha: 0.75),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(Icons.check_rounded, color: scheme.onPrimary, size: 28),
          ),
      ]),
      title: Text(song.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
              color: isCurrent ? scheme.primary : null,
              fontWeight: isCurrent ? FontWeight.w600 : null)),
      subtitle: Row(children: [
        if (dl.isDownloaded(song.id))
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: Icon(Icons.download_done, size: 14, color: scheme.primary),
          ),
        if (p != null)
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: SizedBox(
                width: 12,
                height: 12,
                child: CircularProgressIndicator(strokeWidth: 2, value: p == 0 ? null : p)),
          ),
        Expanded(
          child: Text(
            subtitleOverride ?? song.artist,
            maxLines: subtitleOverride != null ? 2 : 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ]),
      trailing: selecting
          ? Icon(checked ? Icons.check_circle_rounded : Icons.radio_button_unchecked,
              color: checked ? scheme.primary : scheme.outline)
          : Row(mainAxisSize: MainAxisSize.min, children: [
              LikeButton(song: song),
              SongMenu(song: song, extra: extraActions, onExtra: onExtraAction),
            ]),
    );
    if (isDesktop) return _DesktopKeys(song: song, extra: extraActions, onExtra: onExtraAction, child: tile);
    if (selecting) return tile;

    // deslizar a la derecha = a la cola (la fila regresa sola a su lugar)
    return Dismissible(
      key: ValueKey('cola-${song.id}'),
      direction: DismissDirection.startToEnd,
      dismissThresholds: const {DismissDirection.startToEnd: 0.25},
      background: Container(
        color: scheme.primaryContainer,
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.only(left: 24),
        child: Row(children: [
          Icon(Icons.queue_music_rounded, color: scheme.onPrimaryContainer),
          const SizedBox(width: 12),
          Text('A la cola', style: TextStyle(color: scheme.onPrimaryContainer, fontWeight: FontWeight.w600)),
        ]),
      ),
      confirmDismiss: (_) async {
        HapticFeedback.mediumImpact();
        final n = await context.read<Player>().addToQueue([song]);
        if (context.mounted) showMsg(context, '"${song.title}" · ${queuedMessage(n).toLowerCase()}');
        return false;
      },
      child: tile,
    );
  }
}

class SongMenu extends StatelessWidget {
  final Song song;
  final List<PopupMenuEntry<String>> extra;
  final void Function(String action)? onExtra;
  const SongMenu({super.key, required this.song, this.extra = const [], this.onExtra});

  @override
  Widget build(BuildContext context) {
    final downloaded = context.select<Downloads, bool>((d) => d.isDownloaded(song.id));
    final canDelete = context.select<Session, bool>((s) => s.canDelete);
    return PopupMenuButton<String>(
      icon: const Icon(Icons.more_vert),
      tooltip: 'Más opciones',
      onSelected: (a) => _act(context, a),
      itemBuilder: (_) => _items(context, downloaded, canDelete),
    );
  }

  /// Abre el mismo menú sin el botón ⋮: con clic derecho ([at]) o con la
  /// tecla Menú / Shift+F10 en la PC (junto a la fila).
  Future<void> open(BuildContext context, {Offset? at}) async {
    final downloaded = context.read<Downloads>().isDownloaded(song.id);
    final canDelete = context.read<Session>().canDelete;
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final box = context.findRenderObject() as RenderBox?;
    final global = at ??
        (box != null ? box.localToGlobal(Offset(box.size.width - 48, box.size.height / 2)) : Offset.zero);
    final p = overlay.globalToLocal(global);
    final a = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(p & const Size(1, 1), Offset.zero & overlay.size),
      items: _items(context, downloaded, canDelete),
    );
    if (a != null && context.mounted) await _act(context, a);
  }

  List<PopupMenuEntry<String>> _items(BuildContext context, bool downloaded, bool canDelete) => [
        const PopupMenuItem(value: 'next', child: _MI(Icons.playlist_play, 'Reproducir a continuación')),
        const PopupMenuItem(value: 'queue', child: _MI(Icons.queue_music, 'Añadir a la cola')),
        const PopupMenuItem(value: 'playlist', child: _MI(Icons.playlist_add, 'Añadir a playlist')),
        const PopupMenuItem(value: 'lyrics', child: _MI(Icons.lyrics_outlined, 'Ver letra')),
        PopupMenuItem(
            value: 'download',
            child: _MI(downloaded ? Icons.delete_outline : Icons.download,
                downloaded ? 'Borrar $delDevice' : 'Guardar $enDevice')),
        if (song.albumId.isNotEmpty)
          const PopupMenuItem(value: 'album', child: _MI(Icons.album, 'Ver álbum')),
        ...extra,
        if (canDelete) ...[
          const PopupMenuDivider(),
          PopupMenuItem(
            value: 'delete',
            child: Row(children: [
              Icon(Icons.delete_forever_outlined, size: 20, color: Theme.of(context).colorScheme.error),
              const SizedBox(width: 12),
              Text('Eliminar del servidor', style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ]),
          ),
        ],
      ];

  Future<void> _act(BuildContext context, String a) async {
    final player = context.read<Player>();
    final dl = context.read<Downloads>();
    try {
      switch (a) {
        case 'next':
          await player.playNext([song]);
          if (context.mounted) showMsg(context, 'Sonará a continuación');
        case 'queue':
          final n = await player.addToQueue([song]);
          if (context.mounted) showMsg(context, queuedMessage(n));
        case 'playlist':
          await addToPlaylistDialog(context, [song]);
        case 'lyrics':
          showLyrics(context, song);
        case 'download':
          if (dl.isDownloaded(song.id)) {
            await dl.remove(song.id);
          } else {
            dl.enqueue([song]);
            showMsg(context, 'Guardando $enDevice…');
          }
        case 'delete':
          await deleteSongs(context, [song]);
        case 'album':
          Navigator.of(context).push(MaterialPageRoute(builder: (_) => AlbumPage(albumId: song.albumId)));
        default:
          onExtra?.call(a);
      }
    } catch (e) {
      if (context.mounted) showMsg(context, '$e');
    }
  }
}

/// Teclas sobre la canción enfocada (solo en la PC):
/// Enter la reproduce (lo hace la fila), Ctrl+Enter la manda a la cola,
/// Ctrl+Espacio la marca, Supr la elimina (solo admin, a la papelera) y
/// la tecla Menú o Shift+F10 abren su menú. El clic derecho también.
class _DesktopKeys extends StatelessWidget {
  final Song song;
  final List<PopupMenuEntry<String>> extra;
  final void Function(String action)? onExtra;
  final Widget child;
  const _DesktopKeys({required this.song, required this.extra, required this.onExtra, required this.child});

  @override
  Widget build(BuildContext context) {
    final canDelete = context.select<Session, bool>((s) => s.canDelete);
    final sel = SongSelection.maybeOf(context);
    final menu = SongMenu(song: song, extra: extra, onExtra: onExtra);

    Future<void> queue() async {
      final n = await context.read<Player>().addToQueue([song]);
      if (context.mounted) showMsg(context, '"${song.title}" · ${queuedMessage(n).toLowerCase()}');
    }

    Future<void> delete() async {
      // con canciones marcadas se eliminan esas; si no, la enfocada
      final picked = sel != null && sel.active ? sel.songs : [song];
      final n = await deleteSongs(context, picked);
      if (n > 0 && picked.length > 1) sel?.clear();
    }

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.contextMenu): () => menu.open(context),
        const SingleActivator(LogicalKeyboardKey.f10, shift: true): () => menu.open(context),
        const SingleActivator(LogicalKeyboardKey.enter, control: true): queue,
        const SingleActivator(LogicalKeyboardKey.numpadEnter, control: true): queue,
        if (sel != null) const SingleActivator(LogicalKeyboardKey.space, control: true): () => sel.toggle(song),
        // el servidor también revisa que seas admin; aquí ni se ofrece si no lo eres
        if (canDelete) const SingleActivator(LogicalKeyboardKey.delete): delete,
      },
      child: GestureDetector(
        onSecondaryTapUp: (d) => menu.open(context, at: d.globalPosition),
        child: child,
      ),
    );
  }
}

/// Confirma y mueve canciones a la papelera del servidor.
/// Devuelve cuántas se eliminaron.
Future<int> deleteSongs(BuildContext context, List<Song> songs) async {
  if (songs.isEmpty) return 0;
  final scheme = Theme.of(context).colorScheme;
  final one = songs.length == 1;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      icon: Icon(Icons.delete_forever_outlined, color: scheme.error),
      title: Text(one ? '¿Eliminar del servidor?' : '¿Eliminar ${songs.length} canciones?'),
      content: Text((one
              ? '"${songs.first.title}" de ${songs.first.artist} se quitará'
              : 'Se quitarán ${songs.length} canciones') +
          ' de la biblioteca para todos. Quedan 30 días en la papelera de la laptop '
              'por si te arrepientes.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: scheme.error, foregroundColor: scheme.onError),
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Eliminar'),
        ),
      ],
    ),
  );
  if (ok != true || !context.mounted) return 0;
  final session = context.read<Session>();
  final library = context.read<Library>();
  final player = context.read<Player>();
  final dl = context.read<Downloads>();

  // progreso visible mientras se borran
  final done = ValueNotifier(0);
  if (!one) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        content: ValueListenableBuilder<int>(
          valueListenable: done,
          builder: (_, n, _) => Row(children: [
            const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 3)),
            const SizedBox(width: 20),
            Text('Eliminando $n de ${songs.length}…'),
          ]),
        ),
      ),
    );
  }
  final removed = <String>[];
  String? error;
  for (final song in songs) {
    try {
      await session.client!.deleteSong(song);
      removed.add(song.id);
      await player.removeSong(song.id);
      session.forgetSong(song.id);
      if (dl.isDownloaded(song.id)) await dl.remove(song.id);
    } catch (e) {
      error = '$e';
    }
    done.value++;
  }
  await library.removeSongs(removed);
  if (!one && context.mounted) Navigator.of(context, rootNavigator: true).pop();
  if (context.mounted) {
    final fails = songs.length - removed.length;
    showMsg(
        context,
        fails == 0
            ? (one ? 'Eliminada. Está en la papelera 30 días.' : '${removed.length} eliminadas. Están en la papelera 30 días.')
            : '${removed.length} eliminadas, $fails fallaron: $error');
  }
  return removed.length;
}

// =====================================================================
// Selección de varias canciones (mantén presionada una canción)
// =====================================================================
class SongSelection extends ChangeNotifier {
  final Map<String, Song> _picked = {};
  bool get active => _picked.isNotEmpty;
  int get count => _picked.length;
  List<Song> get songs => _picked.values.toList();
  bool contains(String id) => _picked.containsKey(id);

  void toggle(Song s) {
    if (_picked.remove(s.id) == null) _picked[s.id] = s;
    notifyListeners();
  }

  void selectAll(List<Song> all) {
    final everything = all.every((s) => _picked.containsKey(s.id));
    if (everything) {
      _picked.clear();
    } else {
      for (final s in all) {
        _picked[s.id] = s;
      }
    }
    notifyListeners();
  }

  void clear() {
    if (_picked.isEmpty) return;
    _picked.clear();
    notifyListeners();
  }

  static SongSelection? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_SelectionInherited>()?.notifier;
}

class _SelectionInherited extends InheritedNotifier<SongSelection> {
  const _SelectionInherited({required super.notifier, required super.child});
}

/// Envuelve una página para que sus canciones se puedan seleccionar.
/// El botón atrás primero cancela la selección.
class SelectionScope extends StatefulWidget {
  final Widget child;
  const SelectionScope({super.key, required this.child});
  @override
  State<SelectionScope> createState() => _SelectionScopeState();
}

class _SelectionScopeState extends State<SelectionScope> {
  final _sel = SongSelection();

  @override
  void initState() {
    super.initState();
    _sel.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _sel.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: !_sel.active,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _sel.clear();
        },
        child: _SelectionInherited(notifier: _sel, child: widget.child),
      );
}

/// Barra superior: la normal, o la de acciones si hay canciones elegidas.
PreferredSizeWidget selectionAppBar(BuildContext context, AppBar normal, List<Song> all) {
  final sel = SongSelection.maybeOf(context);
  if (sel == null || !sel.active) return normal;
  final scheme = Theme.of(context).colorScheme;
  final canDelete = context.select<Session, bool>((s) => s.canDelete);
  final allPicked = all.isNotEmpty && all.every((s) => sel.contains(s.id));
  return AppBar(
    backgroundColor: scheme.secondaryContainer,
    foregroundColor: scheme.onSecondaryContainer,
    leading: IconButton(
      tooltip: 'Cancelar',
      icon: const Icon(Icons.close_rounded),
      onPressed: sel.clear,
    ),
    titleSpacing: 0,
    title: Text('${sel.count}', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
    actions: [
      IconButton(
        tooltip: allPicked ? 'Quitar todas' : 'Elegir todas',
        icon: Icon(allPicked ? Icons.deselect_rounded : Icons.select_all_rounded),
        onPressed: () => sel.selectAll(all),
      ),
      IconButton(
        tooltip: 'Añadir a playlist',
        icon: const Icon(Icons.playlist_add_rounded),
        onPressed: () async {
          await addToPlaylistDialog(context, sel.songs);
          sel.clear();
        },
      ),
      PopupMenuButton<String>(
        onSelected: (a) async {
          final songs = sel.songs;
          final player = context.read<Player>();
          switch (a) {
            case 'play':
              sel.clear();
              await player.playSongs(songs, index: 0, mode: PlayMode.ordered);
            case 'next':
              sel.clear();
              await player.playNext(songs);
              if (context.mounted) showMsg(context, '${songs.length} sonarán a continuación');
            case 'queue':
              sel.clear();
              final n = await player.addToQueue(songs);
              if (context.mounted) showMsg(context, '${songs.length} en la cola · ${queuedMessage(n).toLowerCase()}');
            case 'like':
              final session = context.read<Session>();
              sel.clear();
              for (final s in songs) {
                if (!session.isLiked(s.id)) await session.toggleLike(s);
              }
              if (context.mounted) showMsg(context, '♥ a ${songs.length} canciones');
            case 'download':
              sel.clear();
              context.read<Downloads>().enqueue(songs);
              showMsg(context, 'Guardando ${songs.length} $enDevice…');
            case 'delete':
              final n = await deleteSongs(context, songs);
              if (n > 0) sel.clear();
          }
        },
        itemBuilder: (_) => [
          const PopupMenuItem(value: 'play', child: _MI(Icons.play_arrow_rounded, 'Reproducir estas')),
          const PopupMenuItem(value: 'next', child: _MI(Icons.playlist_play, 'Reproducir a continuación')),
          const PopupMenuItem(value: 'queue', child: _MI(Icons.queue_music, 'Añadir a la cola')),
          const PopupMenuItem(value: 'like', child: _MI(Icons.favorite_border, 'Dar me gusta')),
          PopupMenuItem(value: 'download', child: _MI(Icons.download, 'Guardar $enDevice')),
          if (canDelete) ...[
            const PopupMenuDivider(),
            PopupMenuItem(
              value: 'delete',
              child: Row(children: [
                Icon(Icons.delete_forever_outlined, size: 20, color: scheme.error),
                const SizedBox(width: 12),
                Text('Eliminar del servidor', style: TextStyle(color: scheme.error)),
              ]),
            ),
          ],
        ],
      ),
    ],
  );
}

class _MI extends StatelessWidget {
  final IconData icon;
  final String text;
  const _MI(this.icon, this.text);
  @override
  Widget build(BuildContext context) =>
      Row(children: [Icon(icon, size: 20), const SizedBox(width: 12), Flexible(child: Text(text))]);
}

/// Diálogo para elegir (o crear) una playlist y añadir canciones.
Future<void> addToPlaylistDialog(BuildContext context, List<Song> songs) async {
  final client = context.read<Session>().client!;
  final ids = songs.map((s) => s.id).toList();
  try {
    final playlists = await client.playlists();
    if (!context.mounted) return;
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          ListTile(
            leading: CircleAvatar(
              backgroundColor: Theme.of(ctx).colorScheme.tertiaryContainer,
              child: Icon(Icons.favorite_rounded, color: Theme.of(ctx).colorScheme.tertiary),
            ),
            title: const Text('De los dos'),
            subtitle: const Text('La playlist que editan ambos'),
            onTap: () => Navigator.pop(ctx, '__together__'),
          ),
          ListTile(
            leading: const CircleAvatar(child: Icon(Icons.add)),
            title: const Text('Nueva playlist'),
            onTap: () => Navigator.pop(ctx, '__new__'),
          ),
          for (final p in playlists)
            ListTile(
              leading: Cover(p.coverArt, size: 40, placeholder: Icons.queue_music),
              title: Text(p.name),
              subtitle: Text('${p.songCount} canciones'),
              onTap: () => Navigator.pop(ctx, p.id),
            ),
        ]),
      ),
    );
    if (choice == null || !context.mounted) return;
    if (choice == '__together__') {
      final n = await context.read<Together>().add(songs);
      if (context.mounted) {
        showMsg(context, n == 0 ? 'Ya estaba en De los dos' : '♥ Agregada${n > 1 ? 's $n' : ''} a De los dos');
      }
    } else if (choice == '__new__') {
      final name = await textDialog(context, 'Nueva playlist', 'Nombre');
      if (name == null || name.isEmpty) return;
      await client.createPlaylist(name, songIds: ids);
      if (context.mounted) showMsg(context, 'Playlist "$name" creada');
    } else {
      await client.addToPlaylist(choice, ids);
      if (context.mounted) showMsg(context, 'Añadida a la playlist');
    }
  } catch (e) {
    if (context.mounted) showMsg(context, '$e');
  }
}

Future<String?> textDialog(BuildContext context, String title, String hint,
    {String initial = ''}) {
  final ctrl = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: ctrl,
        autofocus: true,
        textCapitalization: TextCapitalization.sentences,
        decoration: InputDecoration(hintText: hint),
        onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
        FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text.trim()), child: const Text('Aceptar')),
      ],
    ),
  );
}

/// Carga asíncrona con error y botón de reintentar.
class Loader<T> extends StatefulWidget {
  final Future<T> Function() load;
  final Widget Function(BuildContext, T, Future<void> Function() reload) builder;
  const Loader({super.key, required this.load, required this.builder});
  @override
  State<Loader<T>> createState() => _LoaderState<T>();
}

class _LoaderState<T> extends State<Loader<T>> {
  late Future<T> _f;
  @override
  void initState() {
    super.initState();
    _f = widget.load();
  }

  Future<void> _reload() async {
    final f = widget.load();
    setState(() => _f = f);
    try {
      await f;
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<T>(
      future: _f,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snap.hasError) {
          return ErrorView(message: '${snap.error}', onRetry: _reload);
        }
        return widget.builder(context, snap.data as T, _reload);
      },
    );
  }
}

class ErrorView extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;
  const ErrorView({super.key, required this.message, required this.onRetry});
  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.cloud_off, size: 48),
          const SizedBox(height: 12),
          Text(message, textAlign: TextAlign.center),
          const SizedBox(height: 16),
          FilledButton.tonal(onPressed: onRetry, child: const Text('Reintentar')),
        ]),
      ),
    );
  }
}

/// Botones grandes: Aleatorio (100 % al azar) y Modo DJ (canciones que combinan).
class PlayButtons extends StatelessWidget {
  final List<Song> songs;
  const PlayButtons({super.key, required this.songs});

  @override
  Widget build(BuildContext context) {
    final player = context.read<Player>();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Row(children: [
        Expanded(
          flex: 3,
          child: FilledButton.icon(
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 16),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
            ),
            onPressed: songs.isEmpty ? null : () => player.playSongs(songs, mode: PlayMode.shuffle),
            icon: const Icon(Icons.shuffle),
            label: const Text('Aleatorio'),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          flex: 3,
          child: FilledButton.icon(
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 16),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
              backgroundColor: Theme.of(context).colorScheme.tertiary,
              foregroundColor: Theme.of(context).colorScheme.onTertiary,
            ),
            onPressed: songs.isEmpty ? null : () => player.playSongs(songs, mode: PlayMode.dj),
            icon: const Icon(Icons.auto_awesome),
            label: const Text('Modo DJ'),
          ),
        ),
      ]),
    );
  }
}

/// Tarjeta de álbum (usada en la página de artista).
class AlbumCard extends StatelessWidget {
  final Album album;
  final double size;
  const AlbumCard({super.key, required this.album, this.size = 140});
  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () => Navigator.of(context)
          .push(MaterialPageRoute(builder: (_) => AlbumPage(albumId: album.id))),
      child: SizedBox(
        width: size,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Cover(album.coverArt, size: size, radius: 8, placeholder: Icons.album),
          const SizedBox(height: 6),
          Text(album.name, maxLines: 1, overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.titleSmall),
          Text(album.artist, maxLines: 1, overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall),
        ]),
      ),
    );
  }
}

/// Portada de la app: las fotos de la tormenta, el lowrider, la mafia y Miami,
/// con el nombre en neón (ver look.dart).
class CoverBanner extends StatelessWidget {
  final double height;
  final String? subtitle;
  const CoverBanner({super.key, this.height = 220, this.subtitle});

  @override
  Widget build(BuildContext context) =>
      HeroBanner(height: isDesktop ? math.max(height, 280) : height, subtitle: subtitle);
}
