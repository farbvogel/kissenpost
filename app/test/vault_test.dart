import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kissenpost/app/app_state.dart';
import 'package:kissenpost/app/vault.dart';
import 'package:kissenpost/main.dart';

import 'fake_core.dart';

void main() {
  test('Gepflegte Person: Bereich anlegen, Vertraute einladen, nur das genannte Gerät zulassen', () {
    final core = FakeCore()..seedCircle();
    core.addMember('dev-anna', 'Anna');
    core.addMember('dev-ben', 'Ben');
    core.remote('dev-me', {'k': 'put', 'c': 'questions', 'i': 'q1', 'v': {'text': 'Dosis anpassen?'}});
    final vault = FakeCore(me: 'vault-me');
    final state = AppState(core);
    final service = VaultService(state, fakeVault(vault));
    addTearDown(service.dispose);

    expect(state.vaultOwner, 'dev-me');
    expect(state.vaultReady, isTrue);
    expect(state.me!['vault_dev'], 'vault-me');
    expect(state.items('questions'), isEmpty);
    expect(state.vItems('questions').single.value['text'], 'Dosis anpassen?');
    expect(vault.invites, isEmpty, reason: 'ohne Vertraute keine Einladung');

    // Anna wird vertraut, hat ihr zweites Gerät aber noch nicht genannt
    state.setTrusted('dev-anna', true);
    expect(state.item('members', 'dev-anna')!['trusted'], isTrue);
    expect(vault.invites, isEmpty);
    core.remote('dev-anna', {'k': 'patch', 'c': 'members', 'i': 'dev-anna', 'v': {'vault_dev': 'vault-anna', 'vault_key': 'key-vault-anna'}});
    state.reload();
    expect(vault.invites, hasLength(1));
    expect(state.item('vaultinv', 'dev-anna')!['link'], vault.invites.single['link']);
    expect(state.item('vaultinv', 'dev-ben'), isNull);

    // Ein fremdes Gerät benutzt den Link: abgelehnt, neue Einladung
    final first = vault.invites.single['id'];
    vault.invites.single.addAll({'state': 'ready', 'device_id': 'vault-ben', 'key': 'key-vault-ben'});
    state.vault!.reload();
    expect(vault.invites.single['id'], isNot(first));
    expect(vault.invites.single['state'], 'open');
    expect(vault.devices, ['vault-me']);

    // Annas Gerät: zugelassen
    vault.invites.single.addAll({'state': 'ready', 'device_id': 'vault-anna', 'key': 'key-vault-anna'});
    state.vault!.reload();
    expect(vault.invites.single['state'], 'admitting');
    vault.invites.clear();
    vault.devices.add('vault-anna');
    state.vault!.reload();
    expect(state.item('vaultinv', 'dev-anna'), isNull, reason: 'Einladung ist verbraucht');
    expect(state.nameOf('vault-anna'), 'Anna');

    // Vertrauen zurücknehmen: Annas Gerät fliegt aus dem Bereich
    state.setTrusted('dev-anna', false);
    expect(vault.devices, ['vault-me']);
    expect(state.item('members', 'dev-anna')!['trusted'], isNull);
  });

  test('Mitglied: tritt nur bei, wenn es vertraut ist, und räumt danach auf', () {
    final core = FakeCore(me: 'dev-anna', admin: false)..seedCircle(role: 'carer', name: 'Anna');
    core.addMember('dev-mia', 'Mia', role: 'patient');
    core.remote('dev-mia', {'k': 'put', 'c': 'circle', 'i': 'vault', 'v': {'owner': 'dev-mia'}});
    core.remote('dev-mia', {'k': 'patch', 'c': 'members', 'i': 'dev-mia', 'v': {'vault_dev': 'vault-mia'}});
    core.remote('dev-mia', {'k': 'put', 'c': 'vaultinv', 'i': 'dev-anna', 'v': {'link': 'KP-7K4Q-92XM'}});
    final vault = FakeCore(me: 'vault-anna', admin: false);
    final state = AppState(core);
    final service = VaultService(state, fakeVault(vault));
    addTearDown(service.dispose);

    expect(state.vault, isNull, reason: 'nicht vertraut: kein zweiter Speicher');
    expect(state.vaultReady, isFalse);
    expect(state.local['vault_owner'], 'dev-mia');

    core.remote('dev-mia', {'k': 'patch', 'c': 'members', 'i': 'dev-anna', 'v': {'trusted': true}});
    state.reload();
    expect(state.me!['vault_dev'], 'vault-anna');
    expect(state.me!['vault_key'], 'key-vault-anna');
    expect(vault.join, isNotNull);
    expect(vault.log.where((c) => c['cmd'] == 'join_begin'), hasLength(1));

    // Beigetreten, aber der Bereich gehört nicht dem Gerät der gepflegten Person: nicht benutzen
    vault
      ..join = null
      ..seedCircle(role: 'carer', name: 'Anna');
    state.vault!.reload();
    expect(state.vaultReady, isFalse);
    vault.coAdmins.add('vault-mia');
    state.vault!.reload();
    expect(state.vaultReady, isTrue);

    // Ein anderes Gerät gibt sich später als Besitzer aus: Zugang ruht
    core.remote('dev-x', {'k': 'put', 'c': 'circle', 'i': 'vault', 'v': {'owner': 'dev-x'}});
    state.reload();
    expect(state.vaultReady, isFalse);
  });

  test('Tagebuch: steht nur im Bereich, solange die gepflegte Person es teilt', () {
    final core = FakeCore()..seedCircle();
    core.local['diary'] = <String, dynamic>{
      '2026-12-01': <String, dynamic>{'date': '2026-12-01', 'erschoepfung': 8, 'note': 'Nach Arzttermin', '_cat': 5},
    };
    final vault = FakeCore(me: 'vault-me');
    final state = AppState(core);
    final service = VaultService(state, fakeVault(vault));
    addTearDown(service.dispose);
    expect(state.vault!.items('diary'), isEmpty);

    state.setLocal('diary_share', true);
    expect(state.vault!.item('diary', '2026-12-01')!['note'], 'Nach Arzttermin');
    final sent = vault.log.where((c) => c['cmd'] == 'submit').length;
    state.reload();
    expect(vault.log.where((c) => c['cmd'] == 'submit'), hasLength(sent), reason: 'ohne Änderung wird nichts erneut gesendet');

    state.setLocal('diary', <String, dynamic>{
      '2026-12-01': <String, dynamic>{'date': '2026-12-01', 'erschoepfung': 6, '_cat': 5},
    });
    expect(state.vault!.item('diary', '2026-12-01')!['erschoepfung'], 6);
    expect(state.vault!.item('diary', '2026-12-01')!.containsKey('note'), isFalse);
    expect(core.data!.containsKey('diary'), isFalse, reason: 'nie im Pflegekreis');

    state.setLocal('diary_share', false);
    expect(state.vault!.items('diary'), isEmpty);
  });

  testWidgets('Pflegeperson ohne Vertrauen sieht keine Medikamente, die gepflegte Person wählt Vertraute', (tester) async {
    tester.view.physicalSize = const Size(1200, 6000);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);

    final carer = FakeCore(me: 'dev-ben', admin: false)..seedCircle(role: 'carer', name: 'Ben');
    await tester.pumpWidget(KissenpostApp(state: AppState(carer), sync: false, openVault: fakeVault(FakeCore(me: 'vault-ben', admin: false))));
    await tester.pump();
    await tester.tap(find.text('Alltag'));
    await tester.pumpAndSettle();
    expect(find.text('Medikamente'), findsNothing);
    expect(find.text('Fristen'), findsNothing);
    expect(find.text('Einkauf'), findsOneWidget);

    final core = FakeCore()..seedCircle();
    core.addMember('dev-anna', 'Anna');
    final state = AppState(core);
    await tester.pumpWidget(KissenpostApp(key: UniqueKey(), state: state, sync: false, openVault: fakeVault(FakeCore(me: 'vault-me'))));
    await tester.pump();
    await tester.tap(find.text('Alltag'));
    await tester.pumpAndSettle();
    expect(find.text('Medikamente'), findsOneWidget);
    await tester.tap(find.text('Kreis'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Anna als vertraute Person wählen'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Alle anderen im Kreis sehen davon nichts'), findsOneWidget);
    await tester.tap(find.text('Vertrauen'));
    await tester.pumpAndSettle();
    expect(state.trustedDevices, ['dev-anna']);
    expect(find.text('Pflegeperson, vertraut'), findsOneWidget);
    expect(find.byTooltip('Anna ist vertraut. Tippen zum Zurücknehmen'), findsOneWidget);
  });
}
