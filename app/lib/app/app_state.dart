import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:kissenpost_core/kissenpost_core.dart';

import '../design/tokens.dart';

enum Role { patient, carer }

/// Zustand der App. Die Wahrheit liegt im Rust-Kern (verschlüsselt auf dem Gerät):
/// Hier wird nur dessen Sicht gelesen und es werden Änderungen eingereicht.
class AppState extends ChangeNotifier {
  AppState(this.core) {
    reload(notify: false);
  }

  final Core core;

  /// Spielt eine Sicherungsdatei ein (Datei, zwölf Wörter). Ohne Zugriff auf den Speicher `null` (Tests).
  void Function(Uint8List file, String words)? restore;

  /// Wird nach jeder eigenen Änderung aufgerufen (stößt den Abgleich an).
  VoidCallback? onLocalChange;

  Map<String, dynamic> view = const {};

  /// Letzter Verbindungsversuch gescheitert (kein Netz oder Relay nicht erreichbar).
  bool offline = false;

  void reload({bool notify = true}) {
    view = core.call({'cmd': 'view'}) as Map<String, dynamic>;
    if (notify) notifyListeners();
  }

  /// Meldet eine Änderung, die nicht aus der eigenen Sicht stammt (z. B. aus dem Bereich der Vertrauten).
  void touch() => notifyListeners();

  void setOffline(bool value) {
    if (offline != value) {
      offline = value;
      notifyListeners();
    }
  }

  // ---------- Einstellungen dieses Geräts ----------

  Map<String, dynamic> get local => (view['local'] as Map<String, dynamic>?) ?? const {};

  KpTheme get theme => KpTheme.values.firstWhere((t) => t.name == local['theme'], orElse: () => KpTheme.nacht);

  int get scale => ((local['scale'] as num?)?.toInt() ?? 0).clamp(0, kpTextScales.length - 1);

  bool get reduceMotion => local['reduce_motion'] as bool? ?? true;

  /// Rolle, die bei der Einrichtung gewählt wurde. Im Kreis zählt die dort eingetragene.
  Role? get setupRole => switch (local['role']) { 'patient' => Role.patient, 'carer' => Role.carer, _ => null };

  String get myName => (me?['name'] as String?) ?? (local['name'] as String?) ?? '';

  void setLocal(String key, Object? value) {
    core.call({'cmd': 'set_local', 'key': key, 'value': value});
    reload();
  }

  // ---------- App-Sperre ----------

  bool get lockEnabled => view['lock'] != null;

  /// Seit dem letzten Entsperren offen. Nur im Arbeitsspeicher: nach jedem Start gesperrt.
  bool _unlocked = false;

  bool get locked => lockEnabled && !_unlocked;

  /// Wartezeit nach zu vielen Fehlversuchen.
  Duration get lockWait => Duration(milliseconds: ((view['lock'] as Map<String, dynamic>?)?['wait_ms'] as num?)?.toInt() ?? 0);

  bool unlock(String pin) {
    final ok = core.call({'cmd': 'lock_check', 'pin': pin}) == true;
    if (ok) _unlocked = true;
    reload();
    return ok;
  }

  /// Entsperren mit Fingerabdruck oder Gesicht (das Betriebssystem hat die Person schon geprüft).
  bool get biometricOn => local['bio'] == true;

  void unlockBiometric() {
    if (lockEnabled && biometricOn) {
      _unlocked = true;
      notifyListeners();
    }
  }

  void lockNow() {
    if (lockEnabled && _unlocked) {
      _unlocked = false;
      notifyListeners();
    }
  }

  /// PIN setzen oder ändern. Danach bleibt die App bis zum nächsten Verlassen offen.
  void setPin(String? old, String pin) {
    core.call({'cmd': 'lock_set', 'old': old, 'pin': pin});
    _unlocked = true;
    reload();
  }

  void clearPin(String pin) {
    core.call({'cmd': 'lock_clear', 'pin': pin});
    core.call({'cmd': 'set_local', 'key': 'bio', 'value': null});
    reload();
  }

  // ---------- Kreis ----------

  List<String> get admins => ((circle?['admins'] as List?) ?? const []).cast<String>();

  String get deviceId => view['device_id'] as String? ?? '';

  String? get relay => view['relay'] as String?;

  Map<String, dynamic>? get circle => view['circle'] as Map<String, dynamic>?;

  Map<String, dynamic>? get join => view['join'] as Map<String, dynamic>?;

