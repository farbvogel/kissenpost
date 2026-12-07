import 'package:flutter/material.dart';

import '../../app/app_state.dart';
import '../../design/theme.dart';
import '../../design/widgets.dart';
import '../circle/circle_page.dart' show confirm;
import 'collection_page.dart';
import 'meds.dart';
import 'report_page.dart';
import 'store.dart';
import 'visit_page.dart';

const taskWhen = ['Heute', 'Morgen', 'Diese Woche', 'Ohne Termin'];
const shopCats = ['Lebensmittel', 'Apotheke', 'Drogerie', 'Sonstiges'];

int _byDate(Entry a, Entry b) {
  final d = ((a.value['date'] as String?) ?? '').compareTo((b.value['date'] as String?) ?? '');
  return d != 0 ? d : ((a.value['time'] as String?) ?? '').compareTo((b.value['time'] as String?) ?? '');
}

final eventsSpec = ListSpec(
  title: 'Termine',
  icon: Icons.event_outlined,
  store: const CircleStore('events', notify: true),
  addLabel: 'Termin eintragen',
  empty: 'Noch keine Termine.',
  fields: const [
    FieldSpec('title', 'Was', FieldKind.text, hint: 'Hausarzt, Physio, Besuch', required: true),
    FieldSpec('date', 'Tag', FieldKind.date),
    FieldSpec('time', 'Uhrzeit', FieldKind.time),
    FieldSpec('who', 'Wer kommt mit oder hilft', FieldKind.text),
    FieldSpec('note', 'Notiz', FieldKind.multi),
  ],
  titleOf: (i) => (i['title'] as String?) ?? '',
  subtitleOf: (s, i) => [
    dateText(i['date']),
    if (i['time'] != null) '${i['time']} Uhr',
    if (i['who'] != null) 'mit ${i['who']}',
    if (i['note'] != null) '\n${i['note']}',
  ].join(' ').trim(),
  doneKey: 'done',
  sort: _byDate,
);

const planLevels = ['Ruhe', 'Wenig Kraft', 'Kurz möglich', 'Guter Moment'];

final planSpec = ListSpec(
  title: 'Tagesplan',
  icon: Icons.view_day_outlined,
  store: const CircleStore('plan'),
  addLabel: 'Zeitblock eintragen',
  empty: 'Noch nichts geplant. Hier steht, wann Ruhe ist und wann etwas geht.',
  note: 'Vergangene Tage werden ausgeblendet.',
  fields: const [
    FieldSpec('title', 'Was', FieldKind.text, hint: 'Mittagsruhe, Duschen, Besuch', required: true),
    FieldSpec('date', 'Tag', FieldKind.date),
    FieldSpec('time', 'Von', FieldKind.time),
    FieldSpec('to', 'Bis', FieldKind.time),
    FieldSpec('level', 'Wie viel geht da', FieldKind.choice, options: planLevels, initial: 'Ruhe'),
  ],
  titleOf: (i) => (i['title'] as String?) ?? '',
  subtitleOf: (s, i) => [
    dateText(i['date']),
    if (i['time'] != null) i['to'] != null ? '${i['time']} bis ${i['to']} Uhr' : 'ab ${i['time']} Uhr',
    (i['level'] as String?) ?? '',
  ].where((t) => t.isNotEmpty).join(', '),
  sort: _byDate,
  visible: (i) => ((i['date'] as String?) ?? '9999').compareTo(dateKey(DateTime.now())) >= 0,
);

