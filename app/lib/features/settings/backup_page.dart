import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:kissenpost_core/kissenpost_core.dart';

import '../../app/app_state.dart';
import '../../app/backup.dart';
import '../../design/theme.dart';
import '../home_page.dart';
import '../onboarding/welcome_page.dart' show errorText;

/// Speichert eine Datei an einem Ort, den die Person wählt. In Tests ersetzbar.
typedef FileSaver = Future<bool> Function(String name, Uint8List data);
typedef FilePicker = Future<Uint8List?> Function();

/// Sicherung erstellen: zwölf Wörter aufschreiben, dann die Datei speichern.
class BackupPage extends StatefulWidget {
  const BackupPage({super.key, this.save = KpPlatform.saveFile});

  final FileSaver save;

  @override
  State<BackupPage> createState() => _BackupPageState();
}

class _BackupPageState extends State<BackupPage> {
  List<String>? _words;
  bool _written = false;
  bool _busy = false;
  String? _message;

  Future<void> _save(AppState s) async {
    setState(() {
      _busy = true;
      _message = null;
    });
    String message;
    try {
      final data = makeBackup(s, _words!.join(' '));
      final ok = await widget.save(backupFileName(DateTime.now()), data);
      message = ok ? 'Gespeichert. Bewahre die Datei und die Wörter getrennt auf.' : 'Nicht gespeichert. Du kannst es noch einmal versuchen.';
    } on CoreException catch (e) {
      message = errorText(e.code);
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _message = message;
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final c = context.kp;
    final words = _words;
    final body = TextStyle(fontSize: 18, color: c.ink, height: 1.4);
    return KpPage(
      title: 'Sicherung',
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (words == null) ...[
            Text(
              'Eine Sicherung ist eine verschlüsselte Datei mit allem, was auf diesem Gerät liegt: '
              'dein Zugang zum Kreis, Tagebuch, Notizen und Einstellungen. '
              'Geht dein Handy verloren, spielst du sie auf dem neuen Handy ein.',
              style: body,
            ),
            const SizedBox(height: 12),
            Text(
              'Du bekommst dazu zwölf Wörter. Nur mit ihnen lässt sich die Datei öffnen. '
              'Kissenpost speichert die Wörter nicht. Wer Datei und Wörter hat, kann alles lesen.',
              style: body,
            ),
            const SizedBox(height: 12),
            Text(
              'Eine Sicherung wird alt. ${s.isAdmin ? 'Weil du den Kreis verwaltest, passt sie schon nach etwa einem Tag nicht mehr zum Kreis. ' : ''}'
              'Deine eigenen Daten bekommst du auch aus einer alten Sicherung zurück. '
              'Für den Kreis brauchst du dann eine neue Einladung. Mach am besten regelmäßig eine neue.',
              style: TextStyle(fontSize: 16, color: c.ink2, height: 1.35),
            ),
            const SizedBox(height: 20),
            FilledButton(
              onPressed: () => setState(() => _words = (s.core.call({'cmd': 'backup_words'})! as List).cast<String>()),
              child: const Text('Zwölf Wörter anzeigen'),
            ),
          ] else ...[
            Text('Schreib diese Wörter in dieser Reihenfolge auf Papier. Mach kein Foto davon.', style: body),
            const SizedBox(height: 16),
            Semantics(
              label: 'Zwölf Wörter: ${[for (var i = 0; i < words.length; i++) '${i + 1}. ${words[i]}'].join(', ')}',
              excludeSemantics: true,
              child: Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  for (var i = 0; i < words.length; i++)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(12), border: Border.all(color: c.line)),
                      child: Text('${i + 1}. ${words[i]}', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 20),
            if (!_written)
              FilledButton(onPressed: () => setState(() => _written = true), child: const Text('Ich habe sie aufgeschrieben'))
            else ...[
              FilledButton(onPressed: _busy ? null : () => _save(s), child: const Text('Datei speichern')),
              if (_message != null) ...[
                const SizedBox(height: 12),
                Semantics(liveRegion: true, child: Text(_message!, style: body)),
              ],
            ],
          ],
        ],
      ),
    );
  }
}

/// Sicherung einspielen: Datei wählen, zwölf Wörter eingeben.
class RestorePage extends StatefulWidget {
  const RestorePage({super.key, required this.restore, this.pick = KpPlatform.pickFile});

  final Restorer restore;
  final FilePicker pick;

  @override
  State<RestorePage> createState() => _RestorePageState();
}

class _RestorePageState extends State<RestorePage> {
  final _words = TextEditingController();
  Uint8List? _file;
  String? _error;

  @override
  void dispose() {
    _words.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    final file = await widget.pick();
    if (!mounted || file == null) return;
    try {
      readBackup(file);
      setState(() {
        _file = file;
        _error = null;
      });
    } on CoreException {
      setState(() {
        _file = null;
        _error = 'Das ist keine Sicherung von Kissenpost.';
      });
    }
  }

  void _restore(AppState s) {
    final words = _words.text.trim().split(RegExp(r'[\s,.;]+')).where((w) => w.isNotEmpty).map((w) => w.toLowerCase()).join(' ');
    try {
      s.core.call({'cmd': 'backup_check', 'words': words});
      widget.restore(_file!, words);
    } on CoreException catch (e) {
      setState(() => _error = switch (e.code) {
            'invalid_format' => 'Es müssen genau zwölf Wörter sein.',
            'unknown_word' => 'Mindestens ein Wort steht nicht in der Liste. Bitte prüfe die Schreibweise.',
            'bad_checksum' => 'Die Wörter passen nicht zusammen. Bitte prüfe Reihenfolge und Schreibweise.',
            'decrypt' => 'Diese Wörter gehören nicht zu dieser Datei.',
            'state' => 'Auf diesem Gerät ist schon ein Kreis eingerichtet. Setze es zuerst zurück.',
            _ => errorText(e.code),
          });
      return;
    }
    s.reload();
    Navigator.of(context).popUntil((r) => r.isFirst);
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final c = context.kp;
    return KpPage(
      title: 'Sicherung einspielen',
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('Wähle die Datei deiner Sicherung und gib die zwölf Wörter ein.', style: TextStyle(fontSize: 18, color: c.ink, height: 1.4)),
          const SizedBox(height: 16),
          OutlinedButton.icon(
            onPressed: _pick,
            icon: Icon(_file == null ? Icons.folder_open_outlined : Icons.check_circle_outline),
            label: Text(_file == null ? 'Datei wählen' : 'Datei gewählt. Andere wählen'),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _words,
            minLines: 3,
            maxLines: 5,
            autocorrect: false,
            enableSuggestions: false,
            keyboardType: TextInputType.visiblePassword,
            decoration: const InputDecoration(labelText: 'Zwölf Wörter', hintText: 'Mit Leerzeichen getrennt'),
            style: const TextStyle(fontSize: 19),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Semantics(
              liveRegion: true,
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(Icons.error_outline, color: c.ink),
                const SizedBox(width: 8),
                Expanded(child: Text(_error!, style: TextStyle(fontSize: 17, color: c.ink, height: 1.35))),
              ]),
            ),
          ],
          const SizedBox(height: 20),
          FilledButton(onPressed: _file == null ? null : () => _restore(s), child: const Text('Einspielen')),
        ],
      ),
    );
  }
}
