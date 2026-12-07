import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:kissenpost_core/kissenpost_core.dart';

import '../../app/app_state.dart';
import '../../design/theme.dart';
import '../../design/tokens.dart';
import '../../design/widgets.dart';
import '../onboarding/welcome_page.dart' show errorText;

const roleNames = {'patient': 'Gepflegte Person', 'carer': 'Pflegeperson', 'family': 'Familie oder Freund'};

/// Wer im Kreis ist. Die gepflegte Person lädt ein und entfernt.
class CirclePage extends StatelessWidget {
  const CirclePage({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final c = context.kp;
    final devices = s.devices;
    final open = s.invites.where((i) => i['state'] == 'open' || i['state'] == 'replied' || i['state'] == 'failed').toList();
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        KpCard(
          title: 'Mitglieder',
          icon: Icons.group_outlined,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final d in devices) _MemberTile(device: d),
              const SizedBox(height: 4),
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(Icons.lock_outline, size: 20, color: c.ink2),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Nur diese Geräte können mitlesen. Der Server sieht keine Inhalte.',
                    style: TextStyle(fontSize: 15, color: c.ink2, height: 1.3),
                  ),
                ),
              ]),
            ],
          ),
        ),
        const SizedBox(height: 16),
        if (s.isAdmin) ...[
          KpCard(
            title: 'Einladen',
            icon: Icons.person_add_alt_outlined,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Du erzeugst einen Code und gibst ihn weiter. Er gilt einmal und 24 Stunden. '
                  'Danach bestätigst du den Beitritt hier auf deinem Gerät.',
                  style: TextStyle(fontSize: 17, color: c.ink2, height: 1.35),
                ),
                const SizedBox(height: 12),
                for (final inv in open) _InviteTile(invite: inv),
                FilledButton(onPressed: () => _invite(context, s, 'carer'), child: const Text('Pflegeperson einladen')),
                const SizedBox(height: 10),
                OutlinedButton(onPressed: () => _invite(context, s, 'family'), child: const Text('Familie oder Freund einladen')),
                if (s.role != Role.patient) ...[
                  const SizedBox(height: 10),
                  OutlinedButton(onPressed: () => _invite(context, s, 'patient'), child: const Text('Neues Gerät der gepflegten Person einladen')),
                ],
                if (s.role == Role.patient && s.admins.length < 2) ...[
                  const SizedBox(height: 12),
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Icon(Icons.info_outline, size: 20, color: c.ink2),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Tipp: Lass eine Vertrauensperson mitverwalten (Symbol neben dem Namen). '
                        'Sonst ist der Kreis verloren, wenn dein Handy kaputt oder weg ist.',
                        style: TextStyle(fontSize: 15, color: c.ink2, height: 1.3),
                      ),
                    ),
                  ]),
                ],
              ],
            ),
          ),
        ] else
          OutlinedButton(onPressed: () => _leave(context, s), child: const Text('Kreis verlassen')),
      ],
    );
  }

  void _invite(BuildContext context, AppState s, String role) {
    try {
      s.run({'cmd': 'invite_new', 'role': role});
    } on CoreException catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(errorText(e.code))));
    }
  }

  Future<void> _leave(BuildContext context, AppState s) async {
    final ok = await confirm(
      context,
      title: 'Kreis verlassen?',
      text: 'Du kannst danach nichts mehr lesen. Zum Wiederkommen brauchst du eine neue Einladung.',
      action: 'Verlassen',
    );
    if (!ok) return;
    try {
      s.run({'cmd': 'leave'});
    } on CoreException catch (e) {
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(errorText(e.code))));
    }
  }
}

Future<bool> confirm(BuildContext context, {required String title, required String text, required String action}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: Text(text, style: const TextStyle(fontSize: 17, height: 1.35)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Abbrechen')),
        TextButton(onPressed: () => Navigator.pop(context, true), child: Text(action)),
      ],
    ),
  );
  return result ?? false;
}

class _MemberTile extends StatelessWidget {
  const _MemberTile({required this.device});