final deadlinesSpec = ListSpec(
  title: 'Fristen',
  icon: Icons.hourglass_bottom_outlined,
  store: const CircleStore('deadlines', vault: true),
  addLabel: 'Frist eintragen',
  empty: 'Keine Fristen. Hier stehen Anträge, Widersprüche und Rezepte, die rechtzeitig erledigt sein müssen.',
  fields: const [
    FieldSpec('title', 'Was', FieldKind.text, hint: 'Widerspruch Pflegegrad', required: true),
    FieldSpec('date', 'Bis wann', FieldKind.date),
    FieldSpec('note', 'Notiz', FieldKind.multi),
  ],
  titleOf: (i) => (i['title'] as String?) ?? '',
  subtitleOf: (s, i) {
    final d = parseDate(i['date']);
    final now = DateTime.now();
    final days = d == null ? null : DateTime(d.year, d.month, d.day).difference(DateTime(now.year, now.month, now.day)).inDays;
    final taken = i['taken'] == true ? (s.isMe(i['taken_by'] as String?) ? 'Du kümmerst dich' : '${s.nameOf(i['taken_by'] as String?)} kümmert sich') : '';
    return [
      'Frist: ${dateText(i['date'])}',
      if (days != null && i['done'] != true) days < 0 ? 'überfällig' : (days > 1 ? 'noch $days Tage' : ''),
      taken,
      if (i['note'] != null) '\n${i['note']}',
    ].where((t) => t.isNotEmpty).join(', ').replaceAll(', \n', '\n');
  },
  doneKey: 'done',
  sort: _byDate,
  extra: (context, s, id, item) => [
    if (item['taken'] != true)
      OutlinedButton(
        onPressed: () => s.vSubmit([
          {'k': 'claim', 'c': 'deadlines', 'i': id, 'v': {'k': 'taken', 'v': true}},
        ]),
        child: const Text('Übernehme ich'),
      ),
  ],
);

final handoverSpec = ListSpec(
  title: 'Übergabe',
  icon: Icons.swap_horiz_outlined,
  store: const CircleStore('handover', notify: true),
  addLabel: 'Übergabe schreiben',
  empty: 'Noch keine Übergaben. Hier schreibt, wer geht, was die Nächsten wissen sollten.',
  fields: const [FieldSpec('text', 'Was war, was steht an', FieldKind.multi, hint: 'Hat um 12 gegessen. Tabletten sind genommen. Bitte um 15 Uhr lüften.', required: true)],
  titleOf: (i) => (i['text'] as String?) ?? '',
  subtitleOf: (s, i) => '${s.nameOf(i['_cby'] as String?)}, ${dateText(dateKey(DateTime.fromMillisecondsSinceEpoch(((i['_cat'] as num?) ?? 0).toInt())))} ${shortClock(i['_cat'])}',
);

final questionsSpec = ListSpec(
  title: 'Fragen an die Ärztin',
  icon: Icons.contact_support_outlined,
  store: const CircleStore('questions', vault: true),
  addLabel: 'Frage notieren',
  empty: 'Noch keine Fragen. Notiere hier, was du beim nächsten Termin fragen willst.',
  fields: const [FieldSpec('text', 'Frage', FieldKind.multi, required: true)],
  titleOf: (i) => (i['text'] as String?) ?? '',
  subtitleOf: (s, i) => 'von ${s.nameOf(i['_cby'] as String?)}',
  doneKey: 'done',
);

final tasksSpec = ListSpec(
  title: 'Aufgaben',
  icon: Icons.task_alt_outlined,
  store: const CircleStore('tasks', notify: true),
  addLabel: 'Aufgabe anlegen',
  empty: 'Keine offenen Aufgaben.',
  fields: const [
    FieldSpec('title', 'Was ist zu tun', FieldKind.text, hint: 'Wäsche waschen, Rezept abholen', required: true),
    FieldSpec('when', 'Wann', FieldKind.choice, options: taskWhen, initial: 'Ohne Termin'),
  ],
  titleOf: (i) => (i['title'] as String?) ?? '',
  subtitleOf: (s, i) {
    final taken = i['taken'] == true;
    final by = i['taken_by'] as String?;
    return [
      (i['when'] as String?) ?? '',
      if (taken) by == s.deviceId ? 'Du kümmerst dich' : '${s.nameOf(by)} kümmert sich',
    ].where((t) => t.isNotEmpty).join(', ');
  },
  doneKey: 'done',
  sort: (a, b) => taskWhen.indexOf((a.value['when'] as String?) ?? '').compareTo(taskWhen.indexOf((b.value['when'] as String?) ?? '')),
  extra: (context, s, id, item) => [
    if (item['taken'] != true)
      OutlinedButton(
        onPressed: () => s.submit([
          {'k': 'claim', 'c': 'tasks', 'i': id, 'v': {'k': 'taken', 'v': true}},
        ]),
        child: const Text('Übernehme ich'),
      ),
  ],
);

