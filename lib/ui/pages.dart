import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../api/models.dart';
import '../api/subsonic.dart';
import '../platform.dart';
import '../state/downloads.dart';
import '../state/library.dart';
import '../state/lyrics.dart';
import '../state/player.dart';
import '../state/session.dart';
import '../state/together.dart';
import '../state/updater.dart';
import 'bath_mode.dart';
import 'desktop.dart' show showShortcutsHelp;
import 'player_ui.dart';
import 'widgets.dart';

SubsonicClient _client(BuildContext c) => c.read<Session>().client!;

void _push(BuildContext context, Widget page) =>
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));

Widget carButton(BuildContext context) => isDesktop
    ? const SizedBox.shrink() // en la PC no hay modo carro
    : IconButton(
        tooltip: 'Modo carro',
        icon: const Icon(Icons.directions_car_outlined),
        onPressed: () => openCarMode(context),
      );

/// El cuadro de búsqueda: en la PC, Ctrl+F lo enfoca desde cualquier pantalla.
final searchFocus = FocusNode(debugLabel: 'Buscar');

// =====================================================================
// CANCIONES: toda la biblioteca en una sola lista
// =====================================================================
class SongsPage extends StatelessWidget {
  const SongsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final lib = context.watch<Library>();
    final songs = lib.sorted;
    final similar = lib.sort == SongSort.similar;
    final groupSize = <String, int>{};
    if (similar) {
      for (final s in songs) {
        final g = genreGroup(s);
        groupSize[g] = (groupSize[g] ?? 0) + 1;
      }
    }
    return SelectionScope(child: Builder(builder: (context) => Scaffold(
      appBar: selectionAppBar(context, AppBar(
        title: const Text('Canciones'),
        actions: [
          bathButton(context),
          carButton(context),
          PopupMenuButton<SongSort>(
            tooltip: 'Ordenar',
            icon: const Icon(Icons.sort),
            initialValue: lib.sort,
            onSelected: lib.setSort,
            itemBuilder: (_) => [
              for (final s in SongSort.values) PopupMenuItem(value: s, child: Text(s.label)),
            ],
          ),
          IconButton(
            tooltip: 'Ajustes',
            icon: const Icon(Icons.settings_outlined),
            onPressed: () => _push(context, const SettingsPage()),
          ),
        ],
        bottom: lib.loading
            ? const PreferredSize(preferredSize: Size.fromHeight(2), child: LinearProgressIndicator())
            : null,
      ), songs),
      body: songs.isEmpty
          ? Center(
              child: lib.loading
                  ? Text('Cargando tu biblioteca… ${lib.progress} canciones')
                  : lib.error != null
                      ? ErrorView(message: lib.error!, onRetry: lib.refresh)
                      : const Text('No hay canciones'),
            )
          : RefreshIndicator(
              onRefresh: lib.refresh,
              child: Scrollbar(
                interactive: true,
                thickness: 8,
                radius: const Radius.circular(4),
                child: ListView.builder(
                  itemCount: songs.length + 1,
                  itemBuilder: (context, i) {
                    if (i == 0) {
                      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        CoverBanner(subtitle: '${songs.length} canciones'),
                        PlayButtons(songs: songs),
                        for (final f in lib.otherFolders)
                          ListTile(
                            leading: const CircleAvatar(child: Icon(Icons.library_music)),
                            title: Text('Música de ${f.name}'),
                            subtitle: const Text('Su biblioteca, aparte de la tuya'),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: () => _push(context, FolderPage(folder: f)),
                          ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                          child: Text('Ordenadas por: ${lib.sort.label.toLowerCase()}',
                              style: Theme.of(context).textTheme.bodySmall),
                        ),
                      ]);
                    }
                    final s = songs[i - 1];
                    final tile = SongTile(
                      song: s,
                      subtitleOverride: lib.sort == SongSort.mostPlayed && s.playCount > 0
                          ? '${s.artist} · ${s.playCount} reproducciones'
                          : similar && s.year > 0
                              ? '${s.artist} · ${s.year}'
                              : null,
                      onTap: () => context.read<Player>().playSongs(songs, index: i - 1),
                    );
                    if (!similar) return tile;
                    final g = genreGroup(s);
                    if (i > 1 && genreGroup(songs[i - 2]) == g) return tile;
                    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      _GenreHeader(
                        name: g,
                        count: groupSize[g] ?? 0,
                        onPlay: () => context.read<Player>().playSongs(
                            songs.where((x) => genreGroup(x) == g).toList(),
                            mode: PlayMode.dj),
                      ),
                      tile,
                    ]);
                  },
                ),
              ),
            ),
    )));
  }
}

