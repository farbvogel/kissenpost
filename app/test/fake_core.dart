import 'package:kissenpost/main.dart' show VaultOpener;
import 'package:kissenpost_core/kissenpost_core.dart';

/// Zweiter Speicher für den Bereich der Vertrauten, im Arbeitsspeicher.
VaultOpener fakeVault(FakeCore vault) => ({required bool create}) => create || vault.data != null ? vault : null;

/// Kern-Attrappe für Oberflächen-Tests: hält die Sicht im Speicher und wendet Änderungen
/// vereinfacht an. Die echten Regeln (Verschlüsselung, Rechte, Reihenfolge) prüft `core/`.
class FakeCore implements Core {
  FakeCore({this.me = 'dev-me', this.admin = true});

  final String me;
  final bool admin;
  final Map<String, dynamic> local = {};
  Map<String, Map<String, dynamic>>? data;
  Map<String, dynamic>? join;
  final List<Map<String, dynamic>> invites = [];
  final List<Map<String, Object?>> log = [];
  final List<String> devices = [];
  String? relay;
  String? pin;
  final List<String> coAdmins = [];
  var _clock = 1000;

  void seedCircle({String role = 'patient', String name = 'Mia'}) {
    devices
      ..clear()
      ..add(me);
    data = {
      'circle': {
        'info': {'name': 'Mias Kreis'},
      },
      'members': {
        me: {'name': name, 'role': role, '_cby': me, '_cat': 1},
      },
    };
  }

  void addMember(String id, String name, {String role = 'carer'}) {
    devices.add(id);
    data!['members']![id] = {'name': name, 'role': role, '_cby': id, '_cat': 2};
  }

  /// Eine Änderung, als käme sie von einem anderen Gerät.
  void remote(String by, Map<String, Object?> op) => _apply(op, by, seq: true);

  void _apply(Map<String, Object?> op, String by, {bool seq = false}) {
    final coll = data!.putIfAbsent(op['c']! as String, () => {});
    final id = op['i']! as String;
    final v = (op['v'] as Map?)?.cast<String, dynamic>() ?? const <String, dynamic>{};
    final t = _clock++;
    switch (op['k']) {
      case 'put':
        coll[id] = {...v, '_cby': by, '_cat': t, '_by': by, '_at': t, if (seq) '_seq': t};
      case 'patch':
        final item = (coll[id] as Map<String, dynamic>?) ?? {'_cby': by, '_cat': t};
        coll[id] = {...item, ...v, '_by': by, '_at': t}..removeWhere((_, value) => value == null);
      case 'claim':
        final item = coll[id] as Map<String, dynamic>?;
        final k = v['k'] as String;
        if (item != null && item[k] == null) {
          coll[id] = {...item, k: v['v'], '${k}_by': by, '${k}_at': t};
        }
      case 'del':
        coll.remove(id);
    }
  }

  @override
  Object? call(Map<String, Object?> cmd) {
    log.add(cmd);
    switch (cmd['cmd']) {
      case 'view':
        return <String, dynamic>{
          'device_id': me,
          'identity_key': 'key-$me',
          'relay': relay,
          'registered': true,
          'local': Map<String, dynamic>.of(local),
          'circle': data == null
              ? null
              : <String, dynamic>{
                  'group_id': 'g',
                  'admin': admin,
                  'admins': [if (admin) me, ...coAdmins],
                  'devices': List<String>.of(devices),
                  'data': {
                    for (final e in data!.entries) e.key: <String, dynamic>{for (final i in e.value.entries) i.key: i.value},
                  },
                  'pending': 0,
                  'fresh': false,
                  'removed': false,
                },
          'join': join,
          'invites': invites,
          'lock': pin == null ? null : <String, dynamic>{'wait_ms': 0, 'fails': 0},
        };
      case 'set_local':
        local[cmd['key']! as String] = cmd['value'];
        return null;
      case 'set_relay':
        relay = cmd['url'] as String?;
        return null;
      case 'create_circle':
        seedCircle(name: cmd['name']! as String);
        return null;
      case 'join_begin':
        if (!RegExp(r'^KP-?[0-9A-Z]{4}-?[0-9A-Z]{4}$').hasMatch(cmd['code']! as String)) throw const CoreException('invalid_format');
        join = {'state': 'waiting_reply', 'safety_number': null};
        return null;
      case 'join_confirm':
        join!['confirmed'] = true;
        return null;
      case 'join_cancel':
        join = null;
        return null;
      case 'submit':
        for (final op in (cmd['ops']! as List).cast<Map<String, Object?>>()) {
          _apply(op, me);
        }
        return null;
      case 'invite_new':
        if (!admin) throw const CoreException('forbidden');
        invites.add({'id': 'inv${_clock++}', 'code': 'KP-7K4Q-92XM', 'role': cmd['role'], 'link': 'kissenpost://join#${invites.length}', 'state': 'open', 'posted': true, 'expires_at': 0});
        return invites.last;
      case 'invite_cancel':
        invites.removeWhere((i) => i['id'] == cmd['id']);
        return null;
      case 'lock_set':
        if (pin != null && cmd['old'] != pin) throw const CoreException('forbidden');
        pin = cmd['pin']! as String;
        return null;
      case 'lock_clear':
        if (cmd['pin'] != pin) throw const CoreException('forbidden');
        pin = null;
        return null;
      case 'lock_check':
        return pin == null || cmd['pin'] == pin;
      case 'grant_admin':
        coAdmins.add(cmd['device_id']! as String);
        return null;
      case 'invite_admit':
        final invite = invites.firstWhere((i) => i['id'] == cmd['id']);
        if (cmd['expect_device'] != null && (invite['device_id'] != cmd['expect_device'] || invite['key'] != cmd['expect_key'])) {
          throw const CoreException('forbidden');
        }
        invite['state'] = 'admitting';
        return null;
      case 'remove_member':
        devices.remove(cmd['device_id']);
        return null;
      case 'wipe':
        data = null;
        return null;
      case 'backup_words':
        return ['apfel', 'birne', 'dach', 'eimer', 'feder', 'gabel', 'hafen', 'insel', 'jacke', 'kanne', 'lampe', 'mauer'];
      case 'backup_check':
        if ((cmd['words']! as String).split(' ').length != 12) throw const CoreException('invalid_format');
        return null;
      case 'backup':
        return 'c2ljaGVydW5n';
      default:
        return null;
    }
  }
}
