import 'package:flutter/material.dart';

import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets.dart';
import '../home_page.dart';
import 'store.dart';

/// Formular für einen Eintrag. Gibt die Werte zurück oder `null` bei Abbruch.
class EditPage extends StatefulWidget {
  const EditPage({super.key, required this.title, required this.fields, this.item});

  final String title;
  final List<FieldSpec> fields;
  final Item? item;

  @override
  State<EditPage> createState() => _EditPageState();
}

class _EditPageState extends State<EditPage> {
  final Map<String, TextEditingController> _text = {};
  final Map<String, Object?> _values = {};
  String? _error;

  @override
  void initState() {
    super.initState();
    for (final f in widget.fields) {
      final v = widget.item?[f.key] ?? f.initial;
      switch (f.kind) {
        case FieldKind.text:
        case FieldKind.multi:
          _text[f.key] = TextEditingController(text: v as String? ?? '');
        case FieldKind.times:
          _text[f.key] = TextEditingController(text: v is List ? v.join(', ') : '');
        case FieldKind.choice:
          _values[f.key] = v ?? f.options.first;
        case FieldKind.toggle:
          _values[f.key] = v == true;
        case FieldKind.scale:
          _values[f.key] = (v as num?)?.toInt() ?? 0;
        case FieldKind.date:
          _values[f.key] = v ?? dateKey(DateTime.now());
        case FieldKind.time:
          _values[f.key] = v;
      }
    }
  }

  @override
  void dispose() {
    for (final c in _text.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _save() {
    final out = <String, Object?>{};
    for (final f in widget.fields) {
      switch (f.kind) {
        case FieldKind.text:
        case FieldKind.multi:
          final t = _text[f.key]!.text.trim();
          if (f.required && t.isEmpty) {
            setState(() => _error = 'Bitte fülle „${f.label}“ aus.');
            return;
          }
          if (t.length > (f.kind == FieldKind.multi ? 6000 : 200)) {
            setState(() => _error = '„${f.label}“ ist zu lang.');
            return;
          }
          out[f.key] = t.isEmpty ? null : t;
        case FieldKind.times:
          final times = parseTimes(_text[f.key]!.text);
          if (times == null || (f.required && times.isEmpty)) {
            setState(() => _error = 'Bitte gib Uhrzeiten so ein: 08:00, 20:00');
            return;
          }
          out[f.key] = times;
        default:
          out[f.key] = _values[f.key];
      }
    }
    Navigator.pop(context, out);
  }

  Future<void> _pickDate(FieldSpec f) async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: parseDate(_values[f.key]) ?? now,
      firstDate: DateTime(now.year - 3),
      lastDate: DateTime(now.year + 5),
    );
    if (picked != null) setState(() => _values[f.key] = dateKey(picked));
  }

  Future<void> _pickTime(FieldSpec f) async {
    final old = (_values[f.key] as String?)?.split(':');
    final picked = await showTimePicker(
      context: context,
      initialTime: old == null ? TimeOfDay.now() : TimeOfDay(hour: int.parse(old[0]), minute: int.parse(old[1])),
    );
    if (picked != null) setState(() => _values[f.key] = '${two(picked.hour)}:${two(picked.minute)}');
  }

  Widget _label(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Text(text, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
      );

  Widget _field(FieldSpec f) {
    final c = context.kp;
    switch (f.kind) {
      case FieldKind.text:
      case FieldKind.times:
        return KpField(controller: _text[f.key]!, label: f.label, hint: f.hint);
      case FieldKind.multi:
        return KpField(controller: _text[f.key]!, label: f.label, hint: f.hint, lines: 5);
      case FieldKind.choice:
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _label(f.label),
          for (final o in f.options)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: KpChoice(
                selected: _values[f.key] == o,
                onTap: () => setState(() => _values[f.key] = o),
                child: Text(o, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              ),
            ),
        ]);
      case FieldKind.toggle:
        final on = _values[f.key] == true;
        return KpChoice(
          selected: on,
          onTap: () => setState(() => _values[f.key] = !on),
          child: Text('${f.label}: ${on ? 'Ja' : 'Nein'}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
        );
      case FieldKind.date:
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _label(f.label),
          OutlinedButton.icon(
            onPressed: () => _pickDate(f),
            icon: const Icon(Icons.calendar_today_outlined),
            label: Text(dateText(_values[f.key])),
          ),
        ]);
      case FieldKind.time:
        final t = _values[f.key] as String?;
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _label(f.label),
          Row(children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => _pickTime(f),
                icon: const Icon(Icons.schedule_outlined),
                label: Text(t == null ? 'Uhrzeit wählen' : '$t Uhr'),
              ),
            ),
            if (t != null && !f.required)
              IconButton(
                tooltip: 'Uhrzeit entfernen',
                constraints: const BoxConstraints(minWidth: kpMinTouch, minHeight: kpMinTouch),
                onPressed: () => setState(() => _values[f.key] = null),
                icon: const Icon(Icons.close),
              ),
          ]),
        ]);
      case FieldKind.scale:
        final v = _values[f.key] as int;
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _label(f.label),
          Row(children: [
            SizedBox(
              width: 56,
              height: 56,
              child: IconButton.outlined(
                tooltip: '${f.label} weniger',
                onPressed: v > 0 ? () => setState(() => _values[f.key] = v - 1) : null,
                icon: const Icon(Icons.remove),
              ),
            ),
            Expanded(
              child: Semantics(
                liveRegion: true,
                label: '${f.label} $v von 10',
                excludeSemantics: true,
                child: Text('$v von 10', textAlign: TextAlign.center, style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: c.ink)),
              ),
            ),
            SizedBox(
              width: 56,
              height: 56,
              child: IconButton.outlined(
                tooltip: '${f.label} mehr',
                onPressed: v < 10 ? () => setState(() => _values[f.key] = v + 1) : null,
                icon: const Icon(Icons.add),
              ),
            ),
          ]),
          if (f.hint != null) Text(f.hint!, style: TextStyle(fontSize: 15, color: c.ink2)),
        ]);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.kp;
    return KpPage(
      title: widget.title,
      action: FilledButton(onPressed: _save, child: const Text('Speichern')),
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          for (final f in widget.fields) Padding(padding: const EdgeInsets.only(bottom: 18), child: _field(f)),
          if (_error != null)
            Semantics(
              liveRegion: true,
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(Icons.error_outline, color: c.status[Level.crash]),
                const SizedBox(width: 8),
                Expanded(child: Text(_error!, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700))),
              ]),
            ),
        ],
      ),
    );
  }
}
