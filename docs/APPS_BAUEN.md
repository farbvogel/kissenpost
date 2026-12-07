# Apps bauen: Android und iPhone

## Ehrlicher Stand
Die App kann jetzt den Kern: Kreis anlegen, Einladen mit Code und Sicherheitsnummer, Status und Energie, Bitten mit „Übernehme ich“, Notruf, Chat. Alles Ende zu Ende verschlüsselt über deinen Relay, mit Push für iPhone und Android. Noch nicht drin: Planer, Aufgaben, Einkauf, Medikamente, Wiki, Notizen, Tagebuch, Arztbericht, App-Sperre, Widgets, Sprachbefehle, Wiederherstellung per 12 Wörter (siehe `docs/ROADMAP.md`).

**Wichtig für den Notruf:** Er erreicht andere nur, wenn (1) der Server läuft, (2) Push eingerichtet ist (D7 und Server-Anleitung Schritt 11) und (3) die Empfänger Mitteilungen erlaubt haben. Probiert es gemeinsam aus, bevor sich jemand darauf verlässt. Er ersetzt nie den Notruf 112.

**Zwei Wege:**
- **Mit GitHub (empfohlen, kein Mac und keine Installation nötig):** Abschnitt **D**. GitHub baut die Apps in der Cloud.
- **Auf dem eigenen Computer:** Abschnitte 0, 1, A und B. Für das iPhone brauchst du dann einen Mac. Vor dem Bauen einmal `tool/build_core.sh android` bzw. `ios` ausführen (baut den Rust-Kern).

## 0. Einmalig auf deinem Computer
- **Flutter** installieren: docs.flutter.dev, „Get started“, dein Betriebssystem wählen. Danach `flutter doctor` ausführen und alle roten Punkte beheben.
- **Android Studio** (für Android, auf Mac, Windows oder Linux)
- **Xcode** aus dem Mac App Store (für iPhone, **nur auf einem Mac**)
- Schriften: Atkinson Hyperlegible Next von fonts.google.com als TTF laden, nach `app/assets/fonts/` legen und den Block `fonts:` in `app/pubspec.yaml` einkommentieren.

## 1. Plattform-Ordner anlegen
Im Ordner `app/`, mit deiner eigenen umgekehrten Domain:

```bash
cd app
dart run tool/setup_platforms.dart --org de.DEINNAME
flutter pub get
flutter test
```
Ergebnis: App-Kennung `de.DEINNAME.kissenpost`. Diese Kennung brauchst du für Stores, Firebase und den Server (`APNS_TOPIC`). Sie lässt sich nach der Veröffentlichung nicht mehr ändern.

---

## A. Android

### A1. Auf dem eigenen Handy testen
1. Am Handy: Einstellungen, Über das Telefon, 7-mal auf „Build-Nummer“ tippen. Dann in den Entwickleroptionen **USB-Debugging** einschalten.
2. Per USB verbinden, auf dem Handy „Zulassen“ tippen.
3. `flutter devices` zeigt das Handy. Dann:
   ```bash
   flutter run --release
   ```

### A2. Installationsdatei für andere (ohne Play Store)
```bash
flutter build apk --release
```
Die Datei liegt in `build/app/outputs/flutter-apk/app-release.apk`. Per Messenger oder Link schicken; beim Öffnen fragt Android, ob Installationen aus dieser Quelle erlaubt sind. Gut für die ersten Tests in der Familie.

### A3. Signaturschlüssel erzeugen (einmalig, gut aufbewahren)
Ohne diesen Schlüssel kannst du nie wieder ein Update veröffentlichen.
```bash
keytool -genkey -v -keystore ~/kissenpost-upload.jks -keyalg RSA -keysize 2048 -validity 10000 -alias upload
```
Datei `app/android/key.properties` anlegen (nie ins Repo, ist in `.gitignore`):
```
storePassword=DEIN-PASSWORT
keyPassword=DEIN-PASSWORT
keyAlias=upload
storeFile=/VOLLER/PFAD/ZU/kissenpost-upload.jks
```
Den Schlüssel und die Passwörter zusätzlich in einem Passwortmanager sichern.