final shopSpec = ListSpec(
  title: 'Einkauf',
  icon: Icons.shopping_basket_outlined,
  store: const CircleStore('shop'),
  addLabel: 'Auf die Liste',
  empty: 'Die Einkaufsliste ist leer.',
  fields: const [
    FieldSpec('name', 'Was', FieldKind.text, hint: 'Haferflocken', required: true),
    FieldSpec('qty', 'Menge', FieldKind.text, hint: '2 Packungen'),
    FieldSpec('cat', 'Wo', FieldKind.choice, options: shopCats, initial: 'Lebensmittel'),
    FieldSpec('urgent', 'Dringend', FieldKind.toggle),
  ],
  titleOf: (i) => [(i['name'] as String?) ?? '', if (i['qty'] != null) '(${i['qty']})'].join(' '),
  subtitleOf: (s, i) => [(i['cat'] as String?) ?? '', if (i['urgent'] == true) 'Dringend'].where((t) => t.isNotEmpty).join(', '),
  doneKey: 'done',
  sort: (a, b) {
    final u = (b.value['urgent'] == true ? 1 : 0) - (a.value['urgent'] == true ? 1 : 0);
    return u != 0 ? u : shopCats.indexOf((a.value['cat'] as String?) ?? '').compareTo(shopCats.indexOf((b.value['cat'] as String?) ?? ''));
  },
);

final medsSpec = ListSpec(
  title: 'Medikamente',
  icon: Icons.medication_outlined,
  store: const CircleStore('meds', vault: true),
  addLabel: 'Medikament eintragen',
  empty: 'Noch keine Medikamente eingetragen.',
  note: 'Kissenpost erinnert und dokumentiert nur. Dosis und Zeiten legt deine Ärztin oder dein Arzt fest.',
  fields: const [
    FieldSpec('name', 'Name', FieldKind.text, required: true),
    FieldSpec('dose', 'Dosis', FieldKind.text, hint: '1 Tablette'),
    FieldSpec('times', 'Uhrzeiten', FieldKind.times, hint: '08:00, 20:00', required: true),
    FieldSpec('note', 'Hinweis', FieldKind.text, hint: 'Nach dem Essen'),
  ],
  titleOf: (i) => [(i['name'] as String?) ?? '', if (i['dose'] != null) '(${i['dose']})'].join(' '),
  subtitleOf: (s, i) => [
    ((i['times'] as List?) ?? const []).map((t) => '$t Uhr').join(', '),
    if (i['note'] != null) i['note'] as String,
  ].where((t) => t.isNotEmpty).join('\n'),
  header: (context) => const MedsToday(),
);

final wikiSpec = ListSpec(
  title: 'Wiki',
  icon: Icons.menu_book_outlined,
  store: const CircleStore('wiki'),
  addLabel: 'Abschnitt anlegen',
  empty: 'Hier steht, was Helfende wissen sollten: Besuchsregeln, was gut tut, was im Crash hilft.',
  fields: const [
    FieldSpec('title', 'Überschrift', FieldKind.text, hint: 'Im Crash', required: true),
    FieldSpec('body', 'Text', FieldKind.multi, required: true),
  ],
  titleOf: (i) => (i['title'] as String?) ?? '',
  subtitleOf: (s, i) => (i['body'] as String?) ?? '',
  sort: (a, b) => ((a.value['title'] as String?) ?? '').toLowerCase().compareTo(((b.value['title'] as String?) ?? '').toLowerCase()),
);

String _noteSubtitle(AppState s, Item i) {
  final at = (i['_cat'] as num?)?.toInt();
  final d = at == null ? '' : dateText(dateKey(DateTime.fromMillisecondsSinceEpoch(at)));
  final by = i['_cby'] as String?;
  return [if (by != null) s.nameOf(by), d].where((t) => t.isNotEmpty).join(', ');
}

final notesSpec = ListSpec(
  title: 'Notizen im Kreis',
  icon: Icons.sticky_note_2_outlined,
  store: const CircleStore('notes'),
  addLabel: 'Notiz schreiben',
  empty: 'Noch keine Notizen.',
  note: 'Diese Notizen sehen alle im Kreis.',
  fields: const [FieldSpec('text', 'Notiz', FieldKind.multi, required: true)],
  titleOf: (i) => (i['text'] as String?) ?? '',
  subtitleOf: _noteSubtitle,
);

