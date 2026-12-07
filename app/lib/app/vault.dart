import 'dart:convert';

import 'package:kissenpost_core/kissenpost_core.dart';

import 'app_state.dart';

/// Hält den Bereich für Vertraute in Ordnung. Der Bereich ist ein zweiter Kreis mit eigener
/// Gruppe und eigenen Schlüsseln. Diese Klasse entscheidet nichts über Verschlüsselung, sie
/// stößt nur an, was der Kern prüft:
///
/// Gerät der gepflegten Person: legt den Bereich an, stellt Vertrauten eine Einladung in den
/// Pflegekreis und lässt nur das Gerät zu, das die vertraute Person selbst genannt hat
/// (Gerät und Schlüssel müssen stimmen, sonst lehnt der Kern ab). Wer nicht mehr vertraut ist,
/// wird entfernt, der Bereich bekommt dann sofort neue Schlüssel.
///
/// Gerät einer vertrauten Person: nennt sein zweites Gerät, tritt mit der Einladung bei und
/// räumt auf, wenn der Zugang endet.
class VaultService {
  VaultService(this.main, this.open) {
    main.addListener(step);
    try {
      _attach(create: false);
    } on CoreException {
      // Speicher gerade nicht zu öffnen: der nächste Durchgang versucht es erneut
    }
    step();
  }

  final AppState main;

  /// Öffnet den zweiten Speicher. Ohne [create] nur, wenn er schon existiert.
  final Core? Function({required bool create}) open;

  /// Der zweite Speicher wurde geöffnet (Abgleich starten) oder geschlossen.
  void Function(AppState? vault)? onChange;

  bool _busy = false;
  bool _again = false;

  void dispose() {
    main.removeListener(step);
    main.vault?.removeListener(_vaultChanged);
  }

  void _vaultChanged() {
    main.touch();
  }

  AppState? _attach({required bool create}) {
    var v = main.vault;
    if (v == null) {
      final core = open(create: create);
      if (core == null) return null;
      v = AppState(core);
      main.vault = v;
      v.addListener(_vaultChanged);
      onChange?.call(v);
    }
    final relay = main.relay;
    if (relay != null && v.relay != relay) v.run({'cmd': 'set_relay', 'url': relay});
    return v;
  }

  void _wipe() {
    final v = main.vault ?? _attach(create: false);
    if (v == null) return;
    v.removeListener(_vaultChanged);
    main.wipeVault();
    onChange?.call(null);
  }

  /// Ein Durchgang. Läuft nach jeder Änderung im Pflegekreis oder im Bereich.
  void step() {
    if (_busy) {
      _again = true;
      return;
    }
    _busy = true;
    try {
      for (var i = 0; i < 6; i++) {
        _again = false;
        _once();
        if (!_again) break;
      }
    } on CoreException {
      // Kern gerade nicht bereit: der nächste Durchgang holt es nach
    } finally {
      _busy = false;
    }
  }

  void _once() {
    final m = main;
    if (!m.inCircle) {
      // Kein Pflegekreis (mehr): dann auch kein Bereich auf diesem Gerät
      if (m.join == null) _wipe();
      return;
    }
    if (m.removed) {
      _wipe();
      return;
    }
    final me = m.me;
    if (me == null || m.circle?['fresh'] == true) return;
    final owner = m.vaultOwner;
    final ownerGone = owner != null && !m.devices.contains(owner);
    if (owner == null || ownerGone) {
      // Nur die gepflegte Person legt den Bereich an. Ist ihr altes Gerät weg, legt ihr neues einen neuen an.
      if (m.isAdmin && me['role'] == 'patient') _create();
      return;
    }
    if (owner == m.deviceId) {
      _own(me);
      return;
    }
    // Einmal gemerkt, wem der Bereich gehört. Ein anderes Gerät kann sich später nicht dafür ausgeben,
    // solange das gemerkte noch im Kreis ist.
    final pinned = m.local['vault_owner'];
    if (pinned == null || (pinned != owner && !m.devices.contains(pinned))) {
      m.setLocal('vault_owner', owner);
    } else if (pinned != owner) {
      return;
    }
    _member(me);
  }

  static Map<String, Object?> _values(Map<String, dynamic> item) => {
        for (final e in item.entries)
          if (!e.key.startsWith('_')) e.key: e.value,
      };

