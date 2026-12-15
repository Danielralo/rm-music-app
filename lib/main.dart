import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import 'platform.dart';
import 'state/downloads.dart';
import 'state/library.dart';
import 'state/lyrics.dart';
import 'state/player.dart';
import 'state/session.dart';
import 'state/system.dart';
import 'state/together.dart';
import 'state/updater.dart';
import 'ui/backdrop.dart';
import 'ui/desktop.dart';
import 'ui/pages.dart';
import 'ui/look.dart';
import 'ui/player_ui.dart';
import 'ui/widgets.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (!isDesktop) SystemBridge.init(); // volumen, Bluetooth y voz: solo Android
  final session = Session();
  await session.load();
  final downloads = Downloads(session);
  await downloads.load();
  final library = Library(session);
  final lyrics = Lyrics(session, library);
  await Future.wait([library.load(), lyrics.load()]);
  final player = await Player.create(session, downloads);
  final together = Together(session, library);
  final updater = Updater(session);

  runApp(MultiProvider(
    providers: [
      ChangeNotifierProvider.value(value: session),
      ChangeNotifierProvider.value(value: downloads),
      ChangeNotifierProvider.value(value: library),
      ChangeNotifierProvider.value(value: lyrics),
      ChangeNotifierProvider.value(value: player),
      ChangeNotifierProvider.value(value: together),
      ChangeNotifierProvider.value(value: updater),
    ],
    child: const MusicaCasaApp(),
  ));
}

class MusicaCasaApp extends StatelessWidget {
  const MusicaCasaApp({super.key});

  // Noche azul eléctrico con neón rosa, en el teléfono y en la PC (ver ui/look.dart).
  ThemeData _theme() {
    final scheme = neonScheme();
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: scheme.surface,
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: scheme.surfaceContainer,
        indicatorColor: scheme.secondaryContainer, // pestaña activa en lavanda
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: scheme.surface,
        surfaceTintColor: Colors.transparent,
        titleTextStyle: TextStyle(
            fontSize: 26, fontWeight: FontWeight.w700, color: scheme.onSurface, letterSpacing: -0.3),
      ),
      listTileTheme: ListTileThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      cardTheme: CardThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: scheme.primary,
        thumbColor: scheme.tertiary,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final loggedIn = context.select<Session, bool>((s) => s.loggedIn);
    return MaterialApp(
      title: 'RM Music',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.dark,
      theme: _theme(),
      darkTheme: _theme(),
      // en la PC: menú a la izquierda, reproductor abajo y atajos de teclado
      navigatorKey: isDesktop ? rootNavigatorKey : null,
      navigatorObservers: isDesktop ? [desktopRoutes] : const [],
      builder: isDesktop ? (context, child) => DesktopKeys(child: child!) : null,
      home: loggedIn ? (isDesktop ? DesktopShell() : const Shell()) : const LoginPage(),
    );
  }
}

// =====================================================================
// LOGIN
// =====================================================================
class LoginPage extends StatefulWidget {
  const LoginPage({super.key});
  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  late final _url = TextEditingController(text: context.read<Session>().lastUrl);
  late final _user = TextEditingController(text: context.read<Session>().lastUser);
  final _pass = TextEditingController();
  bool _loading = false;
  bool _hide = true;
  String? _error;

