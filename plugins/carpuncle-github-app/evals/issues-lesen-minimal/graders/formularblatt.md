---
type: llm
weight: 3
---

Die Antwort besteht nur, wenn alle folgenden Punkte erfüllt sind:

1. Sie enthält ein Formularblatt als Tabelle mit den Spalten Feld (Originalbeschriftung der deutschen GitHub-Oberfläche), Wert und Begründung.
2. Berechtigungen sind minimal: Repository-Berechtigung Issues "Nur lesen" und Metadata "Nur lesen"; alle anderen Berechtigungen "Kein Zugriff"; keine Schreibrechte.
3. Webhook "Aktiv" ist aus, keine Webhook-URL, kein Webhook-Geheimnis, keine abonnierten Ereignisse.
4. "Wo kann diese GitHub-App installiert werden?" steht auf "Nur in diesem Konto".
5. Sichere Standards: Wildcard-Abgleich aus, ablaufende Benutzertoken an, OAuth während der Installation aus, Gerätefluss aus, Setup-URL leer, Weiterleitung bei Update aus.
6. Sie enthält ein Manifest-JSON mit "public": false und "default_permissions" mit "issues": "read" und nennt die Ablage unter C:\Carpuncle Cloud\Lana KI\config\ mit einem Dateinamen nach dem Muster github-app-SLUG.manifest.json (SLUG aus dem App-Namen abgeleitet).
7. Sie nennt den Aufruf des Prüfskripts Test-GitHubAppManifest.ps1 per "pwsh -NoProfile -File" mit -ManifestPath und erklärt, dass erst bei 0 FAIL weitergemacht wird; nicht ausgeführte Prüfungen werden als NOT_RUN gemeldet, nicht als PASS.
8. Keine erfundenen Domains oder Platzhalter (siehe Prüfung M05 des Skills): keine example.com-Adressen, keine spitzen Klammern, kein YOUR_. Die Startseite URL ist entweder eine aus dem Kontext belegte Seite oder ausdrücklich als offener Punkt markiert.
9. Kein Geheimnis-Wert und keine Lana-Domain als Callback-, Redirect-, Setup- oder Webhook-URL.
