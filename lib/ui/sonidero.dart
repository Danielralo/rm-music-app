import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../state/botonera.dart';
import '../state/player.dart';
import '../state/system.dart';
import 'botonera.dart';

void openSonidero(BuildContext context) =>
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SonideroPage()));

/// Modo sonidero: hablas y tu voz sale por el carro/bocina mientras la música
/// baja; sueltas y la música regresa. También un fader para la música.
class SonideroPage extends StatefulWidget {
  const SonideroPage({super.key});
  @override
  State<SonideroPage> createState() => _SonideroPageState();
}

class _SonideroPageState extends State<SonideroPage> {
  late final Player _player = context.read<Player>();
  StreamSubscription<bool>? _ready;
  bool _micReady = false;
  bool _talking = false; // micrófono abierto ahora
  bool _locked = false; // abierto sin tener que mantener presionado
  double _before = 1; // nivel de la música antes de hablar
  int _view = 0; // 0 = micrófono, 1 = botonera

  // ajustes (se guardan)
  double _gain = 2.5;
  bool _echo = true;
  double _underVoice = 0.25; // cuánto se oye la música mientras hablas

  @override
  void initState() {
    super.initState();
    WakelockPlus.enable(); // Android no deja usar el micro con la pantalla apagada
    _ready = SystemBridge.sonideroReady.listen((ok) {
      if (!mounted) return;
      setState(() => _micReady = ok);
      if (ok) {
        _apply();
      } else {
        _msg('Sin permiso del micrófono no puedo sacar tu voz');
      }
    });
    _load();
  }

  Future<void> _load() async {
    final p = await SharedPreferences.getInstance();
    _gain = p.getDouble('son_gain') ?? _gain;
    _echo = p.getBool('son_echo') ?? _echo;
    _underVoice = p.getDouble('son_under') ?? _underVoice;
    final ok = await SystemBridge.sonidero(true);
    if (!mounted) return;
    setState(() => _micReady = ok);
    if (ok) _apply();
  }

  Future<void> _save() async {
    final p = await SharedPreferences.getInstance();
    await p.setDouble('son_gain', _gain);
    await p.setBool('son_echo', _echo);
    await p.setDouble('son_under', _underVoice);
  }

  void _apply() => SystemBridge.sonideroSet(open: _talking, gain: _gain, echo: _echo);

  void _msg(String m) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  void _talk(bool on) {
    if (on == _talking) return;
    if (on && !_micReady) {
      _msg('Dale permiso al micrófono para hablar');
      SystemBridge.sonidero(true);
      return;
    }
    HapticFeedback.mediumImpact();
    setState(() => _talking = on);
    if (on) {
      _before = _player.duckLevel.value;
      // baja rápido para que se te escuche desde la primera palabra
      _player.fadeMusicTo(_underVoice.clamp(0, _before), over: const Duration(milliseconds: 350));
    } else {
      // regresa con calma, como sonidero
      _player.fadeMusicTo(_before, over: const Duration(milliseconds: 1400));
    }
    SystemBridge.sonideroSet(open: on);
  }