  Future<void> _login() async {
    if (_url.text.trim().isEmpty || _user.text.trim().isEmpty) {
      setState(() => _error = 'Escribe la dirección del servidor y tu usuario');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await context.read<Session>().login(_url.text, _user.text.trim(), _pass.text);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: AutofillGroup(
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  const CoverBanner(height: 260, subtitle: 'Tu música, en casa'),
                  const SizedBox(height: 4),
                  Text('Conéctate a tu servidor Navidrome', textAlign: TextAlign.center,
                      style: TextStyle(color: scheme.onSurfaceVariant)),
                  const SizedBox(height: 32),
                  TextField(
                    controller: _url,
                    keyboardType: TextInputType.url,
                    autocorrect: false,
                    decoration: const InputDecoration(
                      labelText: 'Servidor',
                      hintText: 'http://100.x.x.x:4533',
                      helperText: 'IP o nombre de Tailscale y puerto de Navidrome',
                      prefixIcon: Icon(Icons.dns_outlined),
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: _user,
                    autocorrect: false,
                    autofillHints: const [AutofillHints.username],
                    decoration: const InputDecoration(
                      labelText: 'Usuario',
                      prefixIcon: Icon(Icons.person_outline),
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: _pass,
                    obscureText: _hide,
                    autofillHints: const [AutofillHints.password],
                    onSubmitted: (_) => _login(),
                    decoration: InputDecoration(
                      labelText: 'Contraseña',
                      prefixIcon: const Icon(Icons.lock_outline),
                      border: const OutlineInputBorder(),
                      suffixIcon: IconButton(
                        icon: Icon(_hide ? Icons.visibility : Icons.visibility_off),
                        onPressed: () => setState(() => _hide = !_hide),
                      ),
                    ),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 16),
                    Text(_error!, style: TextStyle(color: scheme.error)),
                  ],
                  const SizedBox(height: 24),
                  FilledButton(
                    onPressed: _loading ? null : _login,
                    style: FilledButton.styleFrom(padding: const EdgeInsets.all(16)),
                    child: _loading
                        ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Text('Entrar'),
                  ),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// =====================================================================
// SHELL: pestañas + mini reproductor
// =====================================================================
class Shell extends StatefulWidget {
  const Shell({super.key});
  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> with WidgetsBindingObserver {
  int _tab = 0;
  final _navKeys = List.generate(4, (_) => GlobalKey<NavigatorState>());
  static const _roots = [SongsPage(), LikesPage(), PlaylistsPage(), SearchPage()];
  StreamSubscription<BtEvent>? _btSub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // al conectarse el Bluetooth del carro, abrir el modo carro
    _btSub = SystemBridge.bluetooth.listen((e) {
      if (e.connected) _maybeCarMode([e.name]);
    });
    // y si la app se abre ya conectada al carro
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        _maybeCarMode(await SystemBridge.btDevices());
      } catch (_) {}
      // ¿hay versión nueva en la laptop? (y si soy admin, publicar la mía)
      if (mounted) await _offerUpdate();
    });
  }

  // La música mantiene viva la app: al volver a ella también se revisa si hay
  // versión nueva (como mucho cada 10 minutos, y sin repetir el aviso).
  DateTime _lastUpdateCheck = DateTime(2000);
  bool _offering = false;

  Future<void> _offerUpdate() async {
    if (_offering) return;
    _offering = true;
    _lastUpdateCheck = DateTime.now();
    try {
      await offerUpdate(context);
    } finally {
      _offering = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted &&
        DateTime.now().difference(_lastUpdateCheck) > const Duration(minutes: 10)) {
      _offerUpdate();
    }
  }

  void _maybeCarMode(List<String> names) {
    if (!mounted || CarModePage.isOpen) return;
    final cars = context.read<Session>().carDevices;
    if (names.any(cars.contains)) openCarMode(context);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _btSub?.cancel();
    super.dispose();
  }

  Future<void> _confirmExit() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        icon: const Icon(Icons.exit_to_app_rounded, size: 36),
        title: const Text('¿Salir de RM Music?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Salir')),
        ],
      ),
    );
    // cierra la pantalla; la música sigue en el servicio de audio
    if (ok == true) await SystemNavigator.pop();
  }

  void _select(int i) {
    if (i == _tab) {
      // tocar de nuevo la pestaña vuelve a su inicio
      _navKeys[i].currentState?.popUntil((r) => r.isFirst);
    } else {
      setState(() => _tab = i);
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final nav = _navKeys[_tab].currentState;
        if (nav != null && nav.canPop()) {
          nav.pop();
        } else if (_tab != 0) {
          setState(() => _tab = 0);
        } else {
          // preguntar antes de salir, como RM Movies
          await _confirmExit();
        }
      },
      child: Scaffold(
        // cada pantalla de las pestañas lleva de fondo la portada de lo que suena
        body: CoverBackdropScope(
          child: IndexedStack(
            index: _tab,
            children: [
              for (var i = 0; i < 4; i++)
                Navigator(
                  key: _navKeys[i],
                  onGenerateRoute: (_) => MaterialPageRoute(builder: (_) => _roots[i]),
                ),
            ],
          ),
        ),
        bottomNavigationBar: Column(mainAxisSize: MainAxisSize.min, children: [
          const MiniPlayer(),
          const NeonLine(),
          NavigationBar(
            selectedIndex: _tab,
            onDestinationSelected: _select,
            destinations: const [
              NavigationDestination(icon: Icon(Icons.music_note_outlined), selectedIcon: Icon(Icons.music_note), label: 'Canciones'),
              NavigationDestination(icon: Icon(Icons.favorite_border), selectedIcon: Icon(Icons.favorite), label: 'Me gusta'),
              NavigationDestination(icon: Icon(Icons.queue_music_outlined), selectedIcon: Icon(Icons.queue_music), label: 'Playlists'),
              NavigationDestination(icon: Icon(Icons.search), label: 'Buscar'),
            ],
          ),
        ]),
      ),
    );
  }
}