  List<Map<String, dynamic>> get invites => ((view['invites'] as List?) ?? const []).cast<Map<String, dynamic>>();

  bool get inCircle => circle != null;

  bool get removed => circle?['removed'] == true;

  bool get isAdmin => circle?['admin'] == true;

  int get pending => (circle?['pending'] as num?)?.toInt() ?? 0;

  String get circleName => (item('circle', 'info')?['name'] as String?) ?? 'Pflegekreis';

  Map<String, dynamic> coll(String name) {
    final data = circle?['data'] as Map<String, dynamic>?;
    return (data?[name] as Map<String, dynamic>?) ?? const {};
  }

  Map<String, dynamic>? item(String collection, String id) => coll(collection)[id] as Map<String, dynamic>?;

  /// Einträge einer Sammlung, älteste zuerst.
  List<MapEntry<String, Map<String, dynamic>>> items(String collection) {
    final list = coll(collection).entries.map((e) => MapEntry(e.key, e.value as Map<String, dynamic>)).toList();
    list.sort((a, b) => ((a.value['_cat'] as num?) ?? 0).compareTo((b.value['_cat'] as num?) ?? 0));
    return list;
  }

  Map<String, dynamic>? get me => item('members', deviceId);

  Role get role {
    final r = me?['role'];
    if (r == 'patient') return Role.patient;
    if (r == 'carer' || r == 'family') return Role.carer;
    return setupRole ?? Role.carer;
  }

  /// Geräte, die wirklich Schlüssel zum Kreis haben (aus der MLS-Gruppe, nicht nur aus der Liste).
  List<String> get devices => ((circle?['devices'] as List?) ?? const []).cast<String>();

  String nameOf(String? device) {
    if (device == null) return 'Jemand';
    if (isMe(device)) return 'Du';
    final direct = item('members', device)?['name'] as String?;
    if (direct != null) return direct;
    // Im Bereich der Vertrauten hat jede Person ein zweites Gerät
    for (final m in coll('members').values) {
      if (m is Map<String, dynamic> && m['vault_dev'] == device) return (m['name'] as String?) ?? 'Jemand';
    }
    return 'Jemand';
  }

  bool isMe(String? device) => device != null && (device == deviceId || device == vault?.deviceId);

  // ---------- Bereich für Vertraute ----------

  /// Zweiter, getrennt verschlüsselter Speicher: Medikamente, Fragen an die Ärztin, Fristen.
  /// Nur die gepflegte Person und von ihr gewählte Vertraute haben die Schlüssel dazu.
  AppState? vault;

  static const vaultCollections = ['meds', 'medlog', 'questions', 'deadlines'];

  /// Gerät, dem der Bereich gehört (die gepflegte Person).
  String? get vaultOwner => item('circle', 'vault')?['owner'] as String?;

  bool get ownsVault => vault != null && vaultOwner == deviceId;

  /// Ob dieses Gerät den Bereich lesen kann und er wirklich der gepflegten Person gehört.
  bool get vaultReady {
    final v = vault;
    final owner = vaultOwner;
    if (v == null || owner == null || !v.inCircle || v.removed || v.circle?['fresh'] == true) return false;
    if (owner == deviceId) return v.isAdmin;
    if (local['vault_owner'] != owner) return false;
    final ownerDevice = item('members', owner)?['vault_dev'];
    return ownerDevice is String && v.admins.contains(ownerDevice);
  }

  /// Sammlungen aus dem Bereich. Ohne Zugang leer.
  List<MapEntry<String, Map<String, dynamic>>> vItems(String collection) => vaultReady ? vault!.items(collection) : const [];

  Map<String, dynamic>? vItem(String collection, String id) => vaultReady ? vault!.item(collection, id) : null;

  void vSubmit(List<Map<String, Object?>> ops) {
    if (!vaultReady) throw const CoreException('forbidden');
    vault!.submit(ops);
    notifyListeners();
  }

  /// Geräte (im Pflegekreis), denen die gepflegte Person den Bereich geöffnet hat.
  /// Die Liste liegt nur auf ihrem Gerät. Niemand sonst kann sie ändern.
  List<String> get trustedDevices => ownsVault ? ((vault!.local['trusted'] as List?) ?? const []).cast<String>() : const [];

  void setTrusted(String device, bool on) {
    if (!ownsVault) throw const CoreException('forbidden');
    final list = trustedDevices.where((d) => d != device).toList();
    if (on) list.add(device);
    vault!.setLocal('trusted', list);
    notifyListeners();
  }