/// Título de cada grupo en "Música similar", con botón para ponerlo en modo DJ.
class _GenreHeader extends StatelessWidget {
  final String name;
  final int count;
  final VoidCallback onPlay;
  const _GenreHeader({required this.name, required this.count, required this.onPlay});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 18, 8, 4),
      child: Row(children: [
        Container(
          width: 4,
          height: 26,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [scheme.primary, scheme.tertiary],
            ),
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text.rich(TextSpan(children: [
            TextSpan(text: name, style: text.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
            TextSpan(
                text: '  $count',
                style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
          ])),
        ),
        IconButton.filledTonal(
          tooltip: 'Modo DJ con estas',
          onPressed: onPlay,
          icon: const Icon(Icons.auto_awesome_rounded, size: 20),
        ),
      ]),
    );
  }
}

// =====================================================================
// ME GUSTA
// =====================================================================
class LikesPage extends StatelessWidget {
  const LikesPage({super.key});

  @override
  Widget build(BuildContext context) {
    final session = context.watch<Session>();
    final dl = context.watch<Downloads>();
    final songs = session.liked;
    final saved = songs.where((s) => dl.isDownloaded(s.id)).length;
    return SelectionScope(child: Builder(builder: (context) => Scaffold(
      appBar: selectionAppBar(
          context, AppBar(title: const Text('Me gusta'), actions: [bathButton(context), carButton(context)]), songs),
      body: RefreshIndicator(
        onRefresh: session.refreshLiked,
        child: songs.isEmpty
            ? ListView(children: const [
                SizedBox(height: 120),
                Icon(Icons.favorite_border, size: 64),
                SizedBox(height: 12),
                Center(child: Text('Toca ♡ en cualquier canción\npara guardarla aquí', textAlign: TextAlign.center)),
              ])
            : ListView.builder(
                itemCount: songs.length + 1,
                itemBuilder: (context, i) {
                  if (i == 0) {
                    return Column(children: [
                      PlayButtons(songs: songs),
                      SwitchListTile(
                        secondary: const Icon(Icons.download_for_offline_outlined),
                        title: Text('Guardar $enDevice'),
                        subtitle: Text(session.autoDownloadLikes
                            ? '$saved de ${songs.length} guardadas · para escuchar sin señal'
                            : 'Descarga automáticamente todo lo que te gusta'),
                        value: session.autoDownloadLikes,
                        onChanged: session.setAutoDownloadLikes,
                      ),
                      const Divider(height: 1),
                    ]);
                  }
                  return SongTile(
                    song: songs[i - 1],
                    onTap: () => context.read<Player>().playSongs(songs, index: i - 1),
                  );
                },
              ),
      ),
    )));
  }
}

// =====================================================================
// BUSCAR: por letra (principal) y por nombre
// =====================================================================
class SearchPage extends StatefulWidget {
  const SearchPage({super.key});
  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  final _ctrl = TextEditingController();
  Timer? _debounce;
  String _q = '';

  void _onChanged(String q) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), () => setState(() => _q = q.trim()));
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final lyrics = context.watch<Lyrics>();
    final lib = context.watch<Library>();
    final nq = normalize(_q);
    final byLyrics = _q.length >= 3 ? lyrics.search(_q) : <LyricMatch>[];
    final lyricIds = byLyrics.map((m) => m.song.id).toSet();
    final byName = nq.length >= 2
        ? lib.songs
            .where((s) => !lyricIds.contains(s.id) &&
                (normalize(s.title).contains(nq) || normalize(s.artist).contains(nq)))
            .take(50)
            .toList()
        : <Song>[];
    final results = [...byLyrics.map((m) => m.song), ...byName];

    return SelectionScope(child: Builder(builder: (context) => Scaffold(
      appBar: selectionAppBar(context, AppBar(
        titleSpacing: 12,
        title: SearchBar(
          controller: _ctrl,
          focusNode: searchFocus,
          hintText: 'Escribe un pedazo de la letra…',
          // Enter baja a los resultados para escoger con las flechas
          onSubmitted: (_) => FocusScope.of(context).focusInDirection(TraversalDirection.down),
          leading: const Icon(Icons.lyrics_outlined),
          elevation: const WidgetStatePropertyAll(0),
          onChanged: _onChanged,
          trailing: [
            if (_ctrl.text.isNotEmpty)
              IconButton(
                icon: const Icon(Icons.close),
                onPressed: () {
                  _ctrl.clear();
                  setState(() => _q = '');
                },
              ),
          ],
        ),
      ), results),
      body: ListView(children: [
        _LyricsStatus(lyrics: lyrics, total: lib.songs.length),
        if (_q.isEmpty)
          const Padding(
            padding: EdgeInsets.all(32),
            child: Text(
              'Busca por la letra de la canción: escribe la frase que recuerdes, '
              'sin importar acentos o mayúsculas. También encuentra por título o artista.',
              textAlign: TextAlign.center,
            ),
          )
        else if (results.isEmpty)
          const Padding(padding: EdgeInsets.all(32), child: Center(child: Text('Sin resultados'))),
        if (byLyrics.isNotEmpty) const _Header('En la letra'),
        for (var i = 0; i < byLyrics.length; i++)
          SongTile(
            song: byLyrics[i].song,
            subtitleOverride: '${byLyrics[i].song.artist}\n“${byLyrics[i].snippet}”',
            onTap: () => context.read<Player>().playSongs(results, index: i),
          ),
        if (byName.isNotEmpty) const _Header('En el título o artista'),
        for (var i = 0; i < byName.length; i++)
          SongTile(
            song: byName[i],
            onTap: () => context.read<Player>().playSongs(results, index: byLyrics.length + i),
          ),
        const SizedBox(height: 16),
      ]),
    )));
  }
}

