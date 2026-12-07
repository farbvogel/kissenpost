import 'package:flutter/material.dart';
import 'package:kissenpost_core/kissenpost_core.dart';

import '../../app/app_state.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets.dart';
import '../daily/rest_page.dart';
import '../onboarding/join_page.dart';

const quickRequests = [
  ('Wasser bitte', Icons.water_drop_outlined),
  ('Essen bitte', Icons.restaurant_outlined),
  ('Medikamente bitte', Icons.medication_outlined),
  ('Hilfe beim Aufstehen', Icons.accessibility_new_outlined),
  ('Bitte leise sein', Icons.volume_off_outlined),
  ('Licht aus bitte', Icons.dark_mode_outlined),
];

/// Heute: für die gepflegte Person Status, Notruf und Bitten. Für Pflegende der Überblick.
class TodayPage extends StatelessWidget {
  const TodayPage({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final patient = s.role == Role.patient;
    final cards = <Widget>[
      if (s.circle?['fresh'] == true)
        const KpCard(
          title: 'Willkommen im Kreis',
          icon: Icons.downloading_outlined,
          child: Text('Der aktuelle Stand wird geladen. Dafür muss das Gerät der gepflegten Person online sein.', style: TextStyle(fontSize: 17, height: 1.35)),
        ),
      if (s.isAdmin)
        for (final inv in s.invites.where((i) => i['state'] == 'ready' || i['state'] == 'admitting')) _JoinRequestCard(invite: inv),
      if (patient) ...[
        const _SosCard(),
        OutlinedButton.icon(
          onPressed: () {
            // "Der Kreis sieht, dass du ruhst": Status auf Ruhe, dann der dunkle Bildschirm
            if (s.level != Level.ruhe && s.level != Level.crash) s.setLevel(Level.ruhe);
            Navigator.push(context, MaterialPageRoute(builder: (_) => const RestPage()));
          },
          icon: const Icon(Icons.bedtime_outlined),
          label: const Text('Ruhe-Bildschirm'),
        ),
        const _StatusCard(editable: true),
        const _AskCard(),
      ] else
        const _StatusCard(editable: false),
      const _RequestsCard(),
    ];
    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: cards.length,
      separatorBuilder: (_, __) => const SizedBox(height: 16),
      itemBuilder: (_, i) => cards[i],
    );
  }
}

class _SosCard extends StatelessWidget {
  const _SosCard();

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final c = context.kp;
    final others = s.devices.where((d) => d != s.deviceId).length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SosButton(onTriggered: () {
          if (s.activeSos.any((e) => e.value['_cby'] == s.deviceId)) return;
          s.raiseSos();
        }),
        const SizedBox(height: 6),
        Text(
          others == 0 ? 'Noch ist niemand im Kreis, der den Notruf bekommt.' : 'Geht an alle im Kreis. Ersetzt nicht den Notruf 112.',
          style: TextStyle(fontSize: 15, color: c.ink2),
        ),
      ],
    );
  }
}

class _StatusCard extends StatelessWidget {
  const _StatusCard({required this.editable});