final privateNotesSpec = ListSpec(
  title: 'Private Notizen',
  icon: Icons.lock_outline,
  store: const LocalStore('private_notes'),
  addLabel: 'Notiz schreiben',
  empty: 'Noch keine privaten Notizen.',
  note: 'Nur auf diesem Gerät. Niemand sonst kann sie lesen, sie werden nie gesendet.',
  fields: const [FieldSpec('text', 'Notiz', FieldKind.multi, required: true)],
  titleOf: (i) => (i['text'] as String?) ?? '',
  subtitleOf: _noteSubtitle,
);

const diaryScales = [
  ('erschoepfung', 'Erschöpfung'),
  ('schmerz', 'Schmerz'),
  ('fog', 'Brain Fog'),
  ('ortho', 'Kreislauf im Stehen'),
  ('schlaf', 'Schlaf'),
];

final diarySpec = ListSpec(
  title: 'Tagebuch',
  icon: Icons.auto_stories_outlined,
  store: const LocalStore('diary'),
  addLabel: 'Tag eintragen',
  empty: 'Noch keine Einträge.',
  note: 'Für jeden Tag gibt es einen Eintrag. Das Tagebuch bleibt auf diesem Gerät, außer du teilst es unten mit deinen Vertrauten.',
  header: (context) => const _DiaryShare(),
  fields: [
    const FieldSpec('date', 'Tag', FieldKind.date),
    for (final (key, label) in diaryScales)
      FieldSpec(key, label, FieldKind.scale, hint: key == 'schlaf' ? '0 ist sehr schlecht, 10 ist sehr gut' : '0 ist keine, 10 ist sehr stark'),
    const FieldSpec('pem', 'Verschlechterung nach Belastung (PEM)', FieldKind.toggle),
    const FieldSpec('crash', 'Crash-Tag', FieldKind.toggle),
    const FieldSpec('note', 'Notiz', FieldKind.multi),
  ],
  idOf: (v) => v['date']! as String,
  titleOf: (i) => dateText(i['date']),
  subtitleOf: (s, i) => [
    [for (final (key, label) in diaryScales) '$label ${i[key] ?? 0}'].join(', '),
    [if (i['pem'] == true) 'PEM', if (i['crash'] == true) 'Crash-Tag'].join(', '),
    if (i['note'] != null) i['note'] as String,
  ].where((t) => t.isNotEmpty).join('\n'),
  sort: (a, b) => b.key.compareTo(a.key),
);

/// Das Tagebuch der gepflegten Person, wie Vertraute es sehen (nur lesen).
final sharedDiarySpec = ListSpec(
  title: 'Tagebuch',
  icon: Icons.auto_stories_outlined,
  store: const CircleStore('diary', vault: true),
  addLabel: '',
  empty: 'Noch keine Einträge.',
  note: 'Mit dir als vertrauter Person geteilt. Nur lesen.',
  fields: const [],
  titleOf: diarySpec.titleOf,
  subtitleOf: diarySpec.subtitleOf,
  sort: (a, b) => b.key.compareTo(a.key),
  readOnly: true,
);

/// Schalter: Tagebuch mit den Vertrauten teilen.
class _DiaryShare extends StatelessWidget {
  const _DiaryShare();

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final c = context.kp;
    if (!s.ownsVault) return const SizedBox.shrink();
    final on = s.local['diary_share'] == true;
    final names = s.trustedDevices.map(s.nameOf).join(', ');
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      KpChoice(
        selected: on,
        onTap: () async {
          if (!on) {
            final ok = await confirm(
              context,
              title: 'Tagebuch teilen?',
              text: 'Deine Vertrauten können dann alle Einträge lesen, auch die älteren. Ändern können sie nichts. '
                  'Du kannst das jederzeit beenden, dann verschwinden die Einträge bei ihnen wieder.',
              action: 'Teilen',
            );
            if (!ok) return;
          }
          s.setLocal('diary_share', !on);
        },
        child: Text('Mit Vertrauten teilen: ${on ? 'Ja' : 'Nein'}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
      ),
      const SizedBox(height: 6),
      Text(
        on
            ? (names.isEmpty ? 'Du hast noch keine Vertrauten gewählt. Das geht unter Kreis.' : 'Lesen können: $names.')
            : 'Gerade liest niemand mit.',
        style: TextStyle(fontSize: 16, color: c.ink2, height: 1.3),
      ),
    ]);
  }
}

