// Läuft auf einem echten Gerät, Emulator oder Simulator (Workflow "Gerätetest"):
// Startet die App wirklich und prüft, was sich nur dort zeigen lässt: Schlüsselspeicher des
// Betriebssystems, Laden des Rust-Kerns, verschlüsselter Speicher auf dem Gerät.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:kissenpost/app/app_state.dart';
import 'package:kissenpost/design/widgets.dart';
import 'package:kissenpost/main.dart' as app;
import 'package:kissenpost_core/kissenpost_core.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Future<void> waitFor(WidgetTester tester, Finder finder, {int seconds = 30}) async {
    for (var i = 0; i < seconds * 5; i++) {
      await tester.pump(const Duration(milliseconds: 200));
      if (finder.evaluate().isNotEmpty) return;
    }
    fail('Nicht erschienen: $finder');
  }

  testWidgets('App startet, Schlüsselspeicher und Rust-Kern arbeiten', (tester) async {
    // Sauberer Anfang, falls der Test schon einmal lief
    final dir = await KpPlatform.dataDir();
    final file = File('$dir/kissenpost.kps');
    if (file.existsSync()) file.deleteSync();
    final vaultFile = File('$dir/kissenpost_vault.kps');
    if (vaultFile.existsSync()) vaultFile.deleteSync();
    await KpPlatform.deleteKey();
    expect(await KpPlatform.loadKey(), isNull);

    app.main();
    await waitFor(tester, find.text('Willkommen'));

    // Schlüssel liegt jetzt im Schlüsselspeicher des Geräts, die Datei ist verschlüsselt
    final key = await KpPlatform.loadKey();
    expect(key, isNotNull);
    expect(key!.length, 44, reason: '32 Byte als Base64');
    expect(file.existsSync(), isTrue);
    final bytes = file.readAsBytesSync();
    expect(String.fromCharCodes(bytes.take(4)), 'KPS1');

    await tester.tap(find.text('Ich werde gepflegt'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.ensureVisible(find.text('Weiter'));
    await tester.tap(find.text('Weiter'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.enterText(find.byType(TextField).at(0), 'Mia Testerin');
    await tester.enterText(find.byType(TextField).at(2), 'https://relay.invalid');
    await tester.ensureVisible(find.text('Kreis anlegen'));
    await tester.tap(find.text('Kreis anlegen'));
    await waitFor(tester, find.byType(SosButton));

    // Der Kreis existiert im Kern (MLS-Gruppe angelegt), auch ohne Verbindung zum Relay
    final state = AppScope.of(tester.element(find.byType(SosButton)));
    expect(state.inCircle, isTrue);
    expect(state.isAdmin, isTrue);
    expect(state.circle!['epoch'], 0);
    expect(state.devices, [state.deviceId]);

    // Der Bereich für Vertraute liegt in einer zweiten, ebenfalls verschlüsselten Datei
    expect(state.vaultReady, isTrue);
    expect(state.vault!.deviceId, isNot(state.deviceId));
    expect(String.fromCharCodes(vaultFile.readAsBytesSync().take(4)), 'KPS1');

    // Eine Bitte bleibt offline erhalten und wartet auf den Versand
    // Die Karte liegt weiter unten: Die Liste baut sie erst beim Scrollen auf
    await tester.scrollUntilVisible(find.text('Wasser bitte'), 250, scrollable: find.byType(Scrollable).first);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Wasser bitte'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(state.openRequests.single.value['text'], 'Wasser bitte');
    expect(state.pending, greaterThan(0));

    // Nichts davon steht lesbar auf dem Gerät
    final stored = String.fromCharCodes(file.readAsBytesSync());
    expect(stored.contains('Mia Testerin'), isFalse);
    expect(stored.contains('Wasser bitte'), isFalse);

    // Neu öffnen mit dem Schlüssel aus dem Schlüsselspeicher: alles ist noch da
    final (again, _, _) = await app.openCore();
    final view = again.call({'cmd': 'view'})! as Map<String, dynamic>;
    final data = (view['circle'] as Map<String, dynamic>)['data'] as Map<String, dynamic>;
    expect((data['requests'] as Map<String, dynamic>).values.single['text'], 'Wasser bitte');
    expect((view['local'] as Map<String, dynamic>)['name'], 'Mia Testerin');

    // Mit falschem Schlüssel bleibt der Speicher zu
    final wrong = again.call({'cmd': 'new_key'})! as String;
    expect(
      () => again.call({'cmd': 'open', 'path': file.path, 'key': wrong, 'platform': 'android'}),
      throwsA(isA<CoreException>().having((e) => e.code, 'code', 'decrypt')),
    );
    // Für die noch laufende App wieder richtig öffnen
    again.call({'cmd': 'open', 'path': file.path, 'key': key, 'platform': Platform.isIOS ? 'ios' : 'android'});
  });
}