### A4. Signatur in Gradle
Hat `setup_platforms.dart` „Signatur über android/key.properties vorbereitet“ gemeldet, ist nichts zu tun. Sonst in `android/app/build.gradle.kts` von Hand eintragen: ganz oben
```kotlin
import java.io.FileInputStream
import java.util.Properties
val keystoreProperties = Properties().apply {
    val f = rootProject.file("key.properties")
    if (f.exists()) FileInputStream(f).use { load(it) }
}
```
und im Block `android { }`:
```kotlin
signingConfigs {
    create("release") {
        keyAlias = keystoreProperties["keyAlias"] as String
        keyPassword = keystoreProperties["keyPassword"] as String
        storeFile = file(keystoreProperties["storeFile"] as String)
        storePassword = keystoreProperties["storePassword"] as String
    }
}
buildTypes { release { signingConfig = signingConfigs.getByName("release") } }
```

### A5. Google Play (interner Test)
1. play.google.com/console, Entwicklerkonto anlegen (einmalige Gebühr, Identitätsprüfung dauert einige Tage).
2. **App erstellen**: Name „Kissenpost“, Sprache Deutsch, App, kostenlos.
3. Bauen:
   ```bash
   flutter build appbundle --release
   ```
   Datei: `build/app/outputs/bundle/release/app-release.aab`
4. **Testen, Interner Test, Neuen Release erstellen**, die `.aab` hochladen. Play App Signing annehmen.
5. **Tester**: E-Mail-Liste anlegen (Google-Konten der Familie), Link teilen. Tester installieren über den Play Store.
6. Vor einer öffentlichen Veröffentlichung ausfüllen: Datenschutzerklärung (URL), **Datensicherheit** (Gesundheitsdaten, Ende-zu-Ende verschlüsselt, keine Weitergabe), Zielgruppe, Inhaltseinstufung. Neue Privatkonten brauchen vor der Veröffentlichung einen geschlossenen Test mit mehreren Testern über mehrere Wochen; die aktuellen Regeln zeigt die Play Console an.

### A6. Push für Android (wenn Phase 4 umgesetzt ist)
Firebase-Projekt wie in `deploy/SERVER_EINRICHTEN.md`, Schritt 11. In der App: `dart pub global activate flutterfire_cli`, dann `flutterfire configure` im Ordner `app/`. Das legt `google-services.json` an. Notrufe brauchen später zusätzlich die Berechtigungen `USE_FULL_SCREEN_INTENT` und `ACCESS_NOTIFICATION_POLICY` (Begründung in der Play Console angeben).

---

## B. iPhone

### B1. Voraussetzungen
- Ein **Mac** mit aktuellem Xcode. Ohne Mac: Cloud-Dienst wie Codemagic, dort dieselben Schritte über deren Oberfläche.
- **Apple Developer Program** (developer.apple.com/programs, Jahresgebühr). Für Firmen mit D-U-N-S-Nummer, sonst als Privatperson.
- Für das erste Testen auf dem eigenen iPhone reicht eine kostenlose Apple-ID (App läuft dann 7 Tage).

### B2. In Xcode einrichten
```bash
cd app
flutter pub get
open ios/Runner.xcworkspace
```
In Xcode links **Runner** anklicken, Ziel **Runner**, Reiter **Signing & Capabilities**:
1. **Team** auswählen (deine Apple-ID oder dein Entwicklerteam).
2. **Bundle Identifier** prüfen: `de.DEINNAME.kissenpost`.
3. Mit **+ Capability** hinzufügen:
   - **Push Notifications**
   - **Background Modes**, darin „Remote notifications“ anhaken
   - **Time Sensitive Notifications** (Notrufe durchbrechen den Fokus-Modus)
   - **Data Protection**, Stufe „Complete Protection“ (Daten verschlüsselt, solange gesperrt)
4. **Kritische Warnungen** (Notruf auch bei Stummschaltung) bei Apple beantragen: developer.apple.com/contact/request/notifications-critical-alerts-entitlement. Begründung: Notruf für Menschen mit schwerer chronischer Erkrankung. Nach Zusage die Fähigkeit „Critical Alerts“ hinzufügen und auf dem Server `APNS_CRITICAL=1` setzen.

### B3. Auf dem eigenen iPhone testen
1. iPhone per Kabel verbinden, „Diesem Computer vertrauen“.
2. Am iPhone: Einstellungen, Datenschutz & Sicherheit, **Entwicklermodus** einschalten (Neustart).
3. ```bash
   flutter run --release
   ```
4. Beim ersten Start: Einstellungen, Allgemein, VPN & Geräteverwaltung, deinem Entwicklerprofil vertrauen.

### B4. TestFlight (für die Familie)
1. appstoreconnect.apple.com, **Apps**, **+**, **Neue App**: Plattform iOS, Name „Kissenpost“, Sprache Deutsch, Bundle ID auswählen, SKU z. B. `kissenpost`.
2. Bauen:
   ```bash
   flutter build ipa --release
   ```
