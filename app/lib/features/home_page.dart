import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app/app_state.dart';
import '../design/theme.dart';
import '../design/tokens.dart';
import 'chat/chat_page.dart';
import 'circle/circle_page.dart';
import 'daily/daily_page.dart';
import 'settings/settings_page.dart';
import 'today/today_page.dart';

/// Rahmen mit den vier Bereichen. Ein aktiver Notruf steht über allem.
class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  int _tab = 0;
  final Set<String> _alerted = {};

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final c = context.kp;
    if (s.removed) return const _RemovedPage();
    final sos = s.activeSos;
    // Neuer Notruf von jemand anderem: spürbar machen
    for (final e in sos) {
      if (e.value['_cby'] != s.deviceId && _alerted.add(e.key)) {
        HapticFeedback.vibrate();
      }
    }
    const titles = ['Heute', 'Alltag', 'Chat', 'Kreis', 'Einstellungen'];
    return Scaffold(
      appBar: AppBar(
        title: Text(_tab == 0 ? s.circleName : titles[_tab], style: const TextStyle(fontWeight: FontWeight.w800)),
        backgroundColor: c.bg,
        surfaceTintColor: Colors.transparent,
        actions: [
          if (s.offline || s.pending > 0)
            Padding(
              padding: const EdgeInsets.only(right: 16),
              child: Semantics(
                label: s.offline ? 'Keine Verbindung. Änderungen werden später gesendet.' : 'Änderungen werden gesendet.',
                child: Icon(s.offline ? Icons.cloud_off_outlined : Icons.cloud_upload_outlined, color: c.ink2),
              ),
            ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            const SosBanners(),
            Expanded(
              child: switch (_tab) {
                0 => const TodayPage(),
                1 => const DailyPage(),
                2 => const ChatPage(),
                3 => const CirclePage(),
                _ => const SettingsPage(),
              },
            ),
          ],
        ),
      ),
      // Die Leiste wächst nur begrenzt mit der Textgröße, damit fünf Bereiche nebeneinander passen
      bottomNavigationBar: MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.2)),
        child: NavigationBar(
          selectedIndex: _tab,
          onDestinationSelected: (i) => setState(() => _tab = i),
          backgroundColor: c.surface,
          indicatorColor: c.surface2,
          destinations: const [
            NavigationDestination(icon: Icon(Icons.today_outlined), label: 'Heute'),
            NavigationDestination(icon: Icon(Icons.event_note_outlined), label: 'Alltag'),
            NavigationDestination(icon: Icon(Icons.chat_bubble_outline), label: 'Chat'),
            NavigationDestination(icon: Icon(Icons.group_outlined), label: 'Kreis'),
            NavigationDestination(icon: Icon(Icons.settings_outlined), label: 'Mehr'),
          ],
        ),
      ),
    );
  }
}

/// Alle aktiven Notrufe. Steht auf jeder Seite ganz oben, auch in den Unterseiten.
class SosBanners extends StatelessWidget {
  const SosBanners({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [for (final e in s.activeSos) _SosBanner(id: e.key, sos: e.value)],
    );
  }
}

/// Rahmen für Unterseiten: Titel, Zurück und der Notruf-Hinweis.
class KpPage extends StatelessWidget {
  const KpPage({super.key, required this.title, required this.child, this.action});

  final String title;
  final Widget child;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final c = context.kp;
    return Scaffold(
      appBar: AppBar(
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
        backgroundColor: c.bg,
        surfaceTintColor: Colors.transparent,
      ),
      body: SafeArea(
        child: Column(children: [const SosBanners(), Expanded(child: child)]),
      ),
      bottomNavigationBar: action == null ? null : SafeArea(child: Padding(padding: const EdgeInsets.fromLTRB(16, 8, 16, 12), child: action)),
    );
  }
}

class _SosBanner extends StatelessWidget {
  const _SosBanner({required this.id, required this.sos});

  final String id;
  final Map<String, dynamic> sos;

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final c = context.kp;
    final crash = c.status[Level.crash]!;
    final mine = sos['_cby'] == s.deviceId;
    final acked = sos['ack'] == true;
    final helper = s.nameOf(sos['ack_by'] as String?);
    final String headline;
    if (mine) {
      headline = acked ? '$helper kommt' : 'Notruf gesendet';
    } else {
      headline = 'Notruf von ${s.nameOf(sos['_cby'] as String?)}';
    }
    final String detail;
    if (mine) {
      detail = acked ? 'Dein Notruf ist angekommen.' : (s.offline ? 'Keine Verbindung. Ich sende, sobald es geht.' : 'Warte auf Antwort aus dem Kreis.');
    } else {
      detail = acked ? (sos['ack_by'] == s.deviceId ? 'Du hast zugesagt.' : '$helper kümmert sich.') : 'Bitte melde dich sofort.';
    }
    return Semantics(
      liveRegion: true,
      container: true,
      child: Container(
        width: double.infinity,
        margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: c.statusBg[Level.crash],
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: crash, width: 3),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              Icon(Icons.sos_outlined, color: crash, size: 32),
              const SizedBox(width: 10),
              Expanded(child: Text(headline, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800))),
            ]),
            const SizedBox(height: 4),
            Text('$detail ${shortTimeOf(sos)}'.trim(), style: const TextStyle(fontSize: 17)),
            const SizedBox(height: 12),
            if (!mine && !acked)
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: crash, foregroundColor: c.bg),
                onPressed: () => s.ackSos(id),
                child: const Text('Ich komme'),
              ),
            if (mine || acked) OutlinedButton(onPressed: () => s.endSos(id), child: Text(mine ? 'Notruf beenden' : 'Erledigt')),
          ],
        ),
      ),
    );
  }
}

String shortTimeOf(Map<String, dynamic> item) {
  final ms = (item['_cat'] as num?)?.toInt() ?? 0;
  if (ms == 0) return '';
  final t = DateTime.fromMillisecondsSinceEpoch(ms);
  return 'Um ${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')} Uhr.';
}

class _RemovedPage extends StatelessWidget {
  const _RemovedPage();

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('Du bist nicht mehr in diesem Kreis', style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800)),
              const SizedBox(height: 12),
              const Text(
                'Dein Zugang wurde beendet. Neue Inhalte kannst du nicht mehr lesen. '
                'Mit einer neuen Einladung kannst du wieder beitreten.',
                style: TextStyle(fontSize: 18, height: 1.4),
              ),
              const SizedBox(height: 24),
              FilledButton(onPressed: () => s.run({'cmd': 'forget_circle'}), child: const Text('Verstanden')),
            ],
          ),
        ),
      ),
    );
  }
}
