# Apps bauen: Android und iPhone

## Ehrlicher Stand
Die App im Ordner `app/` ist ein **Grundstock**: Einrichtung, Farbschemas, Textgrößen, Heute-Seite mit Status, Energie und Notruf, alles nur lokal auf dem Gerät.
**Noch nicht drin:** Verbindung zum Server, Ende-zu-Ende-Verschlüsselung zwischen Geräten, Push-Empfang, die übrigen Seiten. Das sind die Phasen 2 bis 5 in `docs/ROADMAP.md`.
Diese Anleitung richtet trotzdem jetzt alles ein (Werkzeuge, Signatur, Stores, Testgruppen), damit jede neue Version mit einem Befehl auf die Handys kommt.

**Zwei Wege:**
- **Mit GitHub (empfohlen, kein Mac und keine Installation nötig):** Abschnitt **D**. GitHub baut APK, AAB und die iPhone-Datei in der Cloud und lädt auf Wunsch direkt zu TestFlight hoch.
- **Auf dem eigenen Computer:** Abschnitte 0, 1, A und B. Für das iPhone brauchst du dann einen Mac.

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
6. **Run workflow** mit Häkchen bei **„iPhone-Version direkt zu TestFlight hochladen“**. Nach dem Lauf erscheint der Build nach 5 bis 30 Minuten in App Store Connect unter **TestFlight**. Dort beim ersten Mal die Frage zur Verschlüsselung beantworten (**B4**, Punkt 4) und Tester einladen (**B4**, Punkt 5).

Die IPA liegt zusätzlich unter **Artifacts**. Ohne Häkchen wird nur gebaut und signiert, nicht hochgeladen.

### D5. Versionen
- Die Build-Nummer zählt GitHub automatisch hoch (Laufnummer). Die sichtbare Version (`0.1.0`) steht in `app/pubspec.yaml` vor dem `+`.
- Statt per Knopf kannst du auch ein Tag hochladen: `git tag v0.1.1 && git push --tags` startet „Apps bauen“ (ohne TestFlight-Upload).

### D6. Gut zu wissen
- **Plattform-Ordner:** Solange `app/android` und `app/ios` nicht im Repo liegen, legt der Workflow sie bei jedem Lauf frisch mit `tool/setup_platforms.dart` an. Sobald in Phase 4 und 5 Push, Widgets und kritische Warnungen dazukommen, werden die Ordner einmal erzeugt, angepasst und eingecheckt. Dann nutzt der Workflow die eingecheckten.
- **Kosten:** Bei privaten Repos gilt das monatliche Freikontingent für Actions-Minuten, Mac-Minuten zählen dabei mehrfach. Unter **Settings**, **Billing** siehst du den Verbrauch. Für gelegentliche Test-Builds reicht das Freikontingent normalerweise.
- **Schlüssel austauschen:** Secret einfach überschreiben. GitHub zeigt gespeicherte Secrets nie wieder an und gibt sie nicht in Protokolle aus.

## E. Jede neue Version (auf dem eigenen Computer)
1. In `app/pubspec.yaml` die Zeile `version: 0.1.0+1` erhöhen (die Zahl nach `+` muss immer steigen).
2. `flutter test`
3. Android: `flutter build appbundle --release`, in der Play Console hochladen.
4. iPhone: `flutter build ipa --release`, mit Transporter hochladen, in TestFlight freigeben.