  /// Löscht den Bereich von diesem Gerät.
  void wipeVault() {
    final v = vault;
    vault = null;
    try {
      v?.core.call({'cmd': 'wipe'});
    } on CoreException {
      // schon weg
    }
  }

  // ---------- Status ----------

  Map<String, dynamic> get status => item('status', 'current') ?? const {};

  Level get level => Level.values.firstWhere((l) => l.name == status['level'], orElse: () => Level.wenig);

  int get battery => ((status['battery'] as num?)?.toInt() ?? 3).clamp(1, 10);

  bool get hasStatus => status.isNotEmpty;

  // ---------- Änderungen ----------

  static final _random = Random.secure();

  static String newId() => List.generate(16, (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();

  void submit(List<Map<String, Object?>> ops, {bool urgent = false, bool notify = false}) {
    core.call({'cmd': 'submit', 'ops': ops, 'urgent': urgent, 'notify': notify});
    reload();
    onLocalChange?.call();
  }

  /// Führt einen Befehl im Kern aus, lädt die Sicht neu und stößt den Abgleich an.
  Object? run(Map<String, Object?> cmd) {
    try {
      return core.call(cmd);
    } finally {
      reload();
      onLocalChange?.call();
    }
  }

  void setLevel(Level level) => submit([
        {'k': 'patch', 'c': 'status', 'i': 'current', 'v': {'level': level.name}},
      ], notify: level == Level.crash);

  void setBattery(int value) => submit([
        {'k': 'patch', 'c': 'status', 'i': 'current', 'v': {'battery': value}},
      ]);

  /// Minuten, nach denen eine Bitte von selbst verschwindet. 0 = bleibt, bis sie erledigt ist.
  int get requestExpiryMin => (local['req_exp_min'] as num?)?.toInt() ?? 0;

  /// [to]: Gerät, bei dem die Bitte angezeigt wird. Ohne Angabe bei allen.
  void addRequest(String text, {String? to}) {
    final exp = requestExpiryMin;
    submit([
      {
        'k': 'put',
        'c': 'requests',
        'i': newId(),
        'v': {
          'text': text,
          if (to != null) 'to': to,
          if (exp > 0) 'exp': DateTime.now().millisecondsSinceEpoch + exp * 60000,
        },
      },
    ], notify: true);
  }

  void claimRequest(String id) => submit([
        {'k': 'claim', 'c': 'requests', 'i': id, 'v': {'k': 'taken', 'v': true}},
      ], notify: true);

  void finishRequest(String id) => submit([
        {'k': 'patch', 'c': 'requests', 'i': id, 'v': {'done': true}},
      ], notify: true);

  void deleteRequest(String id) => submit([
        {'k': 'del', 'c': 'requests', 'i': id},
      ]);

  /// Offene Bitten, neueste zuerst.
  /// Offene Bitten, neueste zuerst: nicht erledigt, nicht abgelaufen, und für mich bestimmt
  /// (an alle, an mich oder von mir).
  List<MapEntry<String, Map<String, dynamic>>> get openRequests {
    final now = DateTime.now().millisecondsSinceEpoch;
    bool shown(Map<String, dynamic> r) {
      if (r['done'] == true) return false;
      final exp = (r['exp'] as num?)?.toInt();
      if (exp != null && now >= exp && r['taken'] != true) return false;
      final to = r['to'] as String?;
      return to == null || to == deviceId || r['_cby'] == deviceId;
    }

    return items('requests').where((e) => shown(e.value)).toList().reversed.toList();
  }

  void raiseSos() => submit([
        {'k': 'put', 'c': 'sos', 'i': newId(), 'v': {'active': true}},
      ], urgent: true, notify: true);

  void ackSos(String id) => submit([
        {'k': 'claim', 'c': 'sos', 'i': id, 'v': {'k': 'ack', 'v': true}},
      ], urgent: true, notify: true);

  void endSos(String id) => submit([
        {'k': 'patch', 'c': 'sos', 'i': id, 'v': {'active': false}},
      ], urgent: true, notify: true);

  List<MapEntry<String, Map<String, dynamic>>> get activeSos => items('sos').where((e) => e.value['active'] == true).toList();

  void sendChat(String text) => submit([
        {'k': 'put', 'c': 'chat', 'i': newId(), 'v': {'text': text}},
      ], notify: true);
}

class AppScope extends InheritedNotifier<AppState> {
  const AppScope({super.key, required AppState state, required super.child}) : super(notifier: state);

  static AppState of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<AppScope>()!.notifier!;
}
