import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kissenpost/app/app_state.dart';
import 'package:kissenpost/app/backup.dart';
import 'package:kissenpost/features/settings/backup_page.dart';
import 'package:kissenpost/main.dart';
import 'package:kissenpost_core/kissenpost_core.dart';

import 'fake_core.dart';

void main() {
  test('Sicherungsdatei: beide Speicher, nichts Lesbares, fremde Dateien werden abgelehnt', () {
    final core = FakeCore()..seedCircle();
    final state = AppState(core)..vault = AppState(FakeCore(me: 'vault-me')..seedCircle());
    final file = makeBackup(state, 'a b c');
    final read = readBackup(file);
    expect(read.main, 'c2ljaGVydW5n');
    expect(read.vault, 'c2ljaGVydW5n');
    expect(utf8.decode(file), isNot(contains('Mia')));
    expect(() => readBackup(Uint8List.fromList(utf8.encode('{"x":1}'))), throwsA(isA<CoreException>()));
    expect(() => readBackup(Uint8List.fromList([0, 159, 146, 150])), throwsA(isA<CoreException>()));
    expect(backupFileName(DateTime(2026, 12, 7)), 'Kissenpost-Sicherung-2026-12-07.kissenpost');
  });

  testWidgets('Sicherung erstellen: erst Wörter aufschreiben, dann speichern', (tester) async {
    tester.view.physicalSize = const Size(1200, 5000);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final core = FakeCore()..seedCircle();
    final state = AppState(core);
    String? savedName;
    Uint8List? saved;
    await tester.pumpWidget(KissenpostApp(state: state, sync: false));
    await tester.pump();
    final nav = tester.state<NavigatorState>(find.byType(Navigator));
    nav.push(MaterialPageRoute<void>(
      builder: (_) => BackupPage(save: (name, data) async {
        savedName = name;
        saved = data;
        return true;
      }),
    ));
    await tester.pumpAndSettle();
    expect(find.textContaining('passt sie schon nach etwa einem Tag nicht mehr'), findsOneWidget, reason: 'Hinweis für die Verwaltung');
    expect(find.text('Datei speichern'), findsNothing);
    await tester.tap(find.text('Zwölf Wörter anzeigen'));
    await tester.pumpAndSettle();
    expect(find.text('1. apfel'), findsOneWidget);
    expect(find.text('12. mauer'), findsOneWidget);
    expect(find.text('Datei speichern'), findsNothing);
    await tester.tap(find.text('Ich habe sie aufgeschrieben'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Datei speichern'));
    await tester.pumpAndSettle();
    expect(savedName, endsWith('.kissenpost'));
    expect(readBackup(saved!).main, 'c2ljaGVydW5n');
    expect(core.log.lastWhere((c) => c['cmd'] == 'backup')['words'], 'apfel birne dach eimer feder gabel hafen insel jacke kanne lampe mauer');
    expect(find.textContaining('Gespeichert'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Sicherung einspielen: Datei und Wörter werden geprüft', (tester) async {
    tester.view.physicalSize = const Size(1200, 5000);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final core = FakeCore();
    final state = AppState(core);
    var file = Uint8List.fromList(utf8.encode('kein json'));
    String? restoredWith;
    state.restore = (data, words) {
      if (!words.startsWith('apfel')) throw const CoreException('decrypt');
      restoredWith = words;
      core.seedCircle();
    };
    await tester.pumpWidget(KissenpostApp(state: state, sync: false));
    await tester.pump();
    await tester.tap(find.text('Ich habe eine Sicherung'));
    await tester.pumpAndSettle();
    final page = tester.widget<RestorePage>(find.byType(RestorePage));
    await tester.pumpWidget(KissenpostApp(key: UniqueKey(), state: state, sync: false));
    await tester.pump();
    final nav = tester.state<NavigatorState>(find.byType(Navigator));
    nav.push(MaterialPageRoute<void>(builder: (_) => RestorePage(restore: page.restore, pick: () async => file)));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Datei wählen'));
    await tester.pumpAndSettle();
    expect(find.text('Das ist keine Sicherung von Kissenpost.'), findsOneWidget);
    file = Uint8List.fromList(utf8.encode(jsonEncode({'kissenpost_backup': 1, 'main': 'eA=='})));
    await tester.tap(find.text('Datei wählen'));
    await tester.pumpAndSettle();
    expect(find.text('Datei gewählt. Andere wählen'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'nur drei wörter');
    await tester.tap(find.text('Einspielen'));
    await tester.pumpAndSettle();
    expect(find.text('Es müssen genau zwölf Wörter sein.'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'birne apfel dach eimer feder gabel hafen insel jacke kanne lampe mauer');
    await tester.tap(find.text('Einspielen'));
    await tester.pumpAndSettle();
    expect(find.text('Diese Wörter gehören nicht zu dieser Datei.'), findsOneWidget);
    await tester.enterText(find.byType(TextField), ' Apfel birne, dach eimer feder gabel\nhafen insel jacke kanne lampe mauer ');
    await tester.tap(find.text('Einspielen'));
    await tester.pumpAndSettle();
    expect(restoredWith, 'apfel birne dach eimer feder gabel hafen insel jacke kanne lampe mauer');
    expect(find.byType(RestorePage), findsNothing);
    expect(state.inCircle, isTrue);
  });
}