  final bool editable;

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final c = context.kp;
    if (!editable && !s.hasStatus) {
      return const KpCard(
        title: 'Status',
        icon: Icons.favorite_outline,
        child: Text('Noch kein Status eingetragen.', style: TextStyle(fontSize: 17)),
      );
    }
    final (label, desc, icon) = levelInfo[s.level]!;
    final updated = shortTime(s.status['_at']);
    return KpCard(
      title: editable ? 'Wie geht es dir?' : 'Status',
      icon: Icons.favorite_outline,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!editable)
            Semantics(
              liveRegion: true,
              child: Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: c.statusBg[s.level],
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: c.status[s.level]!, width: 2),
                ),
                child: Row(children: [
                  Icon(icon, size: 40, color: c.status[s.level]),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(label, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                      Text(desc, style: const TextStyle(fontSize: 17)),
                      if (updated.isNotEmpty) Text('Stand $updated', style: TextStyle(fontSize: 15, color: c.ink2)),
                    ]),
                  ),
                ]),
              ),
            )
          else
            for (final l in Level.values)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: KpChoice(
                  selected: s.hasStatus && s.level == l,
                  color: c.statusBg[l],
                  onTap: () => s.setLevel(l),
                  child: Row(children: [
                    Icon(levelInfo[l]!.$3, color: c.status[l]),
                    const SizedBox(width: 12),
                    Expanded(child: Text(levelInfo[l]!.$1, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700))),
                  ]),
                ),
              ),
          const SizedBox(height: 8),
          Text('Energie ${s.battery} von 10', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Row(children: [
            for (var i = 1; i <= 10; i++)
              Expanded(
                child: Semantics(
                  button: editable,
                  selected: i == s.battery,
                  label: 'Energie $i von 10',
                  excludeSemantics: true,
                  child: GestureDetector(
                    onTap: editable ? () => s.setBattery(i) : null,
                    behavior: HitTestBehavior.opaque,
                    child: Container(
                      height: kpMinTouch,
                      margin: const EdgeInsets.symmetric(horizontal: 2),
                      decoration: BoxDecoration(
                        color: i <= s.battery ? c.status[s.level] : c.surface2,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: c.line),
                      ),
                    ),
                  ),
                ),
              ),
          ]),
        ],
      ),
    );
  }
}

class _AskCard extends StatefulWidget {
  const _AskCard();

  @override
  State<_AskCard> createState() => _AskCardState();
}

class _AskCardState extends State<_AskCard> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  /// Gerät, an das die nächste Bitte geht. `null`: an alle.
  String? _to;

  void _send(AppState s, String text) {
    final t = text.trim();
    if (t.isEmpty) return;
    s.addRequest(t, to: s.devices.contains(_to) ? _to : null);
    _text.clear();
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Bitte gesendet')));
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    return KpCard(
      title: 'Bitte senden',
      icon: Icons.volunteer_activism_outlined,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Picker(
            label: 'An',
            value: s.devices.contains(_to) ? s.nameOf(_to) : 'Alle',
            options: [
              const (null, 'Alle'),
              for (final d in s.devices.where((d) => d != s.deviceId)) (d, s.nameOf(d)),
            ],
            onPicked: (v) => setState(() => _to = v as String?),
          ),
          const SizedBox(height: 8),
          _Picker(
            label: 'Verschwindet',
            value: expiryNames[s.requestExpiryMin] ?? 'nie von selbst',
            options: [for (final e in expiryNames.entries) (e.key, e.value)],
            onPicked: (v) => s.setLocal('req_exp_min', v),
          ),
          const SizedBox(height: 12),
          for (final (text, icon) in quickRequests)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: OutlinedButton.icon(
                onPressed: () => _send(s, text),
                icon: Icon(icon),
                label: Align(alignment: Alignment.centerLeft, child: Text(text)),
              ),
            ),
          const SizedBox(height: 6),
          KpField(controller: _text, label: 'Etwas anderes', hint: 'Kurz schreiben', onSubmitted: (v) => _send(s, v)),
          const SizedBox(height: 10),
          FilledButton(onPressed: () => _send(s, _text.text), child: const Text('Senden')),
        ],
      ),
    );
  }
}

const expiryNames = {0: 'nie von selbst', 30: 'nach 30 Minuten', 60: 'nach 1 Stunde', 120: 'nach 2 Stunden', 240: 'nach 4 Stunden'};

/// Eine Zeile „Beschriftung: Wert“, Tippen öffnet die Auswahl.
class _Picker extends StatelessWidget {
  const _Picker({required this.label, required this.value, required this.options, required this.onPicked});

  final String label;
  final String value;
  final List<(Object?, String)> options;
  final ValueChanged<Object?> onPicked;

  @override
  Widget build(BuildContext context) {
    return OutlinedButton(
      onPressed: () async {
        final picked = await showDialog<(Object?,)>(
          context: context,
          builder: (context) => SimpleDialog(
            title: Text(label),
            children: [
              for (final (v, name) in options)
                SimpleDialogOption(
                  onPressed: () => Navigator.pop(context, (v,)),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: Text(name, style: const TextStyle(fontSize: 18)),
                  ),
                ),
            ],
          ),
        );
        if (picked != null) onPicked(picked.$1);
      },
      child: Align(alignment: Alignment.centerLeft, child: Text('$label: $value')),
    );
  }
}

