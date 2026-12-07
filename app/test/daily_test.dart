import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kissenpost/app/app_state.dart';
import 'package:kissenpost/app/vault.dart';
import 'package:kissenpost/features/daily/daily_page.dart';
import 'package:kissenpost/features/daily/meds.dart';
import 'package:kissenpost/features/daily/pdf.dart';
import 'package:kissenpost/features/daily/report_page.dart';
import 'package:kissenpost/features/daily/store.dart';
import 'package:kissenpost/main.dart';

import 'fake_core.dart';

void main() {
  Future<AppState> start(WidgetTester tester, FakeCore core) async {
    tester.view.physicalSize = const Size(1200, 6000);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final state = AppState(core);
    await tester.pumpWidget(KissenpostApp(state: state, sync: false, openVault: fakeVault(FakeCore(me: 'vault-me'))));
    await tester.pump();
    await tester.tap(find.text('Alltag'));
    await tester.pumpAndSettle();
    return state;
  }

  test('Uhrzeiten werden verständlich gelesen', () {
    expect(parseTimes('8, 20.30'), ['08:00', '20:30']);
    expect(parseTimes('20:00 08:00 08:00'), ['08:00', '20:00']);
    expect(parseTimes('25:00'), isNull);
    expect(parseTimes('morgens'), isNull);
    expect(parseTimes(''), isEmpty);
  });

  testWidgets('Aufgaben: anlegen, übernehmen, abhaken, löschen', (tester) async {
    final core = FakeCore()..seedCircle();
    final state = await start(tester, core);
    await tester.tap(find.text('Aufgaben'));
    await tester.pumpAndSettle();
    expect(find.text('Keine offenen Aufgaben.'), findsOneWidget);
    await tester.tap(find.text('Aufgabe anlegen'));
    await tester.pumpAndSettle();
    // Pflichtfeld
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    expect(find.text('Bitte fülle „Was ist zu tun“ aus.'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Rezept abholen');
    await tester.tap(find.text('Morgen'));
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    final task = state.items('tasks').single;
    expect(task.value['title'], 'Rezept abholen');
    expect(task.value['when'], 'Morgen');
    expect(find.text('Rezept abholen'), findsOneWidget);

    await tester.tap(find.text('Übernehme ich'));
    await tester.pumpAndSettle();
    expect(state.item('tasks', task.key)!['taken_by'], 'dev-me');
    expect(find.text('Morgen, Du kümmerst dich'), findsOneWidget);

    // Ändern behält, wer übernommen hat
    await tester.tap(find.byTooltip('Rezept abholen ändern'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Rezept und Tabletten abholen');
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    expect(state.item('tasks', task.key)!['title'], 'Rezept und Tabletten abholen');
    expect(state.item('tasks', task.key)!['taken_by'], 'dev-me');

    await tester.tap(find.byTooltip('Rezept und Tabletten abholen abhaken'));
    await tester.pumpAndSettle();
    expect(state.item('tasks', task.key)!['done'], true);
    expect(find.text('Erledigt'), findsOneWidget);

    // Löschen nur nach Rückfrage
    await tester.tap(find.byTooltip('Rezept und Tabletten abholen löschen'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Abbrechen'));
    await tester.pumpAndSettle();
    expect(state.items('tasks'), hasLength(1));
    await tester.tap(find.byTooltip('Rezept und Tabletten abholen löschen'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Löschen').last);
    await tester.pumpAndSettle();
    expect(state.items('tasks'), isEmpty);
  });

  testWidgets('Medikamente: Zeiten prüfen, heute als genommen eintragen', (tester) async {
    final core = FakeCore()..seedCircle();
    final state = await start(tester, core);
    await tester.tap(find.text('Medikamente'));
    await tester.pumpAndSettle();
    expect(find.text('Für heute ist nichts geplant.'), findsOneWidget);
    await tester.tap(find.text('Medikament eintragen'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(0), 'Magnesium');
    await tester.enterText(find.byType(TextField).at(1), '1 Tablette');
    await tester.enterText(find.byType(TextField).at(2), 'abends');
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    expect(find.text('Bitte gib Uhrzeiten so ein: 08:00, 20:00'), findsOneWidget);
    await tester.enterText(find.byType(TextField).at(2), '0:00, 23.59');
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    expect(state.items('meds'), isEmpty, reason: 'nicht im Pflegekreis, nur im Bereich der Vertrauten');
    final med = state.vItems('meds').single;
    expect(med.value['times'], ['00:00', '23:59']);
    expect(dosesToday(state), hasLength(2));
    expect(medsDue(state).first.time, '00:00', reason: '00:00 ist immer schon fällig');

    await tester.tap(find.text('Genommen').first);
    await tester.pumpAndSettle();
    final log = state.vItems('medlog').single;
    expect(log.key, '${med.key}_${dateKey(DateTime.now())}_0000');
    expect(find.textContaining('eingetragen von Du'), findsOneWidget);
    expect(medsDue(state).where((d) => d.time == '00:00'), isEmpty);
    // Zurücknehmen
    await tester.tap(find.byTooltip('Eintrag für Magnesium um 00:00 Uhr zurücknehmen'));
    await tester.pumpAndSettle();
    expect(state.vItems('medlog'), isEmpty);
  });

  testWidgets('Tagebuch bleibt auf dem Gerät, ein Eintrag je Tag', (tester) async {
    final core = FakeCore()..seedCircle();
    final state = await start(tester, core);
    final sentBefore = core.log.where((c) => c['cmd'] == 'submit').length;
    await tester.tap(find.text('Tagebuch'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tag eintragen'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Erschöpfung mehr'));
    await tester.pump();
    await tester.tap(find.byTooltip('Erschöpfung mehr'));
    await tester.pumpAndSettle();
    expect(find.text('2 von 10'), findsOneWidget);
    await tester.tap(find.text('Crash-Tag: Nein'));
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    final today = dateKey(DateTime.now());
    final diary = state.local['diary'] as Map<String, dynamic>;
    expect((diary[today] as Map)['erschoepfung'], 2);
    expect((diary[today] as Map)['crash'], true);
    expect(core.log.where((c) => c['cmd'] == 'submit'), hasLength(sentBefore), reason: 'nichts davon geht an den Kreis');
    expect(state.vault!.items('diary'), isEmpty, reason: 'auch nicht an Vertraute, solange nicht geteilt');
    expect(find.text('Heute'), findsWidgets);
    // Zweiter Eintrag am selben Tag ersetzt den ersten
    await tester.tap(find.text('Tag eintragen'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Schmerz mehr'));
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    expect((state.local['diary'] as Map), hasLength(1));
    expect(((state.local['diary'] as Map)[today] as Map)['schmerz'], 1);
  });

  test('Arztbericht rechnet nur mit Einträgen im Zeitraum', () {
    final core = FakeCore()..seedCircle();
    core.local['diary'] = <String, dynamic>{
      '2026-12-01': <String, dynamic>{'date': '2026-12-01', 'erschoepfung': 8, 'schmerz': 4, 'fog': 6, 'ortho': 2, 'schlaf': 3, 'pem': true, 'crash': true, 'note': 'Nach Arzttermin'},
      '2026-12-05': <String, dynamic>{'date': '2026-12-05', 'erschoepfung': 5, 'schmerz': 2, 'fog': 3, 'ortho': 2, 'schlaf': 6},
      '2026-10-01': <String, dynamic>{'date': '2026-10-01', 'erschoepfung': 10, 'schmerz': 10, 'fog': 10, 'ortho': 10, 'schlaf': 0, 'crash': true},
    };
    core.remote('dev-me', {'k': 'put', 'c': 'meds', 'i': 'm1', 'v': {'name': 'Magnesium', 'dose': '1 Tablette', 'times': ['08:00', '20:00']}});
    final state = AppState(core);
    VaultService(state, fakeVault(FakeCore(me: 'vault-me')));
    expect(state.items('meds'), isEmpty, reason: 'ist in den Bereich umgezogen');
    final text = buildReport(state, 14, now: DateTime(2026, 12, 7));
    expect(text, contains('Zeitraum: 24.11.2026 bis 07.12.2026 (14 Tage)'));
    expect(text, contains('Einträge: 2'));
    expect(text, contains('Erschöpfung: 6,5 (höchster Wert 8)'));
    expect(text, contains('Schlaf: 4,5 (höchster Wert 6)'));
    expect(text, contains('Crash-Tage: 1'));
    expect(text, contains('(PEM): 1'));
    expect(text, contains('Magnesium, 1 Tablette, 08:00 und 20:00 Uhr'));
    expect(text, contains('Nach Arzttermin'));
    expect(text, isNot(contains('01.10.2026')));
    expect(buildReport(state, 180, now: DateTime(2026, 12, 7)), contains('Einträge: 3'));
    expect(buildReport(AppState(FakeCore()..seedCircle()), 14), contains('keine Einträge'));
  });

  test('PDF: gültiger Aufbau, Umlaute, Umbruch und mehrere Seiten', () {
    expect(wrapLines('eins zwei drei vier', width: 9), ['eins zwei', 'drei vier']);
    expect(wrapLines('  eingerückt und lang genug', width: 14), ['  eingerückt', '  und lang', '  genug']);
    final long = List.generate(120, (i) => 'Zeile ${i + 1}: Erschöpfung „stark“ (8)').join('\n');
    final pdf = buildPdf(title: 'Verlaufsbericht für Mia', text: long, footer: 'Erstellt mit Kissenpost');
    final text = String.fromCharCodes(pdf);
    expect(text, startsWith('%PDF-1.4'));
    expect(text.trimRight(), endsWith('%%EOF'));
    expect(text, contains('/Count 3'));
    expect(text, contains('Seite 3 von 3'));
    expect(text, contains(r'Ersch\366pfung \204stark\223 \(8\)'), reason: 'Umlaute und Anführungszeichen in WinAnsi, Klammern maskiert');
    // Die Tabelle am Ende zeigt auf die Objekte
    final xref = int.parse(RegExp(r'startxref\n(\d+)').firstMatch(text)!.group(1)!);
    expect(text.substring(xref, xref + 4), 'xref');
    final first = RegExp(r'\n(\d{10}) 00000 n ').firstMatch(text.substring(xref))!.group(1)!;
    expect(text.substring(int.parse(first)), startsWith('1 0 obj'));
    expect(pdf.every((b) => b < 0x80), isTrue, reason: 'nur ASCII, damit alle Längen stimmen');
  });

  testWidgets('Pflegende sehen kein Tagebuch, der Notruf steht auch auf Unterseiten', (tester) async {
    final core = FakeCore(me: 'dev-ben', admin: false)..seedCircle(role: 'carer', name: 'Ben');
    core.addMember('dev-mia', 'Mia', role: 'patient');
    final state = await start(tester, core);
    expect(find.text('Tagebuch'), findsNothing);
    expect(find.text('Arztbericht'), findsNothing);
    await tester.tap(find.text('Einkauf'));
    await tester.pumpAndSettle();
    core.remote('dev-mia', {'k': 'put', 'c': 'sos', 'i': 's1', 'v': {'active': true}});
    state.reload();
    await tester.pumpAndSettle();
    expect(find.text('Notruf von Mia'), findsOneWidget);
    expect(find.text('Ich komme'), findsOneWidget);
  });

  testWidgets('Größte Textstufe: Alltag und Formulare laufen nicht über', (tester) async {
    final core = FakeCore()..seedCircle();
    core.local['scale'] = 3;
    tester.view.physicalSize = const Size(640, 12000);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final state = AppState(core);
    await tester.pumpWidget(KissenpostApp(state: state, sync: false, openVault: fakeVault(FakeCore(me: 'vault-me'))));
    await tester.pump();
    await tester.tap(find.text('Alltag'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    for (final spec in [eventsSpec, shopSpec, medsSpec, diarySpec]) {
      await tester.tap(find.text(spec.title));
      await tester.pumpAndSettle();
      await tester.tap(find.text(spec.addLabel));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: spec.title);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
    }
  });

  test('Bitten: Ablauf und Empfänger', () {
    final core = FakeCore(me: 'dev-ben', admin: false)..seedCircle(role: 'carer', name: 'Ben');
    core.addMember('dev-mia', 'Mia', role: 'patient');
    core.addMember('dev-cem', 'Cem');
    final now = DateTime.now().millisecondsSinceEpoch;
    core.remote('dev-mia', {'k': 'put', 'c': 'requests', 'i': 'alle', 'v': {'text': 'Wasser'}});
    core.remote('dev-mia', {'k': 'put', 'c': 'requests', 'i': 'mich', 'v': {'text': 'Tee', 'to': 'dev-ben'}});
    core.remote('dev-mia', {'k': 'put', 'c': 'requests', 'i': 'cem', 'v': {'text': 'Post', 'to': 'dev-cem'}});
    core.remote('dev-mia', {'k': 'put', 'c': 'requests', 'i': 'alt', 'v': {'text': 'Fenster', 'exp': now - 1000}});
    core.remote('dev-mia', {'k': 'put', 'c': 'requests', 'i': 'frisch', 'v': {'text': 'Decke', 'exp': now + 60000}});
    core.remote('dev-mia', {'k': 'put', 'c': 'requests', 'i': 'läuft', 'v': {'text': 'Suppe', 'exp': now - 1000, 'taken': true, 'taken_by': 'dev-ben'}});
    final state = AppState(core);
    expect(state.openRequests.map((e) => e.value['text']).toSet(), {'Wasser', 'Tee', 'Decke', 'Suppe'}, reason: 'nicht die für Cem, nicht die abgelaufene, aber die übernommene');

    // Eigene Bitte mit Ablauf und Empfänger
    core.local['req_exp_min'] = 30;
    state.reload();
    state.addRequest('Hilfe', to: 'dev-cem');
    final mine = state.openRequests.firstWhere((e) => e.value['text'] == 'Hilfe').value;
    expect(mine['to'], 'dev-cem');
    expect((mine['exp'] as int) - now, inInclusiveRange(29 * 60000, 31 * 60000));
  });

  testWidgets('Bitte gezielt an eine Person senden', (tester) async {
    final core = FakeCore()..seedCircle();
    core.addMember('dev-ben', 'Ben');
    tester.view.physicalSize = const Size(1200, 6000);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final state = AppState(core);
    await tester.pumpWidget(KissenpostApp(state: state, sync: false, openVault: fakeVault(FakeCore(me: 'vault-me'))));
    await tester.pump();
    await tester.tap(find.text('An: Alle'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ben').last);
    await tester.pumpAndSettle();
    expect(find.text('An: Ben'), findsOneWidget);
    await tester.tap(find.text('Verschwindet: nie von selbst'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('nach 1 Stunde'));
    await tester.pumpAndSettle();
    expect(core.local['req_exp_min'], 60);
    await tester.tap(find.text('Wasser bitte'));
    await tester.pump();
    final r = state.openRequests.single.value;
    expect(r['to'], 'dev-ben');
    expect(r['exp'], isNotNull);
    expect(find.textContaining('nur an Ben'), findsOneWidget);
  });

  testWidgets('Besuchsregeln festlegen und lesen', (tester) async {
    final core = FakeCore()..seedCircle();
    final state = await start(tester, core);
    expect(find.text('Noch nicht festgelegt'), findsOneWidget);
    await tester.tap(find.text('Besuchsregeln'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Regeln festlegen'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('10 Minuten'));
    await tester.tap(find.text('Leise sprechen: Nein'));
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    expect(state.item('visit', 'rules')!['max'], '10 Minuten');
    expect(find.text('Besuch höchstens 10 Minuten'), findsOneWidget);
    expect(find.text('Bitte leise sprechen'), findsOneWidget);
    expect(find.text('Bitte vorher ankündigen'), findsNothing);
  });

  testWidgets('Tagesplan blendet vergangene Tage aus, Fristen zeigen Überfälliges', (tester) async {
    final core = FakeCore()..seedCircle();
    final today = dateKey(DateTime.now());
    core.remote('dev-me', {'k': 'put', 'c': 'plan', 'i': 'alt', 'v': {'title': 'Gestern geruht', 'date': '2020-01-01', 'level': 'Ruhe'}});
    core.remote('dev-me', {'k': 'put', 'c': 'plan', 'i': 'neu', 'v': {'title': 'Mittagsruhe', 'date': today, 'time': '12:00', 'to': '14:00', 'level': 'Ruhe'}});
    core.remote('dev-me', {'k': 'put', 'c': 'deadlines', 'i': 'd1', 'v': {'title': 'Widerspruch', 'date': '2020-01-01'}});
    await start(tester, core);
    expect(find.text('1 heute'), findsOneWidget);
    await tester.tap(find.text('Tagesplan'));
    await tester.pumpAndSettle();
    expect(find.text('Mittagsruhe'), findsOneWidget);
    expect(find.text('Heute, 12:00 bis 14:00 Uhr, Ruhe'), findsOneWidget);
    expect(find.text('Gestern geruht'), findsNothing);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Fristen'));
    await tester.pumpAndSettle();
    expect(find.textContaining('überfällig'), findsOneWidget);
  });
}
