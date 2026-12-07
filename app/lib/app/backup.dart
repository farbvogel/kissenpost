import 'dart:convert';
import 'dart:typed_data';

import 'package:kissenpost_core/kissenpost_core.dart';

import 'app_state.dart';

/// Spielt eine Sicherungsdatei ein. Wirft [CoreException] (z. B. `decrypt` bei falschen Wörtern).
typedef Restorer = void Function(Uint8List file, String words);

/// Inhalt einer Sicherungsdatei: beide Speicher, jeweils schon im Kern verschlüsselt.
/// Die Hülle selbst enthält nichts Lesbares außer dem Datum.
Uint8List makeBackup(AppState s, String words) {
  final main = s.core.call({'cmd': 'backup', 'words': words});
  final vault = s.vault?.core.call({'cmd': 'backup', 'words': words});
  return Uint8List.fromList(utf8.encode(jsonEncode({
    'kissenpost_backup': 1,
    'created': DateTime.now().toUtc().toIso8601String(),
    'main': main,
    if (vault != null) 'vault': vault,
  })));
}

/// Liest die Hülle einer Sicherungsdatei. Wirft `invalid_format`, wenn es keine ist.
({String main, String? vault}) readBackup(Uint8List file) {
  try {
    final j = jsonDecode(utf8.decode(file));
    if (j is Map<String, dynamic> && j['kissenpost_backup'] == 1 && j['main'] is String) {
      return (main: j['main'] as String, vault: j['vault'] as String?);
    }
  } on FormatException {
    // unten
  }
  throw const CoreException('invalid_format');
}

String backupFileName(DateTime now) =>
    'Kissenpost-Sicherung-${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}.kissenpost';
