import 'package:flutter/material.dart';
import 'package:kissenpost_core/kissenpost_core.dart';

import '../../app/app_state.dart';
import '../../design/logo.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets.dart';
import '../../main.dart' show kDefaultRelay;
import '../settings/backup_page.dart';

const themeNames = {
  KpTheme.nacht: 'Nacht',
  KpTheme.tag: 'Tag',
  KpTheme.swDunkel: 'Schwarzweiß dunkel',
  KpTheme.swHell: 'Schwarzweiß hell',
};
const scaleNames = ['Normal', 'Groß', 'Sehr groß', 'Maximal'];

String errorText(String code) => switch (code) {
      'invalid_format' => 'Bitte prüfe deine Eingabe.',
      'state' => 'Das geht gerade nicht. Bitte versuche es gleich noch einmal.',
      'forbidden' => 'Das darf nur die gepflegte Person.',
      'too_large' => 'Der Text ist zu lang.',
      _ => 'Das hat nicht geklappt ($code).',
    };

/// Einrichtung: Rolle, Darstellung (wirkt sofort), dann Kreis anlegen oder mit Code beitreten.
class WelcomePage extends StatefulWidget {
  const WelcomePage({super.key});

  @override
  State<WelcomePage> createState() => _WelcomePageState();
}

class _WelcomePageState extends State<WelcomePage> {
  int _step = 0;
  String? _error;
  final _name = TextEditingController();
  final _circle = TextEditingController();
  final _code = TextEditingController();
  final _relay = TextEditingController(text: kDefaultRelay);

  @override
  void dispose() {
    _name.dispose();
    _circle.dispose();
    _code.dispose();
    _relay.dispose();
    super.dispose();
  }

  void _finish(AppState s) {
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Bitte gib deinen Namen ein.');
      return;
    }
    final relay = _relay.text.trim();
    if (!relay.startsWith('https://')) {
      setState(() => _error = 'Die Server-Adresse beginnt mit https://');
      return;
    }
    try {
      s.core.call({'cmd': 'set_relay', 'url': relay});
      s.core.call({'cmd': 'set_local', 'key': 'name', 'value': name});
      if (s.setupRole == Role.patient) {
        final circle = _circle.text.trim();
        s.run({'cmd': 'create_circle', 'circle': circle.isEmpty ? 'Mein Pflegekreis' : circle, 'name': name});
      } else {
        s.run({'cmd': 'join_begin', 'code': _code.text.trim(), 'name': name});
      }
    } on CoreException catch (e) {
      s.reload();
      setState(() => _error = e.code == 'invalid_format' && s.setupRole != Role.patient
          ? 'Der Code hat das Format KP-XXXX-XXXX. Bitte prüfe ihn.'
          : errorText(e.code));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final c = context.kp;
    final patient = s.setupRole == Role.patient;
    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(children: [
                const KpLogo(size: 52),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Text('Kissenpost', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800)),
                    Text('Schritt ${_step + 1} von 3', style: TextStyle(color: c.ink2)),
                  ]),
                ),
              ]),
              const SizedBox(height: 28),
              if (_step == 0) ...[
                const Text('Willkommen', style: TextStyle(fontSize: 32, fontWeight: FontWeight.w800)),
                const SizedBox(height: 8),
                Text('Du kannst jederzeit aufhören. Nichts geht verloren.', style: TextStyle(fontSize: 18, color: c.ink2)),
                const SizedBox(height: 24),
                FilledButton(
                  onPressed: () {
                    s.setLocal('role', 'patient');
                    setState(() => _step = 1);
                  },
                  child: const Text('Ich werde gepflegt'),
                ),
                const SizedBox(height: 12),
                OutlinedButton(
                  onPressed: () {
                    s.setLocal('role', 'carer');
                    setState(() => _step = 1);
                  },
                  child: const Text('Ich pflege oder helfe'),
                ),
                if (s.restore != null) ...[
                  const SizedBox(height: 12),
                  TextButton(
                    onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => RestorePage(restore: s.restore!))),
                    child: const Text('Ich habe eine Sicherung'),
                  ),
                ],
              ],
              if (_step == 1) ...[
                const Text('Darstellung', style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800)),
                const SizedBox(height: 8),
                Text('Wirkt sofort. Du kannst das später ändern.', style: TextStyle(fontSize: 17, color: c.ink2)),
                const SizedBox(height: 20),
                const AppearanceControls(),
                const SizedBox(height: 28),
                FilledButton(onPressed: () => setState(() => _step = 2), child: const Text('Weiter')),
                const SizedBox(height: 12),
                OutlinedButton(onPressed: () => setState(() => _step = 0), child: const Text('Zurück')),
              ],
              if (_step == 2) ...[
                Text(patient ? 'Dein Pflegekreis' : 'Kreis beitreten', style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w800)),
                const SizedBox(height: 8),
                Text(
                  patient
                      ? 'Du legst den Kreis an und lädst danach die Menschen ein, die dir helfen.'
                      : 'Die gepflegte Person schickt dir einen Code. Sie bestätigt deinen Beitritt auf ihrem Gerät.',
                  style: TextStyle(fontSize: 17, color: c.ink2, height: 1.35),
                ),
                const SizedBox(height: 20),
                KpField(controller: _name, label: 'Dein Name', hint: 'So sehen dich die anderen'),
                const SizedBox(height: 14),
                if (patient)
                  KpField(controller: _circle, label: 'Name des Kreises', hint: 'Mein Pflegekreis')
                else
                  KpField(controller: _code, label: 'Code', hint: 'KP-XXXX-XXXX', caps: true),
                const SizedBox(height: 14),
                KpField(controller: _relay, label: 'Server-Adresse', hint: 'https://relay.beispiel.de', url: true),
                if (_error != null) ...[
                  const SizedBox(height: 14),
                  Semantics(
                    liveRegion: true,
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Icon(Icons.error_outline, color: c.status[Level.crash]),
                      const SizedBox(width: 8),
                      Expanded(child: Text(_error!, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700))),
                    ]),
                  ),
                ],
                const SizedBox(height: 24),
                FilledButton(onPressed: () => _finish(s), child: Text(patient ? 'Kreis anlegen' : 'Beitritt anfragen')),
                const SizedBox(height: 12),
                OutlinedButton(onPressed: () => setState(() => _step = 1), child: const Text('Zurück')),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Farbschema und Textgröße. Auch in den Einstellungen verwendet.
class AppearanceControls extends StatelessWidget {
  const AppearanceControls({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('Farben', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
        const SizedBox(height: 10),
        for (final t in KpTheme.values)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: KpChoice(
              selected: s.theme == t,
              onTap: () => s.setLocal('theme', t.name),
              child: Row(children: [
                Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    color: kpThemes[t]!.bg,
                    shape: BoxShape.circle,
                    border: Border.all(color: kpThemes[t]!.ink, width: 3),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(child: Text(themeNames[t]!, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700))),
              ]),
            ),
          ),
        const SizedBox(height: 12),
        const Text('Textgröße', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
        const SizedBox(height: 10),
        for (var i = 0; i < scaleNames.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: KpChoice(
              selected: s.scale == i,
              onTap: () => s.setLocal('scale', i),
              child: Text(scaleNames[i], style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            ),
          ),
      ],
    );
  }
}
