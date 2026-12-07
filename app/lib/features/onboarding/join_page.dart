import 'package:flutter/material.dart';

import '../../app/app_state.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets.dart';

/// Warten auf den Beitritt: Anfrage ist gesendet, die gepflegte Person muss bestätigen.
class JoinPage extends StatelessWidget {
  const JoinPage({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final c = context.kp;
    final join = s.join ?? const {};
    final state = join['state'] as String? ?? 'requested';
    final safety = join['safety_number'] as String?;
    final circle = join['circle'] as String?;
    final failed = state == 'failed';
    final error = join['error'] as String?;
    final confirmed = join['confirmed'] == true;
    final qr = join['qr'] == true;
    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(failed ? 'Das hat nicht geklappt' : 'Beitritt angefragt', style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w800)),
              const SizedBox(height: 12),
              if (failed)
                Text(
                  switch (error) {
                    'invite_invalid' => 'Der Code ist ungültig, abgelaufen oder schon benutzt. Bitte frag nach einem neuen Code.',
                    'rate_limited' => 'Zu viele Versuche. Bitte warte eine Stunde und versuche es dann erneut.',
                    _ => 'Die Prüfung ist fehlgeschlagen. Bitte frag nach einem neuen Code und versuche es erneut.',
                  },
                  style: const TextStyle(fontSize: 18, height: 1.4),
                )
              else ...[
                Text(
                  safety == null
                      ? 'Deine Anfrage ist unterwegs. Das Gerät der gepflegten Person muss online sein.'
                      : qr
                          ? 'Du hast den QR-Code gescannt. Zur Sicherheit könnt ihr diese Nummer vergleichen.'
                          : 'Vergleicht jetzt diese Nummer, am besten am Telefon oder persönlich. '
                              'Nur wenn sie auf beiden Geräten genau gleich ist, bestätigt ihr beide.',
                  style: TextStyle(fontSize: 18, color: c.ink2, height: 1.4),
                ),
                const SizedBox(height: 24),
                if (safety != null)
                  KpCard(
                    title: circle == null || circle.isEmpty ? 'Sicherheitsnummer' : 'Sicherheitsnummer für $circle',
                    icon: Icons.verified_user_outlined,
                    child: SafetyNumber(safety),
                  )
                else
                  const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator())),
                if (safety != null && !confirmed) ...[
                  const SizedBox(height: 20),
                  FilledButton(
                    onPressed: () => s.run({'cmd': 'join_confirm'}),
                    child: const Text('Nummer ist auf beiden Geräten gleich'),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'Ist die Nummer verschieden, brich bitte ab. Dann hört vielleicht jemand mit.',
                    style: TextStyle(fontSize: 16, color: c.ink2, height: 1.3),
                  ),
                ],
                const SizedBox(height: 20),
                Semantics(
                  liveRegion: true,
                  child: Row(children: [
                    Icon(s.offline ? Icons.cloud_off_outlined : Icons.hourglass_top_outlined, color: c.ink2),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        s.offline
                            ? 'Keine Verbindung zum Server. Ich versuche es weiter.'
                            : state == 'waiting_admit'
                                ? (confirmed ? 'Warte auf die Bestätigung der gepflegten Person.' : 'Bitte vergleicht die Nummer.')
                                : 'Warte auf Antwort.',
                        style: TextStyle(fontSize: 16, color: c.ink2),
                      ),
                    ),
                  ]),
                ),
              ],
              const SizedBox(height: 28),
              OutlinedButton(
                onPressed: () => s.run({'cmd': 'join_cancel'}),
                child: Text(failed ? 'Zurück' : 'Abbrechen'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Große, gut lesbare Dreiergruppen.
class SafetyNumber extends StatelessWidget {
  const SafetyNumber(this.number, {super.key});

  final String number;

  @override
  Widget build(BuildContext context) {
    final c = context.kp;
    return Semantics(
      label: 'Sicherheitsnummer ${number.split('').join(' ')}',
      excludeSemantics: true,
      child: Wrap(
        spacing: 12,
        runSpacing: 8,
        children: [
          for (final group in number.split(' '))
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: c.statusBg[Level.kurz],
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: c.line),
              ),
              child: Text(group, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800, letterSpacing: 3)),
            ),
        ],
      ),
    );
  }
}
