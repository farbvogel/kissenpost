import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kissenpost/app/app_state.dart';
import 'package:kissenpost/design/widgets.dart';
import 'package:kissenpost/main.dart';

import 'fake_core.dart';

void main() {
  Future<AppState> start(WidgetTester tester, FakeCore core) async {
    tester.view.physicalSize = const Size(1200, 6000);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final state = AppState(core);
    await tester.pumpWidget(KissenpostApp(state: state, sync: false));
    await tester.pump();
    return state;
  }

  Future<void> type(WidgetTester tester, String pin) async {
    for (final d in pin.split('')) {
      await tester.tap(find.text(d));
    }
    await tester.tap(find.byIcon(Icons.check));
    await tester.pump();
  }

  testWidgets('Gesperrt: falsche PIN bleibt draußen, richtige öffnet', (tester) async {
    final core = FakeCore()
      ..seedCircle()
      ..pin = '4711';
    final state = await start(tester, core);
    expect(find.text('Kissenpost ist gesperrt'), findsOneWidget);
    expect(find.byType(SosButton), findsNothing);
    expect(find.text('Offene Bitten'), findsNothing, reason: 'kein Inhalt hinter der Sperre');
    await type(tester, '12');
    expect(find.text('Die PIN hat mindestens 4 Ziffern.'), findsOneWidget);
    await type(tester, '34');
    expect(find.text('Die PIN stimmt nicht.'), findsOneWidget);
    expect(state.locked, isTrue);
    await type(tester, '4711');
    expect(state.locked, isFalse);
    expect(find.byType(SosButton), findsOneWidget);
    // Verlassen der App sperrt wieder
    state.lockNow();
    await tester.pump();
    expect(find.text('Kissenpost ist gesperrt'), findsOneWidget);
  });

  testWidgets('Notruf vom Sperrbildschirm: 5 Sekunden Countdown, abbrechbar', (tester) async {
    final core = FakeCore()
      ..seedCircle()
      ..pin = '4711';
    final state = await start(tester, core);
    await tester.tap(find.text('Notruf'));
    await tester.pump();
    expect(find.text('Notruf geht in 5 Sekunden raus'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('Notruf geht in 2 Sekunden raus'), findsOneWidget);
    await tester.tap(find.text('Abbrechen'));
    await tester.pump(const Duration(seconds: 5));
    expect(state.activeSos, isEmpty, reason: 'abgebrochen');

    await tester.tap(find.text('Notruf'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 4900));
    expect(state.activeSos, isEmpty, reason: 'noch im Countdown');
    await tester.pump(const Duration(milliseconds: 200));
    expect(state.activeSos, hasLength(1));
    expect(core.log.lastWhere((c) => c['cmd'] == 'submit')['urgent'], true);
    expect(find.text('Notruf gesendet'), findsOneWidget);
    expect(state.locked, isTrue, reason: 'der Notruf entsperrt nicht');
  });

  testWidgets('Pflegende sehen gesperrt keinen Notruf-Knopf, aber eingehende Notrufe', (tester) async {
    final core = FakeCore(me: 'dev-ben', admin: false)
      ..seedCircle(role: 'carer', name: 'Ben')
      ..pin = '1234';
    core.addMember('dev-mia', 'Mia', role: 'patient');
    core.remote('dev-mia', {'k': 'put', 'c': 'sos', 'i': 's1', 'v': {'active': true}});
    await start(tester, core);
    expect(find.text('Notruf'), findsNothing);
    expect(find.text('Notruf von Mia'), findsOneWidget);
    expect(find.text('Ich komme'), findsOneWidget);
  });

  testWidgets('Sperre einschalten, ändern, ausschalten', (tester) async {
    final core = FakeCore()..seedCircle();
    final state = await start(tester, core);
    await tester.tap(find.text('Mehr'));
    await tester.pumpAndSettle();
    Finder field(String label) => find.descendant(of: find.ancestor(of: find.text(label), matching: find.byType(KpField)), matching: find.byType(TextField));
    await tester.enterText(field('PIN (4 bis 8 Ziffern)'), '4711');
    await tester.enterText(field('PIN wiederholen'), '4712');
    await tester.tap(find.text('Sperre einschalten'));
    await tester.pumpAndSettle();
    expect(find.text('Die beiden Eingaben sind verschieden.'), findsOneWidget);
    expect(state.lockEnabled, isFalse);
    await tester.enterText(field('PIN wiederholen'), '4711');
    await tester.tap(find.text('Sperre einschalten'));
    await tester.pumpAndSettle();
    expect(core.pin, '4711');
    expect(state.locked, isFalse, reason: 'bleibt bis zum Verlassen offen');
    // Ausschalten nur mit der richtigen PIN
    await tester.enterText(field('Bisherige PIN'), '0000');
    await tester.tap(find.text('Sperre ausschalten'));
    await tester.pumpAndSettle();
    expect(find.text('Die bisherige PIN stimmt nicht.'), findsOneWidget);
    expect(core.pin, '4711');
    await tester.enterText(field('Bisherige PIN'), '4711');
    await tester.tap(find.text('Sperre ausschalten'));
    await tester.pumpAndSettle();
    expect(core.pin, isNull);
  });

  testWidgets('Mitverwalten lassen nur nach Rückfrage', (tester) async {
    final core = FakeCore()..seedCircle();
    core.addMember('dev-ben', 'Ben');
    final state = await start(tester, core);
    await tester.tap(find.text('Kreis'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Tipp: Lass eine Vertrauensperson mitverwalten'), findsOneWidget);
    await tester.tap(find.byTooltip('Ben mitverwalten lassen'));
    await tester.pumpAndSettle();
    expect(core.coAdmins, isEmpty);
    await tester.tap(find.text('Mitverwalten lassen'));
    await tester.pumpAndSettle();
    expect(core.coAdmins, ['dev-ben']);
    expect(state.admins, ['dev-me', 'dev-ben']);
    expect(find.text('Pflegeperson, verwaltet den Kreis'), findsOneWidget);
    expect(find.byTooltip('Ben mitverwalten lassen'), findsNothing);
  });
}
