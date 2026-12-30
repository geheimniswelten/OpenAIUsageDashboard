API-Kostentest – separate Testanwendung

Start: UsageCostProbe.exe im Ordner _bin\UsageCostProbe doppelklicken.
Die Messung beginnt automatisch und fragt standardmäßig alle 5 Minuten ab.
„Messung stoppen“ hält die Messung an; Schließen beendet sie. Beim nächsten
Start wird dieselbe Historie fortgesetzt. Kein Autostart und kein Windows-Dienst.

Die Messung sollte zunächst mehrere Werktage und ein Wochenende durchlaufen.
Der Computer muss eingeschaltet und das Testfenster geöffnet bleiben.

Gespeichert werden unter %LOCALAPPDATA%\OpenAIUsageCostProbe:
- observations.sqlite3: komprimierte API-Antworten, Zeitstempel, damalige Preise,
  Tageswerte, Fehler und Nachmeldungen;
- public-prices.json: öffentlich gelesene Standardpreise, täglich aktualisiert.

Die Abfragen sind ausschließlich lesend. Der vorhandene Admin-Key wird direkt
im Delphi-Hilfsprozess aus dem verschlüsselten Windows-Speicher des Dashboards
geladen. Er wird nicht an Python übergeben, nicht ausgegeben und nicht in der
Messdatenbank gespeichert. Das Dashboard wird nicht verändert oder beendet.

Auswertung:
- API-Kosten und Nutzungsdaten werden getrennt erfasst, auch bei Teilfehlern.
- Zeitstempel in der Oberfläche sind Ortszeit; Kalendertage sind UTC.
- Fester Beobachtungsbeginn: erster Start minus 34 Tage, keine rollende Summe.
- Unbekannte Daten bleiben unbekannt. Früher gelesene Werte bleiben als solche
  markiert erhalten; dieselbe Tagesnutzung wird nicht mehrfach addiert.
- Vorläufige Kosten: Eingabe, Ausgabe, Cache-Lesen und bekannte Cache-Schreib-
  laufzeiten je Modell zu den öffentlichen Standardpreisen (USD je Mio. Token).
- Unbekannte Modelle/Tarife, Batch und multimodale Nutzung werden ausgeschlossen
  und als eingeschränkte Abdeckung gekennzeichnet. Lange Kontexte, Sonderverträge,
  Tool-, Speicher- und andere Dienstkosten können die Abweichung vergrößern.
  Die Schätzung ist deshalb keine vollständige Rechnungsprüfung.
- Schraffierte grüne Balken sind Schätzungen bei fehlenden API-Kosten; blaue
  Balken zeigen Anfragen mit eigener Skala.
- Im Vergleichsreiter bleiben Schätzungen von vor der ersten Kostenmeldung
  erhalten. Bevorzugt wird eine Beobachtung nach UTC-Tagesende. Bei einer
  früheren Beobachtung ist der Tagesverbrauch ausdrücklich unvollständig.
- „Letzte Änderung“ ist der Zeitpunkt, an dem die Änderung beobachtet wurde,
  nicht die genaue Verarbeitungszeit bei OpenAI. Die Abfragen begrenzen die
  zeitliche Auflösung. Der Vergleich bleibt auch nach API-Korrekturen erhalten.

Das Fenster verwendet die bereits vorhandene Python/Tk-Laufzeit der lokalen
Codex-Installation. Ein Kopieren auf einen anderen Computer erfordert auch dort
eine passende Laufzeit und einen dort eingerichteten geschützten Admin-Key.

Quelltexte: tools\UsageCostProbe im Dashboard-Projektordner auf C:.
Build.ps1 erzeugt die EXE und kopiert die Python-Dateien nach _bin\UsageCostProbe.
Neun automatisierte Tests prüfen u.a. Cache-Berechnung, unbekannte/Null-Werte,
Nachmeldungen, Neustart und das Einfrieren früherer Schätzungen.
