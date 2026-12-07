import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:kissenpost_core/kissenpost_core.dart';

import 'app/app_state.dart';
import 'app/backup.dart';
import 'app/sync.dart';
import 'app/vault.dart';
import 'design/theme.dart';
import 'design/tokens.dart';
import 'features/home_page.dart';
import 'features/lock_page.dart';
import 'features/onboarding/join_page.dart';
import 'features/onboarding/welcome_page.dart';

/// Vorgabe für die Adresse des Relays, beim Bauen gesetzt: --dart-define=RELAY_URL=https://relay.example.de
const kDefaultRelay = String.fromEnvironment('RELAY_URL');

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const Boot());
}

/// Öffnet den verschlüsselten Speicher. Der Schlüssel dazu liegt im Schlüsselspeicher des Geräts.
typedef VaultOpener = Core? Function({required bool create});

Future<(Core, VaultOpener, Restorer)> openCore() async {
  final dir = await KpPlatform.dataDir();
  final core = NativeCore.open();
  final file = File('$dir/kissenpost.kps');
  var key = await KpPlatform.loadKey();
  if (key == null) {
    if (file.existsSync()) {
      // Daten ohne Schlüssel sind nicht lesbar. Nicht stillschweigend überschreiben.
      throw const CoreException('key_lost');
    }
    key = core.call({'cmd': 'new_key'}) as String;
    await KpPlatform.saveKey(key);
  }
  final platform = Platform.isIOS ? 'ios' : 'android';
  core.call({'cmd': 'open', 'path': file.path, 'key': key, 'platform': platform});
  // Zweiter Speicher für den Bereich der Vertrauten: eigene Datei, eigene Identität.
  final vaultFile = File('$dir/kissenpost_vault.kps');
  final vault = SlotCore(core, 'vault');
  Core? openVault({required bool create}) {
    try {
      // Schon offen: nicht erneut öffnen
      vault.call({'cmd': 'view'});
      return vault;
    } on CoreException {
      if (!create && !vaultFile.existsSync()) return null;
    }
    try {
      vault.call({'cmd': 'open', 'path': vaultFile.path, 'key': key, 'platform': platform});
    } on CoreException {
      // Nicht lesbar (z. B. nach dem Zurücksetzen des Geräts übrig geblieben): Der Bereich ist dann
      // verloren und wird neu angelegt oder neu betreten. Der Pflegekreis ist davon nicht betroffen.
      if (vaultFile.existsSync()) vaultFile.deleteSync();
      if (!create) return null;
      vault.call({'cmd': 'open', 'path': vaultFile.path, 'key': key, 'platform': platform});
    }
    return vault;
  }

  // Sicherung einspielen: erst der Pflegekreis (prüft die Wörter), dann der Bereich der Vertrauten.
  void restore(Uint8List data, String words) {
    final backup = readBackup(data);
    core.call({'cmd': 'restore', 'path': file.path, 'key': key, 'platform': platform, 'data': backup.main, 'words': words});
    final second = backup.vault;
    if (second != null) {
      try {
        vault.call({'cmd': 'restore', 'path': vaultFile.path, 'key': key, 'platform': platform, 'data': second, 'words': words});
      } on CoreException {
        // Der Bereich lässt sich neu anlegen oder neu betreten. Der Pflegekreis ist eingespielt.
      }
    }
  }

  return (core, openVault, restore);
}

class Boot extends StatefulWidget {
  const Boot({super.key});

  @override
  State<Boot> createState() => _BootState();
}

class _BootState extends State<Boot> {
  AppState? _state;
  VaultOpener? _vault;
  String? _error;

  @override
  void initState() {
    super.initState();
    _open();
  }

  Future<void> _open() async {
    try {
      final (core, vault, restore) = await openCore();
      if (!mounted) return;
      setState(() {
        _vault = vault;
        _state = AppState(core)..restore = restore;
        _error = null;
      });
    } on CoreException catch (e) {
      if (mounted) setState(() => _error = e.code);
    } on Exception {
      if (mounted) setState(() => _error = 'start');
    }
  }

  Future<void> _reset() async {
    try {
      final dir = await KpPlatform.dataDir();
      final file = File('$dir/kissenpost.kps');
      if (file.existsSync()) file.deleteSync();
      final vault = File('$dir/kissenpost_vault.kps');
      if (vault.existsSync()) vault.deleteSync();
      await KpPlatform.deleteKey();
    } on Exception {
      // Beim nächsten Versuch erscheint die Meldung erneut
    }
    await _open();
  }

