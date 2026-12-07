import 'dart:io';

import 'package:flutter/material.dart';
import 'package:kissenpost_core/kissenpost_core.dart';

import '../../app/app_state.dart';
import '../../design/theme.dart';
import '../../design/widgets.dart';
import '../circle/circle_page.dart' show confirm;
import '../onboarding/welcome_page.dart';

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