class _LyricsStatus extends StatelessWidget {
  final Lyrics lyrics;
  final int total;
  const _LyricsStatus({required this.lyrics, required this.total});

  @override
  Widget build(BuildContext context) {
    final missing = total - lyrics.checked;
    if (!lyrics.indexing && missing <= 0) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      color: scheme.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: lyrics.indexing
            ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Preparando búsqueda por letra… ${lyrics.checked} de $total'),
                const SizedBox(height: 8),
                LinearProgressIndicator(value: total == 0 ? null : lyrics.checked / total),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(onPressed: lyrics.stop, child: const Text('Pausar')),
                ),
              ])
            : Row(children: [
                Expanded(
                  child: Text('Faltan letras de $missing canciones para buscar por letra.'),
                ),
                FilledButton.tonal(onPressed: lyrics.indexAll, child: const Text('Preparar')),
              ]),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  final String text;
  const _Header(this.text);
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
        child: Text(text, style: Theme.of(context).textTheme.titleMedium),
      );
}

/// Hoja con la letra de una canción.
void showLyrics(BuildContext context, Song song) {
  showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    builder: (ctx) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.75,
      maxChildSize: 0.95,
      builder: (ctx, scroll) => _LyricsSheet(song: song, scroll: scroll),
    ),
  );
}

class _LyricsSheet extends StatefulWidget {
  final Song song;
  final ScrollController scroll;
  const _LyricsSheet({required this.song, required this.scroll});
  @override
  State<_LyricsSheet> createState() => _LyricsSheetState();
}

class _LyricsSheetState extends State<_LyricsSheet> {
  late final Future<String> _plain = context.read<Lyrics>().get(widget.song);
  late final Future<List<LyricLine>> _synced = context.read<Lyrics>().synced(widget.song);
  final Map<int, GlobalKey> _keys = {};
  int _shown = -1;

  /// Línea que corresponde al minuto actual.
  int _lineAt(List<LyricLine> lines, int ms) {
    var i = -1;
    for (var k = 0; k < lines.length; k++) {
      if (lines[k].ms <= ms + 250) {
        i = k;
      } else {
        break;
      }
    }
    return i;
  }

  void _follow(int i) {
    if (i == _shown || i < 0) return;
    _shown = i;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final c = _keys[i]?.currentContext;
      if (c != null) {
        Scrollable.ensureVisible(c,
            alignment: 0.35, duration: const Duration(milliseconds: 350), curve: Curves.easeOutCubic);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final session = context.watch<Session>();
    final player = context.read<Player>();
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final isCurrent = context.select<Player, bool>((p) => p.current?.id == widget.song.id);

    return FutureBuilder<List<LyricLine>>(
      future: _synced,
      builder: (context, syncSnap) {
        final lines = syncSnap.data ?? const <LyricLine>[];
        final canSync = lines.isNotEmpty;
        final useSync = canSync && session.syncedLyrics;
        final header = <Widget>[
          Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(widget.song.title, style: text.titleLarge),
                Text(widget.song.artist, style: text.titleSmall),
              ]),
            ),
            if (canSync)
              FilterChip(
                avatar: const Icon(Icons.subtitles_outlined, size: 18),
                label: const Text('Sincronizada'),
                selected: session.syncedLyrics,
                onSelected: session.setSyncedLyrics,
              ),
          ]),
          const SizedBox(height: 20),
        ];

        if (useSync) {
          return StreamBuilder<Duration>(
            stream: player.positionStream,
            builder: (context, pos) {
              final cur = isCurrent ? _lineAt(lines, pos.data?.inMilliseconds ?? 0) : -1;
              if (isCurrent) _follow(cur);
              return ListView(
                controller: widget.scroll,
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 200),
                children: [
                  ...header,
                  for (var i = 0; i < lines.length; i++)
                    InkWell(
                      key: _keys.putIfAbsent(i, GlobalKey.new),
                      borderRadius: BorderRadius.circular(8),
                      onTap: isCurrent ? () => player.seek(Duration(milliseconds: lines[i].ms)) : null,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: AnimatedDefaultTextStyle(
                          duration: const Duration(milliseconds: 250),
                          style: (text.headlineSmall ?? const TextStyle()).copyWith(
                            fontWeight: i == cur ? FontWeight.w700 : FontWeight.w500,
                            color: i == cur
                                ? scheme.primary
                                : i < cur
                                    ? scheme.onSurface.withValues(alpha: 0.35)
                                    : scheme.onSurface.withValues(alpha: 0.6),
                          ),
                          child: Text(lines[i].text.isEmpty ? '♪' : lines[i].text),
                        ),
                      ),
                    ),
                  if (!isCurrent)
                    Padding(
                      padding: const EdgeInsets.only(top: 16),
                      child: Text('Se va marcando cuando esta canción está sonando.',
                          style: text.bodySmall),
                    ),
                ],
              );
            },
          );
        }

        return FutureBuilder<String>(
          future: _plain,
          builder: (context, snap) {
            final t = snap.data ?? '';
            return ListView(
              controller: widget.scroll,
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 32),
              children: [
                ...header,
                if (snap.connectionState != ConnectionState.done)
                  const Center(child: CircularProgressIndicator())
                else if (t.isEmpty)
                  const Text('No se encontró la letra de esta canción.\n\n'
                      'Puedes activar "Buscar letras en internet" en Ajustes.')
                else
                  Text(t, style: text.bodyLarge?.copyWith(height: 1.6)),
              ],
            );
          },
        );
      },
    );
  }
}