3. Hochladen: App **Transporter** aus dem Mac App Store öffnen, Datei aus `build/ios/ipa/` hineinziehen, **Liefern**. Alternativ in Xcode: Product, Archive, Distribute App.
4. Fragen zur Verschlüsselung in App Store Connect ehrlich beantworten: Ja, die App verschlüsselt (Standardverfahren). Ob eine zusätzliche Exportmeldung nötig ist, zeigt Apple bei der Frage an.
5. **TestFlight**, Gruppe „Familie“ anlegen, Tester per E-Mail einladen. Sie installieren die App „TestFlight“ und darüber Kissenpost. Interne Tester (bis 100, mit Zugang zu deinem Team) brauchen keine Prüfung durch Apple, externe eine kurze.

### B5. Push für iPhone (wenn Phase 4 umgesetzt ist)
Schlüssel wie in `deploy/SERVER_EINRICHTEN.md`, Schritt 11. In der App kommt eine **Notification Service Extension** dazu (Datei, Neu, Target), die Push-Meldungen entschlüsselt, bevor sie angezeigt werden. Ohne sie zeigt das iPhone nur „Neue Nachricht im Pflegekreis“, was für den Datenschutz ohnehin der sichere Standard ist.

---

## C. Mac und Windows (kurz)
- Mac: `flutter build macos`, Ergebnis in `build/macos/Build/Products/Release/`. Für die Weitergabe in Xcode signieren und notarisieren.
- Windows: auf einem Windows-PC mit Visual Studio (Arbeitslast „Desktopentwicklung mit C++“): `flutter build windows`. Für die Weitergabe als MSIX verpacken (`dart run msix:create` mit dem Paket `msix`).

## D. Ohne eigenen Mac: Bauen mit GitHub

Der Workflow `.github/workflows/apps.yml` baut beide Apps auf Rechnern von GitHub. Android läuft auf Linux, das iPhone auf einem Mac in der Cloud (macOS 26 mit Xcode 26, wie Apple es für neue Uploads verlangt).

### D1. Repo anlegen (einmalig)
1. github.com, **New repository**, Name `kissenpost`, **Private**, ohne README.
2. Code hochladen. Mit Terminal im Ordner `kissenpost/`:
   ```bash
   git init && git add -A && git commit -m "Kissenpost Grundstock"
   git branch -M main
   git remote add origin git@github.com:DEINNAME/kissenpost.git
   git push -u origin main
   ```
   Ohne Terminal: Programm **GitHub Desktop**, „Add existing repository“, Ordner wählen, „Publish repository“ (Häkchen bei „Keep this code private“).
3. Im Repo: **Settings**, **Secrets and variables**, **Actions**, Reiter **Variables**, **New repository variable**:
   `APP_ORG` = deine umgekehrte Domain, z. B. `de.deinname`. Die App heißt dann `de.deinname.kissenpost`. **Nach der ersten Veröffentlichung nicht mehr ändern.**

Ab jetzt prüft GitHub bei jedem Hochladen Kern, Server (mit echter Datenbank) und App (Reiter **Actions**, Workflow „CI“).

### D2. Erster Testlauf (noch ohne Schlüssel)
**Actions**, links **Apps bauen**, rechts **Run workflow**, grüner Knopf. Nach 10 bis 25 Minuten:
- Android: unten auf der Seite des Laufs unter **Artifacts** eine ZIP mit `app-release.apk` und `app-release.aab`. Die APK lässt sich schon aufs Handy spielen (A2), ist aber nur mit einem Test-Schlüssel signiert.
- iPhone: grüner Haken heißt „baut fehlerfrei“. Eine installierbare Datei gibt es erst mit den Apple-Schlüsseln (D4).

Rote Kreuze: auf den Lauf klicken, den roten Schritt aufklappen, die letzten Zeilen lesen (oder an Claude Code geben).

### D3. Android-Schlüssel hinterlegen
1. Schlüssel erzeugen wie in **A3** (`keytool` gehört zu Java bzw. Android Studio). Datei und Passwörter im Passwortmanager sichern. **Ohne diese Datei kannst du nie wieder ein Update veröffentlichen.**
2. Datei in Text umwandeln und kopieren:
   - Mac: `base64 -i ~/kissenpost-upload.jks | pbcopy`
   - Linux: `base64 -w0 ~/kissenpost-upload.jks`
   - Windows (PowerShell): `[Convert]::ToBase64String([IO.File]::ReadAllBytes("$HOME\kissenpost-upload.jks")) | Set-Clipboard`
