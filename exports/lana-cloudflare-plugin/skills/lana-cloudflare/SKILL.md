---
name: lana-cloudflare
description: Cloudflare-Arbeit fuer Lana KI, Carpuncle Cloud und ki_game (LANA-012.01 bis .12) - Inventur, Zero Trust/Access, Passkeys, Geraetevernetzung, SSH, Workers/MCP, D1/R2/KV, AI Gateway und Kostenstopp, Agenten/Workflows, Ueberwachung und Webhooks, API-Verwaltung, Ausfallumschaltung. Verwenden bei jedem Auftrag zu Cloudflare, lana-ki.de, gateway.lana-ki.de, Workers, AI Gateway, D1 lana-memory, Access oder Webhooks.
---

# Lana Cloudflare (LANA-012)

Cloudflare ist die zentrale oeffentliche Zugangs-, Sicherheits-, Routing- und Verwaltungsebene von Carpuncle Cloud. carpuncle-cloud bleibt der serverseitige Lana-Core. Oeffentliche Schnittstellen laufen ueber Cloudflare Workers.

## Feste Regeln

- Keine neuen Cloudflare Tunnel. Bestehende (`lana-pixel-ssh`, angelegt 24.11.2026) nicht ohne Freigabe loeschen.
- Zugangsdaten nur aus `C:\Carpuncle Cloud\Lana KI\env`, nur `*API_TOKEN*`-Variablen, nie der Global API Key. Werte nie ausgeben.
- Keine Konto-, Zonen- oder Objekt-IDs, IP-Adressen oder Mailadressen in Antworten, Repos oder Memory.
- R0 lesen: selbststaendig. R2 Konfiguration (D1-Schema, KV, Worker-Code ohne Routen/Auth): DryRun, Sicherung, Freigabe. R3 Access, Identitaeten, DNS, Worker-Routen und -Domains, Secrets, Tokens, Loeschen, kostenpflichtige Produkte: nur Einzelfreigabe von Thomas.
- Cloud-Modellaufrufe nur mit nachgewiesener Deckung und wirksamem Kostenstopp.
- D1 `lana-memory` ist als fuehrender Memory-Speicher vorgesehen; der autorisierte Schreibweg ist nicht entschieden (Konflikt mit `config\lana-master-state.json`). Spielgedaechtnis von ki_game strikt getrennt halten.
- Bestehende Worker erweitern statt konkurrierende neue zu bauen.

## Ist-Zustand zuerst messen

Vor jeder Aussage zum Konto die Inventur laufen lassen; Staende unten sind datiert und veralten.

```powershell
& 'C:\Carpuncle Cloud\Lana KI\scripts\Invoke-LanaCloudflare.ps1' -Modus SetupPlan
```

Ergebnis: redigierter Bericht unter `audit\cloudflare-*.json`, Befunde mit Statuswort, Setup-Plan LANA-012 als DryRun.

## Gemessene Architektur (LIVE_VERIFIED 25.11.2026, Inventur und Code-Readback)

- `gateway.lana-ki.de` -> Worker `ai-gateway-proxy` -> Service `lana-ki-mcp-proxy`: MCP `initialize`, `tools/list`, `tools/call`; Werkzeugaufrufe laufen ueber KV `lana-mcp-queue` zum Laptop-Agenten (`/agent/poll`, `/agent/result`, `/agent/tools`, Header `X-Agent-Token`).
- Bearer-Pruefung fuer `/mcp` ueber Service `lana-ki-auth` (OAuth2 `auth.lana-ki.de/oauth2/token`, KV `ISSUED_TOKENS`). Ohne Token: 401 `missing_token`.
- `memory.lana-ki.de` und `memory.gateway.lana-ki.de/*` -> Worker `lana-memory` (D1 `lana-memory`, 6 Tabellen).
- Alle uebrigen Pfade von `ai-gateway-proxy` leiten ohne Anmeldung an `gateway.ai.cloudflare.com` weiter (CORS `*`). AI Gateway `lana-ai-gateway`: keine Authentifizierung, kein Rate-Limit, Workers AI postpaid, keine gespeicherten Anbieterschluessel.
- Zero Trust: Organisation vorhanden, Identitaetsanbieter Passkeys, Cloudflare, One-Time PIN, GitHub; Geraete Carpuncle-PC und Carpuncle-Laptop; 8 Access-Apps, 10 Service Tokens.
- R2 `lana-assets`, `lana-exports`, `lana-knowledge`; KV `LANA_CONTROL_AUDIT`, `lana-mcp-queue`, `ISSUED_TOKENS`; Vectorize `lana-ki`; keine Queues, Durable Objects, Workflows.
- Abonnements ohne Fixpreis; nutzungsabhaengige Kosten (R2, Workers AI, Images/Stream, Realtime, Log Explorer) nicht geprueft.
- Inventur-Token ohne DNS-Leserecht; DNS-Stand daher BLOCKED.

