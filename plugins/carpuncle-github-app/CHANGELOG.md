# Änderungen

## 0.1.0 – 23.11.2026

Erstausgabe (Work-ID LANA-20261123-GHAPP).

- Skill `github-app-erstellen`: Ablauf von der Zweckerkennung über Bestandsprüfung, Formularblatt mit sicheren Standards, Manifest, Prüfung, Webhook-Geheimnis und Anlage durch den Produktverantwortlichen bis zu Readback und Abschlussbericht.
- Regelentscheidung: keine GitHub-App mit Webhook-, Callback-, Redirect- oder Setup-URL auf Lana-/Carpuncle-Infrastruktur; Lana-Integrationen über GitLab.
- `references/formularfelder.md`: alle Felder des deutschen Formulars "GitHub-App erstellen" mit Originalbeschriftung, Bedeutung, sicherem Standard, Carpuncle-Regel und Manifest-Schlüssel; Hinweis auf die Fehlübersetzung "Endgültige Benutzerautorisierungstoken".
- `references/manifest.md`: Manifest-Schlüssel, Zuordnung, Manifest-Ablauf, Muster für eine App, die nur Issues liest.
- `references/gitlab-entsprechung.md`: OAuth-Anwendung, Webhook und Zugriffstoken in GitLab.
- `scripts/Test-GitHubAppManifest.ps1`: lesende Prüfung M01 bis M16 mit `LANA_RUNTIME_GUARD` (M08), Ausgabe als Tabelle oder JSON, Exitcodes 0, 1, 2.
- `scripts/New-GitHubAppWebhookSecret.ps1`: DryRun als Standard, Sicherung im env-Ordner, 32 Zufallsbytes als Hex, Anhängen unter Erhalt von Kodierung und Zeilenende, Readback mit Wiederherstellung, Audit-JSON ohne Wert, optional Zwischenablage mit Leeren.
- Zwei Eval-Fälle unter `evals/`. Ausgeführt am 30.11.2026; danach im Skill geschärft: Sync-Hinweis als genau ein Satz, keine "falls doch"-Zweige auch am Antwortende, Manifest ohne Platzhalter (fehlende Pflichtwerte weglassen und als offenen Punkt führen), Prüfskript-Aufruf immer wörtlich mit "Weiter zur Anlage erst bei 0 FAIL", Formularblatt mit wörtlichen Spaltenköpfen und Abschlusszeilen für alle übrigen Berechtigungen. Grader `regelkonform` Punkt 3 präzisiert (Anlage darf bis zur Gateway-Abnahme zurückgestellt sein).
- Marketplace `carpuncle-plugins` unter `.claude-plugin/marketplace.json` im Repository-Stamm.

- 01.12.2026: README auf Repository Carpuncle-Cloud/Lana umgestellt, Merge-Vorbehalt (Regel "keine neue GitHub-Abhängigkeit") ergänzt, Eval-Ergebnis ehrlich mit ursprünglichem Grader angegeben (Lana-Fall nicht bestanden, Kosten ohne Freigabe), Gateway-Stand in gitlab-entsprechung.md aktualisiert (live, einziger Webhook-Eingang /webhooks/cloudflare, DOCUMENTED).