3. **Settings**, **Secrets and variables**, **Actions**, Reiter **Secrets**, **New repository secret**, vier Stück:
   | Name | Wert |
   |---|---|
   | `ANDROID_KEYSTORE_BASE64` | der kopierte Text |
   | `ANDROID_KEYSTORE_PASSWORD` | Passwort der Schlüsseldatei |
   | `ANDROID_KEY_ALIAS` | `upload` |
   | `ANDROID_KEY_PASSWORD` | Passwort des Schlüssels (bei keytool meist dasselbe) |
4. Workflow erneut starten. Die `.aab` lädst du in der Play Console hoch (**A5**, ab Punkt 4).

### D4. Apple-Schlüssel hinterlegen
Voraussetzung: Apple Developer Program (**B1**).
1. **App-Kennung anlegen:** developer.apple.com, **Certificates, Identifiers & Profiles**, **Identifiers**, **+**, **App IDs**, **App**. Beschreibung „Kissenpost“, **Explicit** Bundle ID `de.DEINNAME.kissenpost` (genau wie `APP_ORG` plus `.kissenpost`). Bei Capabilities **Push Notifications** anhaken. **Register**.
2. **App in App Store Connect anlegen:** wie **B4**, Punkt 1 (Bundle ID aus der Liste wählen).
3. **API-Schlüssel:** appstoreconnect.apple.com, **Benutzer und Zugriff**, **Integrationen**, **App Store Connect API**, **Teamschlüssel**, **+**. Name „GitHub Kissenpost“, Zugriff **Admin** (nötig, damit GitHub die Signatur-Zertifikate selbst anlegen darf). **Generieren**, dann **Herunterladen**: Die Datei `AuthKey_XXXXXXXXXX.p8` gibt es **nur einmal**. Notieren: **Schlüssel-ID** und oben auf der Seite die **Issuer-ID**.
4. **Team-ID:** developer.apple.com, **Account**, **Membership details**.
5. `.p8` in Text umwandeln wie in D3 Punkt 2 (Dateiname anpassen) und vier Secrets anlegen:
   | Name | Wert |
   |---|---|
   | `APPLE_TEAM_ID` | 10 Zeichen, z. B. `AB12CD34EF` |
   | `ASC_KEY_ID` | Schlüssel-ID |
   | `ASC_ISSUER_ID` | Issuer-ID (lange Zeichenkette mit Bindestrichen) |
   | `ASC_KEY_P8_BASE64` | der kopierte Text |
6. **iPhones eintragen (für die Installation ohne Store):** Jedes iPhone, das die App bekommen soll, einmal anmelden.
   - Geräte-ID (UDID) herausfinden, **ohne Mac und ohne Treffen:** Die Person öffnet auf ihrem iPhone in **Safari** `https://relay.DEINEDOMAIN.de/install/` und tippt auf **iPhone anmelden** (oder direkt `https://relay.DEINEDOMAIN.de/v1/install/device-id`). Laden erlauben, dann **Einstellungen**, oben **Profil geladen**, **Installieren**. Das iPhone warnt „nicht signiert“, das ist hier in Ordnung: Das Profil liest nur die Geräte-ID aus. Danach zeigt Safari die Geräte-ID mit einem Knopf zum Kopieren. Die schickt sie dir. Dein Server speichert die ID nicht.
   - Alternativ mit Kabel: iPhone an einen Mac (Finder, links aufs iPhone, auf die graue Zeile unter dem Namen klicken, bis „UDID“ erscheint, Rechtsklick, kopieren) oder an Windows (Apple-Geräte-App bzw. iTunes, auf die Seriennummer klicken, bis die UDID erscheint).
   - developer.apple.com, **Certificates, Identifiers & Profiles**, **Devices**, **+**: Plattform iOS, Name z. B. „iPhone Anna“, UDID einfügen.
   - Mindestens ein iPhone muss eingetragen sein, sonst kann Apple die App nicht signieren.
7. **Run workflow**, Auswahl **iPhone: adhoc** (Vorgabe). Das Ergebnis ist eine Datei, die sich nur auf den eingetragenen iPhones installieren lässt. Apple prüft dabei nichts. Kommt später ein iPhone dazu: eintragen und neu bauen.
   Alternativ **testflight**: lädt zu TestFlight hoch (dafür Punkt 2, dann **B4** ab Punkt 4). Bequemer bei Updates, aber Apple schaut einmal kurz drauf.