## Bausteine in diesem Paket

| Baustein | Pfad | Status |
|---|---|---|
| Inventur und Setup-Plan | `scripts\lana_cloudflare.py`, `scripts\Invoke-LanaCloudflare.ps1` | live gegen das Konto getestet (nur GET) |
| MCP-Relay 2.1 mit Webhooks | `workers\lana-ki-mcp-proxy\worker.mjs` | UEBERHOLT: live laeuft seit 27.11.2026 eine erweiterte Fassung (Fleet, AI_ROUTER, eigene Werkzeuge, OAuth-Metadaten). Diese Datei nicht ausrollen. |
| Gateway 2.0, KI-Proxy gesperrt | `workers\ai-gateway-proxy\worker.mjs` | UEBERHOLT: live laeuft seit 29.11.2026 eine erweiterte Fassung (OAuth-Weiterleitung, /fleet/*). Diese Datei nicht ausrollen. |
| Docs-MCP | `.mcp.json` (`https://docs.mcp.cloudflare.com/mcp`) | `initialize` und `tools/list` am 25.11.2026 vom PC bestanden (`search_cloudflare_documentation`, `migrate_pages_to_workers_guide`); Einbindung als Plugin NOT_RUN |
| Verwaltungs-MCP | `cloudflare-api-mcp.proposal.json` | Vorschlag, R3 |

## Webhooks

Cloudflare Notifications -> `POST https://gateway.lana-ki.de/webhooks/cloudflare` (Header `cf-webhook-auth`) -> `lana-ki-mcp-proxy` speichert ein gekuerztes Ereignis als `evt:<sha256>` in `lana-mcp-queue` (7 Tage) -> Laptop-Agent holt mit `GET /agent/events` ab und bestaetigt mit `POST /agent/events/ack`. Keine neue Queue, kein neuer Worker.

Aktivieren (R3, Reihenfolge): Secret `CLOUDFLARE_WEBHOOK_SECRET` an `lana-ki-mcp-proxy`, beide Worker mit bestehenden Bindungen ausrollen, Webhook-Ziel in Cloudflare Notifications anlegen, Testbenachrichtigung senden, Ereignis ueber `/agent/events` zuruecklesen.

## Reihenfolge LANA-012

| Aufgabe | Naechster Schritt | Stufe |
|---|---|---|
| .01 Inventur | Lauf auf carpuncle-pc mit ENV-Token, Token mit DNS-Leserecht ergaenzen | R0 |
| .02 Zero Trust/Access | Apps und Service Tokens bereinigen (10 Tokens, mehrere Gateway-Varianten) | R3 |
| .03 Passkeys/Entra ID | Passkey-Anbieter vorhanden; Entra-Anbindung pruefen | R3 |
| .04 Mesh | WARP-Geraete PC und Laptop vorhanden; Mesh statt Tunnel bewerten | R3 |
| .05 SSH | Tunnel `lana-pixel-ssh` gegen Vorgabe klaeren | R3 |
| .06 Workers/MCP | Gateway 2.0 und Relay 2.1 ausrollen, MCP mit echtem Token abnehmen | R3 |
| .07 D1/R2/DO | Schreibweg Master-State gegen D1 entscheiden | Entscheidung Thomas |
| .08 AI Gateway | Kostenstopp: Gateway-Authentifizierung, Rate-Limit, Budget | R3 + Kosten |
| .09 Agenten/Workflows | erst nach .06 und .07 | R2 |
| .10 Ueberwachung | Webhook-Empfang wie oben | R3 |
| .11 API-Verwaltung | Token-Rechte je Aufgabe trennen, Global Key nie | R3 |
| .12 Ausfallumschaltung | Load Balancing kostenpflichtig, erst mit Freigabe | R3 + Kosten |
