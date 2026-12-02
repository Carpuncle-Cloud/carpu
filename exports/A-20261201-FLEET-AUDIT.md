# Fleet-Audit und Reparaturen, 01.12.2026

Auftrags-ID: A-20261201-FLEET-AUDIT (Prüfung, P0) und A-20261201-ENV-FIX (Reparatur, P1)
Ausgeführt von: Claude, isolierter Runner auf Carpuncle-server (Benutzer `lana-claude-runner`, ohne Root- und ohne carpu-Rechte)
Zeitraum der Messungen: 01.12.2026, 10:02 bis 21:32 UTC

## Ergebnis in einem Satz

Lana KI läuft nachweislich auf Carpuncle-server. Laut einer zweiten Sitzung läuft sie auch auf carpuncle-cloud und carpuncle-vps. Die Virtual World (UE5) ist auf keinem Knoten installiert. `carpu-world` läuft nur auf carpuncle-server; ob es als KI-Game zählt, ist offen (siehe Abschnitt „Widerspruch“). Keiner der Knoten meldet sich bei der Fleet-Selbstmeldung in Cloudflare.

## Begriffe (Quellen: Lana README Rev. 21 vom 04.11.2026, Master-README Rev. 17 vom 01.11.2026, Systemanweisungen)

- **Carpuncle Cloud**: das Gesamtprojekt von Thomas. Dazu gehören Geräte (PC, Laptop, Server), Cloudflare-Worker, Identitäten und Wissen. `carpuncle-cloud` bezeichnet dagegen nur einen einzelnen Server.
- **Lana KI**: die eigene, private KI-Zentrale. Sie besteht aus dem Lana Core (FastAPI, Port 8030), lokalen Modellen (llama.cpp), dem Gateway `gateway.lana-ki.de` (Cloudflare Worker), dem Gedächtnis `lana-memory` (D1) und dem Router `lana-ai-router`. Alle anderen KIs sollen sich zuerst mit ihr verbinden.
- **KI-Game (`ki_game`)**: das geplante Spiel, das zur Finanzierung beitragen soll. Laut Dokumentation sind das die Lana Virtual World mit Apartment, den Figuren Aria, Nova, Luna und Thomas sowie ein UE5-Client mit Pixel Streaming. Stand der Dokumentation: Quellcode vorhanden, kein verifizierter Unreal-Build. Die Gesamtabnahme `M1_FULL_VERTICAL_SLICE` steht auf FAIL/BLOCKED.

## Knoten

| Knoten | Lana KI | KI-Game | Nachweis |
|---|---|---|---|
| Carpuncle-server | Core 0.2.0 auf 127.0.0.1:8030, `/health` 200, meldet sich als `carpuncle-server`. Modell `qwen3-8b-abl` (llama_cpp.server, nur CPU, 12 Kerne, 23 GB RAM) antwortet korrekt mit `LANA_CORE_MODEL_OK`. Außerdem laufen `carpu-world` (carpu.eu, 1 aktive Figur) und der Gateway-Link zu carpuncle-cloud. | nicht installiert: keine GPU, keine Engine, kein `virtual-world` | LIVE_VERIFIED 01.12. 21:16 UTC |
| carpuncle-cloud | Gateway `lana-local` über den Link erreichbar. Stufen `cpu-cloud-8b` (qwen3-8b) und `cpu-cloud-4b` (qwen3-4b) sind healthy. Der Core selbst wurde nicht direkt geprüft. | nicht prüfbar | Modelle LIVE_VERIFIED indirekt (Gateway-Health), Core UNVERIFIED |
| carpuncle-vps | Laut zweiter Sitzung läuft `lana-ki` mit dem Modell `qwen3-1.7b-abl`; `carpu-world` ist dort aus. Aus dem Runner kein Zugang. | nicht prüfbar | DOCUMENTED (andere Sitzung, 01.12. ca. 21:55 UTC) |
| carpuncle-laptop | Laut zweiter Sitzung ist `lana-ki` aus und kein Modell vorhanden (ca. 2 GB RAM). Die MCP-Bridge auf Port 8031 hat `initialize` und `tools/list` bestanden und liefert 6 Werkzeuge. Am Gateway hat sich trotzdem kein Agent registriert (siehe Auffälligkeit 2). | nicht prüfbar | DOCUMENTED (andere Sitzung, 01.12. ca. 21:55 UTC) |
| Carpuncle-PC | Desktop Commander seit 44 h offline. Remote-Control-Brücken sind registriert (01.12. 06:05 UTC). Die Gateway-Stufe `pc-gpu` ist unhealthy (URLError). | nicht prüfbar | UNVERIFIED |

## Cloudflare (Konto „Carpuncle Cloud Lana-KI“, nur gelesen)