### D5. Versionen
- Die Build-Nummer zählt GitHub automatisch hoch (Laufnummer). Die sichtbare Version (`0.1.0`) steht in `app/pubspec.yaml` vor dem `+`.
- Statt per Knopf kannst du auch ein Tag hochladen: `git tag v0.1.1 && git push --tags` startet „Apps bauen“ (ohne TestFlight-Upload).

### D6. Installationsseite: so kommt die App auf die Handys
Nach jedem Lauf liegt unter **Artifacts** das Paket `kissenpost-install-NR`. Es enthält eine kleine Seite mit zwei Knöpfen (iPhone, Android) und die beiden App-Dateien.
1. Paket herunterladen und entpacken. Den Inhalt auf den Server kopieren (auf deinem Computer, im entpackten Ordner; ohne iPhone-Version fehlen `manifest.plist` und `kissenpost.ipa`):
   ```bash
   scp index.html manifest.plist kissenpost.ipa kissenpost.apk kp@IPV4-DEINES-SERVERS:~/kissenpost/deploy/install/
   ```
2. Auf dem Server die eigene Adresse in die Seite einsetzen lassen:
   ```bash
   cd ~/kissenpost/deploy && ./install_seite.sh
   ```
   Das Paket von GitHub enthält nur einen Platzhalter. So steht die Adresse deines Servers weder im öffentlichen Repo noch in den Protokollen noch in den App-Dateien.
3. Den Link `https://relay.DEINEDOMAIN.de/install/` weitergeben, zusammen mit der Server-Adresse `https://relay.DEINEDOMAIN.de` für die Einrichtung in der App. Auf dem iPhone in **Safari** öffnen und „Auf dem iPhone installieren“ tippen, auf Android „Für Android herunterladen“.
4. Neue Version: neu bauen, die Dateien erneut hochladen, `./install_seite.sh` erneut ausführen, auf den Handys denselben Link noch einmal öffnen.

Die Seite ist nicht geheim, aber auch nicht verlinkt. Die iPhone-Datei läuft nur auf eingetragenen Geräten. In den Apps stecken keine Schlüssel oder Daten.

### D7. Push für Android (Firebase)
Damit ein Android-Handy Notrufe auch bei geschlossener App meldet, braucht es Googles Weckdienst. Darüber läuft nur ein Signal ohne Inhalt.
1. console.firebase.google.com, **Projekt hinzufügen**, Name „Kissenpost“. Google Analytics **ausschalten**.
2. Im Projekt: **Android-App hinzufügen**. Paketname: `de.DEINNAME.kissenpost` (wie `APP_ORG` plus `.kissenpost`). **App registrieren**, dann **google-services.json herunterladen**. Die weiteren Schritte dort überspringen.
3. Im GitHub-Repo ein Secret `GOOGLE_SERVICES_JSON` anlegen und den **gesamten Inhalt** der Datei hineinkopieren (mit einem Texteditor öffnen, alles markieren, kopieren).
4. Für den Server: Firebase, Zahnrad, **Projekteinstellungen**, **Dienstkonten**, **Neuen privaten Schlüssel generieren**. Diese Datei gehört auf den Server (`deploy/SERVER_EINRICHTEN.md`, Schritt 11, Android).
5. Neu bauen und neu installieren.

Für das iPhone ist kein Firebase nötig: Dort reicht der Push-Schlüssel von Apple auf dem Server (Schritt 11, iPhone).

### D8. Gut zu wissen
- **Plattform-Ordner:** Solange `app/android` und `app/ios` nicht im Repo liegen, legt der Workflow sie bei jedem Lauf frisch mit `tool/setup_platforms.dart` an. Sobald in Phase 4 und 5 Push, Widgets und kritische Warnungen dazukommen, werden die Ordner einmal erzeugt, angepasst und eingecheckt. Dann nutzt der Workflow die eingecheckten.
- **Kosten:** Bei privaten Repos gilt das monatliche Freikontingent für Actions-Minuten, Mac-Minuten zählen dabei mehrfach. Unter **Settings**, **Billing** siehst du den Verbrauch. Für gelegentliche Test-Builds reicht das Freikontingent normalerweise.
- **Schlüssel austauschen:** Secret einfach überschreiben. GitHub zeigt gespeicherte Secrets nie wieder an und gibt sie nicht in Protokolle aus.

## E. Jede neue Version (auf dem eigenen Computer)
1. In `app/pubspec.yaml` die Zeile `version: 0.1.0+1` erhöhen (die Zahl nach `+` muss immer steigen).
2. `flutter test`
3. Android: `flutter build appbundle --release`, in der Play Console hochladen.
4. iPhone: `flutter build ipa --release`, mit Transporter hochladen, in TestFlight freigeben.
