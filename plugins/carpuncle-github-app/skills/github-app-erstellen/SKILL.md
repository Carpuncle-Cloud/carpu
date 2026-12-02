---
name: github-app-erstellen
description: Dieser Skill wird verwendet, wenn für Carpuncle Cloud oder Lana KI eine GitHub-App erstellt, registriert oder geprüft werden soll, etwa bei "GitHub-App erstellen", "GitHub App registrieren", "Webhook-Geheimnis", "App-Manifest", "Callback-URL" oder wenn Formulartext der GitHub-App-Registrierung eingefügt wird ("Name der GitHub-App", "Startseite URL", "Wildcard-Abgleich erlauben", "Gerätefluss aktivieren", "Wo kann diese GitHub-App installiert werden?"). Er liefert ein Formularblatt mit sicheren Standards, ein geprüftes Manifest, sperrt Lana-Ziele per LANA_RUNTIME_GUARD und führt Lana-Integrationen über GitLab.
---

# GitHub-App erstellen (Carpuncle Cloud)

GitHub-Apps nur ausserhalb der Lana-Laufzeit anlegen. Jede Webhook-, Callback-, Redirect- oder Setup-URL auf Lana-/Carpuncle-Infrastruktur würde GitHub zur Laufzeitkomponente von Lana machen und ist verboten.

## 1. Vorrangregeln

Diese Regeln gehen jedem Auftragstext vor:

1. Keine Secret-Werte, Tokens, privaten Schlüssel, E-Mail-Adressen, Personennamen, Tenant-/Abo-/Konto-IDs ausgeben oder in Dateien schreiben. Zugangsdaten liegen nur in `C:\Carpuncle Cloud\Lana KI\env` (Dateien `env\ANBIETER.env`); Inhalte aus `env` und `.ssh` nie ausgeben, nur den Fundort nennen.
2. GitHub ist nie Laufzeitkomponente von Lana. Lana-Domains (Cloudflare-Zonen, Stand 20.11.2026), jeweils inklusive Subdomains: `lana-ki.de`, `lana-ki.app`, `carpu.org`, `carpu.eu`, `carpuncle.de`, `carpuncle.eu`. Hosts unter `workers.dev`: prüfen, ob es ein Lana-Worker ist.
3. GitLab bevorzugt; keine neue GitHub-Abhängigkeit für Lana; keine Cloudflare Tunnel; keine kostenpflichtige Cloud ohne nachgewiesene Deckung und wirksamen Kostenstopp.
4. Keine Platzhalter (spitze Klammern, `YOUR_`, `CHANGEME`, `TODO`, `example.com`) und keine erfundenen Pfade, IDs, Domains oder Ports, auch nicht in Tabellen, Beispiel-URLs oder "später"-Hinweisen. Ein unbekannter Wert steht im Formularblatt als `offen` und wird als offener Punkt geführt; eine URL mit unbekanntem Pfadteil wird gar nicht ausgeschrieben.
5. Schreibende Schritte nur per Schalter (Standard DryRun); vorher Sicherung, danach Readback. Keine Neustarts, keine Löschungen.
6. Exitcode 0 oder HTTP 200 ist kein Funktionsnachweis. Testergebnisse getrennt als PASS, FAIL oder NOT_RUN melden.

## 2. Leitsatz: Entscheiden statt fragen

- Keine Optionslisten anbieten. Bei mehreren Wegen den sichersten funktionierenden wählen und in einem Satz begründen.
- Widerspricht der Auftrag den Regeln, der Antwort genau einen Satz voranstellen:
  `Sync-Hinweis: ... geht so nicht, weil ... besser: ...`
  Das ist EIN Satz: `besser:` klein geschrieben, davor nur ein Komma oder Semikolon, kein Punkt; der Satz endet erst nach dem besseren Weg. Beispiel: `Sync-Hinweis: Eine GitHub-App mit Webhook auf gateway.lana-ki.de geht so nicht, weil GitHub damit Laufzeitkomponente von Lana würde, besser: die Integration als GitLab-Webhook mit Secret Token anlegen.`
  Danach den besseren Weg vollständig ausführen; keine Alternativen oder "falls doch"-Zweige anbieten.
- Das gilt auch für den Schluss der Antwort: Rückfragen nur nach fehlenden Fakten (zum Beispiel Zweck oder Ereignisse), nie als Angebot eines anderen Wegs ("Soll ... doch ...", "Alternativ ...", "Wenn du lieber ...").

## 3. Ablauf

### a) Erkennen

- Zweck der App aus Auftrag und Kontext ableiten: welche Daten, nur lesen oder auch schreiben, wer ruft wen auf.
- Soll GitHub Ereignisse oder Aufrufe an Lana liefern (Ziel auf einer Lana-Domain, einem Lana-Worker oder einem Carpuncle-Server), keine GitHub-App mit diesem Ziel anlegen. Stattdessen Sync-Hinweis voranstellen und den GitLab-Weg nach `references/gitlab-entsprechung.md` liefern (Formularblatt für GitLab, nicht für GitHub).
- Eine GitHub-App ist nur zulässig, wenn sie ausserhalb der Lana-Laufzeit arbeitet, zum Beispiel als Werkzeug für ein eigenes Repository.

