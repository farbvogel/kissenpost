import 'package:flutter/material.dart';

import '../../app/app_state.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../circle/circle_page.dart' show confirm;
import '../home_page.dart';
import 'form.dart';
import 'store.dart';

/// Eine Liste mit Anlegen, Ändern, Abhaken und Löschen.
class CollectionPage extends StatelessWidget {
  const CollectionPage({super.key, required this.spec});

  final ListSpec spec;

  Future<void> _edit(BuildContext context, AppState s, {String? id, Item? item}) async {
    final values = await Navigator.push<Map<String, Object?>>(
      context,
      MaterialPageRoute(builder: (_) => EditPage(title: item == null ? spec.addLabel : 'Ändern', fields: spec.fields, item: item)),
    );
    if (values == null) return;
    if (id != null && spec.idOf == null) {
      spec.store.update(s, id, values);
    } else {
      final newId = spec.idOf?.call(values) ?? AppState.newId();
      // Feste Kennung (z. B. je Tag): Wurde der Tag geändert, zieht der Eintrag um
      if (id != null && id != newId) spec.store.delete(s, id);
      values.removeWhere((_, v) => v == null);
      spec.store.create(s, newId, values);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final c = context.kp;
    final all = spec.store.items(s).reversed.where((e) => spec.visible?.call(e.value) ?? true).toList();
    if (spec.sort != null) all.sort(spec.sort);
    final done = spec.doneKey;
    final open = done == null ? all : all.where((e) => e.value[done] != true).toList();
    final finished = done == null ? const <Entry>[] : all.where((e) => e.value[done] == true).toList();
    return KpPage(
      title: spec.title,
      action: spec.readOnly ? null : FilledButton.icon(onPressed: () => _edit(context, s), icon: const Icon(Icons.add), label: Text(spec.addLabel)),
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (spec.note != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(Icons.info_outline, size: 20, color: c.ink2),
                const SizedBox(width: 8),
                Expanded(child: Text(spec.note!, style: TextStyle(fontSize: 16, color: c.ink2, height: 1.3))),
              ]),
            ),
          if (spec.header != null) Padding(padding: const EdgeInsets.only(bottom: 16), child: spec.header!(context)),
          if (all.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Text(spec.empty, style: TextStyle(fontSize: 18, color: c.ink2)),
            ),
          for (final e in open) _tile(context, s, e, false),
          if (finished.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.only(top: 12, bottom: 8),
              child: Row(children: [
                Expanded(child: Text('Erledigt', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: c.ink2))),
                TextButton(
                  onPressed: () async {
                    final ok = await confirm(context, title: 'Erledigte löschen?', text: '${finished.length} erledigte Einträge werden für alle gelöscht.', action: 'Löschen');
                    if (!ok) return;
                    for (final e in finished) {
                      spec.store.delete(s, e.key);
                    }
                  },
                  child: const Text('Erledigte löschen'),
                ),
              ]),
            ),
            for (final e in finished) _tile(context, s, e, true),
          ],
        ],
      ),
    );
  }

  Widget _tile(BuildContext context, AppState s, Entry e, bool isDone) {
    final c = context.kp;
    final item = e.value;
    final title = spec.titleOf(item);
    final subtitle = spec.subtitleOf?.call(s, item) ?? '';
    final extra = isDone ? const <Widget>[] : (spec.extra?.call(context, s, e.key, item) ?? const <Widget>[]);
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(6, 8, 6, 8),
      decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(14), border: Border.all(color: c.line)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (spec.doneKey != null)
                IconButton(
                  tooltip: isDone ? '$title wieder öffnen' : '$title abhaken',
                  constraints: const BoxConstraints(minWidth: kpMinTouch, minHeight: kpMinTouch),
                  onPressed: () => spec.store.update(s, e.key, {spec.doneKey!: !isDone}),
                  icon: Icon(isDone ? Icons.check_box_outlined : Icons.check_box_outline_blank, size: 30),
                )
              else
                const SizedBox(width: 10),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w700,
                        height: 1.3,
                        color: isDone ? c.ink2 : c.ink,
                        decoration: isDone ? TextDecoration.lineThrough : null,
                      ),
                    ),
                    if (subtitle.isNotEmpty) Text(subtitle, style: TextStyle(fontSize: 16, color: c.ink2, height: 1.3)),
                  ]),
                ),
              ),
              if (!spec.readOnly)
                IconButton(
                tooltip: '$title ändern',
                constraints: const BoxConstraints(minWidth: kpMinTouch, minHeight: kpMinTouch),
                onPressed: () => _edit(context, s, id: e.key, item: item),
                icon: const Icon(Icons.edit_outlined),
              ),
              if (!spec.readOnly)
                IconButton(
                tooltip: '$title löschen',
                constraints: const BoxConstraints(minWidth: kpMinTouch, minHeight: kpMinTouch),
                onPressed: () async {
                  final ok = await confirm(context, title: 'Löschen?', text: '„$title“ wird gelöscht.', action: 'Löschen');
                  if (ok) spec.store.delete(s, e.key);
                },
                icon: const Icon(Icons.delete_outline),
              ),
            ],
          ),
          if (extra.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 4, 10, 6),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: extra),
            ),
        ],
      ),
    );
  }
}
