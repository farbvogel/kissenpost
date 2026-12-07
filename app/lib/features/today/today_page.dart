import 'package:flutter/material.dart';

import '../../app/app_state.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets.dart';

/// Heute: gepflegte Person setzt Status und Energie, Notruf jederzeit.
/// Pflegende sehen den Status. Übrige Karten: docs/README.md, Screens 2 bis 4.
class TodayPage extends StatelessWidget {
  const TodayPage({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final c = context.kp;
    final patient = s.role == Role.patient;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: c.bg,
        surfaceTintColor: Colors.transparent,
        titleSpacing: 20,
        title: const Text('Heute', style: TextStyle(fontWeight: FontWeight.w800)),
      ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, box) {
            final cards = patient ? _patientCards(context, s) : _carerCards(context, s);
            final wide = box.maxWidth >= 936;
            return SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: wide
                  ? Wrap(
                      spacing: 20,
                      runSpacing: 20,
                      children: [for (final w in cards) SizedBox(width: (box.maxWidth - 60) / 2, child: w)],
                    )
                  : Column(children: [for (final w in cards) Padding(padding: const EdgeInsets.only(bottom: 20), child: w)]),
            );
          },
        ),
      ),
    );
  }

  List<Widget> _patientCards(BuildContext context, AppState s) {
    final c = context.kp;
    final (label, desc, icon) = levelInfo[s.level]!;
    return [
      KpCard(
        title: 'Mein Status jetzt',
        icon: icon,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(label, style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: c.status[s.level])),
          Text(desc, style: TextStyle(color: c.ink2, fontSize: 16)),
          const SizedBox(height: 16),
          Text('Energie ${s.battery} von 10', style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Row(children: [
            for (var i = 1; i <= 10; i++)
              Expanded(
                child: Semantics(
                  button: true,
                  selected: i <= s.battery,
                  label: 'Energie $i',
                  child: GestureDetector(
                    onTap: () => s.update(() => s.battery = i),
                    child: Container(
                      height: 52,
                      margin: const EdgeInsets.symmetric(horizontal: 2),
                      decoration: BoxDecoration(
                        color: i <= s.battery ? c.status[s.level] : c.surface2,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: c.line),
                      ),
                    ),
                  ),
                ),
              ),
          ]),
        ]),
      ),
      KpCard(
        title: 'Dringend Hilfe',
        icon: Icons.sos_outlined,
        child: SosButton(onTriggered: () => _alarm(context)),
      ),
      KpCard(
        title: 'Wie geht es dir gerade?',
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final l in Level.values) ...[
            KpChoice(
              selected: s.level == l,
              color: c.statusBg[l],
              onTap: () => s.update(() => s.level = l),
              child: Row(children: [
                Icon(levelInfo[l]!.$3, color: c.status[l]),
                const SizedBox(width: 12),
                Expanded(child: Text(levelInfo[l]!.$1, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 17))),
              ]),
            ),
            const SizedBox(height: 10),
          ],
        ]),
      ),
    ];
  }

  List<Widget> _carerCards(BuildContext context, AppState s) {
    final c = context.kp;
    final (label, desc, icon) = levelInfo[s.level]!;
    return [
      Semantics(
        liveRegion: true,
        child: Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: c.statusBg[s.level],
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: c.status[s.level]!, width: 2),
          ),
          child: Row(children: [
            Icon(icon, size: 40, color: c.status[s.level]),
            const SizedBox(width: 16),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Mira: $label', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                Text(desc, style: TextStyle(color: c.ink2, fontSize: 16)),
              ]),
            ),
          ]),
        ),
      ),
      const KpCard(
        title: 'Bitten von Mira',
        icon: Icons.volunteer_activism_outlined,
        child: Text('Noch keine offenen Bitten. Synchronisation folgt in Phase 4.'),
      ),
    ];
  }

  void _alarm(BuildContext context) {
    // Phase 4: als "urgent" an den Relay, Pflegende bekommen eine kritische Warnung.
    // Bis dahin ehrlich bleiben: Diese Version sendet noch nichts.
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        duration: Duration(seconds: 8),
        content: Text('Testversion: Der Notruf wird noch nicht gesendet. Bitte ruf jemanden aus deinem Kreis direkt an.'),
      ),
    );
  }
}