  final String device;

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final c = context.kp;
    final member = s.item('members', device);
    final name = (member?['name'] as String?) ?? 'Neues Mitglied';
    final coAdmin = s.admins.contains(device);
    final me = device == s.deviceId;
    final trusted = s.ownsVault ? s.trustedDevices.contains(device) : member?['trusted'] == true;
    final role = '${roleNames[member?['role']] ?? 'Mitglied'}${coAdmin ? ', verwaltet den Kreis' : ''}${trusted ? ', vertraut' : ''}';
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        children: [
          CircleAvatar(
            radius: 22,
            backgroundColor: c.surface2,
            child: Text(name.isEmpty ? '?' : name.characters.first.toUpperCase(), style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: c.ink)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(me ? '$name (du)' : name, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700)),
              Text(role, style: TextStyle(fontSize: 16, color: c.ink2)),
            ]),
          ),
          if (s.ownsVault && !me && member != null)
            IconButton(
              tooltip: trusted ? '$name ist vertraut. Tippen zum Zurücknehmen' : '$name als vertraute Person wählen',
              constraints: const BoxConstraints(minWidth: kpMinTouch, minHeight: kpMinTouch),
              icon: Icon(trusted ? Icons.verified_user : Icons.shield_outlined),
              onPressed: () async {
                final ok = await confirm(
                  context,
                  title: trusted ? '$name nicht mehr vertrauen?' : '$name vertrauen?',
                  text: trusted
                      ? '$name sieht dann keine Medikamente, Fristen und Fragen an die Ärztin mehr. '
                          'Der Bereich bekommt sofort einen neuen Schlüssel.'
                      : '$name sieht dann auch deine Medikamente, Fristen und Fragen an die Ärztin und kann sie mit pflegen. '
                          'Alle anderen im Kreis sehen davon nichts. Du kannst das jederzeit zurücknehmen.',
                  action: trusted ? 'Zurücknehmen' : 'Vertrauen',
                );
                if (!ok) return;
                try {
                  s.setTrusted(device, !trusted);
                } on CoreException catch (e) {
                  if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(errorText(e.code))));
                }
              },
            ),
          if (s.isAdmin && !me && !coAdmin && member != null)
            IconButton(
              tooltip: '$name mitverwalten lassen',
              constraints: const BoxConstraints(minWidth: kpMinTouch, minHeight: kpMinTouch),
              icon: const Icon(Icons.admin_panel_settings_outlined),
              onPressed: () async {
                final ok = await confirm(
                  context,
                  title: '$name mitverwalten lassen?',
                  text: '$name kann dann einladen, Beitritte bestätigen und Mitglieder entfernen, auch dich. '
                      'Das lässt sich nur zurücknehmen, indem du $name entfernst. '
                      'Sinnvoll für eine Person, der du ganz vertraust: Geht dein Handy verloren, kann sie dich wieder in den Kreis holen.',
                  action: 'Mitverwalten lassen',
                );
                if (!ok) return;
                try {
                  s.run({'cmd': 'grant_admin', 'device_id': device});
                } on CoreException catch (e) {
                  if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(errorText(e.code))));
                }
              },
            ),
          if (s.isAdmin && !me)
            IconButton(
              tooltip: '$name entfernen',
              constraints: const BoxConstraints(minWidth: kpMinTouch, minHeight: kpMinTouch),
              icon: const Icon(Icons.person_remove_outlined),
              onPressed: () async {
                final ok = await confirm(
                  context,
                  title: '$name entfernen?',
                  text: 'Der Kreis bekommt sofort einen neuen Schlüssel. $name kann ab dann nichts Neues mehr lesen.',
                  action: 'Entfernen',
                );
                if (!ok) return;
                try {
                  s.run({'cmd': 'remove_member', 'device_id': device});
                } on CoreException catch (e) {
                  if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(errorText(e.code))));
                }
              },
            ),
        ],
      ),
    );
  }
}

class _InviteTile extends StatelessWidget {
  const _InviteTile({required this.invite});

  final Map<String, dynamic> invite;

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final c = context.kp;
    final code = (invite['code'] as String?) ?? '';
    final state = invite['state'] as String?;
    final failed = state == 'failed';
    final String status;
    if (failed) {
      status = 'Die Prüfung ist fehlgeschlagen. Bitte lösche diese Einladung und erstelle eine neue.';
    } else if (invite['posted'] != true) {
      status = 'Wird angelegt';
    } else if (state == 'replied') {
      status = '${invite['name'] ?? 'Jemand'} hat den Code eingegeben. Gleich erscheint die Sicherheitsnummer auf Heute.';
    } else {
      status = 'Gültig bis ${shortTime(invite['expires_at'])}. Für ${roleNames[invite['role']] ?? 'Mitglied'}.';
    }
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: failed ? c.statusBg[Level.crash] : c.statusBg[Level.kurz],
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: c.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            label: 'Code ${code.split('').join(' ')}',
            excludeSemantics: true,
            child: Text(code, style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w800, letterSpacing: 2)),
          ),
          const SizedBox(height: 4),
          Text(status, style: const TextStyle(fontSize: 16, height: 1.3)),
          const SizedBox(height: 10),
          Row(children: [
            if (!failed)
              Expanded(
                child: OutlinedButton(
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: code));
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Code kopiert')));
                  },
                  child: const Text('Kopieren'),
                ),
              ),
            if (!failed) const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton(
                onPressed: () {
                  try {
                    s.run({'cmd': 'invite_cancel', 'id': invite['id']});
                  } on CoreException {
                    // schon erledigt
                  }
                },
                child: Text(failed ? 'Löschen' : 'Zurückziehen'),
              ),
            ),
          ]),
        ],
      ),
    );
  }
}
