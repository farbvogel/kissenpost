import 'dart:io';

import 'package:flutter/material.dart';
import 'package:kissenpost_core/kissenpost_core.dart';

import '../../app/app_state.dart';
import '../../design/theme.dart';
import '../../design/widgets.dart';
import '../circle/circle_page.dart' show confirm;
import '../onboarding/welcome_page.dart';
import 'backup_page.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final _name = TextEditingController();
  bool _loaded = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_loaded) {
      _name.text = AppScope.of(context).myName;
      _loaded = true;
    }
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final c = context.kp;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const KpCard(title: 'Darstellung', icon: Icons.palette_outlined, child: AppearanceControls()),
        const SizedBox(height: 16),
        KpCard(
          title: 'Dein Name',
          icon: Icons.badge_outlined,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              KpField(controller: _name, label: 'Name im Kreis'),
              const SizedBox(height: 10),
              OutlinedButton(
                onPressed: () {
                  final name = _name.text.trim();
                  if (name.isEmpty || name.length > 80) return;
                  s.submit([
                    {'k': 'patch', 'c': 'members', 'i': s.deviceId, 'v': {'name': name}},
                  ]);
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Gespeichert')));
                },
                child: const Text('Speichern'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        KpCard(
          title: 'Verbindung',
          icon: Icons.cloud_outlined,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(s.relay ?? '', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              Text(
                s.offline
                    ? 'Gerade keine Verbindung. Änderungen bleiben auf dem Gerät und gehen später raus.'
                    : s.pending > 0
                        ? 'Verbunden. ${s.pending} Änderungen werden gesendet.'
                        : 'Verbunden. Alles ist abgeglichen.',
                style: TextStyle(fontSize: 16, color: c.ink2, height: 1.3),
              ),
              const SizedBox(height: 6),
              Text(
                'Inhalte sind Ende zu Ende verschlüsselt. Der Schlüssel wechselt mindestens alle 24 Stunden.',
                style: TextStyle(fontSize: 16, color: c.ink2, height: 1.3),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        const KpCard(title: 'App-Sperre', icon: Icons.lock_outline, child: _LockSettings()),
        const SizedBox(height: 16),
        KpCard(
          title: 'Mitteilungen',
          icon: Icons.notifications_outlined,
          child: Text(
            s.local['push'] == 'on'
                ? 'Eingeschaltet. Dieses Gerät meldet sich bei Notrufen und Neuem, auch wenn die App zu ist. '
                    'In der Mitteilung steht nie, worum es geht.'
                : 'Ausgeschaltet oder noch nicht eingerichtet. Ohne Mitteilungen siehst du Notrufe nur, wenn die App offen ist. '
                    'Bitte erlaube Mitteilungen für Kissenpost in den Einstellungen des Handys.',
            style: TextStyle(fontSize: 16, color: c.ink2, height: 1.3),
          ),
        ),
        const SizedBox(height: 16),
        KpCard(
          title: 'Sicherung',
          icon: Icons.save_alt_outlined,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Verschlüsselte Datei mit allem auf diesem Gerät. Damit ziehst du auf ein neues Handy um.',
                style: TextStyle(fontSize: 16, color: c.ink2, height: 1.3),
              ),
              const SizedBox(height: 10),
              OutlinedButton(
                onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const BackupPage())),
                child: const Text('Sicherung erstellen'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        KpCard(
          title: 'Dieses Gerät',
          icon: Icons.phonelink_erase_outlined,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                s.isAdmin
                    ? 'Zurücksetzen löscht alle Daten auf diesem Gerät. Weil du den Kreis verwaltest, verlieren die anderen damit ihre Verbindung zu dir.'
                    : 'Zurücksetzen löscht alle Daten auf diesem Gerät.',
                style: TextStyle(fontSize: 16, color: c.ink2, height: 1.3),
              ),
              const SizedBox(height: 10),
              OutlinedButton(
                onPressed: () async {
                  final ok = await confirm(
                    context,
                    title: 'Gerät zurücksetzen?',
                    text: 'Alle Daten und Schlüssel auf diesem Gerät werden gelöscht. Das lässt sich nicht rückgängig machen.',
                    action: 'Alles löschen',
                  );
                  if (!ok) return;
                  try {
                    s.wipeVault();
                    s.core.call({'cmd': 'wipe'});
                    await KpPlatform.deleteKey();
                  } on Exception {
                    // Auch bei Fehlern beenden: beim nächsten Start wird neu geprüft
                  }
                  exit(0);
                },
                child: const Text('Gerät zurücksetzen'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _LockSettings extends StatefulWidget {
  const _LockSettings();

  @override
  State<_LockSettings> createState() => _LockSettingsState();
}

class _LockSettingsState extends State<_LockSettings> {
  final _old = TextEditingController();
  final _new = TextEditingController();
  final _repeat = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _old.dispose();
    _new.dispose();
    _repeat.dispose();
    super.dispose();
  }

  void _done(String message) {
    _old.clear();
    _new.clear();
    _repeat.clear();
    setState(() => _error = null);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  void _save(AppState s) {
    final pin = _new.text.trim();
    if (!RegExp(r'^\d{4,8}$').hasMatch(pin)) {
      setState(() => _error = 'Die PIN besteht aus 4 bis 8 Ziffern.');
      return;
    }
    if (pin != _repeat.text.trim()) {
      setState(() => _error = 'Die beiden Eingaben sind verschieden.');
      return;
    }
    try {
      s.setPin(s.lockEnabled ? _old.text.trim() : null, pin);
      _done('App-Sperre ist eingeschaltet');
    } on CoreException {
      s.reload();
      setState(() => _error = 'Die bisherige PIN stimmt nicht.');
    }
  }

  void _remove(AppState s) {
    try {
      s.clearPin(_old.text.trim());
      _done('App-Sperre ist ausgeschaltet');
    } on CoreException {
      s.reload();
      setState(() => _error = 'Die bisherige PIN stimmt nicht.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final c = context.kp;
    final on = s.lockEnabled;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          on
              ? 'Eingeschaltet. Kissenpost fragt nach der PIN, sobald du die App verlassen hast.'
              : 'Mit einer PIN kann niemand die App öffnen, der dein entsperrtes Handy in die Hand bekommt. '
                  'Der Notruf bleibt auch gesperrt erreichbar.',
          style: TextStyle(fontSize: 16, color: c.ink2, height: 1.3),
        ),
        const SizedBox(height: 6),
        Text(
          'Merke dir die PIN gut. Ohne sie hilft nur „Gerät zurücksetzen“, dabei gehen die Daten auf diesem Gerät verloren.',
          style: TextStyle(fontSize: 16, color: c.ink2, height: 1.3),
        ),
        const SizedBox(height: 12),
        if (on) ...[
          KpField(controller: _old, label: 'Bisherige PIN', pin: true),
          const SizedBox(height: 6),
        ],
        KpField(controller: _new, label: on ? 'Neue PIN' : 'PIN (4 bis 8 Ziffern)', pin: true),
        const SizedBox(height: 6),
        KpField(controller: _repeat, label: 'PIN wiederholen', pin: true),
        if (_error != null) ...[
          const SizedBox(height: 6),
          Semantics(liveRegion: true, child: Text(_error!, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700))),
        ],
        const SizedBox(height: 10),
        FilledButton(onPressed: () => _save(s), child: Text(on ? 'PIN ändern' : 'Sperre einschalten')),
        if (on) ...[
          const SizedBox(height: 10),
          OutlinedButton(onPressed: () => _remove(s), child: const Text('Sperre ausschalten')),
          const SizedBox(height: 10),
          KpChoice(
            selected: s.biometricOn,
            onTap: () async {
              if (s.biometricOn) {
                s.setLocal('bio', false);
                return;
              }
              final messenger = ScaffoldMessenger.of(context);
              if (!await KpPlatform.biometricAvailable()) {
                messenger.showSnackBar(const SnackBar(content: Text('Auf diesem Gerät ist kein Fingerabdruck und kein Gesicht eingerichtet.')));
                return;
              }
              // Einmal bestätigen, damit nur einschaltet, wer sich auch ausweisen kann
              if (await KpPlatform.authenticate()) s.setLocal('bio', true);
            },
            child: Text(
              'Mit Fingerabdruck oder Gesicht entsperren: ${s.biometricOn ? 'Ja' : 'Nein'}',
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ],
    );
  }
}