/// Übersicht aller Listen für den Alltag.
class DailyPage extends StatelessWidget {
  const DailyPage({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final c = context.kp;
    final today = dateKey(DateTime.now());
    int openCount(String coll) => s.items(coll).where((e) => e.value['done'] != true).length;
    int vaultCount(String coll) => s.vItems(coll).where((e) => e.value['done'] != true).length;
    final vault = s.vaultReady;
    final eventsToday = s.items('events').where((e) => e.value['date'] == today && e.value['done'] != true).length;
    final due = medsDue(s).length;
    final planToday = s.items('plan').where((e) => e.value['date'] == today).length;
    final handovers = s.items('handover');
    final lastHandover = handovers.isEmpty ? 'Noch keine' : 'Zuletzt von ${s.nameOf(handovers.last.value['_cby'] as String?)}';

    Widget tile(ListSpec spec, String info) => _HubTile(
          icon: spec.icon,
          title: spec.title,
          info: info,
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => CollectionPage(spec: spec))),
        );

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        tile(planSpec, planToday == 0 ? 'Heute nichts geplant' : '$planToday heute'),
        tile(eventsSpec, eventsToday == 0 ? 'Heute nichts' : '$eventsToday heute'),
        tile(tasksSpec, '${openCount('tasks')} offen'),
        tile(shopSpec, '${openCount('shop')} auf der Liste'),
        if (vault) tile(medsSpec, due == 0 ? 'Nichts fällig' : '$due fällig'),
        tile(handoverSpec, lastHandover),
        if (vault) tile(deadlinesSpec, '${vaultCount('deadlines')} offen'),
        if (vault) tile(questionsSpec, '${vaultCount('questions')} offen'),
        _HubTile(
          icon: Icons.door_front_door_outlined,
          title: 'Besuchsregeln',
          info: s.item('visit', 'rules') == null ? 'Noch nicht festgelegt' : visitSummary(s.item('visit', 'rules')!).first,
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const VisitPage())),
        ),
        tile(wikiSpec, 'Wissen für Helfende'),
        tile(notesSpec, 'Für alle im Kreis'),
        tile(privateNotesSpec, 'Nur auf diesem Gerät'),
        if (vault && !s.ownsVault && s.vItems('diary').isNotEmpty) tile(sharedDiarySpec, 'Geteilt von ${s.nameOf(s.vaultOwner)}'),
        if (s.role == Role.patient) ...[
          tile(diarySpec, s.local['diary_share'] == true && s.ownsVault ? 'Mit Vertrauten geteilt' : 'Nur auf diesem Gerät'),
          _HubTile(
            icon: Icons.description_outlined,
            title: 'Arztbericht',
            info: 'Zusammenfassung aus dem Tagebuch',
            onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const ReportPage())),
          ),
        ],
        const SizedBox(height: 8),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(Icons.lock_outline, size: 20, color: c.ink2),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              vault
                  ? 'Medikamente, Fristen und Fragen an die Ärztin sehen nur ${s.role == Role.patient ? 'du und deine Vertrauten' : 'Vertraute'}. '
                      'Tagebuch und private Notizen bleiben auf diesem Gerät. Alles andere sehen alle im Kreis. Verschlüsselt, der Server liest nichts mit.'
                  : 'Alles hier außer privaten Notizen sehen alle Mitglieder des Kreises. Verschlüsselt, der Server liest nichts mit.',
              style: TextStyle(fontSize: 15, color: c.ink2, height: 1.3),
            ),
          ),
        ]),
      ],
    );
  }
}

class _HubTile extends StatelessWidget {
  const _HubTile({required this.icon, required this.title, required this.info, required this.onTap});

  final IconData icon;
  final String title;
  final String info;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.kp;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Semantics(
        button: true,
        label: '$title, $info',
        excludeSemantics: true,
        child: Material(
          color: c.surface,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: c.line)),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 64),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                child: Row(children: [
                  Icon(icon, size: 30, color: c.ink),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(title, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
                      Text(info, style: TextStyle(fontSize: 16, color: c.ink2)),
                    ]),
                  ),
                  Icon(Icons.chevron_right, color: c.ink2),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
