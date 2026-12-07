import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:kissenpost_core/kissenpost_core.dart';

import '../app/app_state.dart';
import '../design/theme.dart';
import '../design/tokens.dart';
import 'circle/circle_page.dart' show confirm;
import 'home_page.dart';

/// Sekunden bis ein Notruf vom Sperrbildschirm rausgeht. In dieser Zeit lässt er sich abbrechen.
const kpLockedSosCountdown = 5;

/// Sperrbildschirm: PIN eingeben. Der Notruf bleibt ohne PIN erreichbar, mit Countdown.
class LockPage extends StatefulWidget {
  const LockPage({super.key});

  @override
  State<LockPage> createState() => _LockPageState();
}

class _LockPageState extends State<LockPage> {
  String _pin = '';
  String? _message;
  Timer? _tick;
  int? _countdown;

  @override
  void initState() {
    super.initState();
    // Gleich den Dialog des Systems zeigen, wenn Fingerabdruck oder Gesicht eingeschaltet ist
    WidgetsBinding.instance.addPostFrameCallback((_) => _biometric());
  }

  Future<void> _biometric() async {
    if (!mounted) return;
    final s = AppScope.of(context);
    if (!s.biometricOn || _asking) return;
    _asking = true;
    final ok = await KpPlatform.authenticate();
    _asking = false;
    if (ok && mounted) s.unlockBiometric();
  }

  bool _asking = false;

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  void _digit(String d) {
    if (_pin.length < 8) setState(() => _pin += d);
  }

  void _submit(AppState s) {
    if (_pin.length < 4) {
      setState(() => _message = 'Die PIN hat mindestens 4 Ziffern.');
      return;
    }
    bool ok;
    try {
      ok = s.unlock(_pin);
    } on CoreException {
      ok = false;
    }
    if (ok || !mounted) return;
    final wait = s.lockWait;
    setState(() {
      _pin = '';
      _message = wait > Duration.zero ? 'Zu viele Versuche. Bitte warte ${_waitText(wait)}.' : 'Die PIN stimmt nicht.';
    });
  }

  String _waitText(Duration d) => d.inSeconds >= 90 ? '${(d.inSeconds / 60).ceil()} Minuten' : '${d.inSeconds.clamp(1, 90)} Sekunden';

  void _startSos(AppState s) {
    if (_countdown != null) return;
    setState(() => _countdown = kpLockedSosCountdown);
    _tick = Timer.periodic(const Duration(seconds: 1), (t) {
      final left = (_countdown ?? 1) - 1;
      if (left <= 0) {
        t.cancel();
        setState(() => _countdown = null);
        if (!s.activeSos.any((e) => e.value['_cby'] == s.deviceId)) s.raiseSos();
      } else {
        setState(() => _countdown = left);
      }
    });
  }

  void _cancelSos() {
    _tick?.cancel();
    setState(() => _countdown = null);
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final c = context.kp;
    final crash = c.status[Level.crash]!;
    final canSos = s.inCircle && !s.removed && s.role == Role.patient;
    Widget pad(String label, {VoidCallback? onTap, IconData? icon, String? semantics}) => Expanded(
          child: Padding(
            padding: const EdgeInsets.all(5),
            child: Semantics(
              button: true,
              label: semantics ?? label,
              excludeSemantics: true,
              child: Material(
                color: c.surface2,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: c.line)),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: onTap,
                  child: SizedBox(
                    height: 60,
                    child: Center(child: icon != null ? Icon(icon, size: 28, color: c.ink) : Text(label, textScaler: TextScaler.noScaling, style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800, color: c.ink))),
                  ),
                ),
              ),
            ),
          ),
        );
    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SosBanners(),
              const SizedBox(height: 12),
              Icon(Icons.lock_outline, size: 40, color: c.ink2),
              const SizedBox(height: 8),
              const Text('Kissenpost ist gesperrt', textAlign: TextAlign.center, style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
              const SizedBox(height: 14),
              Semantics(
                label: '${_pin.length} Ziffern eingegeben',
                excludeSemantics: true,
                child: Text(
                  _pin.isEmpty ? 'PIN eingeben' : '●' * _pin.length,
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 26, letterSpacing: _pin.isEmpty ? 0 : 6, color: _pin.isEmpty ? c.ink2 : c.ink),
                ),
              ),
              const SizedBox(height: 6),
              SizedBox(
                height: 48,
                child: _message == null
                    ? null
                    : Semantics(liveRegion: true, child: Text(_message!, textAlign: TextAlign.center, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700))),
              ),
              for (final row in const [['1', '2', '3'], ['4', '5', '6'], ['7', '8', '9']]) Row(children: [for (final d in row) pad(d, onTap: () => _digit(d))]),
              Row(children: [
                pad('Löschen', icon: Icons.backspace_outlined, semantics: 'Letzte Ziffer löschen', onTap: () => setState(() => _pin = _pin.isEmpty ? '' : _pin.substring(0, _pin.length - 1))),
                pad('0', onTap: () => _digit('0')),
                pad('OK', icon: Icons.check, semantics: 'Entsperren', onTap: () => _submit(s)),
              ]),
              if (s.biometricOn)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: OutlinedButton.icon(
                    onPressed: _biometric,
                    icon: const Icon(Icons.fingerprint),
                    label: const Text('Mit Fingerabdruck oder Gesicht'),
                  ),
                ),
              Align(
                child: TextButton(
                  onPressed: () async {
                    final ok = await confirm(
                      context,
                      title: 'PIN vergessen?',
                      text: 'Ohne PIN hilft nur Zurücksetzen. Dabei werden alle Daten und Schlüssel auf diesem Gerät gelöscht. '
                          'Danach brauchst du eine neue Einladung in den Kreis.',
                      action: 'Alles löschen',
                    );
                    if (!ok) return;
                    try {
                      s.wipeVault();
                    s.core.call({'cmd': 'wipe'});
                      await KpPlatform.deleteKey();
                    } on Exception {
                      // Beim nächsten Start wird neu geprüft
                    }
                    exit(0);
                  },
                  child: const Text('PIN vergessen'),
                ),
              ),
              if (canSos) ...[
                const SizedBox(height: 22),
                if (_countdown == null)
                  FilledButton.icon(
                    style: FilledButton.styleFrom(backgroundColor: crash, foregroundColor: c.bg, minimumSize: const Size.fromHeight(64)),
                    onPressed: () => _startSos(s),
                    icon: const Icon(Icons.sos_outlined),
                    label: const Text('Notruf'),
                  )
                else ...[
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      'Notruf geht in $_countdown Sekunden raus',
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
                    ),
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(64)),
                    onPressed: _cancelSos,
                    child: const Text('Abbrechen'),
                  ),
                ],
                const SizedBox(height: 6),
                Text('Geht ohne PIN. Du hast 5 Sekunden zum Abbrechen.', textAlign: TextAlign.center, style: TextStyle(fontSize: 15, color: c.ink2)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
