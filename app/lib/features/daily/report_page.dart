import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:kissenpost_core/kissenpost_core.dart';

import '../../app/app_state.dart';
import '../../design/theme.dart';
import '../../design/widgets.dart';
import '../home_page.dart';
import 'daily_page.dart';
import 'pdf.dart';
import 'store.dart';

/// Baut den Bericht als reinen Text. Zahlen kommen nur aus dem Tagebuch, nichts wird gedeutet.
String buildReport(AppState s, int days, {DateTime? now}) {
  final today = now ?? DateTime.now();
  final from = dateKey(today.subtract(Duration(days: days - 1)));
  final entries = diarySpec.store.items(s).where((e) => e.key.compareTo(from) >= 0 && e.key.compareTo(dateKey(today)) <= 0).toList()
    ..sort((a, b) => a.key.compareTo(b.key));
  final b = StringBuffer()
    ..writeln('Verlaufsbericht aus dem Tagebuch')
    ..writeln('Zeitraum: ${dateLong(from)} bis ${dateLong(dateKey(today))} ($days Tage)')
    ..writeln('Einträge: ${entries.length}')
    ..writeln();
  if (entries.isEmpty) {
    b.writeln('In diesem Zeitraum gibt es keine Einträge.');
    return b.toString();
  }
  b.writeln('Durchschnitt (Skala 0 bis 10)');
  for (final (key, label) in diaryScales) {
    final values = entries.map((e) => (e.value[key] as num?)?.toDouble() ?? 0).toList();
    final avg = values.reduce((a, c) => a + c) / values.length;
    final max = values.reduce((a, c) => a > c ? a : c);
    b.writeln('$label: ${avg.toStringAsFixed(1).replaceAll('.', ',')} (höchster Wert ${max.toInt()})');
  }
  b
    ..writeln()
    ..writeln('Tage mit Verschlechterung nach Belastung (PEM): ${entries.where((e) => e.value['pem'] == true).length}')
    ..writeln('Crash-Tage: ${entries.where((e) => e.value['crash'] == true).length}');
  final meds = s.vItems('meds');
  if (meds.isNotEmpty) {
    b
      ..writeln()
      ..writeln('Eingetragene Medikamente');
    for (final m in meds) {
      final v = m.value;
      b.writeln('${v['name']}${v['dose'] == null ? '' : ', ${v['dose']}'}, ${((v['times'] as List?) ?? const []).join(' und ')} Uhr');
    }
  }
  b
    ..writeln()
    ..writeln('Einzelne Tage');
  for (final e in entries) {
    final v = e.value;
    b.writeln([
      dateLong(e.key),
      for (final (key, label) in diaryScales) '$label ${v[key] ?? 0}',
      if (v['pem'] == true) 'PEM',
      if (v['crash'] == true) 'Crash',
    ].join(', '));
    if (v['note'] != null) b.writeln('  ${v['note']}');
  }
  b
    ..writeln()
    ..writeln('Selbst erfasste Angaben, keine ärztliche Bewertung.');
  return b.toString();
}

String dateLong(String key) {
  final d = parseDate(key);
  return d == null ? key : '${two(d.day)}.${two(d.month)}.${d.year}';
}

class ReportPage extends StatefulWidget {
  const ReportPage({super.key, this.save = KpPlatform.saveFile});

  /// Speichert die PDF-Datei an einem Ort, den die Person wählt. In Tests ersetzbar.
  final Future<bool> Function(String name, Uint8List data) save;

  @override
  State<ReportPage> createState() => _ReportPageState();
}

class _ReportPageState extends State<ReportPage> {
  int _days = 30;

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final c = context.kp;
    final report = buildReport(s, _days);
    return KpPage(
      title: 'Arztbericht',
      action: FilledButton.icon(
        onPressed: () {
          Clipboard.setData(ClipboardData(text: report));
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Bericht kopiert')));
        },
        icon: const Icon(Icons.copy_outlined),
        label: const Text('Bericht kopieren'),
      ),
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            'Der Bericht entsteht nur auf diesem Gerät aus deinem Tagebuch. Du kannst ihn als PDF speichern oder kopieren.',
            style: TextStyle(fontSize: 16, color: c.ink2, height: 1.3),
          ),
          const SizedBox(height: 14),
          for (final (days, label) in const [(14, '2 Wochen'), (30, '30 Tage'), (90, '3 Monate'), (180, '6 Monate')])
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: KpChoice(
                selected: _days == days,
                onTap: () => setState(() => _days = days),
                child: Text(label, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              ),
            ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () async {
              final today = DateTime.now();
              final pdf = buildPdf(
                title: 'Verlaufsbericht${s.myName.isEmpty ? '' : ' für ${s.myName}'}',
                text: report,
                footer: 'Erstellt mit Kissenpost am ${dateLong(dateKey(today))}',
              );
              final ok = await widget.save('Verlaufsbericht-${dateKey(today)}.pdf', pdf);
              if (!context.mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(ok ? 'PDF gespeichert' : 'Nicht gespeichert')));
            },
            icon: const Icon(Icons.picture_as_pdf_outlined),
            label: const Text('Als PDF speichern'),
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(14), border: Border.all(color: c.line)),
            child: SelectableText(report, style: TextStyle(fontSize: 16, height: 1.4, color: c.ink)),
          ),
        ],
      ),
    );
  }
}
