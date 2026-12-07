// Ende-zu-Ende über alle Schichten: Dart, Rust-Kern (echte Bibliothek), echter Relay.
//
// Läuft nur, wenn beides bereitsteht (in der CI immer):
//   KP_CORE_LIB=/pfad/zu/libkissenpost_core.so  (tool/build_core.sh host)
//   RELAY_URL=http://127.0.0.1:8088             (laufender Relay)
// Der Kern hält immer nur ein Gerät gleichzeitig offen, deshalb wechselt der Test zwischen
// zwei Speicherdateien hin und her, wie zwei Handys, die abwechselnd online sind.
@TestOn('vm')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kissenpost/app/app_state.dart';
import 'package:kissenpost/app/sync.dart';
import 'package:kissenpost/app/vault.dart';
import 'package:kissenpost_core/kissenpost_core.dart';

/// Ein Handy mit beiden Speichern (Pflegekreis und Bereich der Vertrauten), jeder auf eigenem Platz im Kern.
class Phone {
  Phone(Core core, String dir, String name, String relay) {
    final key = core.call({'cmd': 'new_key'})! as String;
    final main = SlotCore(core, name);
    main.call({'cmd': 'open', 'path': '$dir/$name.kps', 'key': key, 'platform': 'android'});
    main.call({'cmd': 'set_relay', 'url': relay});
    state = AppState(main);
    sync = SyncService(state);
    final vault = SlotCore(core, '${name}v');
    final file = File('$dir/${name}_vault.kps');
    service = VaultService(state, ({required bool create}) {
      try {
        vault.call({'cmd': 'view'});
        return vault;
      } on CoreException {
        if (!create && !file.existsSync()) return null;
      }
      vault.call({'cmd': 'open', 'path': file.path, 'key': key, 'platform': 'android'});
      return vault;
    });
    service.onChange = (v) => vaultSync = v == null ? null : SyncService(v);
    slots = [main, vault];
  }

  late final AppState state;
  late final SyncService sync;
  late final VaultService service;
  late final List<SlotCore> slots;
  SyncService? vaultSync;

  Future<void> round() async {
    await sync.sync();
    await vaultSync?.sync();
    await sync.sync();
  }

  void close() {
    for (final s in slots) {
      try {
        s.call({'cmd': 'close'});
      } on CoreException {
        // war nicht offen
      }
    }
  }
}

class Device {
  Device(this.path, this.key);
  final String path;
  final String key;
}

