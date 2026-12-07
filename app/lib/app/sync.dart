import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:kissenpost_core/kissenpost_core.dart';

import 'app_state.dart';

/// Führt aus, was der Kern vom Relay braucht. Der Kern entscheidet, was gesendet wird
/// (immer nur Chiffretext), diese Klasse überträgt es und meldet die Antwort zurück.
/// Verbindungen gehen ausschließlich an die Adresse des eigenen Relays.
class SyncService {
  SyncService(this.state) {
    state.onLocalChange = kick;
  }

  final AppState state;
  final HttpClient _http = HttpClient()
    ..connectionTimeout = const Duration(seconds: 10)
    ..idleTimeout = const Duration(seconds: 30);

  Timer? _timer;
  Future<void>? _current;
  bool _again = false;
  bool _active = false;

  /// Wird bei neuen fremden Änderungen aufgerufen (Sammlung, Eintrag, dringend).
  void Function(List<Map<String, dynamic>> events)? onEvents;

  Core get _core => state.core;

  /// Solange die App sichtbar ist: regelmäßig abgleichen. Schnell, wenn gerade jemand beitritt.
  void start() {
    _active = true;
    _schedule();
    sync();
  }

  void stop() {
    _active = false;
    _timer?.cancel();
    _timer = null;
  }

  void dispose() {
    stop();
    state.onLocalChange = null;
    _http.close(force: true);
  }

  void _schedule() {
    _timer?.cancel();
    if (!_active) return;
    final waiting = state.join != null || state.invites.isNotEmpty;
    _timer = Timer(Duration(seconds: waiting ? 3 : (state.offline ? 10 : 5)), sync);
  }

  /// Neues holen und Wartendes senden.
  Future<void> sync() async {
    try {
      _core.call({'cmd': 'sync'});
    } on CoreException {
      // Kern nicht bereit: nichts zu tun
    }
    await kick();
    _schedule();
  }

  /// Arbeitet ab, was der Kern gerade senden möchte. Läuft schon ein Durchgang, wird danach
  /// noch einer angehängt, und der Aufrufer wartet auf beide.
  Future<void> kick() {
    final running = _current;
    if (running != null) {
      _again = true;
      return running;
    }
    final run = _run();
    _current = run;
    return run;
  }

  Future<void> _run() async {
    try {
      do {
        _again = false;
        await _pump();
      } while (_again);
    } finally {
      _current = null;
    }
  }

  Future<void> _pump() async {
    final base = state.relay;
    if (base == null) return;
    var failed = false;
    for (var i = 0; i < 200; i++) {
      final Map<String, dynamic>? request;
      try {
        request = _core.call({'cmd': 'poll'}) as Map<String, dynamic>?;
      } on CoreException {
        break;
      }
      if (request == null) break;
      final (status, body) = await _send(base, request);
      try {
        _core.call({'cmd': 'complete', 'id': request['id'], 'status': status, 'body': body});
      } on CoreException {
        break;
      }
      if (status == 0 || status >= 500 || status == 429) {
        // Keine Verbindung oder Relay überlastet: später erneut, nichts geht verloren
        failed = status != 429;
        break;
      }
    }
    try {
      final events = ((_core.call({'cmd': 'events'}) as List?) ?? const []).cast<Map<String, dynamic>>();
      state.offline = failed;
      state.reload();
      if (events.isNotEmpty) onEvents?.call(events);
    } on CoreException {
      // Kern gerade nicht offen (z. B. beim Zurücksetzen): nichts zu melden
    }
  }

  Future<(int, Object?)> _send(String base, Map<String, dynamic> request) async {
    try {
      final uri = Uri.parse('$base${request['path']}');
      final rq = await _http.openUrl(request['method'] as String, uri).timeout(const Duration(seconds: 15));
      rq.followRedirects = false;
      final auth = request['auth'] as String?;
      if (auth != null) rq.headers.set(HttpHeaders.authorizationHeader, 'Bearer $auth');
      final body = request['body'];
      if (body != null) {
        final bytes = utf8.encode(jsonEncode(body));
        rq.headers.contentType = ContentType.json;
        rq.contentLength = bytes.length;
        rq.add(bytes);
      }
      final rs = await rq.close().timeout(const Duration(seconds: 25));
      final text = await utf8.decodeStream(rs).timeout(const Duration(seconds: 25));
      Object? decoded;
      if (text.isNotEmpty) {
        try {
          decoded = jsonDecode(text);
        } on FormatException {
          decoded = null;
        }
      }
      return (rs.statusCode, decoded);
    } on Exception {
      // Kein Netz, Zeitüberschreitung, ungültiges Zertifikat: als "keine Verbindung" melden
      return (0, null);
    }
  }
}