// =====================================================================
// PLAYLISTS
// =====================================================================
class PlaylistsPage extends StatefulWidget {
  const PlaylistsPage({super.key});
  @override
  State<PlaylistsPage> createState() => _PlaylistsPageState();
}

class _PlaylistsPageState extends State<PlaylistsPage> {
  Key _k = UniqueKey();

  Future<void> _create() async {
    final name = await textDialog(context, 'Nueva playlist', 'Nombre');
    if (name == null || name.isEmpty || !mounted) return;
    try {
      await _client(context).createPlaylist(name);
      setState(() => _k = UniqueKey());
    } catch (e) {
      if (mounted) showMsg(context, '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final dl = context.watch<Downloads>();
    return Scaffold(
      appBar: AppBar(title: const Text('Playlists')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _create,
        icon: const Icon(Icons.add),
        label: const Text('Nueva'),
      ),
      body: Loader<List<Playlist>>(
        key: _k,
        load: () => _client(context).playlists(),
        builder: (context, list, reload) => RefreshIndicator(
          onRefresh: reload,
          child: ListView(padding: const EdgeInsets.only(bottom: 88), children: [
            const _TogetherCard(),
            ListTile(
              leading: const CircleAvatar(child: Icon(Icons.download_done)),
              title: Text(isDesktop ? 'En la PC' : 'En el teléfono'),
              subtitle: Text('${dl.songs.length} canciones sin conexión'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _push(context, const DownloadsPage()),
            ),
            const Divider(),
            if (list.isEmpty)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Text('Aún no tienes playlists. Crea una con el botón "Nueva" '
                    'o desde el menú ⋮ de cualquier canción.', textAlign: TextAlign.center),
              ),
            for (final p in list)
              ListTile(
                leading: Cover(p.coverArt, size: 52, placeholder: Icons.queue_music),
                title: Text(p.name),
                subtitle: Text([
                  '${p.songCount} canciones',
                  formatDuration(p.duration),
                  if (!_isMine(context, p)) 'de ${p.owner}' else if (p.shared) 'compartida',
                ].join(' · ')),
                onTap: () async {
                  await Navigator.of(context)
                      .push(MaterialPageRoute(builder: (_) => PlaylistPage(playlistId: p.id)));
                  if (mounted) setState(() => _k = UniqueKey());
                },
              ),
          ]),
        ),
      ),
    );
  }
}

/// Tarjeta de "De los dos" arriba de las playlists.
class _TogetherCard extends StatelessWidget {
  const _TogetherCard();

  @override
  Widget build(BuildContext context) {
    final t = context.watch<Together>();
    final scheme = Theme.of(context).colorScheme;
    if (!t.loaded && !t.loading && t.error == null) Future.microtask(t.refresh);
    final n = t.items.length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Material(
        borderRadius: BorderRadius.circular(22),
        clipBehavior: Clip.antiAlias,
        child: Ink(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [scheme.primaryContainer, scheme.tertiaryContainer],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
          ),
          child: InkWell(
            onTap: () => _push(context, const TogetherPage()),
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Row(children: [
                Container(
                  width: 56,
                  height: 56,
                  decoration: BoxDecoration(
                    color: scheme.surface.withValues(alpha: 0.6),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Icon(Icons.favorite_rounded, color: scheme.tertiary, size: 30),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('De los dos',
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
                    Text(
                      t.error != null && !t.loaded
                          ? 'Necesita el servicio de la laptop'
                          : t.loading && !t.loaded
                              ? 'Cargando…'
                              : '$n ${n == 1 ? 'canción' : 'canciones'} · la editan ambos',
                    ),
                  ]),
                ),
                const Icon(Icons.chevron_right),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// "De los dos": la playlist que los dos editan.
class TogetherPage extends StatelessWidget {
  const TogetherPage({super.key});

  @override
  Widget build(BuildContext context) {
    final t = context.watch<Together>();
    final items = t.items;
    final songs = [for (final (s, _) in items) s];
    final me = context.read<Session>().client?.username ?? '';
    return SelectionScope(child: Builder(builder: (context) => Scaffold(
      appBar: selectionAppBar(context, AppBar(title: const Text('De los dos')), songs),
      body: RefreshIndicator(
        onRefresh: t.refresh,
        child: ListView(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
            child: Text('Los dos pueden agregar y quitar canciones. Agrega desde el menú ⋮ '
                'de cualquier canción → "Añadir a playlist" → De los dos.'),
          ),
          if (songs.isNotEmpty) PlayButtons(songs: songs),
          if (t.error != null)
            Padding(padding: const EdgeInsets.all(16), child: ErrorView(message: t.error!, onRetry: t.refresh)),
          if (songs.isEmpty && t.loaded)
            const Padding(
              padding: EdgeInsets.all(32),
              child: Center(child: Text('Todavía no hay canciones. ¡Agreguen la primera!',
                  textAlign: TextAlign.center)),
            ),
          for (var i = 0; i < items.length; i++)
            SongTile(
              song: items[i].$1,
              subtitleOverride: '${items[i].$1.artist} · '
                  '${items[i].$2.by == me ? 'la agregaste tú' : 'la agregó ${items[i].$2.by}'}',
              onTap: () => context.read<Player>().playSongs(songs, index: i),
              extraActions: const [
                PopupMenuDivider(),
                PopupMenuItem(value: 'together-remove', child: Text('Quitar de De los dos')),
              ],
              onExtraAction: (a) async {
                if (a != 'together-remove') return;
                try {
                  await t.remove(items[i].$1.id);
                } catch (e) {
                  if (context.mounted) showMsg(context, '$e');
                }
              },
            ),
          const SizedBox(height: 16),
        ]),
      ),
    )));
  }
}

/// Solo el dueño puede cambiar una playlist.
bool _isMine(BuildContext context, Playlist p) =>
    p.owner.isEmpty || p.owner.toLowerCase() == _client(context).username.toLowerCase();

class PlaylistPage extends StatefulWidget {
  final String playlistId;
  const PlaylistPage({super.key, required this.playlistId});
  @override
  State<PlaylistPage> createState() => _PlaylistPageState();
}

class _PlaylistPageState extends State<PlaylistPage> {
  Key _k = UniqueKey();
  void _refresh() => setState(() => _k = UniqueKey());

  Future<void> _menu(String a, Playlist p) async {
    final c = _client(context);
    final dl = context.read<Downloads>();
    try {
      if (a == 'rename') {
        final n = await textDialog(context, 'Renombrar', 'Nombre', initial: p.name);
        if (n != null && n.isNotEmpty) {
          await c.renamePlaylist(p.id, n);
          _refresh();
        }
      } else if (a == 'share') {
        await c.sharePlaylist(p.id, !p.shared);
        if (!mounted) return;
        showMsg(context, p.shared ? 'Ahora solo la ves tú' : 'Compartida: ya la ven los demás perfiles');
        _refresh();
      } else if (a == 'download') {
        dl.enqueue(p.songs);
        if (mounted) showMsg(context, 'Guardando ${p.songs.length} canciones…');
      } else if (a == 'delete') {
        final ok = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('¿Borrar playlist?'),
            content: Text('Se borrará "${p.name}". Las canciones no se borran.'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
              FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Borrar')),
            ],
          ),
        );
        if (ok == true) {
          await c.deletePlaylist(p.id);
          if (mounted) Navigator.of(context).pop();
        }
      }
    } catch (e) {
      if (mounted) showMsg(context, '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Loader<Playlist>(
      key: _k,
      load: () => _client(context).playlist(widget.playlistId),
      builder: (context, p, _) => SelectionScope(child: Builder(builder: (context) => Scaffold(
        appBar: selectionAppBar(context, AppBar(title: Text(p.name), actions: [
          PopupMenuButton<String>(
            onSelected: (a) => _menu(a, p),
            itemBuilder: (_) => [
              PopupMenuItem(value: 'download', child: Text('Guardar $enDevice')),
              if (_isMine(context, p)) ...[
                PopupMenuItem(
                    value: 'share',
                    child: Text(p.shared ? 'Dejar de compartir' : 'Compartir con la familia')),
                const PopupMenuItem(value: 'rename', child: Text('Renombrar')),
                const PopupMenuItem(value: 'delete', child: Text('Borrar playlist')),
              ],
            ],
          ),
        ]), p.songs),
        body: ListView(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
            child: Text('${p.songs.length} canciones · ${formatDuration(p.duration)}'),
          ),
          PlayButtons(songs: p.songs),
          for (var i = 0; i < p.songs.length; i++)
            SongTile(
              song: p.songs[i],
              onTap: () => context.read<Player>().playSongs(p.songs, index: i),
              extraActions: !_isMine(context, p) ? const [] : const [
                PopupMenuDivider(),
                PopupMenuItem(value: 'remove', child: Text('Quitar de esta playlist')),
              ],
              onExtraAction: (a) async {
                if (a != 'remove') return;
                try {
                  await _client(context).removeFromPlaylist(p.id, i);
                  _refresh();
                } catch (e) {
                  if (mounted) showMsg(context, '$e');
                }
              },
            ),
          const SizedBox(height: 16),
        ]),
      ))),
    );
  }
}

// ---------- Álbum (desde el menú de una canción) ----------
/// Otra biblioteca de Navidrome (la de otro familiar), abierta como un
/// álbum: sus canciones no se mezclan con las tuyas.
class FolderPage extends StatefulWidget {
  final MusicFolder folder;
  const FolderPage({super.key, required this.folder});

  @override
  State<FolderPage> createState() => _FolderPageState();
}

class _FolderPageState extends State<FolderPage> {
  bool _fresh = false;

  @override
  Widget build(BuildContext context) {
    final lib = context.read<Library>();
    return Loader<List<Song>>(
      load: () => lib.folderSongs(widget.folder.id, fresh: _fresh),
      builder: (context, songs, reload) => SelectionScope(child: Builder(builder: (context) => Scaffold(
        appBar: selectionAppBar(context, AppBar(title: Text('Música de ${widget.folder.name}')), songs),
        body: RefreshIndicator(
          onRefresh: () {
            _fresh = true; // al jalar hacia abajo, pedirlas de nuevo al servidor
            return reload();
          },
          child: ListView(children: [
            const SizedBox(height: 8),
            const Center(child: CircleAvatar(radius: 56, child: Icon(Icons.library_music, size: 56))),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(children: [
                Text('Música de ${widget.folder.name}',
                    textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineSmall),
                Text(songs.isEmpty ? 'Todavía no tiene canciones' : '${songs.length} canciones'),
              ]),
            ),
            if (songs.isNotEmpty) PlayButtons(songs: songs),
            for (var i = 0; i < songs.length; i++)
              SongTile(
                song: songs[i],
                onTap: () => context.read<Player>().playSongs(songs, index: i),
              ),
            const SizedBox(height: 16),
          ]),
        ),
      ))),
    );
  }
}

class AlbumPage extends StatelessWidget {
  final String albumId;
  const AlbumPage({super.key, required this.albumId});

  @override
  Widget build(BuildContext context) {
    return Loader<Album>(
      load: () => _client(context).album(albumId),
      builder: (context, a, _) => SelectionScope(child: Builder(builder: (context) => Scaffold(
        appBar: selectionAppBar(context, AppBar(), a.songs),
        body: ListView(children: [
          Center(child: Cover(a.coverArt, size: 200, radius: 12, placeholder: Icons.album)),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(children: [
              Text(a.name, textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineSmall),
              Text([a.artist, if (a.year > 0) '${a.year}'].join(' · ')),
            ]),
          ),
          PlayButtons(songs: a.songs),
          for (var i = 0; i < a.songs.length; i++)
            SongTile(
              song: a.songs[i],
              onTap: () => context.read<Player>().playSongs(a.songs, index: i),
            ),
          const SizedBox(height: 16),
        ]),
      ))),
    );
  }
}

// ---------- En el teléfono ----------
class DownloadsPage extends StatelessWidget {
  const DownloadsPage({super.key});
  @override
  Widget build(BuildContext context) {
    final dl = context.watch<Downloads>();
    final songs = dl.songs;
    final mb = (dl.totalBytes / (1024 * 1024)).toStringAsFixed(0);
    return SelectionScope(child: Builder(builder: (context) => Scaffold(
      appBar: selectionAppBar(context, AppBar(title: Text(isDesktop ? 'En la PC' : 'En el teléfono'), actions: [
        if (songs.isNotEmpty)
          IconButton(
            tooltip: 'Borrar todas',
            icon: const Icon(Icons.delete_sweep_outlined),
            onPressed: () async {
              final ok = await showDialog<bool>(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: Text('¿Borrar todas $delDevice?'),
                  content: Text('Se liberarán $mb MB. La música sigue en tu servidor.'),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
                    FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Borrar')),
                  ],
                ),
              );
              if (ok == true) await dl.removeAll();
            },
          ),
      ]), songs),
      body: songs.isEmpty && dl.progress.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  'Guarda canciones desde su menú ⋮, o activa "Guardar $enDevice" en Me gusta.',
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : ListView(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                child: Text('${songs.length} canciones · $mb MB'
                    '${dl.progress.isNotEmpty ? ' · descargando…' : ''}'),
              ),
              PlayButtons(songs: songs),
              for (var i = 0; i < songs.length; i++)
                SongTile(
                  song: songs[i],
                  onTap: () => context.read<Player>().playSongs(songs, index: i),
                ),
              const SizedBox(height: 16),
            ]),
    )));
  }
}

