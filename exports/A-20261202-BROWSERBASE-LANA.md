# Browserbase für Lana KI, 02.12.2026

Auftrags-ID: A-20261202-BROWSERBASE (Prüfung P0, Code und DryRun P1; Ausrollen R3/P4 nur nach Freigabe)
Ausgeführt von: Claude, Cloud-Sitzung ohne Zugriff auf PC, Laptop oder Server

## Ergebnis in einem Satz

Browserbase ist eingerichtet und getestet: Eine Übungs-Function läuft veröffentlicht. Der Webhook-Empfänger für Lana ist gebaut und getestet, aber nicht ausgerollt. Offen ist ein kritischer Sicherheitsbefund: 772 Secrets liegen bei Browserbase, und der API-Schlüssel des Kontos wurde im Chat offengelegt und noch nicht rotiert.

## Stand Browserbase (live geprüft am 02.12.2026)

| Punkt | Befund | Nachweis |
|---|---|---|
| Konto und Projekt | ein Projekt „Carpuncle Cloud“, Free-Plan, 3 parallele Sitzungen | `GET /v1/projects` 200 |
| CLI | `browse` 0.12.0 (npm) im Cloud-Container | `browse --version` |
| Übungs-Function `page-title` | Playwright über `context.session.connectUrl`, ohne Secret. Lokal: Titel „Example Domain“. Veröffentlicht: Aufruf `PENDING` → `RUNNING` → `COMPLETED` nach 23,5 s | LIVE_VERIFIED |
| Webhook | 1 Webhook mit 7 Function-Ereignissen auf `https://gateway.lana-ki.de/webhook` | `GET /v1/webhooks` 200 |
| Ziel des Webhooks | Das Gateway kennt `/webhook` nicht und antwortet `503 ai_proxy_not_configured`. `/webhooks/*` geht an das MCP-Relay, unbekannte Unterpfade liefern 404. Laut Browserbase gibt es 8 Zustellversuche pro Ereignis; nach 5 Tagen Dauerfehler wird der Endpunkt abgeschaltet. | `GET` am 02.12. |
| Zustellhistorie (Svix) | Ein Ereignis `functions.builds.failed` ging an `/webhook`. Die Nutzdaten sind flach (`functionBuildId`, `functionIds`, `transitionedAt`) statt im dokumentierten Umschlag `{id, type, resourceId, data}`. Function und Build sind im Projekt nicht mehr vorhanden (API 404). | Bildschirmtext von Thomas, API-Abfrage 02.12. |

## Sicherheitsbefund (ROTATE_REQUIRED, offen)

- Der Browserbase-API-Schlüssel steht im Klartext im Chat (eingefügter Onboarding-Prompt). Am 02.12. um ca. 16:00 UTC war er weiter gültig.
- Ebenfalls im Chat: das Zugangstoken „Browserbase MCP Access“ (Svix, `mcp_v1_…`) für die Webhook-Verwaltung. Es ist ein eigener Rotationsanlass; nicht verwendet.
- Im Projekt liegen 772 Secrets, angelegt am 02.12.2026 zwischen 15:29 und 15:41 UTC. Geprüft wurden nur Namen, Werte liefert Browserbase grundsätzlich nicht aus. Darunter sind:
  - 15 SSH-Dateien ohne `.pub`, also private Schlüssel und Konfiguration,
  - `AWS_ROOT_SECRET_ACCESS_KEY`, `CLOUDFLARE_GLOBAL_API_KEY`, `OP_SERVICE_ACCOUNT_TOKEN`,
  - `ANTHROPIC_ADMIN_API_KEY`, `OPENAI_ADMIN_KEY`, `GITHUB_ADMIN_PAT`, `TOKENPLUS_MANAGEMENT_API_KEY`, `LANA_MCP_SHARED_TOKEN`,
  - 6 persönliche Kennungen (Steuernummer, Kindergeldnummer, USt-ID und weitere).