class _RequestsCard extends StatelessWidget {
  const _RequestsCard();

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final c = context.kp;
    final open = s.openRequests;
    return KpCard(
      title: 'Offene Bitten',
      icon: Icons.checklist_outlined,
      child: open.isEmpty
          ? Text('Gerade ist nichts offen.', style: TextStyle(fontSize: 17, color: c.ink2))
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final e in open) _RequestTile(id: e.key, request: e.value),
              ],
            ),
    );
  }
}

class _RequestTile extends StatelessWidget {
  const _RequestTile({required this.id, required this.request});

  final String id;
  final Map<String, dynamic> request;

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final c = context.kp;
    final taken = request['taken'] == true;
    final takenBy = request['taken_by'] as String?;
    final mine = request['_cby'] == s.deviceId;
    final byMe = takenBy == s.deviceId;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: c.surface2,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: c.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text((request['text'] as String?) ?? '', style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Row(children: [
            Icon(taken ? Icons.directions_walk_outlined : Icons.schedule_outlined, size: 20, color: c.ink2),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                taken
                    ? '${s.nameOf(takenBy)} ${byMe ? 'kümmerst dich' : 'kümmert sich'}'
                    : 'Wartet seit ${shortTime(request['_cat'])}${request['to'] == null ? '' : (request['to'] == s.deviceId ? ', nur an dich' : ', nur an ${s.nameOf(request['to'] as String?)}')}',
                style: TextStyle(fontSize: 16, color: c.ink2),
              ),
            ),
          ]),
          const SizedBox(height: 10),
          if (mine)
            OutlinedButton(onPressed: () => s.finishRequest(id), child: Text(taken ? 'Danke, erledigt' : 'Hat sich erledigt'))
          else if (!taken)
            FilledButton(onPressed: () => s.claimRequest(id), child: const Text('Übernehme ich'))
          else if (byMe)
            FilledButton(onPressed: () => s.finishRequest(id), child: const Text('Erledigt')),
        ],
      ),
    );
  }
}

/// Beitrittsanfrage: Name und Sicherheitsnummer zeigen, dann zulassen oder ablehnen.
class _JoinRequestCard extends StatelessWidget {
  const _JoinRequestCard({required this.invite});

  final Map<String, dynamic> invite;

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final c = context.kp;
    final name = (invite['name'] as String?) ?? 'Jemand';
    final admitting = invite['state'] == 'admitting';
    final qr = invite['qr_verified'] == true;
    return KpCard(
      title: '$name möchte beitreten',
      icon: Icons.person_add_alt_outlined,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            qr
                ? 'Die Anfrage kommt vom QR-Code, den du gezeigt hast. Zur Sicherheit könnt ihr die Nummer vergleichen.'
                : 'Vergleicht diese Nummer am Telefon oder persönlich. Lass nur zu, wenn $name genau dieselbe Nummer sieht.',
            style: TextStyle(fontSize: 17, color: c.ink2, height: 1.35),
          ),
          const SizedBox(height: 12),
          SafetyNumber((invite['safety_number'] as String?) ?? ''),
          const SizedBox(height: 16),
          if (admitting)
            const Row(children: [
              SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 3)),
              SizedBox(width: 12),
              Expanded(child: Text('Wird aufgenommen', style: TextStyle(fontSize: 17))),
            ])
          else ...[
            FilledButton(
              onPressed: () {
                try {
                  s.run({'cmd': 'invite_admit', 'id': invite['id']});
                } on CoreException {
                  // Anfrage ist nicht mehr gültig: die Karte verschwindet beim nächsten Abgleich
                }
              },
              child: const Text('Nummer stimmt, zulassen'),
            ),
            const SizedBox(height: 10),
            OutlinedButton(
              onPressed: () {
                try {
                  s.run({'cmd': 'invite_cancel', 'id': invite['id']});
                } on CoreException {
                  // schon erledigt
                }
              },
              child: const Text('Ablehnen'),
            ),
          ],
        ],
      ),
    );
  }
}
