// Legt die Plattform-Ordner an (Android, iOS, macOS, Windows) und trägt ein,
// was Kissenpost braucht: Berechtigungen, Texte für Abfragen, Netzwerkzugriff,
// kein Cloud-Backup der App-Daten, Signatur für Android.
//
// Aufruf im Ordner app/:
//   dart run tool/setup_platforms.dart --org de.deinname
// Ergibt die App-Kennung de.deinname.kissenpost (Android Paketname, iOS Bundle ID).
// Mehrfach ausführbar: schon Eingetragenes wird nicht doppelt eingetragen.

import 'dart:io';

Future<void> main(List<String> args) async {
  final org = _arg(args, '--org');
  final platforms = _arg(args, '--platforms') ?? 'android,ios,macos,windows';
  if (!File('pubspec.yaml').existsSync() || !Directory('lib').existsSync()) {
    _fail('Bitte im Ordner app/ ausführen.');
  }
  if (!RegExp(r'^[a-z]+(,[a-z]+)*$').hasMatch(platforms)) {
    _fail('--platforms erwartet eine Liste wie android,ios,macos,windows.');
  }
  if (org == null || !RegExp(r'^[a-z][a-z0-9]*(\.[a-z][a-z0-9]*)+$').hasMatch(org)) {
    _fail('Bitte --org angeben, z. B. --org de.deinname (nur Kleinbuchstaben, Ziffern, Punkte).');
  }

  final hadWidgetTest = File('test/widget_test.dart').existsSync();
  stdout.writeln('flutter create für $platforms ...');
  final p = await Process.start(
    'flutter',
    ['create', '--org', org, '--project-name', 'kissenpost', '--platforms', platforms, '.'],
    runInShell: true,
    mode: ProcessStartMode.inheritStdio,
  );
  if (await p.exitCode != 0) _fail('flutter create ist fehlgeschlagen.');
  // flutter create legt einen Beispieltest an, der hier nicht passt
  if (!hadWidgetTest && File('test/widget_test.dart').existsSync()) File('test/widget_test.dart').deleteSync();

  _android();
  _ios();
  _macos();

  stdout.writeln('\nFertig. App-Kennung: $org.kissenpost');
  stdout.writeln('Weiter mit docs/APPS_BAUEN.md');
}

String? _arg(List<String> a, String k) {
  final i = a.indexOf(k);
  return i >= 0 && i + 1 < a.length ? a[i + 1] : null;
}

Never _fail(String msg) {
  stderr.writeln(msg);
  exit(1);
}

void _note(String msg) => stdout.writeln('  $msg');