// ---------- Papelera (solo admin) ----------
class TrashPage extends StatefulWidget {
  const TrashPage({super.key});
  @override
  State<TrashPage> createState() => _TrashPageState();
}

class _TrashPageState extends State<TrashPage> {
  late Future<List<TrashItem>> _items = _client(context).trash();
  final Set<String> _busy = {};

  void _reload() => setState(() => _items = _client(context).trash());

  Future<void> _restore(TrashItem t) async {
    setState(() => _busy.add(t.item));
    try {
      await _client(context).restoreTrash(t.item);
      if (!mounted) return;
      showMsg(context, '"${t.title}" regresó a la biblioteca. Aparece en un minuto.');
      // Navidrome tarda un poco en volver a escanear
      final lib = context.read<Library>();
      Future.delayed(const Duration(seconds: 45), lib.refresh);
      _reload();
    } catch (e) {
      if (mounted) showMsg(context, '$e');
    } finally {
      if (mounted) setState(() => _busy.remove(t.item));
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Papelera')),
      body: FutureBuilder<List<TrashItem>>(
        future: _items,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) return ErrorView(message: '${snap.error}', onRetry: _reload);
          final items = snap.data!;
          if (items.isEmpty) {
            return const Center(
              child: Padding(
                padding: EdgeInsets.all(32),
                child: Text('La papelera está vacía.', textAlign: TextAlign.center),
              ),
            );
          }
          return RefreshIndicator(
            onRefresh: () async => _reload(),
            child: ListView(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Text('${items.length} canciones. Cada una se borra para siempre '
                    'cuando se le acaban los días.'),
              ),
              for (final t in items)
                ListTile(
                  leading: CircleAvatar(
                    backgroundColor: t.daysLeft <= 3 ? scheme.errorContainer : scheme.surfaceContainerHighest,
                    child: Text('${t.daysLeft}',
                        style: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: t.daysLeft <= 3 ? scheme.onErrorContainer : null)),
                  ),
                  title: Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text(
                    [
                      if (t.artist.isNotEmpty) t.artist,
                      'eliminada el ${t.when}',
                      t.daysLeft == 1 ? 'queda 1 día' : 'quedan ${t.daysLeft} días',
                    ].join(' · '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: _busy.contains(t.item)
                      ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2))
                      : FilledButton.tonal(onPressed: () => _restore(t), child: const Text('Restaurar')),
                ),
              const SizedBox(height: 16),
            ]),
          );
        },
      ),
    );
  }
}

