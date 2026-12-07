# Plattform-Funktionen

| Funktion | iOS | Android | macOS | Windows |
|---|---|---|---|---|
| Notruf laut trotz Stumm | Critical Alerts (Entitlement bei Apple beantragen) | Kanal `emergency`, `IMPORTANCE_HIGH`, DND-Ausnahme (`ACCESS_NOTIFICATION_POLICY`), Full-Screen-Intent | Mitteilung + Ton, Menüleiste blinkt | Toast mit Szenario `alarm`/`urgent`, Ton |
| Push ohne Inhalt | APNs + Notification Service Extension | FCM data-only | WebSocket | WebSocket |
| Sperrbildschirm | WidgetKit (accessoryCircular/Rectangular: Status, Notruf), Live Activity bei Notruf/Crash, App Intents (Notruf ohne Entsperren, sonst Face ID) | Dauerhafte Mitteilung mit Aktionen (Hilfe, Wasser, Ruhe / Übernehme ich), Quick-Settings-Tile „Kissenpost Notruf“ | – | – |
| Startbildschirm-Widgets | WidgetKit (small/medium) | Glance | WidgetKit (macOS) | – |
| Ruhe-Bildschirm (Display bleibt an) | `isIdleTimerDisabled` | `FLAG_KEEP_SCREEN_ON`, `setShowWhenLocked(true)` + `setTurnScreenOn(true)` (über Sperrbildschirm möglich) | `ProcessInfo.beginActivity(.idleDisplaySleepDisabled)` | `SetThreadExecutionState(ES_DISPLAY_REQUIRED)` |
| Sprachbefehl | Siri App Shortcuts („Kissenpost Hilfe“, Siri verarbeitet auf dem Gerät), In-App whisper.cpp/Vosk (gebündelt) oder `SFSpeechRecognizer` mit `requiresOnDeviceRecognition` | In-App whisper.cpp/Vosk (gebündelt, offline) | In-App whisper.cpp | In-App whisper.cpp |
| Vorlesen | AVSpeechSynthesizer (lokal) | TextToSpeech (nur Offline-Stimmen) | AVSpeechSynthesizer | OneCore (lokal) |
| App-Sperre | Face ID / Touch ID | BiometricPrompt | Touch ID | Windows Hello |
| Sicherer Speicher | Keychain + Secure Enclave | Keystore (StrongBox) | Keychain | DPAPI / CNG |
| Gesundheitsdaten | HealthKit (Puls, Schritte) | Health Connect | – | – |
| Haptik | UIImpactFeedbackGenerator | Vibrator | – | – |
| Bildschirmfoto-Schutz | Abdecken im App-Switcher | FLAG_SECURE | – | – |

Regeln für alle Wege, die ohne Entsperren auslösen (Widget, Siri, Tile, Mitteilungsaktion): **Notruf immer mit 5-s-Countdown und Abbrechen**; sensible Inhalte nie anzeigen, nur Status-Stufe.

Store-Hinweise: iOS „Health & Fitness“, Begründungstexte für Mikrofon, Spracherkennung, Health, Mitteilungen. **Keine Kamera-Berechtigung:** Bilder kommen aus der Fotoauswahl des Systems, Einladungs-QR-Codes scannt die Kamera-App des Handys und öffnet Kissenpost über `kissenpost://invite`. Android: `POST_NOTIFICATIONS`, `USE_FULL_SCREEN_INTENT` (Begründung Notruf), `FOREGROUND_SERVICE` nur wenn nötig. Windows: MSIX, macOS: notarisiert.
