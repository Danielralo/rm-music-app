import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../platform.dart';
import '../state/botonera.dart';
import '../state/player.dart';
import 'look.dart';
import 'widgets.dart' show showMsg;

/// Colores de los botones, como una botonera de cabina.
const _padColors = [
  neonBlue,
  neonPink,
  neonCyan,
  Color(0xFFB04DFF),
  Color(0xFFFF8A00),
  Color(0xFFB6FF3D),
  Color(0xFFFF3B3B),
  Color(0xFFFFD60A),
];

/// En la PC la botonera es una pantalla propia (Ctrl+B); en el teléfono vive
/// dentro del modo sonidero.
const botoneraRouteName = '/botonera';

void openBotonera(BuildContext context) =>
    Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute(
        settings: const RouteSettings(name: botoneraRouteName),
        builder: (_) => const BotoneraPage(),
      ),
    );

const _digits = [
  LogicalKeyboardKey.digit1,
  LogicalKeyboardKey.digit2,
  LogicalKeyboardKey.digit3,
  LogicalKeyboardKey.digit4,
  LogicalKeyboardKey.digit5,
  LogicalKeyboardKey.digit6,
  LogicalKeyboardKey.digit7,
  LogicalKeyboardKey.digit8,
  LogicalKeyboardKey.digit9,
  LogicalKeyboardKey.digit0,
];
const _numpad = [
  LogicalKeyboardKey.numpad1,
  LogicalKeyboardKey.numpad2,
  LogicalKeyboardKey.numpad3,
  LogicalKeyboardKey.numpad4,
  LogicalKeyboardKey.numpad5,
  LogicalKeyboardKey.numpad6,
  LogicalKeyboardKey.numpad7,
  LogicalKeyboardKey.numpad8,
  LogicalKeyboardKey.numpad9,
  LogicalKeyboardKey.numpad0,
];

class BotoneraPage extends StatefulWidget {
  const BotoneraPage({super.key});
  @override
  State<BotoneraPage> createState() => _BotoneraPageState();
}

class _BotoneraPageState extends State<BotoneraPage> {
  final _bot = Botonera.instance;

  void _tapNumber(int n) {
    if (n < _bot.pads.length) {
      _bot.tap(_bot.pads[n], context.read<Player>()).catchError((e) {
        if (mounted) showMsg(context, '$e');
      });
    }
  }

  @override
  void dispose() {
    _bot.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: {
        // 1…9 y 0 (arriba de las letras o en el teclado numérico): los primeros diez botones
        for (var i = 0; i < 10; i++) ...{
          SingleActivator(_digits[i]): () => _tapNumber(i),
          SingleActivator(_numpad[i]): () => _tapNumber(i),
        },
        // Retroceso: calla el botón que suena
        const SingleActivator(LogicalKeyboardKey.backspace): _bot.stop,
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          appBar: AppBar(title: const Text('Botonera')),
          body: const SafeArea(child: BotoneraPanel()),
        ),
      ),
    );
  }
}

/// La cuadrícula de botones con sus controles: agregar, ordenar, renombrar y quitar.
class BotoneraPanel extends StatefulWidget {
  const BotoneraPanel({super.key});
  @override
  State<BotoneraPanel> createState() => _BotoneraPanelState();
}

class _BotoneraPanelState extends State<BotoneraPanel> {
  final _bot = Botonera.instance;
  bool _ordering = false;
  bool _adding = false;

  @override
  void initState() {
    super.initState();
    _bot.load();
  }