- Angriffsweg: Wer den API-Schlüssel hat, kann eine Function veröffentlichen, beliebige Secrets anhängen und sie im Code auslesen. Damit sind alle 772 Werte erreichbar, solange der Schlüssel gilt.
- Entscheidung von Thomas am 02.12.: Die Secrets bleiben bei Browserbase. Das widerspricht der Regel „Zugangsdaten nur in `env\`“ (WIDERSPRUCH, bleibt sichtbar).
- Nötig in jedem Fall: den API-Schlüssel im Dashboard neu erzeugen und den alten löschen. Ob einzelne Secrets rotiert werden müssen (P3), hängt davon ab, ob der Schlüssel abgeflossen ist. Das ist von hier nicht feststellbar.

## Webhook-Empfänger `lana-browserbase-webhook` (gebaut, nicht ausgerollt)

Dateien:

| Datei | Zweck |
|---|---|
| `exports/lana-browserbase/webhook-worker.mjs` | Cloudflare Worker 1.0.0 |
| `exports/lana-browserbase/webhook-worker.test.mjs` | 10 Tests (`node --test`) |
| `scripts/Install-LanaBrowserbaseWebhook.ps1` | Einrichtung auf dem PC, Standard DryRun, Worker-Code eingebettet und byte-gleich |

Verhalten:

- Der Worker prüft jede Zustellung nach Standard Webhooks: HMAC-SHA256 über `webhook-id.webhook-timestamp.<roher Body>`, Zeitfenster 5 Minuten, Vergleich in konstanter Zeit.
- Er speichert nur eine Kurzfassung (Typ, Ereignis-ID, Ressource, Status, Function- und Sitzungs-ID) für 7 Tage im KV `lana-browserbase-events`. Parameter und Ergebnisse speichert er nicht. Doppelte Zustellungen bestätigt er nur.
- Er antwortet sofort mit 204.
- Er bekommt nur das Signatur-Secret, nie den Browserbase-API-Schlüssel.
- Eigener Worker statt Änderung am Relay: Der Quelltext des live laufenden `lana-ki-mcp-proxy` liegt nicht im Repo, und die Fassung in PR #5 ist laut eigenem Vermerk überholt.

Tests am 02.12.2026:

- `node --test`: 11/11 bestanden. Geprüft werden:
  - gültige Zustellung und flache Nutzdaten wie in der Zustellhistorie,
  - Duplikat,
  - fehlendes und fremdes Secret,
  - veralteter und künftiger Zeitstempel,
  - veränderter Inhalt und mehrere Signaturen,
  - Größenlimit und kaputtes JSON.
- Gegenprobe mit der offiziellen Bibliothek `standardwebhooks` 1.3.0: Deren Signatur wird angenommen. Veränderter Inhalt und fremdes Secret werden abgewiesen.
- PowerShell-Selbsttest aus dem Skript gegen den lokal laufenden Worker: gültig → 204, Wiederholung → 204 als Duplikat, falsche Signatur → 401.
- DryRun live gegen Browserbase, in einem Testordner:
  - Wie erwartet BLOCKED: keine Datei, Secret fehlt, zwei verschiedene `whsec_`-Werte (das Skript nennt nur die Variablennamen), kaputtes Secret, falscher Schlüssel.
  - Ein Secret unter beliebigem Namen in `WEBHOOK.env` wird erkannt.
  - Mit echtem Schlüssel wird das Lesen der Webhooks bestanden; danach folgt BLOCKED bei Cloudflare, weil in der Testumgebung kein Token vorhanden war.
  - **Auf dem PC: NOT_RUN.**

Voraussetzungen auf dem PC:

- `env\browserbase.env` und/oder `env\WEBHOOK.env` mit `BROWSERBASE_API_KEY` (nach Rotation) und dem Signatur-Secret. Das Secret sucht das Skript zuerst unter `BROWSERBASE_WEBHOOK_SECRET`, sonst als einzigen `whsec_…`-Wert. Browserbase zeigt das Signatur-Secret nur einmal; ist es nicht gesichert, im Dashboard rotieren.
- `env\cloudflare.env` mit einem Token, das Workers Scripts: Edit und Workers KV Storage: Edit hat.

Ablauf:

1. `pwsh -File "C:\Carpuncle Cloud\Lana KI\scripts\Install-LanaBrowserbaseWebhook.ps1"`: DryRun, nur lesen.
2. Mit `-Apply`, nach getipptem JA:
   - KV-Speicher und Worker auf workers.dev anlegen,
   - signierter Selbsttest,
   - Browserbase zeigt weiter auf die alte Adresse.
3. Mit `-Apply -UmstellenBrowserbase`: Browserbase-Webhook per `PATCH /v1/webhooks/{id}` auf die Worker-Adresse umstellen und zurücklesen. Das Secret bleibt dabei unverändert.
4. Abnahme: eine Function aufrufen. Das Ereignis muss in der Webhook-Historie von Browserbase als erfolgreich und im KV erscheinen.

Rücknahme: den Webhook zurück auf `https://gateway.lana-ki.de/webhook` stellen; Worker und KV bleiben oder werden im Dashboard gelöscht.

Später, eigene Freigabe P4: Route `gateway.lana-ki.de/webhooks/browserbase` auf den Worker. Der Worker nimmt diesen Pfad bereits an.

## Plan: Browserbase als Browser-Werkzeug für Lana

| Stufe | Inhalt | Kosten (Free-Plan) | Status |
|---|---|---|---|
| 0 | Webhook-Empfänger (oben) | keine | gebaut, nicht ausgerollt |
| 1 | Lana-Werkzeuge `web.fetch` und `web.search` über die Browserbase-REST-API, ohne Browser-Sitzung. Der Schlüssel liegt als Secret beim aufrufenden Dienst, nie in einer URL. | je 1.000 Aufrufe pro Monat | geplant |
| 2 | Functions als Werkzeuge, zum Beispiel „Seite lesen“ (URL → Titel und Text). Der Aufruf geht über die Function-API; das Ergebnis kommt über den Webhook und landet im Betriebsgedächtnis. | 60 Browserminuten pro Monat | geplant |
| 3 | Interaktive Abläufe mit Stagehand: Modell entweder über Model Gateway (5 USD Deckel im Free-Plan) oder über Lanas eigenen Router | Model-Gateway-Tokens oder eigener Anbieter | Entscheidung offen |

Nicht vorgesehen: den gehosteten Browserbase-MCP mit Schlüssel in der URL (`?browserbaseApiKey=…`). Schlüssel in URLs landen in Logs.

## Freigaben und Entscheidungen

| Punkt | Stufe | Wer |
|---|---|---|
| Browserbase-API-Schlüssel neu erzeugen, alten löschen | P3 | Thomas im Dashboard |
| Svix-Token „Browserbase MCP Access“ erneuern, falls das Dashboard das anbietet | P3 | Thomas im Dashboard |
| Empfänger ausrollen (`-Apply`) | R3 (neuer öffentlicher Endpunkt) | Freigabe Thomas |
| Webhook umstellen (`-UmstellenBrowserbase`) | P2 | Freigabe Thomas |
| Gateway-Route `/webhooks/browserbase` | P4 | Freigabe Thomas |
| 772 Secrets bei Browserbase | Entscheidung „behalten“ vom 02.12.; WIDERSPRUCH zur env-Regel | Thomas |
| Stufe 3: Modell für Stagehand | Kosten | Thomas |

```text
status=PARTIAL | changes_applied=true (nur Browserbase: Function page-title veröffentlicht; Repo: neue Dateien) | readback=PASS (Tests) | secrets_printed=false
```
