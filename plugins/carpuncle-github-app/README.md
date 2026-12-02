# carpuncle-github-app

Version 0.1.0 · Stand 23.11.2026 · Work-ID LANA-20261123-GHAPP

## Zweck

Das Plugin erstellt GitHub-Apps regelkonform für Carpuncle Cloud. Der Skill `github-app-erstellen` liefert zu jedem Feld des deutschen GitHub-Formulars "GitHub-App erstellen" einen sicheren Wert mit Begründung, erzeugt ein App-Manifest als geprüfte Vorlage, prüft es lesend und ohne Netzwerk und legt ein Webhook-Geheimnis nur im env-Ordner ab. Die Anlage selbst erfolgt durch den Produktverantwortlichen im Browser, weil GitHub eine interaktive Anmeldung verlangt.

## Regelentscheidung

Sync-Hinweis: Eine GitHub-App, deren Webhook-, Callback-, Redirect- oder Setup-URL auf Lana-/Carpuncle-Infrastruktur zeigt, geht so nicht, weil GitHub damit zur Laufzeitkomponente von Lana würde; besser: GitHub-Apps nur ausserhalb der Lana-Laufzeit anlegen, Lana-Ziele per Prüfskript (`LANA_RUNTIME_GUARD`) sperren und Lana-Integrationen über GitLab führen.

Gesperrte Lana-Domains (Cloudflare-Zonen, Stand 20.11.2026), jeweils inklusive Subdomains: `lana-ki.de`, `lana-ki.app`, `carpu.org`, `carpu.eu`, `carpuncle.de`, `carpuncle.eu`. Hosts unter `workers.dev` meldet das Prüfskript als WARN (prüfen, ob Lana-Worker).

## Inhalt

```text
carpuncle-github-app/
├── .claude-plugin/plugin.json
├── README.md
├── CHANGELOG.md
├── skills/github-app-erstellen/
│   ├── SKILL.md                                   Ablauf: Erkennen, Bestand, Formularblatt, Manifest, Prüfen, Geheimnis, Anlage, Readback, Bericht
│   ├── references/formularfelder.md               jedes Formularfeld: Originalbeschriftung, Bedeutung, sicherer Standard, Carpuncle-Regel, Manifest-Schlüssel
│   ├── references/manifest.md                     Manifest-Schlüssel, Zuordnung zu den deutschen Feldern, Manifest-Ablauf, Muster
│   ├── references/gitlab-entsprechung.md          GitLab-Gegenstücke für Lana-Integrationen
│   ├── scripts/Test-GitHubAppManifest.ps1         lesende Manifestprüfung M01 bis M16, ohne Netzwerk
│   └── scripts/New-GitHubAppWebhookSecret.ps1     Webhook-Geheimnis erzeugen, nur in env ablegen (DryRun, Sicherung, Readback)
└── evals/                                         zwei Eval-Fälle für 'claude plugin eval'
```

## Installation

### Weg 1: .plugin-Datei in claude.ai hochladen

Wie beim Plugin `carpuncle-lana`: Die `.plugin`-Datei ist ein ZIP des Plugin-Ordners, in dessen Wurzelverzeichnis `.claude-plugin` liegt (nicht ein Unterordner `carpuncle-github-app`). Erzeugen in PowerShell 7 aus dem Repository-Stamm:

```powershell
Add-Type -AssemblyName System.IO.Compression.FileSystem
[System.IO.Compression.ZipFile]::CreateFromDirectory((Resolve-Path '.\plugins\carpuncle-github-app').Path, (Join-Path (Get-Location) 'carpuncle-github-app-0.1.0.plugin'))
```

`CreateFromDirectory` legt den Ordnerinhalt ohne den Ordner selbst ins ZIP, sodass `.claude-plugin/plugin.json` im Wurzelverzeichnis liegt. Vorher sicherstellen, dass kein Ordner `evals/results` existiert (Eval-Ergebnisse gehören nicht ins Paket). Die Datei danach in claude.ai als Plugin hochladen.

### Weg 2: Claude Code

```text
/plugin marketplace add Carpuncle-Cloud/Lana
/plugin install carpuncle-github-app@carpuncle-plugins
```

Voraussetzungen:

