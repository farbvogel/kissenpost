import 'package:flutter/material.dart';

import '../../app/app_state.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets.dart';
import 'store.dart';

/// Eine geplante Einnahme heute.
class Dose {
  const Dose(this.medId, this.name, this.dose, this.time, this.log);

  final String medId;
  final String name;
  final String? dose;
  final String time;

  /// Eintrag im Protokoll, wenn schon genommen.
  final Item? log;

  /// Kennung im Protokoll: Medikament, Tag, Uhrzeit.
  String logId(String day) => '${medId}_${day}_${time.replaceAll(':', '')}';
}

/// Alle Einnahmen von heute, nach Uhrzeit.
List<Dose> dosesToday(AppState s) {
  final day = dateKey(DateTime.now());
  final out = <Dose>[];
  for (final e in s.vItems('meds')) {
    for (final t in ((e.value['times'] as List?) ?? const []).whereType<String>()) {
      final d = Dose(e.key, (e.value['name'] as String?) ?? '', e.value['dose'] as String?, t, null);
      out.add(Dose(d.medId, d.name, d.dose, d.time, s.vItem('medlog', d.logId(day))));
    }
  }
  out.sort((a, b) => a.time.compareTo(b.time));
  return out;
}

/// Fällig: Uhrzeit erreicht und noch nicht als genommen eingetragen.
List<Dose> medsDue(AppState s) {
  final now = DateTime.now();
  final clock = '${two(now.hour)}:${two(now.minute)}';
  return dosesToday(s).where((d) => d.log == null && d.time.compareTo(clock) <= 0).toList();
}

/// Die Einnahmen von heute mit „Genommen“.
class MedsToday extends StatelessWidget {
  const MedsToday({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final c = context.kp;
    final day = dateKey(DateTime.now());
    final doses = dosesToday(s);
    final now = DateTime.now();
    final clock = '${two(now.hour)}:${two(now.minute)}';
    return KpCard(
      title: 'Heute',
      icon: Icons.today_outlined,
      child: doses.isEmpty
          ? Text('Für heute ist nichts geplant.', style: TextStyle(fontSize: 17, color: c.ink2))
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final d in doses)
                  Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: d.log != null ? c.statusBg[Level.gut] : (d.time.compareTo(clock) <= 0 ? c.statusBg[Level.kurz] : c.surface2),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: c.line),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text('${d.time} Uhr  ${d.name}${d.dose == null ? '' : ' (${d.dose})'}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                        const SizedBox(height: 4),
                        if (d.log != null)
                          Row(children: [
                            Icon(Icons.check_circle_outline, size: 22, color: c.status[Level.gut]),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                'Genommen um ${shortTime(d.log!['_cat'])}, eingetragen von ${s.nameOf(d.log!['_cby'] as String?)}',
                                style: const TextStyle(fontSize: 16),
                              ),
                            ),
                            IconButton(
                              tooltip: 'Eintrag für ${d.name} um ${d.time} Uhr zurücknehmen',
                              constraints: const BoxConstraints(minWidth: kpMinTouch, minHeight: kpMinTouch),
                              onPressed: () => s.vSubmit([
                                {'k': 'del', 'c': 'medlog', 'i': d.logId(day)},
                              ]),
                              icon: const Icon(Icons.undo_outlined),
                            ),
                          ])
                        else ...[
                          Row(children: [
                            Icon(d.time.compareTo(clock) <= 0 ? Icons.notifications_active_outlined : Icons.schedule_outlined, size: 22, color: c.ink2),
                            const SizedBox(width: 6),
                            Expanded(child: Text(d.time.compareTo(clock) <= 0 ? 'Fällig' : 'Später', style: const TextStyle(fontSize: 16))),
                          ]),
                          const SizedBox(height: 8),
                          FilledButton(
                            onPressed: () => s.vSubmit([
                              {'k': 'put', 'c': 'medlog', 'i': d.logId(day), 'v': {'med': d.medId, 'date': day, 'time': d.time}},
                            ]),
                            child: const Text('Genommen'),
                          ),
                        ],
                      ],
                    ),
                  ),
              ],
            ),
    );
  }
}