  Future<String?> _askName({
    required String title,
    required String initial,
    required String ok,
  }) {
    final ctrl = TextEditingController(text: initial);
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          maxLength: 30,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(labelText: 'Nombre del botón'),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text),
            child: Text(ok),
          ),
        ],
      ),
    );
  }

  Future<void> _add() async {
    if (_adding) return;
    setState(() => _adding = true);
    try {
      final f = await _bot.pickAudio();
      if (f == null || !mounted) return;
      final name = await _askName(
        title: 'Nuevo botón',
        initial: Botonera.suggestName(f),
        ok: 'Agregar',
      );
      if (name == null || !mounted) return;
      await _bot.add(f, name);
    } catch (e) {
      if (mounted) showMsg(context, '$e');
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  Future<void> _rename(Pad pad) async {
    final name = await _askName(
      title: 'Renombrar botón',
      initial: pad.name,
      ok: 'Guardar',
    );
    if (name != null) await _bot.rename(pad, name);
  }

  Future<void> _remove(Pad pad) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('¿Quitar "${pad.name}"?'),
        content: const Text(
          'Se quita el botón. El archivo original que elegiste no se borra.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Quitar'),
          ),
        ],
      ),
    );
    if (ok == true) await _bot.remove(pad);
  }

  Future<void> _menu(Pad pad, {Offset? at}) async {
    HapticFeedback.mediumImpact();
    final items = <PopupMenuEntry<String>>[
      const PopupMenuItem(
        value: 'rename',
        child: ListTile(
          leading: Icon(Icons.edit_outlined),
          title: Text('Renombrar'),
        ),
      ),
      const PopupMenuItem(
        value: 'order',
        child: ListTile(
          leading: Icon(Icons.swap_vert),
          title: Text('Cambiar el orden'),
        ),
      ),
      const PopupMenuItem(
        value: 'remove',
        child: ListTile(
          leading: Icon(Icons.delete_outline),
          title: Text('Quitar'),
        ),
      ),
    ];
    String? choice;
    if (at != null) {
      final overlay =
          Overlay.of(context).context.findRenderObject() as RenderBox;
      choice = await showMenu<String>(
        context: context,
        position: RelativeRect.fromRect(
          at & const Size(1, 1),
          Offset.zero & overlay.size,
        ),
        items: items,
      );
    } else {
      choice = await showModalBottomSheet<String>(
        context: context,
        builder: (ctx) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: Text(
                  pad.name,
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
              ListTile(
                leading: const Icon(Icons.edit_outlined),
                title: const Text('Renombrar'),
                onTap: () => Navigator.pop(ctx, 'rename'),
              ),
              ListTile(
                leading: const Icon(Icons.swap_vert),
                title: const Text('Cambiar el orden'),
                onTap: () => Navigator.pop(ctx, 'order'),
              ),
              ListTile(
                leading: const Icon(Icons.delete_outline),
                title: const Text('Quitar'),
                onTap: () => Navigator.pop(ctx, 'remove'),
              ),
            ],
          ),
        ),
      );
    }
    if (!mounted) return;
    switch (choice) {
      case 'rename':
        await _rename(pad);
      case 'order':
        setState(() => _ordering = true);
      case 'remove':
        await _remove(pad);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _bot,
      builder: (context, _) {
        final scheme = Theme.of(context).colorScheme;
        final pads = _bot.pads;
        return Column(
          children: [
            // barra de arriba: música mientras suena y ordenar
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
              child: Row(
                children: [
                  const Icon(Icons.music_note, size: 20),
                  const SizedBox(width: 8),
                  const Tooltip(message: 'Cuánto se oye la música mientras suena un botón', child: Text('Música')),
                  Expanded(
                    child: Slider(
                      value: _bot.under,
                      max: 0.8,
                      onChanged: (v) => _bot.setUnder(v),
                    ),
                  ),
                  SizedBox(
                    width: 44,
                    child: Text(
                      '${(_bot.under * 100).round()} %',
                      textAlign: TextAlign.end,
                    ),
                  ),
                  if (pads.length > 1)
                    IconButton(
                      tooltip: _ordering ? 'Listo' : 'Ordenar botones',
                      icon: Icon(_ordering ? Icons.check : Icons.swap_vert),
                      onPressed: () => setState(() => _ordering = !_ordering),
                    ),
                ],
              ),
            ),
            Expanded(
              child: !_bot.loaded
                  ? const Center(child: CircularProgressIndicator())
                  : pads.isEmpty
                  ? _Empty(onAdd: _add, adding: _adding)
                  : _ordering
                  ? ReorderableListView.builder(
                      padding: const EdgeInsets.fromLTRB(8, 4, 8, 16),
                      itemCount: pads.length,
                      onReorder: _bot.move,
                      buildDefaultDragHandles: false,
                      itemBuilder: (context, i) {
                        final pad = pads[i];
                        return ListTile(
                          key: ValueKey(pad.id),
                          leading: CircleAvatar(
                            backgroundColor: _padColors[i % _padColors.length],
                            radius: 10,
                          ),
                          title: Text(pad.name),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                tooltip: 'Renombrar',
                                icon: const Icon(Icons.edit_outlined),
                                onPressed: () => _rename(pad),
                              ),
                              IconButton(
                                tooltip: 'Quitar',
                                icon: const Icon(Icons.delete_outline),
                                onPressed: () => _remove(pad),
                              ),
                              ReorderableDragStartListener(
                                index: i,
                                child: const Padding(
                                  padding: EdgeInsets.all(8),
                                  child: Icon(Icons.drag_handle),
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    )
                  : GridView.builder(
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
                      gridDelegate:
                          const SliverGridDelegateWithMaxCrossAxisExtent(
                            maxCrossAxisExtent: 170,
                            mainAxisSpacing: 10,
                            crossAxisSpacing: 10,
                            childAspectRatio: 1.2,
                          ),
                      itemCount: pads.length + 1,
                      itemBuilder: (context, i) {
                        if (i == pads.length) {
                          return _AddTile(
                            onTap: _add,
                            adding: _adding,
                            color: scheme.outline,
                          );
                        }
                        final pad = pads[i];
                        return _PadButton(
                          pad: pad,
                          color: _padColors[i % _padColors.length],
                          number: isDesktop && i < 10
                              ? '${(i + 1) % 10}'
                              : null,
                          playing: _bot.playing == pad.id,
                          onTap: () => _bot
                              .tap(pad, context.read<Player>())
                              .catchError((e) {
                                if (context.mounted) showMsg(context, '$e');
                              }),
                          onMenu: (at) => _menu(pad, at: at),
                        );
                      },
                    ),
            ),
            if (_ordering)
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(
                  'Arrastra de la manija para cambiar el orden.',
                  style: TextStyle(fontSize: 12),
                ),
              )
            else if (pads.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(
                  isDesktop
                      ? 'Clic para que suene, otra vez para pararlo. Teclas 1 a 0 para los primeros diez. Clic derecho para opciones.'
                      : 'Toca para que suene, otra vez para pararlo. Mantén presionado para opciones.',
                  style: const TextStyle(fontSize: 12),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _PadButton extends StatelessWidget {
  final Pad pad;
  final Color color;
  final String? number;
  final bool playing;
  final VoidCallback onTap;
  final void Function(Offset? at) onMenu;
  const _PadButton({
    required this.pad,
    required this.color,
    required this.number,
    required this.playing,
    required this.onTap,
    required this.onMenu,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onSecondaryTapUp: (d) => onMenu(d.globalPosition),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: playing
                ? [color, Color.lerp(color, Colors.white, 0.25)!]
                : [
                    color.withValues(alpha: 0.28),
                    color.withValues(alpha: 0.12),
                  ],
          ),
          border: Border.all(color: color, width: playing ? 2.5 : 1.5),
          boxShadow: [
            BoxShadow(
              color: color.withValues(alpha: playing ? 0.75 : 0.25),
              blurRadius: playing ? 26 : 10,
              spreadRadius: playing ? 2 : 0,
            ),
          ],
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: () {
              HapticFeedback.lightImpact();
              onTap();
            },
            onLongPress: () => onMenu(null),
            child: Stack(
              children: [
                Center(
                  child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: Text(
                      pad.name,
                      textAlign: TextAlign.center,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: playing ? Colors.black : Colors.white,
                        fontWeight: FontWeight.w800,
                        fontSize: 15,
                        height: 1.15,
                        shadows: playing
                            ? null
                            : [Shadow(color: color, blurRadius: 10)],
                      ),
                    ),
                  ),
                ),
                if (number != null)
                  Positioned(
                    left: 8,
                    top: 6,
                    child: Text(
                      number!,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: playing ? Colors.black54 : color,
                      ),
                    ),
                  ),
                if (playing)
                  const Positioned(
                    right: 8,
                    top: 6,
                    child: Icon(
                      Icons.graphic_eq,
                      size: 16,
                      color: Colors.black87,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _AddTile extends StatelessWidget {
  final VoidCallback onTap;
  final bool adding;
  final Color color;
  const _AddTile({
    required this.onTap,
    required this.adding,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: adding ? null : onTap,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: color, width: 1.5),
        ),
        child: Center(
          child: adding
              ? const SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(strokeWidth: 2.5),
                )
              : const Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.add, size: 30),
                    Text('Agregar audio', style: TextStyle(fontSize: 12)),
                  ],
                ),
        ),
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  final VoidCallback onAdd;
  final bool adding;
  const _Empty({required this.onAdd, required this.adding});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.campaign_outlined,
              size: 56,
              color: Theme.of(context).colorScheme.primary,
            ),
            const SizedBox(height: 12),
            const Text(
              'Arma tu botonera: elige audios (frases, efectos) y suenan encima de la música, '
              'que baja mientras tanto.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: adding ? null : onAdd,
              icon: adding
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.add),
              label: const Text('Agregar el primer audio'),
            ),
          ],
        ),
      ),
    );
  }
}