- 8 Worker: `ai-gateway-proxy`, `embed-debugger`, `lana-ai-router`, `lana-ki-auth`, `lana-ki-chat`, `lana-ki-landing`, `lana-ki-mcp-proxy`, `lana-memory`.
- Öffentliche Endpunkte: `gateway.lana-ki.de/health` 200, `POST /mcp` ohne Token 401, `/fleet/status` ohne Token 403, `memory.gateway.lana-ki.de/health` 200 (Revision 81, Domains project/ops/game). Das Verhalten ist jeweils wie erwartet.
- D1 `lana-memory`: Revision 81, 231 Fakten, letzter Fakt am 27.11.2026. `character_memory` = 0, `events` mit Domain `game` = 0. Die Spiel-Werkzeuge sind deployt, wurden aber noch nie benutzt.

## Auffälligkeiten

1. **Fleet-Selbstmeldung ausgefallen.** Der KV-Namespace `QUEUE` von `lana-ki-mcp-proxy` enthält 0 Schlüssel, geprüft um 15:21 und 21:32 UTC. Gleichzeitig läuft `lana-fleet-report.timer` auf Carpuncle-server jede Minute, und `fleet-report.sh` endet jedes Mal mit Exit 0. Ein Fehler beim Senden wird also verschluckt. Weil kein Knoten gemeldet ist, liefert `/fleet/status` immer `active_node: none`. Die Route und die Namensprüfung im Worker sind in Ordnung: Erlaubt sind exakt `carpuncle-cloud`, `carpuncle-server` und `carpuncle-vps`, und der Core meldet den korrekten Namen. Die Ursache liegt deshalb im Skript oder im Token. Das Skript liegt in `/home/carpu` und ist für den Runner nicht lesbar; die Ursache ist **offen**. Laut zweiter Sitzung läuft `lana-ki` auch auf carpuncle-cloud und carpuncle-vps. Auch von dort kommt keine Meldung an, die Ursache betrifft also vermutlich alle Knoten.
2. **Kein Agent registriert.** Der KV-Schlüssel `tools` fehlt (TTL 24 h). Damit hat in den letzten 24 h kein Agent (Laptop-MCP-Bridge) seine Werkzeuge gemeldet.
3. **Zwei Cloudflare Tunnel aktiv**: `lana-cloud` und `lana-pixel-ssh`, jeweils healthy mit 4 Verbindungen. Das widerspricht der Vorgabe „keine Cloudflare Tunnel“. Ich habe sie nur gemeldet und nicht angefasst. Die zweite Sitzung nennt nur `lana-pixel-ssh`. Laut Cloudflare-API ist aber auch `lana-cloud` aktiv.
   Zur Abgrenzung: Die Weiterleitungen auf Port 18080 und 18110 sind SSH-Weiterleitungen, keine Cloudflare Tunnel.
4. **Herkunft von `qwen3-8b-abl` geklärt.** Die Drop-ins `r2b-model.conf` (30.11. 09:22 UTC) und `r2b-tune.conf` (30.11. 10:22 UTC) in `lana-local-llm.service.d` gehören zur Work-ID `LANA-20261104-CARPUNCLE-SETUP`. Die Unit-Beschreibung lautet noch „Qwen3-4B“, das ist veraltet.
5. **`/health` 404 am Modellserver ist kein Ausfall.** `llama_cpp.server` (Python) bietet kein `/health` an; die richtige Lebendprüfung ist `/v1/models`. Das betrifft Carpuncle-server (8080) und wahrscheinlich auch carpuncle-cloud.
6. **Die Core-Versionen weichen voneinander ab.** Der Core auf Carpuncle-server hat nur `/health` und `/mcp`; `/llm/chat` liefert 404. Laut deiner Ausgabe gibt es `/llm/chat` auf carpuncle-cloud.
7. **`<think>`-Block.** Das Modell liefert `<think>\n\n</think>\n\nLANA_CORE_MODEL_OK`. Bevor Text in eine App oder einen Chat geht, muss der Block entfernt werden. Das neue Prüfskript macht das bereits; im Core ist es noch offen.
8. **Hostname `Carpuncle-server`** mit großem C widerspricht der Namensregel. Das neue Prüfskript vergleicht Namen deshalb ohne Groß- und Kleinschreibung.
9. **`lana-orchestrator.service`** ist deaktiviert und verweist auf `127.0.0.1:7534`, wo auf dem Knoten nichts lauscht.
10. **Desktop Commander** ist auf allen 7 registrierten Geräten offline.
11. **Download vom 01.12. gescheitert.** Commit `281ff3b` existiert in `carpu1986-ki/Lana` (Branch `carpu/quirky-noether-nl7p2g`, PR 5), und alle drei SHA-256-Werte stimmen. Das Repository ist privat, und keiner der GitHub-Tokens auf dem PC hatte Zugriff. Am Inhalt lag es nicht.

