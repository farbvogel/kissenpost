import 'package:flutter/material.dart';

import '../../app/app_state.dart';
import '../../design/logo.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets.dart';

/// Einrichtung im Grundstock: Willkommen, Darstellung (wirkt sofort), Code.
/// Vollständiger Ablauf mit 7 Schritten: docs/README.md, Abschnitt Einrichtung.
class WelcomePage extends StatefulWidget {
  const WelcomePage({super.key});

  @override
  State<WelcomePage> createState() => _WelcomePageState();
}

class _WelcomePageState extends State<WelcomePage> {
  int _step = 0;
  final _code = TextEditingController();
  String? _codeError;

  static final _codePattern = RegExp(r'^KP[0-9A-HJKMNP-TV-Z]{8}$');

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  void _checkCode(AppState s) {
    // Wie im Kern (core/src/invite.rs): O zählt als 0, I und L als 1.
    final n = _code.text
        .toUpperCase()
        .replaceAll(RegExp(r'[^A-Z0-9]'), '')
        .replaceFirstMapped(RegExp(r'^(KP)(.*)$'), (m) => 'KP${m[2]!.replaceAll('O', '0').replaceAll(RegExp('[IL]'), '1')}');
    if (!_codePattern.hasMatch(n)) {
      setState(() => _codeError = 'Das sieht nicht wie ein Einladungscode aus, z. B. KP-7K4Q-92XM.');
      return;
    }
    setState(() => _codeError = null);
    // Phase 4: Code beim Server einlösen, dann auf Bestätigung durch die gepflegte Person warten.
    s.update(() {
      s.role = Role.carer;
      s.onboarded = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final c = context.kp;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: ListView(
              padding: const EdgeInsets.all(24),
              children: [
                Row(children: [
                  const KpLogo(size: 52),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      const Text('Kissenpost', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800)),
                      Text('Pflegekreis bei ME/CFS und POTS', style: TextStyle(color: c.ink2)),
                    ]),
                  ),
                ]),
                const SizedBox(height: 32),
                ...(switch (_step) {
                  0 => _welcome(s),
                  1 => _appearance(s),
                  _ => _invite(s),
                }),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _welcome(AppState s) => [
        const Text('Willkommen', style: TextStyle(fontSize: 32, fontWeight: FontWeight.w800)),
        const SizedBox(height: 8),
        Text(
          'Kissenpost verbindet dich mit den Menschen, die dich begleiten. Status, Bitten und Planung an einem ruhigen Ort, Ende-zu-Ende verschlüsselt.',
          style: TextStyle(color: context.kp.ink2, fontSize: 17, height: 1.45),
        ),
        const SizedBox(height: 28),
        FilledButton(
          onPressed: () {
            s.update(() => s.role = Role.patient);
            setState(() => _step = 1);
          },
          child: const Text('Ich werde gepflegt: Kreis anlegen'),
        ),
        const SizedBox(height: 12),
        OutlinedButton(onPressed: () => setState(() => _step = 2), child: const Text('Ich habe eine Einladung')),
        const SizedBox(height: 12),
        const OutlinedButton(onPressed: null, child: Text('Konto wiederherstellen')),
        const SizedBox(height: 16),
        Text('Pflegende treten nur per Einladung bei.', style: TextStyle(color: context.kp.ink2)),
      ];

  List<Widget> _appearance(AppState s) {
    const names = {
      KpTheme.nacht: 'Nacht',
      KpTheme.tag: 'Tag',
      KpTheme.swDunkel: 'Schwarzweiß dunkel',
      KpTheme.swHell: 'Schwarzweiß hell',
    };
    const sizes = ['Normal', 'Groß', 'Sehr groß', 'Maximal'];
    return [
      const Text('Darstellung', style: TextStyle(fontSize: 32, fontWeight: FontWeight.w800)),
      const SizedBox(height: 8),
      Text('Änderungen wirken sofort.', style: TextStyle(color: context.kp.ink2, fontSize: 17)),
      const SizedBox(height: 20),
      for (final t in KpTheme.values) ...[
        KpChoice(
          selected: s.theme == t,
          color: kpThemes[t]!.surface,
          onTap: () => s.update(() => s.theme = t),
          child: Text(names[t]!, style: TextStyle(color: kpThemes[t]!.ink, fontWeight: FontWeight.w700, fontSize: 17)),
        ),
        const SizedBox(height: 12),
      ],
      const SizedBox(height: 12),
      const Text('Textgröße', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 17)),
      const SizedBox(height: 10),
      Wrap(spacing: 10, runSpacing: 10, children: [
        for (var i = 0; i < sizes.length; i++)
          KpChoice(
            selected: s.scale == i,
            onTap: () => s.update(() => s.scale = i),
            child: Text(sizes[i], style: const TextStyle(fontWeight: FontWeight.w700)),
          ),
      ]),
      const SizedBox(height: 28),
      FilledButton(onPressed: () => s.update(() => s.onboarded = true), child: const Text('Weiter')),
    ];
  }

  List<Widget> _invite(AppState s) => [
        const Text('Einladung', style: TextStyle(fontSize: 32, fontWeight: FontWeight.w800)),
        const SizedBox(height: 8),
        Text('Gib den Code ein, den du bekommen hast.', style: TextStyle(color: context.kp.ink2, fontSize: 17)),
        const SizedBox(height: 20),
        TextField(
          controller: _code,
          textCapitalization: TextCapitalization.characters,
          autocorrect: false,
          style: const TextStyle(fontSize: 22, letterSpacing: 2, fontWeight: FontWeight.w700),
          decoration: InputDecoration(
            labelText: 'Einladungscode',
            hintText: 'KP-XXXX-XXXX',
            errorText: _codeError,
            border: const OutlineInputBorder(),
          ),
          onSubmitted: (_) => _checkCode(s),
        ),
        const SizedBox(height: 20),
        FilledButton(onPressed: () => _checkCode(s), child: const Text('Code prüfen')),
        const SizedBox(height: 12),
        OutlinedButton(onPressed: () => setState(() => _step = 0), child: const Text('Zurück')),
      ];
}