  @override
  Widget build(BuildContext context) {
    final state = _state;
    if (state != null) return KissenpostApp(state: state, openVault: _vault);
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildTheme(kpNacht),
      home: Scaffold(
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: _error == null
                ? const Center(child: CircularProgressIndicator())
                : Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Text('Kissenpost kann den Speicher nicht öffnen', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 12),
                      Text(
                        'Die Daten auf diesem Gerät lassen sich nicht entschlüsseln (Fehler: $_error). '
                        'Du kannst es erneut versuchen oder dieses Gerät zurücksetzen. '
                        'Beim Zurücksetzen gehen die Daten auf diesem Gerät verloren.',
                        style: const TextStyle(fontSize: 17, height: 1.4),
                      ),
                      const SizedBox(height: 24),
                      FilledButton(onPressed: _open, child: const Text('Erneut versuchen')),
                      const SizedBox(height: 12),
                      OutlinedButton(onPressed: _reset, child: const Text('Gerät zurücksetzen')),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}

class KissenpostApp extends StatefulWidget {
  const KissenpostApp({super.key, required this.state, this.sync = true, this.openVault});

  final AppState state;

  /// Öffnet den Speicher für den Bereich der Vertrauten. Ohne ihn gibt es den Bereich nicht (Tests).
  final VaultOpener? openVault;

  /// In Tests aus: kein Netzwerk.
  final bool sync;

  @override
  State<KissenpostApp> createState() => _KissenpostAppState();
}

class _KissenpostAppState extends State<KissenpostApp> with WidgetsBindingObserver {
  SyncService? _sync;
  SyncService? _vaultSync;
  VaultService? _vaultService;
  bool _active = true;
  bool _pushAsked = false;
  final _nav = GlobalKey<NavigatorState>();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.sync) {
      _sync = SyncService(widget.state)..start();
      widget.state.addListener(_registerPush);
      _registerPush();
      KpPlatform.clearNotifications();
    }
    final openVault = widget.openVault;
    if (openVault != null) {
      // Erst anlegen, dann melden lassen: der Dienst öffnet einen vorhandenen Speicher sofort
      final service = VaultService(widget.state, openVault);
      _vaultService = service;
      service.onChange = _vaultChanged;
      _vaultChanged(widget.state.vault);
    }
  }

  void _vaultChanged(AppState? vault) {
    _vaultSync?.dispose();
    _vaultSync = null;
    if (vault != null && widget.sync) {
      _vaultSync = SyncService(vault);
      if (_active) _vaultSync!.start();
    }
  }

  /// Sobald das Gerät in einem Kreis ist: Mitteilungen erlauben lassen und das Push-Token dem
  /// Relay melden. Das Token verrät keine Inhalte, es dient nur zum Wecken des Geräts.
  Future<void> _registerPush() async {
    final state = widget.state;
    if (_pushAsked || !state.inCircle || state.removed) return;
    _pushAsked = true;
    final token = await KpPlatform.pushRegister();
    if (!mounted) return;
    try {
      state.core.call({'cmd': 'set_push_token', 'token': token});
      state.core.call({'cmd': 'set_local', 'key': 'push', 'value': token == null ? 'off' : 'on'});
    } on CoreException {
      return;
    }
    state.reload();
    _sync?.kick();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState lifecycle) {
    // Im Hintergrund kein Abgleich: spart Akku. Beim Zurückkommen sofort Neues holen.
    if (lifecycle == AppLifecycleState.resumed) {
      _active = true;
      _sync?.start();
      _vaultSync?.start();
      if (_sync != null) {
        KpPlatform.clearNotifications();
        // Nach einem "Nein" oder ohne Netz beim nächsten Öffnen erneut versuchen
        if (widget.state.local['push'] != 'on') _pushAsked = false;
        _registerPush();
      }
    } else if (lifecycle == AppLifecycleState.paused) {
      _active = false;
      _sync?.stop();
      _vaultSync?.stop();
      // Beim Verlassen sperren. Unterseiten schließen, damit nach dem Entsperren nichts offen liegt.
      if (widget.state.lockEnabled) {
        _nav.currentState?.popUntil((r) => r.isFirst);
        widget.state.lockNow();
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.state.removeListener(_registerPush);
    _sync?.dispose();
    _vaultSync?.dispose();
    _vaultService?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    return AppScope(
      state: state,
      child: ListenableBuilder(
        listenable: state,
        builder: (context, _) => MaterialApp(
          title: 'Kissenpost',
          navigatorKey: _nav,
          debugShowCheckedModeBanner: false,
          locale: const Locale('de'),
          supportedLocales: const [Locale('de')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: buildTheme(kpThemes[state.theme]!),
          builder: (context, child) {
            final mq = MediaQuery.of(context);
            // Animationen: bei der gepflegten Person standardmäßig aus, Systemeinstellung gilt immer.
            final reduce = mq.disableAnimations || (state.role == Role.patient && state.reduceMotion);
            return MediaQuery(
              data: mq.copyWith(
                textScaler: TextScaler.linear(mq.textScaler.scale(1) * kpTextScales[state.scale]),
                disableAnimations: reduce,
              ),
              child: child!,
            );
          },
          home: const _Root(),
        ),
      ),
    );
  }
}

/// Wählt die Seite nach dem Zustand: Einrichtung, Warten auf Beitritt oder der Kreis.
class _Root extends StatelessWidget {
  const _Root();

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    if (state.locked) return const LockPage();
    if (state.inCircle) return const HomePage();
    if (state.join != null) return const JoinPage();
    return const WelcomePage();
  }
}
