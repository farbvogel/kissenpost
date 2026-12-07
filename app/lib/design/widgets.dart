import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'theme.dart';
import 'tokens.dart';

const Map<Level, (String, String, IconData)> levelInfo = {
  Level.ruhe: ('Ruhe', 'Bitte nicht stören', Icons.bedtime_outlined),
  Level.wenig: ('Wenig Energie', 'Nur das Nötigste', Icons.battery_2_bar),
  Level.kurz: ('Kurz ansprechbar', 'Ein paar Minuten gehen', Icons.chat_bubble_outline),
  Level.gut: ('Gutes Fenster', 'Gerade geht etwas mehr', Icons.wb_sunny_outlined),
  Level.crash: ('Crash', 'Ruhemodus, bitte nur im Notfall', Icons.warning_amber_rounded),
};

class KpCard extends StatelessWidget {
  const KpCard({super.key, required this.title, required this.child, this.icon});

  final String title;
  final IconData? icon;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final c = context.kp;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: c.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Row(children: [
              if (icon != null) ...[Icon(icon, size: 24, color: c.ink), const SizedBox(width: 8)],
              Expanded(child: Text(title, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700))),
            ]),
          ),
          const SizedBox(height: 14),
          child,
        ],
      ),
    );
  }
}

/// Auswahl ohne Größenänderung: Ring außen statt dickerem Rand.
class KpChoice extends StatelessWidget {
  const KpChoice({super.key, required this.selected, required this.onTap, required this.child, this.color});

  final bool selected;
  final VoidCallback onTap;
  final Widget child;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = context.kp;
    return Semantics(
      selected: selected,
      button: true,
      inMutuallyExclusiveGroup: true,
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          boxShadow: selected ? [BoxShadow(color: c.bg, spreadRadius: 3), BoxShadow(color: c.ink, spreadRadius: 5)] : null,
        ),
        child: Material(
          color: color ?? c.surface2,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: selected ? c.ink : c.line, width: 2),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: kpMinTouch),
              child: Padding(padding: const EdgeInsets.all(14), child: child),
            ),
          ),
        ),
      ),
    );
  }
}

/// Notruf: 2 Sekunden halten. Loslassen bricht ab. Mit Screenreader: doppelt tippen und halten.
class SosButton extends StatefulWidget {
  const SosButton({super.key, required this.onTriggered, this.hold = kpSosHold});

  final VoidCallback onTriggered;
  final Duration hold;

  @override
  State<SosButton> createState() => _SosButtonState();
}

class _SosButtonState extends State<SosButton> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: widget.hold)
    ..addStatusListener((s) {
      if (s == AnimationStatus.completed) {
        HapticFeedback.heavyImpact();
        widget.onTriggered();
        _c.reset();
      }
    });

  Offset? _down;

  void _start(Offset position) {
    _down = position;
    _c.forward(from: 0);
  }

  void _cancel() {
    _down = null;
    if (_c.status != AnimationStatus.completed) _c.reset();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.kp;
    final crash = c.status[Level.crash]!;
    return Semantics(
      button: true,
      label: 'Notruf. Zwei Sekunden gedrückt halten.',
      onLongPressHint: 'Notruf senden',
      onLongPress: widget.onTriggered,
      excludeSemantics: true,
      // Rohe Zeigerereignisse statt Tipp-Erkennung: Ein leichtes Zittern oder die Liste dahinter
      // bricht das Halten nicht ab. Erst wer den Finger deutlich wegzieht (Scrollen), bricht ab.
      child: Listener(
        onPointerDown: (e) => _start(e.position),
        onPointerMove: (e) {
          final down = _down;
          if (down != null && (e.position - down).distance > kpSosSlop) _cancel();
        },
        onPointerUp: (_) => _cancel(),
        onPointerCancel: (_) => _cancel(),
        child: AnimatedBuilder(
          animation: _c,
          builder: (context, _) => Container(
            constraints: const BoxConstraints(minHeight: 84),
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: c.statusBg[Level.crash],
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: crash, width: 3),
            ),
            child: Stack(children: [
              Positioned.fill(
                child: FractionallySizedBox(
                  alignment: Alignment.centerLeft,
                  widthFactor: _c.value,
                  child: ColoredBox(color: crash),
                ),
              ),
              Center(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    _c.value > 0 ? 'Weiter halten' : 'Notruf: 2 Sek. halten',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: _c.value > 0.5 ? c.bg : c.ink),
                  ),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Eingabefeld mit sichtbarer Beschriftung (nicht nur Platzhalter).
class KpField extends StatelessWidget {
  const KpField({
    super.key,
    required this.controller,
    required this.label,
    this.hint,
    this.caps = false,
    this.url = false,
    this.lines = 1,
    this.onSubmitted,
    this.pin = false,
  });

  /// Zifferneingabe, verdeckt.
  final bool pin;

  final TextEditingController controller;
  final String label;
  final String? hint;
  final bool caps;
  final bool url;
  final int lines;
  final ValueChanged<String>? onSubmitted;

  @override
  Widget build(BuildContext context) {
    final c = context.kp;
    OutlineInputBorder border(Color color, double width) =>
        OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: color, width: width));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        TextField(
          controller: controller,
          minLines: lines,
          maxLines: lines,
          autocorrect: !caps && !url && !pin,
          enableSuggestions: !caps && !url && !pin,
          textCapitalization: caps ? TextCapitalization.characters : (url ? TextCapitalization.none : TextCapitalization.sentences),
          keyboardType: pin ? TextInputType.number : (url ? TextInputType.url : (lines > 1 ? TextInputType.multiline : TextInputType.text)),
          obscureText: pin,
          maxLength: pin ? 8 : null,
          onSubmitted: onSubmitted,
          style: TextStyle(fontSize: 19, color: c.ink),
          cursorColor: c.ink,
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: TextStyle(color: c.ink2),
            filled: true,
            fillColor: c.surface2,
            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
            enabledBorder: border(c.line, 2),
            focusedBorder: border(c.focus, 3),
          ),
        ),
      ],
    );
  }
}

/// Uhrzeit oder Datum, kurz und ohne Sonderzeichen.
String shortTime(Object? millis) {
  final ms = (millis as num?)?.toInt() ?? 0;
  if (ms == 0) return '';
  final t = DateTime.fromMillisecondsSinceEpoch(ms);
  final now = DateTime.now();
  String two(int n) => n.toString().padLeft(2, '0');
  final clock = '${two(t.hour)}:${two(t.minute)}';
  if (t.year == now.year && t.month == now.month && t.day == now.day) return clock;
  return '${two(t.day)}.${two(t.month)}. $clock';
}