// ---------- Actualizaciones ----------
class _UpdateTile extends StatelessWidget {
  const _UpdateTile();

  @override
  Widget build(BuildContext context) {
    final u = context.watch<Updater>();
    final scheme = Theme.of(context).colorScheme;
    if (u.myCode == 0) Future.microtask(u.check);
    final p = u.progress;
    return ListTile(
      leading: Icon(u.available ? Icons.system_update_rounded : Icons.verified_outlined,
          color: u.available ? scheme.tertiary : null),
      title: Text(u.available ? 'Hay una versión nueva: ${u.remoteName}' : 'RM Music ${u.myName}'),
      subtitle: p != null
          ? LinearProgressIndicator(value: p)
          : Text(u.status ??
              (u.available ? 'Toca para actualizar (tus datos se conservan)' : 'Estás en la versión más reciente')),
      onTap: p != null ? null : (u.available ? u.download : u.check),
    );
  }
}

/// Aviso al abrir la app si hay versión nueva.
Future<void> offerUpdate(BuildContext context) async {
  final u = context.read<Updater>();
  await u.check();
  if (!context.mounted || !u.available) return;
  final go = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      icon: const Icon(Icons.system_update_rounded),
      title: Text('RM Music ${u.remoteName}'),
      content: Text([
        if (u.remoteNotes.isNotEmpty) 'Novedades: ${u.remoteNotes}',
        'Se descarga desde la laptop y tus me gusta, playlists y sesión se conservan.',
      ].join('\n\n')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Después')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Actualizar')),
      ],
    ),
  );
  if (go != true || !context.mounted) return;
  showMsg(context, 'Descargando la actualización…');
  final r = await u.download();
  if (context.mounted && r != 'ok' && u.status != null) showMsg(context, u.status!);
}