  void _create() {
    final m = main;
    final v = _attach(create: true);
    if (v == null) return;
    // Inhalte eines alten Stands (z. B. aus einer Sicherung) ziehen in den neuen Bereich mit um
    final kept = <Map<String, Object?>>[];
    if (v.inCircle && (v.removed || !v.isAdmin)) {
      for (final c in [...AppState.vaultCollections, 'diary']) {
        for (final e in v.items(c)) {
          kept.add({'k': 'put', 'c': c, 'i': e.key, 'v': _values(e.value)});
        }
      }
      v.run({'cmd': 'forget_circle'});
    }
    if (!v.inCircle) {
      if (v.join != null) v.run({'cmd': 'join_cancel'});
      v.run({'cmd': 'create_circle', 'circle': 'Vertraute', 'name': m.myName.isEmpty ? 'Ich' : m.myName});
      v.setLocal('inv', null);
      v.setLocal('inv_last', null);
      for (var i = 0; i < kept.length; i += 40) {
        v.submit(kept.sublist(i, i + 40 > kept.length ? kept.length : i + 40));
      }
    }
    // Was bisher alle im Kreis sahen, zieht in den Bereich um
    final moved = <Map<String, Object?>>[];
    for (final c in AppState.vaultCollections) {
      for (final e in m.items(c)) {
        v.submit([
          {'k': 'put', 'c': c, 'i': e.key, 'v': _values(e.value)},
        ]);
        moved.add({'k': 'del', 'c': c, 'i': e.key});
      }
    }
    m.submit([
      {'k': 'put', 'c': 'circle', 'i': 'vault', 'v': {'owner': m.deviceId}},
      {'k': 'patch', 'c': 'members', 'i': m.deviceId, 'v': {'vault_dev': v.deviceId, 'vault_key': v.view['identity_key']}},
      ...moved,
    ]);
  }

  void _own(Map<String, dynamic> me) {
    final m = main;
    final v = _attach(create: true);
    if (v == null) return;
    if (!v.inCircle || v.removed || !v.isAdmin) {
      // Speicher des Bereichs verloren: neu anlegen. Vertraute treten dann neu bei.
      _create();
      return;
    }
    if (me['vault_dev'] != v.deviceId || me['vault_key'] != v.view['identity_key']) {
      m.submit([
        {'k': 'patch', 'c': 'members', 'i': m.deviceId, 'v': {'vault_dev': v.deviceId, 'vault_key': v.view['identity_key']}},
      ]);
    }
    _mirrorDiary(m, v);
    final trusted = m.trustedDevices.toSet();
    final invites = Map<String, dynamic>.of((v.local['inv'] as Map<String, dynamic>?) ?? const {});
    // Zuletzt ausgestellter Link je Gerät: Nur darauf bezogene Fehlermeldungen zählen
    final last = Map<String, dynamic>.of((v.local['inv_last'] as Map<String, dynamic>?) ?? const {});
    final before = invites.length;
    var changed = false;
    final wanted = <String>{};

    void drop(String device, {bool keepLast = false}) {
      if (!keepLast && last.remove(device) != null) changed = true;
      final id = invites.remove(device);
      if (id != null) {
        changed = true;
        try {
          v.run({'cmd': 'invite_cancel', 'id': id});
        } on CoreException {
          // schon erledigt oder abgelaufen
        }
      }
      if (m.item('vaultinv', device) != null) {
        m.submit([
          {'k': 'del', 'c': 'vaultinv', 'i': device},
        ]);
      }
    }

    for (final d in m.devices) {
      if (d == m.deviceId) continue;
      final member = m.item('members', d);
      if (member == null) continue;
      final isTrusted = trusted.contains(d);
      // Nur zur Anzeige bei den anderen. Entschieden wird allein mit der Liste auf diesem Gerät.
      if ((member['trusted'] == true) != isTrusted) {
        m.submit([
          {'k': 'patch', 'c': 'members', 'i': d, 'v': {'trusted': isTrusted ? true : null}},
        ]);
      }
      final device = member['vault_dev'];
      final key = member['vault_key'];
      if (!isTrusted || device is! String || key is! String) {
        drop(d);
        continue;
      }
      wanted.add(device);
      // Das Gerät meldet, dass der Beitritt mit dem letzten Link nicht geklappt hat
      final failed = member['vault_fail'] != null && member['vault_fail'] == last[d];
      if (v.devices.contains(device)) {
        if (failed) {
          // In der Gruppe eingetragen, aber nie angekommen: entfernen, der nächste Durchgang lädt neu ein
          try {
            v.run({'cmd': 'remove_member', 'device_id': device});
          } on CoreException {
            // läuft schon
          }
          drop(d);
        } else {
          drop(d, keepLast: true);
        }
        continue;
      }
      final link = m.item('vaultinv', d)?['link'];
      final invite = v.invites.where((i) => i['id'] == invites[d]).firstOrNull;
      if (invite == null || link == null || invite['state'] == 'failed' || failed) {
        drop(d);
        final created = v.run({'cmd': 'invite_new', 'role': 'carer'})! as Map<String, dynamic>;
        invites[d] = created['id'];
        last[d] = created['link'];
        changed = true;
        m.submit([
          {'k': 'put', 'c': 'vaultinv', 'i': d, 'v': {'link': created['link']}},
        ]);
      } else if (invite['state'] == 'ready') {
        try {
          v.run({'cmd': 'invite_admit', 'id': invite['id'], 'expect_device': device, 'expect_key': key});
        } on CoreException {
          // Nicht das genannte Gerät: ablehnen. Der nächste Durchgang stellt eine neue Einladung aus.
          drop(d);
        }
      }
    }
    for (final d in invites.keys.toList()) {
      if (!m.devices.contains(d)) drop(d);
    }
    for (final d in m.coll('vaultinv').keys.toList()) {
      if (!invites.containsKey(d)) drop(d);
    }
    if (changed || invites.length != before) {
      v.setLocal('inv', invites);
      v.setLocal('inv_last', last);
    }
    final gone = trusted.where((d) => !m.devices.contains(d)).toList();
    if (gone.isNotEmpty) v.setLocal('trusted', trusted.where(m.devices.contains).toList());
    // Wer nicht (mehr) vertraut ist, verliert den Zugang. Der Bereich bekommt neue Schlüssel.
    for (final d in v.devices) {
      if (d != v.deviceId && !wanted.contains(d)) {
        try {
          v.run({'cmd': 'remove_member', 'device_id': d});
        } on CoreException {
          // läuft schon
        }
      }
    }
  }

