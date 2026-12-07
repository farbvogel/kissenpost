import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kissenpost/design/theme.dart';
import 'package:kissenpost/design/tokens.dart';
import 'package:kissenpost/design/widgets.dart';

void main() {
  Widget wrap(Widget w) => MaterialApp(theme: buildTheme(kpNacht), home: Scaffold(body: w));

  testWidgets('Notruf löst erst nach 2 Sekunden aus', (tester) async {
    var fired = 0;
    await tester.pumpWidget(wrap(SosButton(onTriggered: () => fired++)));
    final g = await tester.startGesture(tester.getCenter(find.byType(SosButton)));
    // Erstes Bild nach dem Drücken: ab hier läuft die Zeit des Knopfs
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1900));
    expect(fired, 0);
    await tester.pump(const Duration(milliseconds: 200));
    expect(fired, 1);
    await g.up();
  });

  testWidgets('Loslassen bricht den Notruf ab', (tester) async {
    var fired = 0;
    await tester.pumpWidget(wrap(SosButton(onTriggered: () => fired++)));
    final g = await tester.startGesture(tester.getCenter(find.byType(SosButton)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1000));
    await g.up();
    await tester.pump(const Duration(seconds: 3));
    expect(fired, 0);
  });

  testWidgets('Zittern bricht den Notruf nicht ab, Wegziehen schon', (tester) async {
    var fired = 0;
    await tester.pumpWidget(wrap(SosButton(onTriggered: () => fired++)));
    final center = tester.getCenter(find.byType(SosButton));
    final g = await tester.startGesture(center);
    await tester.pump();
    await g.moveBy(const Offset(6, -5));
    await tester.pump(const Duration(milliseconds: 1000));
    await g.moveBy(const Offset(-9, 7));
    await tester.pump(const Duration(milliseconds: 1100));
    expect(fired, 1);
    await g.up();

    final g2 = await tester.startGesture(center);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await g2.moveBy(const Offset(0, 60));
    await tester.pump(const Duration(milliseconds: 2000));
    await g2.up();
    expect(fired, 1, reason: 'Wegziehen (Scrollen) bricht ab');
  });

  test('Alle Farbschemas haben jede Statusfarbe', () {
    for (final t in kpThemes.values) {
      expect(t.status.keys.toSet(), Level.values.toSet());
      expect(t.statusBg.keys.toSet(), Level.values.toSet());
    }
  });
}
