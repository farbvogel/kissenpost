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
import 'package:kissenpost_core/kissenpost_core.dart';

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
}