void _android() {
  final manifest = File('android/app/src/main/AndroidManifest.xml');
  if (!manifest.existsSync()) return;
  var s = manifest.readAsStringSync();
  const perms = [
    'android.permission.INTERNET',
    'android.permission.POST_NOTIFICATIONS',
    'android.permission.VIBRATE',
    'android.permission.WAKE_LOCK',
    'android.permission.USE_BIOMETRIC',
    'android.permission.RECORD_AUDIO',
  ];
  // Keine Kamera-Berechtigung: Bilder kommen aus der Fotoauswahl des Systems,
  // QR-Codes scannt die Kamera-App des Handys und öffnet Kissenpost über kissenpost://
  final add = perms.where((x) => !s.contains('"$x"')).map((x) => '    <uses-permission android:name="$x" />\n').join();
  if (add.isNotEmpty) s = s.replaceFirst('    <application', '$add    <application');
  s = s.replaceFirst(RegExp(r'android:label="[^"]*"'), 'android:label="Kissenpost"');
  if (!s.contains('android:allowBackup')) {
    // Schlüssel und Daten nie in Googles Cloud-Backup
    s = s.replaceFirst('<application', '<application\n        android:allowBackup="false"');
  }
  if (!s.contains('android:scheme="kissenpost"') && s.contains('</activity>')) {
    s = s.replaceFirst('</activity>', '''    <intent-filter>
                <action android:name="android.intent.action.VIEW" />
                <category android:name="android.intent.category.DEFAULT" />
                <category android:name="android.intent.category.BROWSABLE" />
                <data android:scheme="kissenpost" android:host="invite" />
            </intent-filter>
        </activity>''');
  }
  if (!s.contains('android:dataExtractionRules')) {
    // Ab Android 12 gilt allowBackup nicht für die Übertragung auf ein neues Gerät: beides ausdrücklich ausschließen
    final rules = File('android/app/src/main/res/xml/data_extraction_rules.xml');
    rules.parent.createSync(recursive: true);
    rules.writeAsStringSync('''<?xml version="1.0" encoding="utf-8"?>
<data-extraction-rules>
    <cloud-backup>
        <exclude domain="root" />
        <exclude domain="file" />
        <exclude domain="database" />
        <exclude domain="sharedpref" />
        <exclude domain="external" />
    </cloud-backup>
    <device-transfer>
        <exclude domain="root" />
        <exclude domain="file" />
        <exclude domain="database" />
        <exclude domain="sharedpref" />
        <exclude domain="external" />
    </device-transfer>
</data-extraction-rules>
''');
    s = s.replaceFirst('<application', '<application\n        android:dataExtractionRules="@xml/data_extraction_rules"');
  }
  manifest.writeAsStringSync(s);
  _note('Android: Berechtigungen, Name, kein Cloud-Backup, keine Übertragung der Daten auf andere Geräte');

  final gradle = File('android/app/build.gradle.kts');
  if (!gradle.existsSync()) {
    _note('Android: build.gradle.kts nicht gefunden. Signatur von Hand eintragen (docs/APPS_BAUEN.md, A4).');
    return;
  }
  var g = gradle.readAsStringSync();
  if (g.contains('key.properties')) return;
  const debugSign = 'signingConfig = signingConfigs.getByName("debug")';
  if (!g.contains('android {') || !g.contains('    buildTypes {') || !g.contains(debugSign)) {
    _note('Android: Aufbau von build.gradle.kts unbekannt. Signatur von Hand eintragen (docs/APPS_BAUEN.md, A4).');
    return;
  }
  g = 'import java.io.FileInputStream\nimport java.util.Properties\n\n$g';
  g = g.replaceFirst('android {', '''val keystoreProperties = Properties().apply {
    val f = rootProject.file("key.properties")
    if (f.exists()) FileInputStream(f).use { load(it) }
}

android {''');
  g = g.replaceFirst('    buildTypes {', '''    signingConfigs {
        create("release") {
            if (!keystoreProperties.isEmpty()) {
                keyAlias = keystoreProperties["keyAlias"] as String
                keyPassword = keystoreProperties["keyPassword"] as String
                storeFile = file(keystoreProperties["storeFile"] as String)
                storePassword = keystoreProperties["storePassword"] as String
            }
        }
    }

    buildTypes {''');
  g = g.replaceFirst(debugSign,
      'signingConfig = if (keystoreProperties.isEmpty()) signingConfigs.getByName("debug") else signingConfigs.getByName("release")');
  gradle.writeAsStringSync(g);
  _note('Android: Signatur über android/key.properties vorbereitet');
}

void _ios() {
  final plist = File('ios/Runner/Info.plist');
  if (!plist.existsSync()) return;
  var s = plist.readAsStringSync();
  s = s.replaceAllMapped(RegExp(r'(<key>CFBundleDisplayName</key>\s*<string>)[^<]*(</string>)'), (m) => '${m[1]}Kissenpost${m[2]}');
  const entries = {
    'NSFaceIDUsageDescription': '<string>Kissenpost nutzt Face ID, damit nur du die App öffnen kannst.</string>',
    'NSMicrophoneUsageDescription': '<string>Für Sprachnachrichten und Sprachnotizen.</string>',
    'NSSpeechRecognitionUsageDescription': '<string>Für Sprachbefehle wie „Kissenpost Hilfe“. Die Erkennung läuft auf deinem Gerät.</string>',
    'CFBundleURLTypes':
        '<array>\n\t\t<dict>\n\t\t\t<key>CFBundleURLName</key>\n\t\t\t<string>Kissenpost Einladung</string>\n\t\t\t<key>CFBundleURLSchemes</key>\n\t\t\t<array>\n\t\t\t\t<string>kissenpost</string>\n\t\t\t</array>\n\t\t</dict>\n\t</array>',
    'UIBackgroundModes': '<array>\n\t\t<string>remote-notification</string>\n\t</array>',
  };
  final add = StringBuffer();
  entries.forEach((k, v) {
    if (!s.contains('<key>$k</key>')) add.write('\t<key>$k</key>\n\t$v\n');
  });
  final end = s.lastIndexOf('</dict>');
  if (end > 0 && add.isNotEmpty) s = '${s.substring(0, end)}$add${s.substring(end)}';
  plist.writeAsStringSync(s);
  _note('iOS: Name, Texte für Face ID, Mikrofon und Sprache, Einladungs-Link kissenpost://, Push im Hintergrund');
}

void _macos() {
  for (final name in ['DebugProfile', 'Release']) {
    final f = File('macos/Runner/$name.entitlements');
    if (!f.existsSync()) continue;
    var s = f.readAsStringSync();
    if (s.contains('com.apple.security.network.client')) continue;
    final end = s.lastIndexOf('</dict>');
    s = '${s.substring(0, end)}\t<key>com.apple.security.network.client</key>\n\t<true/>\n${s.substring(end)}';
    f.writeAsStringSync(s);
  }
  if (Directory('macos').existsSync()) _note('macOS: Netzwerkzugriff erlaubt');
}
