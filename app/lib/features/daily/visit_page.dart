import 'package:flutter/material.dart';

import '../../app/app_state.dart';
import '../../design/theme.dart';
import '../home_page.dart';
import 'form.dart';
import 'store.dart';

const visitLengths = ['5 Minuten', '10 Minuten', '15 Minuten', '30 Minuten', 'Ohne Grenze'];

const visitFields = [
  FieldSpec('max', 'Wie lange höchstens', FieldKind.choice, options: visitLengths, initial: '15 Minuten'),
  FieldSpec('leise', 'Leise sprechen', FieldKind.toggle),
  FieldSpec('duft', 'Kein Parfüm, kein Rauch', FieldKind.toggle),
  FieldSpec('dimm', 'Licht gedimmt lassen', FieldKind.toggle),
  FieldSpec('ankuendigen', 'Vorher ankündigen', FieldKind.toggle),
  FieldSpec('note', 'Sonst noch wichtig', FieldKind.multi),
];

/// Die Regeln als kurze Sätze.
List<String> visitSummary(Item r) => [
      r['max'] == 'Ohne Grenze' || r['max'] == null ? 'Besuch ohne Zeitgrenze' : 'Besuch höchstens ${r['max']}',
      if (r['leise'] == true) 'Bitte leise sprechen',
      if (r['duft'] == true) 'Bitte ohne Parfüm und ohne Rauchgeruch kommen',
      if (r['dimm'] == true) 'Bitte das Licht gedimmt lassen',
      if (r['ankuendigen'] == true) 'Bitte vorher ankündigen',
      if (r['note'] != null) r['note'] as String,
    ];

/// Besuchsregeln: Alle lesen, die gepflegte Person und die Verwaltung ändern.
class VisitPage extends StatelessWidget {
  const VisitPage({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final c = context.kp;
    final rules = s.item('visit', 'rules');
    final canEdit = s.role == Role.patient || s.isAdmin;
    return KpPage(
      title: 'Besuchsregeln',
      action: canEdit
          ? FilledButton(
              onPressed: () async {
                final values = await Navigator.push<Map<String, Object?>>(
                  context,
                  MaterialPageRoute(builder: (_) => EditPage(title: 'Besuchsregeln', fields: visitFields, item: rules)),
                );
                if (values == null) return;
                s.submit([
                  {'k': 'patch', 'c': 'visit', 'i': 'rules', 'v': values},
                ], notify: true);
              },
              child: Text(rules == null ? 'Regeln festlegen' : 'Ändern'),
            )
          : null,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (rules == null)
            Text('Noch keine Regeln festgelegt.', style: TextStyle(fontSize: 18, color: c.ink2))
          else
            for (final line in visitSummary(rules))
              Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Icon(Icons.check_circle_outline, color: c.ink),
                  const SizedBox(width: 12),
                  Expanded(child: Text(line, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, height: 1.3))),
                ]),
              ),
        ],
      ),
    );
  }
}
