# Funktions-Audit (Stand 06.12.2026)

Jede Funktion gilt erst als fertig, wenn der **ganze Anwendungsfall** funktioniert und getestet ist:

1. **Anlegen**: Eingabe möglich, Pflichtfelder geprüft, Fehlermeldung verständlich
2. **Wiederfinden**: Eingetragenes ist sichtbar und später abrufbar (Liste, Verlauf, Suche)
3. **Ändern**: Einträge lassen sich bearbeiten
4. **Löschen**: mit Rückfrage oder Rückgängig
5. **Bleibt erhalten**: nach Neuladen noch da (verschlüsselt gespeichert)
6. **Sichtbares Feedback**: Auswahl, Zustand und Erfolg sind ohne Vorwissen erkennbar
7. **Hält, was es verspricht**: Knopftext und Meldung entsprechen dem, was wirklich passiert
8. **Andere Rolle**: Pflegende bzw. temporäre Gäste sehen das Richtige und nur das Richtige

## Erster Scan (automatisch, grob)

| Bereich | Anlegen | Wiederfinden | Ändern | Löschen | Status |
|---|---|---|---|---|---|
| Bitten | ja | ja | ja | ja | prüfen |
| Aufgaben | ja | ja | ja | **fehlt** | offen |
| Einkauf | ja | ja | ja | **fehlt** | offen |
| Notizen | ja | ja | ? | **fehlt** | offen |
| Medikamente | ? | ja | ? | **fehlt** | offen |
| Planer (Zeitblöcke) | ja | ja | ? | **fehlt** | offen |
| Termine | ja | ja | ? | **fehlt** | offen |
| Fristen | ja | ja | ja | **fehlt** | offen |
| Fragen an Arzt | ja | ja | ? | ja | prüfen |
| Wiki | – | ja | ja | – | prüfen |
| Ordner (Dokumente) | **nur Meldung** | ja | – | **fehlt** | offen |
| Chat | ja | ja | – | ? | prüfen |
| Übergabe | ja | nur letzte | – | – | offen |
| Tagebuch | ja | ja, 2 Wochen bis 6 Monate | ja | ja, mit Rückfrage | **fertig, 8/8 getestet** |

„?“ = Scan unsicher, wird beim Durchklicken geklärt.

## Tagebuch: Testprotokoll (bestanden)
- Anlegen: heutiger Eintrag erscheint erst nach Speichern, oben und aufgeklappt, mit Uhrzeit
- Abrufen: Zeitraum 2 Wochen, 30 Tage, 3 Monate, 6 Monate; Kennzahlen (Ø Erschöpfung, Crash-Tage, PEM-Tage, Einträge); Diagramm passt sich an (90 Balken bei 3 Monaten, ohne seitliches Scrollen); Liste in 14er-Schritten mit Monatsüberschriften
- Ändern: Bearbeiten lädt den Tag ins Formular, Hinweis „Du bearbeitest den Eintrag vom …“, Abbrechen möglich; nach Speichern neuer Wert in der Liste; heutiger Eintrag bleibt unverändert
- Löschen: erst Rückfrage „Wirklich löschen? Nochmal tippen“, dann entfernt; Diagramm zeigt den Tag als leer
- Neuladen: Änderung, Löschung und heutiger Eintrag bleiben erhalten (verschlüsselt gespeichert)
- Demo zurücksetzen: stellt alle Tagebuchdaten wieder her (vorher blieben Änderungen fälschlich erhalten, behoben)
- Rollen: Pflegende sehen das Tagebuch nicht (Rechte), temporäre Gäste ebenfalls nicht