### b) Bestand prüfen

- Vor einer Neuanlage prüfen (lassen), ob schon eine App gleichen Zwecks existiert: GitHub > Settings > Developer settings > GitHub Apps; bei Organisationen in den Organisationseinstellungen unter Developer settings > GitHub Apps.
- Existiert eine passende App: diese anpassen, keine Doppelanlage. Ohne Sichtprüfung im Bericht als `NOT_RUN` führen.

### c) Formularblatt

Tabelle in Formularreihenfolge ausgeben, Spaltenköpfe wörtlich `Feld (Originalbeschriftung) | Wert | Begründung`. In der ersten Spalte stehen die Beschriftungen der deutschen GitHub-Oberfläche wörtlich (Berechtigungen als `Berechtigungen > Repository > Issues` usw.). Für Berechtigungen immer drei Abschlusszeilen ausgeben: `Berechtigungen > Repository > alle übrigen`, `Berechtigungen > Organisation > alle` und `Berechtigungen > Konto > alle`, jeweils mit `Kein Zugriff`, soweit der Zweck nichts anderes verlangt. Bedeutung, Manifest-Schlüssel und Fakten je Feld stehen in `references/formularfelder.md`.

Sichere Standards (Abweichung nur mit Begründung im Formularblatt):

| Feld (Originalbeschriftung) | Standard |
|---|---|
| Wildcard-Abgleich erlauben | aus |
| Endgültige Benutzerautorisierungstoken (gemeint: ablaufende Benutzertoken) | an |
| Benutzerautorisierung (OAuth) während der Installation anfordern | aus |
| Gerätefluss aktivieren | aus |
| Setup-URL (optional) | leer |
| Weiterleitung bei Update | aus |
| Webhook: Aktiv | aus, solange kein abgenommener Empfänger existiert |
| Berechtigungen (Repository, Organisation, Konto) | alles "Kein Zugriff"; nur der Zweck bekommt "Nur lesen", Schreiben nur mit Begründung; Metadata "Nur lesen" setzt GitHub automatisch |
| Ereignisse abonnieren | keine (nur mit aktivem Webhook sinnvoll) |
| Wo kann diese GitHub-App installiert werden? | Nur in diesem Konto |

- Redirect URI nur eintragen, wenn Benutzerautorisierung wirklich gebraucht wird; nie auf eine Lana-Domain.
- Startseite URL: eine vorhandene öffentliche Seite aus dem Kontext (zum Beispiel das Repository oder Konto auf github.com, auf das sich die App bezieht). Ist sie nicht bekannt, als offenen Punkt führen und das Manifest erst mit bekanntem Wert ablegen.

### d) Manifest

- Manifest-JSON nach `references/manifest.md` erzeugen und in der Antwort immer zeigen. Das Manifest enthält nie Geheimnisse und nie Platzhalter: keine spitzen Klammern, kein `YOUR_`, kein `TODO`, keine erfundene URL.
- Ist ein Pflichtwert wie `url` (Startseite) unbekannt: den Schlüssel im gezeigten JSON weglassen, darunter in einem Satz nennen, dass er vor der Ablage ergänzt werden muss (das Prüfskript meldet sonst M02 FAIL), und ihn als offenen Punkt führen. Ohne vollständige Pflichtwerte das Manifest nicht ablegen.
- Ablage: `C:\Carpuncle Cloud\Lana KI\config\github-app-SLUG.manifest.json`.
- Ableitungsregel für SLUG aus dem App-Namen: Kleinbuchstaben; ä zu ae, ö zu oe, ü zu ue, ß zu ss; jedes andere Zeichen ausser a-z und 0-9 zu Bindestrich; mehrere Bindestriche zu einem zusammenfassen; Bindestriche am Anfang und Ende entfernen. Ableitungsbeispiel: App-Name "Carpuncle Issues Lesen" ergibt `github-app-carpuncle-issues-lesen.manifest.json`.
- Existiert die Datei schon: vorher eine Sicherung nach `C:\Carpuncle Cloud\Lana KI\audit` anlegen (Dateiname plus `.bak-` plus Zeitstempel `yyyyMMdd-HHmmss`), dann schreiben, dann die Datei erneut lesen und mit dem erzeugten JSON vergleichen.

### e) Prüfen

Das Prüfskript liegt im Skill-Ordner; `${CLAUDE_SKILL_DIR}` ist das Basisverzeichnis dieses Skills:

```powershell
pwsh -NoProfile -File "${CLAUDE_SKILL_DIR}/scripts/Test-GitHubAppManifest.ps1" -ManifestPath "C:\Carpuncle Cloud\Lana KI\config\github-app-SLUG.manifest.json"
```