## Widerspruch: Ist `carpu-world` das KI-Game? (CONFLICT, Entscheidung Thomas)

Eine zweite Sitzung auf carpuncle-cloud meldete am 01.12. gegen 21:55 UTC: „KI-Game ist installiert, aber nur auf carpuncle-server, technisch `carpu-world`.“ Dieser Bericht hier bewertet nach der Projektdefinition: `ki_game` ist die Lana Virtual World mit Apartment, Aria/Nova/Luna, UE5-Client und Pixel Streaming.

Lesend geprüfte Fakten zu `/opt/carpu-world/carpu_server.py` auf Carpuncle-server (01.12.):
- Titel der Oberfläche: „carpu.eu — Frei konfigurierbares Gruppen-Interface“.
- Bis zu 10 frei konfigurierbare Figuren. Jede hat ein eigenes Gedächtnis mit Wahrheitsstufen und den Bereichen persönlich, Beziehung und Gruppe; dazu kommt eine wöchentliche Konsolidierung. Die Antworten erzeugt Lana (`lana-local` über den Gateway-Link).
- Im Code gibt es keine Engine, keine Spielschleife und keine eigenständig handelnden Figuren. Das Feld `webrtc_signaling_url` ist leer.
- Das Gedächtnis liegt lokal in SQLite unter `/opt/carpu-world/data`. In der zentralen Datenbank `lana-memory` sind `character_memory` und die `game`-Ereignisse leer (je 0). `carpu-world` und das Lana-Gedächtnis sind also nicht verbunden.

Beide Lesarten bleiben stehen, bis Thomas entscheidet:
- **A:** `carpu-world` ist die erste lauffähige Stufe des KI-Game. Dann gilt: läuft auf carpuncle-server.
- **B:** `carpu-world` ist ein eigenes Produkt (Figuren-Chat). Dann gilt: KI-Game im Sinne von Virtual World/UE5 ist nirgends installiert.

## Reparaturen in diesem Auftrag

| Datei | Zweck | Test |
|---|---|---|
| `scripts/Fix-LanaImportEnvDelete.ps1` | Entfernt die Löschanweisung `Remove-Item $file.FullName -Force` aus `Import-LanaApiEnv.ps1`. Es ändert nur, wenn die Datei exakt den geprüften Hash `AB8D01E9…0638` hat und die Anweisung genau einmal vorkommt. Vorher legt es eine Sicherung in `audit\` an; danach folgen Parser-Prüfung und Readback, bei Fehler wird das Original zurückgeschrieben. Ein zweiter Lauf meldet `NO_CHANGE`. | Mit pwsh 7.6 an einer Testkopie (UTF-8 mit BOM, CRLF) geprüft: falscher Hash → BLOCKED; Apply → APPLIED, readback PASS, Sicherung bytegleich; zweiter Lauf → NO_CHANGE; BOM und CRLF bleiben erhalten. **Auf dem PC NOT_RUN.** |
| `scripts/check-lana-node.sh` | Ersetzt den alten Prüfblock: läuft auf jedem Lana-Knoten, vergleicht Hostnamen ohne Groß- und Kleinschreibung, prüft das Modell über `/v1/models`, wertet `/health` 404 nur als Hinweis, fällt bei fehlendem `/llm/chat` auf `/v1/chat/completions` zurück und entfernt `<think>`. | Auf Carpuncle-server live: status=PASS (01.12. 21:16 UTC). |

## Offen, braucht Freigabe oder Rechte, die der Runner nicht hat

- `Fix-LanaImportEnvDelete.ps1` auf dem PC ausführen (Einfügeblock steht in der Antwort im Chat).
- Ursache der Fleet-Meldung als `carpu` auf Carpuncle-server ermitteln und beheben (P2).
- `<think>`-Filter im Core von carpuncle-cloud (P2, Code-Änderung am Dienst).
- Laut der anderen Sitzung vom 01.12. ist das alte, offengelegte `cfoc_`-Secret weiter gültig. Löschen nur nach Freigabe (P3/P5).
- 11 Worker-Secrets ohne ENV-Kopie und Schlüsselkopien in `.trash`, `_quarantaene-*` und `_eingang` (Löschung P5, Rotation P3).
- Entscheidung von Thomas zu den Tunneln `lana-cloud` und `lana-pixel-ssh`.

```text
status=PARTIAL | changes_applied=false (keine Änderung an Diensten oder auf dem PC) | readback=PASS (Tests) | secrets_printed=false
```
