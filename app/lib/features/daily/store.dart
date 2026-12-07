import 'package:flutter/material.dart';

import '../../app/app_state.dart';

typedef Item = Map<String, dynamic>;
typedef Entry = MapEntry<String, Item>;

/// Wo eine Liste liegt: im Kreis (verschlüsselt geteilt) oder nur auf diesem Gerät.
abstract class Store {
  const Store();

  List<Entry> items(AppState s);
  void create(AppState s, String id, Map<String, Object?> values);
  void update(AppState s, String id, Map<String, Object?> values);
  void delete(AppState s, String id);
}

/// Eine Sammlung des Kreises. Alle Mitglieder sehen und ändern sie.
class CircleStore extends Store {
  const CircleStore(this.collection, {this.notify = false, this.vault = false});

  final String collection;

  /// Liegt im Bereich für Vertraute: nur die gepflegte Person und ihre Vertrauten haben die Schlüssel.
  final bool vault;

  /// Ob neue Einträge die anderen per Mitteilung wecken.
  final bool notify;

  @override
  List<Entry> items(AppState s) => vault ? s.vItems(collection) : s.items(collection);

  void _send(AppState s, Map<String, Object?> op, {bool notify = false}) => vault ? s.vSubmit([op]) : s.submit([op], notify: notify);

  @override
  void create(AppState s, String id, Map<String, Object?> values) => _send(s, {'k': 'put', 'c': collection, 'i': id, 'v': values}, notify: notify);

  @override
  void update(AppState s, String id, Map<String, Object?> values) => _send(s, {'k': 'patch', 'c': collection, 'i': id, 'v': values});

  @override
  void delete(AppState s, String id) => _send(s, {'k': 'del', 'c': collection, 'i': id});
}

/// Nur auf diesem Gerät (verschlüsselt gespeichert, nie gesendet).
class LocalStore extends Store {
  const LocalStore(this.key);

  final String key;

  Map<String, dynamic> _all(AppState s) => Map<String, dynamic>.of((s.local[key] as Map<String, dynamic>?) ?? const {});

  @override
  List<Entry> items(AppState s) {
    final list = _all(s).entries.map((e) => MapEntry(e.key, e.value as Item)).toList();
    list.sort((a, b) => ((a.value['_cat'] as num?) ?? 0).compareTo((b.value['_cat'] as num?) ?? 0));
    return list;
  }

  @override
  void create(AppState s, String id, Map<String, Object?> values) {
    final all = _all(s);
    final old = all[id] as Item?;
    all[id] = {...values, '_cat': old?['_cat'] ?? DateTime.now().millisecondsSinceEpoch};
    s.setLocal(key, all);
  }

  @override
  void update(AppState s, String id, Map<String, Object?> values) {
    final all = _all(s);
    final item = Map<String, dynamic>.of((all[id] as Item?) ?? {'_cat': DateTime.now().millisecondsSinceEpoch});
    for (final e in values.entries) {
      if (e.value == null) {
        item.remove(e.key);
      } else {
        item[e.key] = e.value;
      }
    }
    all[id] = item;
    s.setLocal(key, all);
  }

  @override
  void delete(AppState s, String id) {
    final all = _all(s)..remove(id);
    s.setLocal(key, all);
  }
}

enum FieldKind { text, multi, choice, toggle, date, time, times, scale }

class FieldSpec {
  const FieldSpec(this.key, this.label, this.kind, {this.hint, this.options = const [], this.required = false, this.initial});

  final String key;
  final String label;
  final FieldKind kind;
  final String? hint;
  final List<String> options;
  final bool required;
  final Object? initial;
}

/// Beschreibt eine Liste: wo sie liegt, welche Felder ein Eintrag hat und wie er angezeigt wird.
class ListSpec {
  const ListSpec({
    required this.title,
    required this.icon,
    required this.store,
    required this.fields,
    required this.addLabel,
    required this.empty,
    required this.titleOf,
    this.subtitleOf,
    this.doneKey,
    this.idOf,
    this.sort,
    this.extra,
    this.header,
    this.note,
    this.visible,
    this.readOnly = false,
  });

  final String title;
  final IconData icon;
  final Store store;
  final List<FieldSpec> fields;
  final String addLabel;
  final String empty;
  final String Function(Item item) titleOf;
  final String Function(AppState s, Item item)? subtitleOf;

  /// Feld zum Abhaken. Erledigte Einträge rutschen nach unten.
  final String? doneKey;

  /// Feste Kennung aus den Werten (z. B. ein Eintrag je Tag). Sonst zufällig.
  final String Function(Map<String, Object?> values)? idOf;
  final int Function(Entry a, Entry b)? sort;

  /// Zusätzliche Knöpfe je Eintrag.
  final List<Widget> Function(BuildContext context, AppState s, String id, Item item)? extra;

  /// Bereich über der Liste.
  final Widget Function(BuildContext context)? header;

  /// Hinweis unter dem Titel, z. B. wer die Liste sieht.
  final String? note;

  /// Blendet Einträge aus (z. B. vergangene Tage). Sie bleiben gespeichert.
  final bool Function(Item item)? visible;

  /// Nur lesen: kein Anlegen, Ändern oder Löschen.
  final bool readOnly;
}

String two(int n) => n.toString().padLeft(2, '0');

/// Datum als sortierbarer Schlüssel JJJJ-MM-TT.
String dateKey(DateTime d) => '${d.year}-${two(d.month)}-${two(d.day)}';

DateTime? parseDate(Object? key) => key is String ? DateTime.tryParse(key) : null;

const _weekdays = ['Montag', 'Dienstag', 'Mittwoch', 'Donnerstag', 'Freitag', 'Samstag', 'Sonntag'];

/// „Heute“, „Morgen“ oder „Montag, 07.12.2026“.
String dateText(Object? key) {
  final d = parseDate(key);
  if (d == null) return '';
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final diff = DateTime(d.year, d.month, d.day).difference(today).inDays;
  if (diff == 0) return 'Heute';
  if (diff == 1) return 'Morgen';
  if (diff == -1) return 'Gestern';
  return '${_weekdays[d.weekday - 1]}, ${two(d.day)}.${two(d.month)}.${d.year}';
}

final _timePattern = RegExp(r'^([01]\d|2[0-3]):[0-5]\d$');

/// „8:00, 20.30“ wird zu ['08:00', '20:30']. `null`, wenn etwas nicht als Uhrzeit lesbar ist.
List<String>? parseTimes(String input) {
  final out = <String>[];
  for (final raw in input.split(RegExp(r'[,;\s]+')).where((p) => p.isNotEmpty)) {
    var t = raw.replaceAll('.', ':');
    if (!t.contains(':')) t = '$t:00';
    if (t.indexOf(':') == 1) t = '0$t';
    if (!_timePattern.hasMatch(t)) return null;
    if (!out.contains(t)) out.add(t);
  }
  out.sort();
  return out;
}

/// Uhrzeit eines Zeitstempels, z. B. „14:05 Uhr“.
String shortClock(Object? millis) {
  final ms = (millis as num?)?.toInt() ?? 0;
  if (ms == 0) return '';
  final t = DateTime.fromMillisecondsSinceEpoch(ms);
  return '${two(t.hour)}:${two(t.minute)} Uhr';
}