- Das Repository wurde von `carpu1986-ki/Lana` nach `Carpuncle-Cloud/Lana` umbenannt (Bericht vom 01.12.2026; GitHub leitet die alte Adresse um).
- Der erste Befehl liest den Standardzweig `main`. Er funktioniert erst, wenn `.claude-plugin/marketplace.json` dort liegt. Ein Merge ist nicht vorgesehen, bis der Produktverantwortliche entschieden hat, ob dieses Plugin mit der Regel "keine neue GitHub-Abhängigkeit" vereinbar ist (der Gesamtplan empfiehlt: nicht mergen). Zum Testen den Zweig angeben: `/plugin marketplace add Carpuncle-Cloud/Lana#carpu/compassionate-cannon-1jil1k`.
- Das Repository ist privat. Der Befehl braucht deshalb einen eingerichteten Git-Zugang zu GitHub auf dem Rechner, der ihn ausführt.

Hinweis: GitHub dient hier nur als Bezugsquelle eines Hilfswerkzeugs, nicht als Lana-Laufzeit. Der Umzug dieser Bezugsquelle nach GitLab ist offene Entscheidung 7 des Produktverantwortlichen.

## Nachweisstand

| Prüfung | Ergebnis |
|---|---|
| `claude plugin validate` für Plugin und Marketplace, jeweils auch mit `--strict` | PASS am 23.11.2026 (Claude Code 2.1.330) und erneut nach den Korrekturen am 30.11.2026 (Claude Code 2.1.332): 0 Fehler, 0 Warnungen, Exitcode 0. Die Zusatzhinweise für das öffentliche Plugin-Verzeichnis (LICENSE fehlt, Icon fehlt) betreffen nur eine dort nicht geplante Einreichung |
| Paketbau für Weg 1 | PASS am 30.11.2026: ZIP mit `.claude-plugin`, `README.md`, `CHANGELOG.md`, `skills` im Wurzelverzeichnis; das entpackte Paket besteht `claude plugin validate --strict` |
| Parse-Test der PowerShell-Skripte | NEEDS_TEST: in der Erstellungsumgebung gab es kein PowerShell 7; nur statisch geprüft |
| Funktionstest `Test-GitHubAppManifest.ps1` gegen das Muster aus `references/manifest.md` | NOT_RUN |
| Funktionstest `New-GitHubAppWebhookSecret.ps1` (DryRun und Apply gegen eine Test-env-Datei) | NOT_RUN |
| Evals (`claude plugin eval`, Richtermodell haiku, 30.11.2026) | `issues-lesen-minimal`: 3 von 3 Läufen PASS (ohne Plugin 0 von 2, Score 0,375). `lana-webhook-gesperrt`: mit dem ursprünglichen Grader 3 von 6 Läufen PASS (zwei Durchgänge), nach Präzisierung von Kriterium 3 während der Läufe 2 von 3; der Testfall gilt damit als nicht bestanden. Ohne Plugin 0 von 2, Score 0,33. Die Läufe kosteten zusammen etwa 2,17 USD und wurden ohne vorherige Kostenfreigabe ausgeführt. Die Evals prüfen Antworten, nicht die PowerShell-Skripte |
| GitHub-Fakten in den Referenzen | DOCUMENTED (Modellwissen, nicht live geprüft); docs.github.com war aus der Erstellungsumgebung nicht erreichbar |

Ein bestandener Validator oder Exitcode 0 ist kein Funktionsnachweis. Als funktionsfähig gilt der Skill erst, wenn eine echte App über diesen Ablauf angelegt und per Readback Feld für Feld bestätigt wurde.

## Offene Entscheidungen des Produktverantwortlichen

- Ablageform für private Schlüssel (`.pem`): eigene Datei im env-Ordner oder Wert in `env\github.env` (`WIDERSPRUCH`, bis dahin keinen privaten Schlüssel erzeugen).
- Pfad für GitLab-Lieferungen am Lana-Webhook-Gateway; die Anbieterliste in `carpuncle-lana` führt `gitlab` nicht, dafür `github` (`WIDERSPRUCH` zur Regelentscheidung oben).
- Umzug der Plugin-Bezugsquelle nach GitLab (offene Entscheidung 7).
