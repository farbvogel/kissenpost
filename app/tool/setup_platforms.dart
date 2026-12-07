// Legt die Plattform-Ordner an (Android, iOS, macOS, Windows) und trägt ein,
// was Kissenpost braucht: Berechtigungen, Texte für Abfragen, Netzwerkzugriff,
// kein Cloud-Backup der App-Daten, Signatur für Android.
//
// Aufruf im Ordner app/:
//   dart run tool/setup_platforms.dart --org de.deinname
// Ergibt die App-Kennung de.deinname.kissenpost (Android Paketname, iOS Bundle ID).
// Für Push auf Android zusätzlich: --google-services pfad/zu/google-services.json
// (aus der Firebase-Konsole, siehe docs/APPS_BAUEN.md).
// Mehrfach ausführbar: schon Eingetragenes wird nicht doppelt eingetragen.

import 'dart:convert';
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
  _firebase(_arg(args, '--google-services'), '$org.kissenpost');
  _ios();
  _iosEntitlements('$org.kissenpost');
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
  ];
  // Weitere Berechtigungen (Mikrofon, Biometrie) kommen erst mit den Funktionen, die sie brauchen.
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

/// Push auf Android ohne das Gradle-Plugin von Google: nur die vier Werte, die Firebase
/// zum Starten braucht, als Ressourcen. Ohne diese Datei läuft die App ohne Push.
void _firebase(String? path, String package) {
  if (!Directory('android/app/src/main').existsSync()) return;
  if (path == null || path.isEmpty) {
    _note('Android: kein google-services.json angegeben. Die App läuft, aber ohne Push.');
    return;
  }
  final file = File(path);
  if (!file.existsSync()) _fail('google-services.json nicht gefunden: $path');
  final Map<String, dynamic> json;
  try {
    json = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
  } on FormatException {
    _fail('google-services.json ist kein gültiges JSON.');
  }
  final info = json['project_info'] as Map<String, dynamic>?;
  final clients = ((json['client'] as List?) ?? const []).cast<Map<String, dynamic>>();
  Map<String, dynamic>? client;
  for (final c in clients) {
    final name = ((c['client_info'] as Map<String, dynamic>?)?['android_client_info'] as Map<String, dynamic>?)?['package_name'];
    if (name == package) client = c;
  }
  if (info == null || client == null) {
    _fail('In google-services.json gibt es keine Android-App mit dem Paketnamen $package.');
  }
  final appId = (client['client_info'] as Map<String, dynamic>)['mobilesdk_app_id'] as String?;
  final keys = ((client['api_key'] as List?) ?? const []).cast<Map<String, dynamic>>();
  final apiKey = keys.isEmpty ? null : keys.first['current_key'] as String?;
  final sender = info['project_number'] as String?;
  final project = info['project_id'] as String?;
  final values = {'google_app_id': appId, 'gcm_defaultSenderId': sender, 'google_api_key': apiKey, 'project_id': project};
  final ok = RegExp(r'^[A-Za-z0-9:_\-]+$');
  for (final e in values.entries) {
    if (e.value == null || !ok.hasMatch(e.value!)) _fail('google-services.json: Wert für ${e.key} fehlt oder ist ungültig.');
  }
  final out = File('android/app/src/main/res/values/kissenpost_firebase.xml');
  out.parent.createSync(recursive: true);
  out.writeAsStringSync('<?xml version="1.0" encoding="utf-8"?>\n<resources>\n'
      '${values.entries.map((e) => '    <string name="${e.key}" translatable="false">${e.value}</string>\n').join()}'
      '</resources>\n');
  _note('Android: Push über Firebase eingerichtet (Projekt $project)');
}

/// Push auf dem iPhone: Berechtigungsdatei anlegen und im Xcode-Projekt eintragen.
void _iosEntitlements(String bundleId) {
  final project = File('ios/Runner.xcodeproj/project.pbxproj');
  if (!project.existsSync()) return;
  File('ios/Runner/Runner.entitlements').writeAsStringSync('''<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
\t<key>aps-environment</key>
\t<string>development</string>
\t<key>com.apple.developer.usernotifications.time-sensitive</key>
\t<true/>
</dict>
</plist>
''');
  var s = project.readAsStringSync();
  if (s.contains('CODE_SIGN_ENTITLEMENTS')) return;
  final line = RegExp('^(\\s*)PRODUCT_BUNDLE_IDENTIFIER = "?${RegExp.escape(bundleId)}"?;\$', multiLine: true);
  final count = line.allMatches(s).length;
  if (count == 0) {
    _note('iOS: Aufbau des Xcode-Projekts unbekannt. Push-Berechtigung in Xcode von Hand eintragen (docs/APPS_BAUEN.md, B2).');
    return;
  }
  s = s.replaceAllMapped(line, (m) => '${m[1]}CODE_SIGN_ENTITLEMENTS = Runner/Runner.entitlements;\n${m[0]}');
  project.writeAsStringSync(s);
  _note('iOS: Push und zeitkritische Mitteilungen eingetragen ($count Konfigurationen)');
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