// ---------- Ajustes ----------
class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});
  static const _rates = {0: 'Original (mejor calidad)', 320: '320 kbps', 192: '192 kbps', 128: '128 kbps (ahorra datos)'};

  @override
  Widget build(BuildContext context) {
    final session = context.watch<Session>();
    final lyrics = context.watch<Lyrics>();
    final c = session.client;
    return Scaffold(
      appBar: AppBar(title: const Text('Ajustes')),
      body: ListView(children: [
        ListTile(
          leading: const Icon(Icons.dns_outlined),
          title: Text(c?.username ?? ''),
          subtitle: Text(c?.baseUrl ?? ''),
        ),
        const Divider(),
        const _Header('Transición entre canciones'),
        ListTile(
          title: Text(session.crossfade == 0
              ? 'Sin transición'
              : '${session.crossfade} segundos de mezcla'),
          subtitle: Slider(
            value: session.crossfade.toDouble(),
            max: 12,
            divisions: 12,
            label: '${session.crossfade} s',
            onChanged: (v) => session.setCrossfade(v.round()),
          ),
        ),
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Text('La siguiente canción entra mientras la anterior se apaga. '
              'Las canciones seguidas de un mismo álbum no se mezclan, y en canciones '
              'cortas la mezcla se acorta.', style: TextStyle(fontSize: 12)),
        ),
        SwitchListTile(
          title: const Text('Igualar volumen'),
          subtitle: const Text('Que ninguna canción suene mucho más fuerte que otra '
              '(usa ReplayGain si tus archivos lo tienen).'),
          value: session.normalizeVolume,
          onChanged: session.setNormalizeVolume,
        ),
        const Divider(),
        const _Header('Letras'),
        SwitchListTile(
          title: const Text('Buscar letras en internet'),
          subtitle: const Text('Si tu servidor no tiene la letra, se busca en lrclib.net '
              '(se envía el título, artista y álbum de la canción).'),
          value: session.lyricsFromInternet,
          onChanged: (v) async {
            await session.setLyricsFromInternet(v);
            if (v) await lyrics.retryMissing();
          },
        ),
        ListTile(
          title: Text('${lyrics.withLyrics} canciones con letra'),
          subtitle: Text('${lyrics.checked} revisadas'),
          trailing: lyrics.indexing
              ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
              : TextButton(onPressed: lyrics.indexAll, child: const Text('Actualizar')),
        ),
        const Divider(),
        const _Header('Calidad por internet'),
        RadioGroup<int>(
          groupValue: session.maxBitRate,
          onChanged: (v) => session.setMaxBitRate(v ?? 0),
          child: Column(children: [
            for (final e in _rates.entries) RadioListTile<int>(value: e.key, title: Text(e.value)),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text('Lo guardado $enDevice siempre está en calidad original.',
              style: const TextStyle(fontSize: 12)),
        ),
        const Divider(),
        ListTile(
          leading: Icon(session.canDelete ? Icons.delete_sweep_outlined : Icons.delete_outline,
              color: session.canDelete ? Theme.of(context).colorScheme.primary : null),
          title: const Text('Eliminar canciones'),
          subtitle: Text(session.canDelete
              ? 'Activo: usa "Eliminar del servidor" en el menú ⋮ de una canción'
              : 'No disponible (solo admin, requiere la papelera en la laptop)'),
        ),
        if (session.canDelete)
          ListTile(
            leading: const Icon(Icons.restore_from_trash_outlined),
            title: const Text('Papelera'),
            subtitle: const Text('Recupera canciones eliminadas (se guardan 30 días)'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _push(context, const TrashPage()),
          ),
        // en la PC no hay APK: se actualiza compilando de nuevo
        if (!isDesktop) const _UpdateTile(),
        if (isDesktop)
          ListTile(
            leading: const Icon(Icons.keyboard_outlined),
            title: const Text('Atajos de teclado'),
            subtitle: const Text('F1 los muestra desde cualquier pantalla'),
            onTap: () => showShortcutsHelp(context),
          ),
        Builder(builder: (context) {
          final lib = context.watch<Library>();
          final busy = lib.stage != null;
          return ListTile(
            leading: busy
                ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2.5))
                : const Icon(Icons.refresh),
            title: const Text('Actualizar biblioteca'),
            subtitle: Text(busy
                ? '${lib.stage}${lib.loading && lib.progress > 0 ? ' ${lib.progress}' : ''}'
                : 'Si agregaste o cambiaste música en el servidor · ${lib.songs.length} canciones'),
            onTap: busy
                ? null
                : () async {
                    final msg = await lib.update(scan: session.canDelete);
                    if (context.mounted) showMsg(context, msg);
                  },
          );
        }),
        ListTile(
          leading: const Icon(Icons.logout),
          title: const Text('Cerrar sesión / cambiar de usuario'),
          subtitle: Text('Lo guardado $enDevice se conserva'),
          onTap: () async {
            await context.read<Player>().stop();
            await session.logout();
            if (context.mounted) Navigator.of(context, rootNavigator: true).popUntil((r) => r.isFirst);
          },
        ),
      ]),
    );
  }
}