  /// Tagebuch: liegt auf dem Gerät. Nur wenn die gepflegte Person es teilt, steht eine Kopie im Bereich.
  void _mirrorDiary(AppState m, AppState v) {
    final share = m.local['diary_share'] == true;
    final local = share ? ((m.local['diary'] as Map<String, dynamic>?) ?? const <String, dynamic>{}) : const <String, dynamic>{};
    final remote = {for (final e in v.items('diary')) e.key: e.value};
    final ops = <Map<String, Object?>>[];
    for (final e in local.entries) {
      final values = _values(e.value as Map<String, dynamic>);
      final old = remote[e.key];
      if (old == null || !_same(_values(old), values)) ops.add({'k': 'put', 'c': 'diary', 'i': e.key, 'v': values});
    }
    for (final id in remote.keys) {
      if (!local.containsKey(id)) ops.add({'k': 'del', 'c': 'diary', 'i': id});
    }
    // In Portionen, damit keine Nachricht zu groß wird
    for (var i = 0; i < ops.length; i += 40) {
      v.submit(ops.sublist(i, i + 40 > ops.length ? ops.length : i + 40));
    }
  }

  static bool _same(Map<String, Object?> a, Map<String, Object?> b) =>
      a.length == b.length && a.entries.every((e) => b.containsKey(e.key) && jsonEncode(b[e.key]) == jsonEncode(e.value));

  void _member(Map<String, dynamic> me) {
    final m = main;
    final trusted = me['trusted'] == true;
    final v = _attach(create: trusted);
    if (v == null) return;
    if (v.removed) v.run({'cmd': 'forget_circle'});
    if (!trusted) {
      if (v.join != null) v.run({'cmd': 'join_cancel'});
      return;
    }
    final key = v.view['identity_key'];
    if (me['vault_dev'] != v.deviceId || me['vault_key'] != key) {
      m.submit([
        {'k': 'patch', 'c': 'members', 'i': m.deviceId, 'v': {'vault_dev': v.deviceId, 'vault_key': key}},
      ]);
    }
    if (v.inCircle) return;
    final link = m.item('vaultinv', m.deviceId)?['link'];
    final tried = v.local['tried'];
    final fresh = link is String && link != tried;
    final join = v.join;
    if (join != null) {
      // Weiter warten, auch wenn die Einladung inzwischen verbraucht und gelöscht ist.
      // Abbrechen nur, wenn der Beitritt gescheitert ist oder eine neue Einladung da ist.
      if (join['state'] != 'failed' && !fresh) return;
      v.run({'cmd': 'join_cancel'});
    }
    if (fresh) {
      v.setLocal('tried', link);
      try {
        v.run({'cmd': 'join_begin', 'code': link, 'name': m.myName.isEmpty ? 'Mitglied' : m.myName});
        return;
      } on CoreException {
        // Unbrauchbare Einladung: unten um eine neue bitten
      }
    }
    // Kein Beitritt unterwegs: Der letzte Versuch ist gescheitert oder verloren gegangen
    final now = v.local['tried'];
    if (now != null && v.join == null && me['vault_fail'] != now) {
      m.submit([
        {'k': 'patch', 'c': 'members', 'i': m.deviceId, 'v': {'vault_fail': now}},
      ]);
    }
  }
}