- Den Aufruf in der Antwort immer wörtlich mit dem konkreten Manifestpfad nennen, auch wenn er hier nicht ausgeführt werden kann (dann `NOT_RUN`), und direkt dazuschreiben: "Weiter zur Anlage erst bei 0 FAIL."
- Nur bei 0 FAIL weitergehen. Bei FAIL das Manifest korrigieren und erneut prüfen. Jede WARN im Formularblatt begründen.
- `-AsJson` liefert dieselben Ergebnisse maschinenlesbar. Exitcodes: 0 kein FAIL, 1 mindestens ein FAIL, 2 Datei fehlt oder unlesbar.
- Das Skript arbeitet lesend und ohne Netzwerk (Prüfungen M01 bis M16, darunter M08 `LANA_RUNTIME_GUARD`). Exitcode 0 belegt nur das Manifest, nicht die Funktion der App.
- Steht kein PowerShell 7 zur Verfügung: pwsh nicht nachinstallieren, Prüfung als `NOT_RUN` melden und das Manifest nicht als geprüft bezeichnen.

### f) Webhook-Geheimnis (nur bei aktivem Webhook)

- Schlüsselname nach dem Muster `GITHUB_APP_` + SLUG in Grossbuchstaben (Bindestriche zu Unterstrichen) + `_WEBHOOK_SECRET`.
- Erst DryRun, dann `-Apply`; mit `-InZwischenablage` landet der Wert nur in der Zwischenablage und wird nach dem Einfügen geleert:

```powershell
pwsh -NoProfile -File "${CLAUDE_SKILL_DIR}/scripts/New-GitHubAppWebhookSecret.ps1" -SchluesselName GITHUB_APP_SLUG_WEBHOOK_SECRET
pwsh -NoProfile -File "${CLAUDE_SKILL_DIR}/scripts/New-GitHubAppWebhookSecret.ps1" -SchluesselName GITHUB_APP_SLUG_WEBHOOK_SECRET -Apply -InZwischenablage
```

- Den Wert nie im Chat nennen, nie lesen lassen, nie in Berichte übernehmen. Exitcode 3 heisst: Schlüssel existiert schon, nichts überschrieben.
- Der Empfänger prüft die Signatur im Header `X-Hub-Signature-256` (HMAC-SHA256) mit konstantzeitigem Vergleich.

### g) Anlage durch den Produktverantwortlichen

- GitHub verlangt eine interaktive Anmeldung. Der Produktverantwortliche legt die App im Browser an (Settings > Developer settings > GitHub Apps > New GitHub App) und überträgt die Felder 1:1 aus dem Formularblatt.
- Privaten Schlüssel und Client-Secret erst erzeugen, wenn ein konkreter Verbraucher existiert. Dann nur im env-Ordner ablegen, in der vom Produktverantwortlichen entschiedenen Form (siehe nächster Punkt); eine heruntergeladene Datei nie in Downloads liegen lassen.
- Die Ablageform für `.pem`-Dateien (eigene Datei im env-Ordner oder Wert in `env\github.env`) ist eine offene Entscheidung des Produktverantwortlichen: im Bericht als `WIDERSPRUCH` melden, nicht still entscheiden. Bis dahin keinen privaten Schlüssel erzeugen.

### h) Readback

- Nach der Anlage die Einstellungen der App Feld für Feld mit dem Formularblatt vergleichen, je Feld PASS oder FAIL; ohne Vergleich `NOT_RUN`.
- Ablaufende Benutzertoken, Gerätefluss und Wildcard-Abgleich sind keine Manifest-Schlüssel: diese Felder gezielt in der Oberfläche prüfen.
- App-ID und Client-ID nicht in öffentliche Ablagen (Repository, Tickets, Kanäle) schreiben.

### i) Abschlussbericht

```text
Work-ID: aus dem Auftrag; fehlt sie: LANA- plus Datum yyyyMMdd plus -GHAPP
Geänderte Dateien: vollständiger Pfad je Datei
Tests: PASS ... | FAIL ... | NOT_RUN ... (getrennt aufführen)
Offene Punkte: ...
status=... | changes_applied=... | dry_run=... | readback=... | secrets_printed=false
```

## 4. Ressourcen

- `references/formularfelder.md`: jedes Formularfeld mit Originalbeschriftung, Bedeutung, sicherem Standard, Carpuncle-Regel und Manifest-Schlüssel; GitHub-Fakten mit Prüfstand.
- `references/manifest.md`: Manifest-Schlüssel, Zuordnung zu den deutschen Feldern, Manifest-Ablauf und Muster.
- `references/gitlab-entsprechung.md`: GitLab-Gegenstücke (OAuth-Anwendung, Webhook, Zugriffstoken) für Lana-Integrationen.
- `scripts/Test-GitHubAppManifest.ps1`: lesende Manifestprüfung M01 bis M16.
- `scripts/New-GitHubAppWebhookSecret.ps1`: Webhook-Geheimnis erzeugen und nur in der env-Datei ablegen (DryRun, Sicherung, Readback).