void main() {
  final lib = Platform.environment['KP_CORE_LIB'];
  final relay = Platform.environment['RELAY_URL'];
  final skip = lib == null || relay == null ? 'KP_CORE_LIB und RELAY_URL nicht gesetzt' : false;

  test('Zwei Geräte: Kreis, Beitritt mit Sicherheitsnummer, Bitte, Notruf', () async {
    // Die Testumgebung von Flutter sperrt echte Netzwerkzugriffe. Dieser Test braucht sie.
    HttpOverrides.global = null;
    final core = NativeCore.open(lib);
    final dir = Directory.systemTemp.createTempSync('kp-e2e');
    addTearDown(() {
      core.call({'cmd': 'close'});
      dir.deleteSync(recursive: true);
    });
    expect(core.call({'cmd': 'version'}), isA<String>());

    Device device(String name) => Device('${dir.path}/$name.kps', core.call({'cmd': 'new_key'})! as String);
    final mia = device('mia');
    final ben = device('ben');

    late AppState state;
    late SyncService sync;
    Future<void> use(Device d) async {
      core.call({'cmd': 'open', 'path': d.path, 'key': d.key, 'platform': 'android'});
      state = AppState(core);
      sync = SyncService(state);
      if (state.relay == null) core.call({'cmd': 'set_relay', 'url': relay});
      await sync.sync();
    }

    // Mia legt den Kreis an und lädt ein
    await use(mia);
    state.run({'cmd': 'create_circle', 'circle': 'Mias Kreis', 'name': 'Mia'});
    await sync.sync();
    expect(state.offline, isFalse, reason: 'Relay erreichbar');
    expect(state.inCircle, isTrue);
    expect(state.isAdmin, isTrue);
    expect(state.role, Role.patient);
    expect(state.circleName, 'Mias Kreis');
    expect(state.circle!['created'], isTrue);
    state.setLevel(state.level);
    final invite = state.run({'cmd': 'invite_new', 'role': 'carer'})! as Map<String, dynamic>;
    await sync.sync();
    expect(state.invites.single['posted'], isTrue);
    final code = invite['code'] as String;
    final miaId = state.deviceId;

    // Ben fragt den Beitritt an
    await use(ben);
    state.setLocal('role', 'carer');
    state.run({'cmd': 'join_begin', 'code': code, 'name': 'Ben'});
    await sync.sync();
    expect(state.join!['state'], 'waiting_reply');
    final benId = state.deviceId;

    await use(mia); // sieht die Anfrage, antwortet
    await use(ben); // holt die Antwort, legt offen
    expect(state.join!['state'], 'waiting_admit');
    final safety = state.join!['safety_number'] as String;
    expect(RegExp(r'^\d{3} \d{3} \d{3} \d{3}$').hasMatch(safety), isTrue);
    expect(state.join!['confirmed'], isFalse);
    state.run({'cmd': 'join_confirm'});

    await use(mia); // prüft die Offenlegung
    final ready = state.invites.single;
    expect(ready['state'], 'ready');
    expect(ready['name'], 'Ben');
    expect(ready['safety_number'], safety, reason: 'beide Geräte zeigen dieselbe Nummer');
    state.run({'cmd': 'invite_admit', 'id': ready['id']});
    await sync.sync();
    expect(state.invites, isEmpty);
    expect(state.devices, containsAll([miaId, benId]));

    await use(ben); // Welcome und Stand des Kreises
    await sync.sync();
    expect(state.inCircle, isTrue);
    expect(state.isAdmin, isFalse);
    expect(state.role, Role.carer);
    expect(state.nameOf(miaId), 'Mia');
    expect(state.circleName, 'Mias Kreis');
    expect(state.hasStatus, isTrue, reason: 'Stand von vor dem Beitritt');
    state.sendChat('Hallo Mia');
    expect(state.items('chat').single.value['_seq'], isNull, reason: 'noch nicht bestätigt');
    await sync.sync();
    expect(state.items('chat').single.value['_seq'], isNotNull);

    // Bitte und Notruf
    await use(mia);
    expect(state.items('chat').single.value['text'], 'Hallo Mia');
    expect(state.nameOf(state.items('chat').single.value['_cby'] as String?), 'Ben');
    state.addRequest('Wasser bitte');
    state.raiseSos();
    await sync.sync();
    expect(state.pending, 0);

    await use(ben);
    expect(state.openRequests.single.value['text'], 'Wasser bitte');
    expect(state.activeSos.single.value['_cby'], miaId);
    state.ackSos(state.activeSos.single.key);
    state.claimRequest(state.openRequests.single.key);
    await sync.sync();

    await use(mia);
    expect(state.activeSos.single.value['ack_by'], benId);
    expect(state.openRequests.single.value['taken_by'], benId);
    state.endSos(state.activeSos.single.key);
    await sync.sync();
    expect(state.activeSos, isEmpty);

    // Entfernen: Ben verliert den Zugang
    state.run({'cmd': 'remove_member', 'device_id': benId});
    await sync.sync();
    expect(state.devices, [miaId]);
    await use(ben);
    expect(state.removed, isTrue);
  }, skip: skip, timeout: const Timeout(Duration(minutes: 3)));

  test('Bereich für Vertraute: nur wer vertraut ist, liest Medikamente', () async {
    HttpOverrides.global = null;
    final core = NativeCore.open(lib);
    final dir = Directory.systemTemp.createTempSync('kp-vault');
    final mia = Phone(core, dir.path, 'mia', relay!);
    final ben = Phone(core, dir.path, 'ben', relay);
    final cem = Phone(core, dir.path, 'cem', relay);
    addTearDown(() {
      for (final p in [mia, ben, cem]) {
        p.close();
      }
      dir.deleteSync(recursive: true);
    });

    mia.state.run({'cmd': 'create_circle', 'circle': 'Mias Kreis', 'name': 'Mia'});
    await mia.round();
    expect(mia.state.vaultOwner, mia.state.deviceId, reason: 'die gepflegte Person legt den Bereich an');
    expect(mia.state.vaultReady, isTrue);
    mia.state.vSubmit([
      {'k': 'put', 'c': 'meds', 'i': 'm1', 'v': {'name': 'Magnesium', 'times': ['08:00']}},
    ]);

    // Ben und Cem treten dem Pflegekreis bei (QR-Link, keine Nummer von Hand)
    for (final (phone, name) in [(ben, 'Ben'), (cem, 'Cem')]) {
      final invite = mia.state.run({'cmd': 'invite_new', 'role': 'carer'})! as Map<String, dynamic>;
      await mia.round();
      phone.state.run({'cmd': 'join_begin', 'code': invite['link'], 'name': name});
      await phone.round();
      await mia.round();
      await phone.round();
      await mia.round();
      final ready = mia.state.invites.single;
      expect(ready['state'], 'ready');
      expect(ready['qr_verified'], isTrue);
      mia.state.run({'cmd': 'invite_admit', 'id': ready['id']});
      await mia.round();
      await phone.round();
      await phone.round();
      expect(phone.state.inCircle, isTrue);
    }
    expect(ben.state.vault, isNull);
    expect(ben.state.vaultReady, isFalse);

    // Mia vertraut Ben. Der Rest läuft von selbst.
    mia.state.setTrusted(ben.state.deviceId, true);
    for (var i = 0; i < 12 && !ben.state.vaultReady; i++) {
      await mia.round();
      await ben.round();
      await cem.round();
    }
    expect(
      ben.state.vaultReady,
      isTrue,
      reason: 'Mia: Einladungen ${mia.state.vault?.invites.map((i) => '${i['state']}/${i['posted']}/${i['qr_verified']}/${i['error']}').toList()}, '
          'Geräte ${mia.state.vault?.devices.length}, abgelegt ${mia.state.coll('vaultinv').keys.length}, '
          'vertraut ${mia.state.trustedDevices.length}, offline ${mia.state.offline}/${mia.state.vault?.offline}. '
          'Ben: Eintrag ${ben.state.me?.keys.toList()}, Speicher ${ben.state.vault != null}, Beitritt ${ben.state.vault?.join}, '
          'im Bereich ${ben.state.vault?.inCircle}, frisch ${ben.state.vault?.circle?['fresh']}, Verwaltung ${ben.state.vault?.admins.length}, '
          'gemerkt ${ben.state.local['vault_owner'] == ben.state.vaultOwner}, versucht ${ben.state.vault?.local['tried'] != null}, '
          'offline ${ben.state.offline}/${ben.state.vault?.offline}',
    );
    expect(ben.state.vItems('meds').single.value['name'], 'Magnesium');
    expect(ben.state.nameOf(ben.state.vItems('meds').single.value['_cby'] as String?), 'Mia');
    expect(ben.state.items('meds'), isEmpty, reason: 'im Pflegekreis steht davon nichts');
    expect(cem.state.vault, isNull, reason: 'Cem hat nicht einmal einen Speicher dafür');
    expect(cem.state.vItems('meds'), isEmpty);
    expect(mia.state.vault!.devices, hasLength(2));
    expect(mia.state.coll('vaultinv'), isEmpty, reason: 'Einladung ist verbraucht');

    // Ben trägt ein, Mia sieht es
    ben.state.vSubmit([
      {'k': 'put', 'c': 'questions', 'i': 'q1', 'v': {'text': 'Dosis anpassen?'}},
    ]);
    await ben.round();
    await mia.round();
    expect(mia.state.vItems('questions').single.value['text'], 'Dosis anpassen?');
    expect(mia.state.nameOf(mia.state.vItems('questions').single.value['_cby'] as String?), 'Ben');

    // Vertrauen zurücknehmen: Ben verliert den Zugang und sieht Neues nicht mehr
    mia.state.setTrusted(ben.state.deviceId, false);
    await mia.round();
    mia.state.vSubmit([
      {'k': 'put', 'c': 'meds', 'i': 'm2', 'v': {'name': 'Neu', 'times': ['09:00']}},
    ]);
    for (var i = 0; i < 6 && ben.state.vault?.inCircle == true; i++) {
      await mia.round();
      await ben.round();
    }
    expect(mia.state.vault!.devices, hasLength(1));
    expect(ben.state.vaultReady, isFalse);
    expect(ben.state.vItems('meds'), isEmpty);
    expect(ben.state.vault?.inCircle ?? false, isFalse);
  }, skip: skip, timeout: const Timeout(Duration(minutes: 4)));
}
