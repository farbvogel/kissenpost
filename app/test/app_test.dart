import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kissenpost/app/app_state.dart';
import 'package:kissenpost/design/widgets.dart';
import 'package:kissenpost/main.dart';

import 'fake_core.dart';

void main() {
  Future<AppState> start(WidgetTester tester, FakeCore core) async {
    // Hohes Fenster, damit Listen alle Karten aufbauen
    tester.view.physicalSize = const Size(1200, 6000);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final state = AppState(core);
    await tester.pumpWidget(KissenpostApp(state: state, sync: false));
    await tester.pump();
    return state;
  }

  Map<String, Object?> lastSubmit(FakeCore core) => core.log.lastWhere((c) => c['cmd'] == 'submit');

  testWidgets('Einrichtung: gepflegte Person legt einen Kreis an', (tester) async {
    final core = FakeCore();
    await start(tester, core);
    expect(find.text('Willkommen'), findsOneWidget);
    await tester.tap(find.text('Ich werde gepflegt'));
    await tester.pump();
    expect(core.local['role'], 'patient');
    // Darstellung wirkt sofort
    await tester.tap(find.text('Tag'));
    await tester.pump();
    expect(core.local['theme'], 'tag');
    await tester.tap(find.text('Weiter'));
    await tester.pump();
    // Ohne Namen geht es nicht weiter
    await tester.enterText(find.byType(TextField).at(2), 'https://relay.example.de');
    await tester.tap(find.text('Kreis anlegen'));
    await tester.pump();
    expect(find.text('Bitte gib deinen Namen ein.'), findsOneWidget);
    await tester.enterText(find.byType(TextField).at(0), 'Mia');
    await tester.tap(find.text('Kreis anlegen'));
    await tester.pump();
    expect(core.relay, 'https://relay.example.de');
    expect(find.text('Offene Bitten'), findsOneWidget, reason: 'Heute-Seite');
    expect(find.byType(SosButton), findsOneWidget);
  });

  testWidgets('Einrichtung: nur https wird als Server angenommen', (tester) async {
    final core = FakeCore();
    await start(tester, core);
    await tester.tap(find.text('Ich pflege oder helfe'));
    await tester.pump();
    await tester.tap(find.text('Weiter'));
    await tester.pump();
    await tester.enterText(find.byType(TextField).at(0), 'Ben');
    await tester.enterText(find.byType(TextField).at(1), 'KP-7K4Q-92XM');
    await tester.enterText(find.byType(TextField).at(2), 'http://relay.example.de');
    await tester.tap(find.text('Beitritt anfragen'));
    await tester.pump();
    expect(find.text('Die Server-Adresse beginnt mit https://'), findsOneWidget);
    expect(core.relay, isNull);
    await tester.enterText(find.byType(TextField).at(2), 'https://relay.example.de');
    await tester.tap(find.text('Beitritt anfragen'));
    await tester.pump();
    expect(find.text('Beitritt angefragt'), findsOneWidget);
    // Sobald die Nummer da ist, muss auch die eingeladene Person bestätigen
    core.join = {'state': 'waiting_admit', 'safety_number': '482 913 075 266', 'confirmed': false, 'qr': false};
    final state = AppScope.of(tester.element(find.text('Beitritt angefragt')));
    state.reload();
    await tester.pump();
    expect(find.text('913'), findsOneWidget);
    await tester.tap(find.text('Nummer ist auf beiden Geräten gleich'));
    await tester.pump();
    expect(core.join!['confirmed'], true);
    expect(find.text('Nummer ist auf beiden Geräten gleich'), findsNothing);
  });

  testWidgets('Notruf: erst nach 2 Sekunden Halten, dringend und nur einmal', (tester) async {
    final core = FakeCore()..seedCircle();
    final state = await start(tester, core);
    final g = await tester.startGesture(tester.getCenter(find.byType(SosButton)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1900));
    expect(state.activeSos, isEmpty);
    await tester.pump(const Duration(milliseconds: 200));
    await g.up();
    await tester.pump();
    expect(state.activeSos.length, 1);
    expect(lastSubmit(core)['urgent'], true);
    expect(find.text('Notruf gesendet'), findsOneWidget);
    // Ein zweites Halten löst keinen zweiten Notruf aus
    final g2 = await tester.startGesture(tester.getCenter(find.byType(SosButton)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 2100));
    await g2.up();
    await tester.pump();
    expect(state.activeSos.length, 1);
    // Antwort aus dem Kreis
    core.addMember('dev-ben', 'Ben');
    core.remote('dev-ben', {'k': 'claim', 'c': 'sos', 'i': state.activeSos.first.key, 'v': {'k': 'ack', 'v': true}});
    state.reload();
    await tester.pump();
    expect(find.text('Ben kommt'), findsOneWidget);
    await tester.tap(find.text('Notruf beenden'));
    await tester.pump();
    expect(state.activeSos, isEmpty);
  });

  testWidgets('Pflegende sehen Notruf, Status und Bitten und können übernehmen', (tester) async {
    final core = FakeCore(me: 'dev-ben', admin: false)..seedCircle(role: 'carer', name: 'Ben');
    core.addMember('dev-mia', 'Mia', role: 'patient');
    core.remote('dev-mia', {'k': 'put', 'c': 'status', 'i': 'current', 'v': {'level': 'crash', 'battery': 2}});
    core.remote('dev-mia', {'k': 'put', 'c': 'requests', 'i': 'r1', 'v': {'text': 'Wasser bitte'}});
    core.remote('dev-mia', {'k': 'put', 'c': 'sos', 'i': 's1', 'v': {'active': true}});
    final state = await start(tester, core);
    expect(find.byType(SosButton), findsNothing, reason: 'Notruf-Knopf nur bei der gepflegten Person');
    expect(find.text('Notruf von Mia'), findsOneWidget);
    expect(find.text('Crash'), findsOneWidget);
    expect(find.text('Energie 2 von 10'), findsOneWidget);
    await tester.tap(find.text('Ich komme'));
    await tester.pump();
    expect(state.activeSos.first.value['ack_by'], 'dev-ben');
    expect(find.text('Du hast zugesagt.'), findsNothing, reason: 'Text steht mit Uhrzeit in einer Zeile');
    expect(find.textContaining('Du hast zugesagt.'), findsOneWidget);
    await tester.tap(find.text('Übernehme ich'));
    await tester.pump();
    expect(state.item('requests', 'r1')!['taken_by'], 'dev-ben');
    await tester.tap(find.text('Erledigt').last);
    await tester.pump();
    expect(state.openRequests, isEmpty);
  });

  testWidgets('Bitte senden und Chat', (tester) async {
    final core = FakeCore()..seedCircle();
    final state = await start(tester, core);
    await tester.tap(find.text('Wasser bitte'));
    await tester.pump();
    expect(state.openRequests.single.value['text'], 'Wasser bitte');
    expect(lastSubmit(core)['notify'], true);
    await tester.tap(find.text('Chat'));
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'Hallo zusammen');
    await tester.tap(find.byTooltip('Senden'));
    await tester.pump();
    expect(find.text('Hallo zusammen'), findsOneWidget);
    expect(state.items('chat').single.value['text'], 'Hallo zusammen');
  });

  testWidgets('Einladen: Code erscheint, Beitritt nur nach Bestätigung', (tester) async {
    final core = FakeCore()..seedCircle();
    final state = await start(tester, core);
    await tester.tap(find.text('Kreis'));
    await tester.pump();
    await tester.tap(find.text('Pflegeperson einladen'));
    await tester.pump();
    expect(find.text('KP-7K4Q-92XM'), findsOneWidget);
    // Die Anfrage ist geprüft: Karte auf Heute mit Sicherheitsnummer
    core.invites.first
      ..['state'] = 'ready'
      ..['name'] = 'Ben'
      ..['safety_number'] = '482 913 075 266';
    state.reload();
    await tester.tap(find.text('Heute'));
    await tester.pump();
    expect(find.text('Ben möchte beitreten'), findsOneWidget);
    expect(find.text('482'), findsOneWidget);
    expect(core.log.any((c) => c['cmd'] == 'invite_admit'), isFalse);
    await tester.tap(find.text('Nummer stimmt, zulassen'));
    await tester.pump();
    expect(core.log.any((c) => c['cmd'] == 'invite_admit'), isTrue);
  });

  testWidgets('Größte Textstufe: Heute läuft nicht über', (tester) async {
    final core = FakeCore()..seedCircle();
    core.local['scale'] = 3;
    core.remote('dev-me', {'k': 'put', 'c': 'requests', 'i': 'r1', 'v': {'text': 'Bitte die Tabletten aus der Küche bringen und ein Glas Wasser dazu'}});
    tester.view.physicalSize = const Size(640, 12000);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final state = AppState(core);
    await tester.pumpWidget(KissenpostApp(state: state, sync: false));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
