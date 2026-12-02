# 1Password als Ersatz für den env-Ordner: Vergleich und Migrationsplan, 02.12.2026

Auftrags-ID: A-20261202-1PASSWORD (nur Plan, keine Umstellung)
Quellen:
- 1Password-SDK-Dokumentation, von Thomas am 02.12. eingefügt,
- Namen der Secrets bei Browserbase (02.12.),
- Fleet-Audit vom 01.12.

Nicht geprüft: ob ein 1Password-Konto mit passendem Tarif besteht. Der Variablenname `OP_SERVICE_ACCOUNT_TOKEN` und der Eintrag `slack_sso_1passwort` deuten darauf hin.

## Ausgangslage

Verbindliche Regel: Zugangsdaten liegen nur in `C:\Carpuncle Cloud\Lana KI\env`. Tatsächlich gibt es mindestens drei Ablagen:

| Ablage | Stand | Quelle |
|---|---|---|
| `env\` auf dem PC | Hauptquelle, Inhalt hier nicht geprüft | Regel |
| Cloudflare-Worker-Secrets | 11 Worker-Secrets ohne ENV-Kopie | Audit 01.12. |
| Browserbase-Secrets | 772 Einträge seit 02.12., darunter private SSH-Schlüssel, AWS-Root und persönliche Kennungen | Prüfung 02.12. |

Persönliche Kennungen wie Steuernummer und Kindergeldnummer gehören in keine technische Ablage, egal welches System gewählt wird.

## Was 1Password laut Dokumentation bietet

- SDKs für Go, JavaScript und Python (Version 0, Breaking Changes zwischen Minor-Versionen möglich).
- Zwei Anmeldewege:
  - **Desktop-App** (lokal, mit Freigabe per Windows Hello, voller Kontozugriff, Tresorverwaltung).
  - **Service Account** (Token-basiert, nur freigegebene Tresore, kein Zugriff auf persönliche oder private Tresore).
- Secret-Referenzen der Form `op://Tresor/Eintrag/Feld` statt Klartext in Dateien.
- „Environments“: Variablensätze anlegen, lesen, ändern, löschen und rotieren.
- Freigabe einzelner Einträge, Verwaltung von Tresoren und Gruppenrechten.

## Vergleich

| Kriterium | env-Ordner | 1Password |
|---|---|---|
| Ablage | Klartextdateien auf einem Gerät | verschlüsselt, geräteübergreifend |
| Zugriff auf Linux-Knoten | Kopie der Werte nötig | ein Service-Account-Token pro Knoten, nur Lesezugriff auf den eigenen Tresor |
| Cloudflare Worker | Worker-Secrets per Skript aus env | unverändert Worker-Secrets, aber per Skript aus 1Password gefüllt (Worker lesen 1Password nicht selbst) |
| Rotation | manuell, Kopien schwer zu finden | an einer Stelle; Konsumenten lesen beim Start neu |
| Prüfbarkeit | keine Zugriffsprotokolle | Zugriffe pro Konto oder Service Account nachvollziehbar |
| Ausfallrisiko | lokal immer verfügbar | Abhängigkeit von 1Password, deshalb verschlüsselte Notfallkopie nötig |
| Kosten | keine | 1Password-Tarif (nicht geprüft) |
| Bezug zur Regel „keine GitHub-Abhängigkeit“ | erfüllt | erfüllt |

## Bewertung

1Password kann die eine Quelle sein, die die Regel verlangt. Dann ersetzt es den env-Ordner und die Kopie bei Browserbase. Ohne Bereinigung wäre es dagegen eine vierte Ablage. Ein Ersatz lohnt sich deshalb nur zusammen mit dem Abbau der anderen Ablagen.

Wichtig: `OP_SERVICE_ACCOUNT_TOKEN` liegt bereits im env-Ordner und als Kopie bei Browserbase. Wird 1Password zur Hauptquelle, ist dieser Token der kritischste Wert überhaupt. Er muss vor jedem Pilotbetrieb rotiert werden (P3).

## Migrationsplan (nur Plan, jede Phase mit eigener Freigabe)

| Phase | Inhalt | Stufe |
|---|---|---|
| 0 | Browserbase-Schlüssel und `OP_SERVICE_ACCOUNT_TOKEN` rotieren; Inventur von env nur mit Namen (Dubletten, persönliche Daten, verwaiste Einträge) | P3 / P0 |
| 1 | Tresore nach Bereich: Projekt/Kern, Betrieb/Cloudflare, Spiel, persönlich (getrennt und nie für Service Accounts freigegeben) | P2 |
| 2 | Pilot: nur `cloudflare.env` nach 1Password; ein PC-Skript liest per Desktop-App-Freigabe statt aus der Datei | P2 |
| 3 | Ein Linux-Knoten (carpuncle-server) mit eigenem Service Account, nur Lesezugriff | P3 |
| 4 | Übrige Bereiche umziehen; Worker-Secrets per Skript aus 1Password befüllen | P2/P3 |
| 5 | Nach Abnahme: Kopien bei Browserbase löschen, env-Ordner als verschlüsselte Notfallkopie behalten oder entfernen | P5 |

## Entscheidungen von Thomas

1. Soll 1Password die Hauptquelle werden (Phasen 0–5) oder nur Pilot (bis Phase 2)?
2. Bleiben die Secrets bei Browserbase dauerhaft (Entscheidung vom 02.12.: behalten) oder fallen sie in Phase 5 weg?
3. Wohin kommen die persönlichen Kennungen?

```text
status=NUR PLAN | changes_applied=false | secrets_printed=false
```