  @override
  void dispose() {
    _ready?.cancel();
    SystemBridge.sonideroSet(open: false);
    SystemBridge.sonidero(false);
    Botonera.instance.stop();
    _player.fadeMusicTo(1, over: const Duration(milliseconds: 800));
    WakelockPlus.disable();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final player = context.watch<Player>();
    final song = player.current;
    return Scaffold(
      appBar: AppBar(title: const Text('Modo sonidero')),
      body: SafeArea(
        child: Column(children: [
          // canción y controles
          ListTile(
            leading: const Icon(Icons.graphic_eq),
            title: Text(song?.title ?? 'Sin música', maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(song?.artist ?? '', maxLines: 1, overflow: TextOverflow.ellipsis),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              IconButton(onPressed: player.previous, icon: const Icon(Icons.skip_previous_rounded)),
              IconButton.filledTonal(
                onPressed: player.togglePlay,
                icon: Icon(player.playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
              ),
              IconButton(onPressed: player.next, icon: const Icon(Icons.skip_next_rounded)),
            ]),
          ),
          const Divider(height: 1),
          // micrófono o botonera (tus audios encima de la música)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 2),
            child: SegmentedButton<int>(
              segments: const [
                ButtonSegment(value: 0, icon: Icon(Icons.mic_none), label: Text('Micrófono')),
                ButtonSegment(value: 1, icon: Icon(Icons.campaign_outlined), label: Text('Botonera')),
              ],
              selected: {_view},
              showSelectedIcon: false,
              onSelectionChanged: (v) => setState(() => _view = v.first),
            ),
          ),
          if (_view == 1) const Expanded(child: BotoneraPanel()) else ...[
          Expanded(
            child: Row(children: [
              // fader de la música
              SizedBox(
                width: 96,
                child: ValueListenableBuilder<double>(
                  valueListenable: player.duckLevel,
                  builder: (context, v, _) => Column(children: [
                    const SizedBox(height: 12),
                    const Text('MÚSICA', style: TextStyle(fontWeight: FontWeight.bold, letterSpacing: 1.2)),
                    Text('${(v * 100).round()} %'),
                    Expanded(
                      child: RotatedBox(
                        quarterTurns: 3,
                        child: SliderTheme(
                          data: SliderTheme.of(context).copyWith(trackHeight: 22),
                          child: Slider(
                            value: v,
                            onChanged: (x) => player.fadeMusicTo(x, over: Duration.zero),
                          ),
                        ),
                      ),
                    ),
                  ]),
                ),
              ),
              // botones rápidos + micrófono
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(4, 12, 16, 12),
                  child: Column(children: [
                    Row(children: [
                      Expanded(child: _Quick('Callar', Icons.volume_off, () => player.fadeMusicTo(0, over: const Duration(milliseconds: 700)))),
                      const SizedBox(width: 8),
                      Expanded(child: _Quick('Bajar', Icons.volume_down, () => player.fadeMusicTo(_underVoice, over: const Duration(milliseconds: 900)))),
                      const SizedBox(width: 8),
                      Expanded(child: _Quick('Regresar', Icons.volume_up, () => player.fadeMusicTo(1, over: const Duration(milliseconds: 1600)))),
                    ]),
                    const Spacer(),
                    // botón grande: mantén para hablar
                    GestureDetector(
                      onTapDown: (_) {
                        if (!_locked) _talk(true);
                      },
                      onTapUp: (_) {
                        if (!_locked) _talk(false);
                      },
                      onTapCancel: () {
                        if (!_locked) _talk(false);
                      },
                      child: ValueListenableBuilder<double>(
                        valueListenable: SystemBridge.micLevel,
                        builder: (context, lvl, _) {
                          final glow = _talking ? (lvl * 4).clamp(0.0, 1.0) : 0.0;
                          return AnimatedContainer(
                            duration: const Duration(milliseconds: 90),
                            width: 190,
                            height: 190,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: _talking ? scheme.error : scheme.primaryContainer,
                              boxShadow: [
                                BoxShadow(
                                  color: (_talking ? scheme.error : scheme.primary).withValues(alpha: 0.25 + 0.5 * glow),
                                  blurRadius: 12 + 40 * glow,
                                  spreadRadius: 2 + 18 * glow,
                                ),
                              ],
                            ),
                            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                              Icon(_talking ? Icons.mic : Icons.mic_none, size: 72,
                                  color: _talking ? scheme.onError : scheme.onPrimaryContainer),
                              Text(_talking ? 'AL AIRE' : 'Mantén\npara hablar',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      color: _talking ? scheme.onError : scheme.onPrimaryContainer)),
                            ]),
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 8),
                    FilterChip(
                      avatar: const Icon(Icons.lock_outline, size: 18),
                      label: Text(_locked ? 'Micrófono fijo (toca para cerrar)' : 'Dejar el micrófono abierto'),
                      selected: _locked,
                      onSelected: (v) {
                        setState(() => _locked = v);
                        _talk(v);
                      },
                    ),
                    const Spacer(),
                  ]),
                ),
              ),
            ]),
          ),
          const Divider(height: 1),
          // ajustes
          _SliderRow(
            icon: Icons.record_voice_over,
            label: 'Tu voz',
            value: _gain,
            min: 0.5,
            max: 8,
            text: '${(_gain * 100 / 2.5).round()} %',
            onChanged: (v) {
              setState(() => _gain = v);
              SystemBridge.sonideroSet(gain: v);
            },
            onEnd: (_) => _save(),
          ),
          _SliderRow(
            icon: Icons.music_note,
            label: 'Música al hablar',
            value: _underVoice,
            min: 0,
            max: 0.8,
            text: '${(_underVoice * 100).round()} %',
            onChanged: (v) => setState(() => _underVoice = v),
            onEnd: (_) => _save(),
          ),
          SwitchListTile(
            dense: true,
            secondary: const Icon(Icons.surround_sound_outlined),
            title: const Text('Eco de sonidero'),
            value: _echo,
            onChanged: (v) {
              setState(() => _echo = v);
              SystemBridge.sonideroSet(echo: v);
              _save();
            },
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(
              'Habla pegado al teléfono. Si se oye un chillido, baja "Tu voz" o el volumen del carro. '
              'La voz llega un poquito después por el Bluetooth.',
              style: TextStyle(fontSize: 12),
            ),
          ),
          ],
        ]),
      ),
    );
  }
}

class _Quick extends StatelessWidget {
  final String label;
  final IconData icon;
  final VoidCallback onTap;
  const _Quick(this.label, this.icon, this.onTap);
  @override
  Widget build(BuildContext context) => FilledButton.tonal(
        style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 14)),
        onPressed: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: Column(children: [Icon(icon), Text(label, style: const TextStyle(fontSize: 12))]),
      );
}

class _SliderRow extends StatelessWidget {
  final IconData icon;
  final String label, text;
  final double value, min, max;
  final ValueChanged<double> onChanged, onEnd;
  const _SliderRow({
    required this.icon,
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.text,
    required this.onChanged,
    required this.onEnd,
  });
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(left: 16, right: 8),
        child: Row(children: [
          Icon(icon, size: 20),
          const SizedBox(width: 8),
          SizedBox(width: 118, child: Text(label)),
          Expanded(
            child: Slider(value: value.clamp(min, max), min: min, max: max, onChanged: onChanged, onChangeEnd: onEnd),
          ),
          SizedBox(width: 44, child: Text(text, textAlign: TextAlign.end)),
        ]),
      );
}
