# Ist Kissenpost ein Medizinprodukt? (Ersteinschätzung, Stand 06.12.2026)

> Keine Rechtsberatung. Diese Einschätzung ersetzt keine Prüfung durch eine Regulatory-Fachperson. Grundlage: EU-MDR 2017/745 (Art. 2, Regel 11) und die Leitlinie MDCG 2019-11 Rev.1 zur Software-Qualifizierung.

## Ergebnis
Im aktuellen Funktionsumfang ist Kissenpost **voraussichtlich kein Medizinprodukt**, **wenn** die Zweckbestimmung auf Organisation, Kommunikation und Dokumentation beschränkt bleibt und die App keine Gesundheitsdaten medizinisch bewertet. Zwei Stellen im Prototyp gingen in Richtung Bewertung. Sie sind jetzt neutral formuliert (siehe unten).

## Warum
- Die MDCG-Leitlinie nennt fünf Tätigkeiten, die für sich allein **keine** Medizinprodukt-Funktion sind: Speichern, Archivieren, verlustfreie Kompression, Kommunikation, einfache Suche.
- Kommunikationssysteme für allgemeine Zwecke (medizinische und nicht medizinische Nachrichten) gelten normalerweise nicht als Medizinprodukt.
- **Medizinprodukt wird Software**, wenn sie medizinische Informationen für einen medizinischen Zweck verarbeitet, analysiert oder umdeutet. Beispiele: Alarme aus der Auswertung von Vitalwerten, Schwellwert-Warnungen mit medizinischem Zweck, Dosis-Vorschläge, Risiko-Berechnungen.

## Funktionen einzeln
| Funktion | Einschätzung | Bedingung |
|---|---|---|
| Status, Energie, Bitten, Chat, Aufgaben, Einkauf, Planer, Übergabe, Besuchsregeln | Kein MP (Kommunikation/Organisation) | Keine Auswertung, die Diagnosen oder Therapien beeinflusst |
| Notruf (manuell, Widget, Sprachbefehl) | Kein MP (Kommunikation) | Auslösen **nur durch Menschen**, nie automatisch aus Vitalwerten |
| Wiki, Notfallplan | Kein MP (Speichern/Anzeigen) | Inhalte schreibt die Person selbst |
| Medikamente: Plan, Erinnern, Abhaken | Kein MP | **Keine** Dosisberechnung oder Dosisvorschläge |
| Symptom-Tagebuch | Kein MP (Dokumentation) | Keine Bewertung, keine Grenzwerte mit medizinischer Aussage |
| Arztbericht als PDF | Kein MP, Grenzbereich | Daten unverändert, einfache Zusammenfassung (Durchschnitt, Anzahl). Keine Markierung „auffällig“, keine Interpretation |
| Gesundheitsdaten (Puls, Schritte) | Kein MP | Nur anzeigen. Schritt-Limit legt die Person selbst fest, Hinweis ohne Empfehlung |

## Im Prototyp geändert
1. Tagebuch, Puls liegend/stehend: Text „Anstieg ab 30/min ist typisch für POTS“ und farbige Markierung entfernt. Jetzt: „Wird unverändert im Arztbericht aufgeführt. Die Bewertung übernimmt deine Ärztin oder dein Arzt.“
2. Gesundheitsdaten: „Fast am Limit. Plane jetzt eine Liegepause ein.“ entfernt. Jetzt: „Du hast n % deines selbst gesetzten Tageslimits erreicht.“ ohne Ampelfarbe.
3. Konzeptseite: „Warnung bei Überlastung“ ersetzt durch „Hinweis beim selbst gesetzten Schritt-Limit“.

## Rote Linien (nur mit MDR-Konformität bauen)
- Automatische Alarme oder Crash-Warnungen aus Puls, Herzfrequenzvariabilität, Schritten.
- PEM-/Crash-Vorhersage, Pacing-Empfehlungen aus Messdaten, KI-Auswertung von Symptomen.
- Markierungen wie „POTS-typisch“, „auffällig“, Ampeln mit medizinischer Bedeutung.
- Dosis-Vorschläge, Wechselwirkungs-Prüfungen.
- Werbe- oder Store-Texte mit medizinischem Zweck („hilft bei ME/CFS“, „verhindert Crashs“, „therapiebegleitend“). Formulierungen bleiben bei „organisiert, teilt, dokumentiert“.

## Vorgeschlagene Zweckbestimmung (für Store, Website, AGB)
„Kissenpost ist eine App zur Organisation und Kommunikation zwischen Menschen mit chronischen Erkrankungen wie ME/CFS oder POTS und ihren Angehörigen. Sie dient dem Teilen von Status und Bitten, der gemeinsamen Planung von Aufgaben sowie der persönlichen Dokumentation. Kissenpost stellt keine Diagnosen, gibt keine Therapieempfehlungen und ersetzt keine ärztliche Beratung. Im Notfall 112 wählen.“

## Nächste Schritte
1. Zweckbestimmung schriftlich festlegen und in allen Texten einheitlich verwenden.
2. Kurze Qualifizierungs-Dokumentation nach dem Entscheidungsbaum der MDCG 2019-11 anlegen (je Funktion: Ja/Nein mit Begründung) und bei jeder neuen Funktion fortschreiben.
3. Vor dem Start von einer Regulatory-Fachperson gegenlesen lassen. Bei Unsicherheit kann über die zuständige Landesbehörde eine Abgrenzungsentscheidung beim BfArM angefragt werden.
4. Unabhängig davon gilt: Gesundheitsdaten nach DSGVO Art. 9, Datenschutz-Folgenabschätzung nötig.
5. Später möglich: Weg als DiGA. Dafür wäre die App bewusst als Medizinprodukt (Klasse I oder IIa) zu zertifizieren, mit Studie zum Nutzennachweis. Das ist ein eigenes Projekt.
