# Formularfelder der GitHub-App-Registrierung

Grundlage: Formular "GitHub-App erstellen" in der deutschen GitHub-Oberfläche, wie vom Produktverantwortlichen eingefügt. In Klammern steht die englische Originalbeschriftung, soweit bekannt.

## Prüfstand der GitHub-Fakten

- Live-Prüfung gegen docs.github.com am 23.11.2026: nicht möglich, der Host war aus der Arbeitsumgebung nicht erreichbar (Netzwerkfreigabe fehlt).
- Alle GitHub-Fakten in dieser Datei sind deshalb als `DOCUMENTED (Modellwissen, nicht live geprüft)` gekennzeichnet. Vor einer Entscheidung, die allein an einem dieser Fakten hängt, die Angabe in der GitHub-Dokumentation nachlesen und den Stand hier nachtragen.
- Beschriftungen, die nur aus dem eingefügten Formular stammen, sind als `Formulartext laut Auftrag` gekennzeichnet.

## Felder in Formularreihenfolge

### Name der GitHub-App (GitHub App name)

- Bedeutung: Anzeigename der App; GitHub leitet daraus die Kurzform (Slug) für URLs ab.
- Fakten: höchstens 34 Zeichen; global auf GitHub eindeutig; darf nicht wie ein bestehendes GitHub-Konto heissen, ausser es ist das eigene Benutzer- oder Organisationskonto. `DOCUMENTED (Modellwissen, nicht live geprüft)`
- Sicherer Standard: kurzer sachlicher Name, der den Zweck nennt.
- Carpuncle-Regel: keine Personennamen, keine Geheimnisse, keine internen Hostnamen im Namen. Der Name bestimmt den SLUG des Manifest-Dateinamens (Ableitungsregel in `SKILL.md`).
- Manifest-Schlüssel: `name` (Pflicht; Prüfung M02, M03).

### Beschreibung (Description)

- Bedeutung: Markdown-Text, Hinweis im Formular: "Dies wird den Nutzern Ihrer GitHub-App angezeigt".
- Sicherer Standard: ein bis zwei Sätze zum Zweck und zum Zugriffsumfang ("liest Issues, schreibt nichts").
- Carpuncle-Regel: keine internen Adressen, Server-, Konto- oder Tenant-Angaben, keine Geheimnisse, keine Platzhalter.
- Manifest-Schlüssel: `description`.

### Startseite URL (Homepage URL)

- Bedeutung: Pflichtfeld; vollständige URL einer Seite über die App. GitHub verlinkt sie nur, ruft sie nicht als Laufzeitziel auf.
- Sicherer Standard: vorhandene öffentliche Seite aus dem Kontext, zum Beispiel das Repository oder Konto auf github.com, auf das sich die App bezieht.
- Carpuncle-Regel: https. Eine Lana-Domain ist hier zulässig (Prüfung M08 meldet INFO), weil keine Laufzeitwirkung entsteht. Unbekannt: offener Punkt, kein Platzhalter.
- Manifest-Schlüssel: `url` (Pflicht; Prüfung M02, M04).

### Abschnitt "Benutzer identifizieren und autorisieren" (Identifying and authorizing users)

#### Redirect URI (Callback URL), bis zu 10 Einträge

- Bedeutung: Ziel, an das GitHub nach einer Benutzerautorisierung zurückleitet.
- Fakten: bis zu 10 Callback-URLs. `DOCUMENTED (Modellwissen, nicht live geprüft)`
- Sicherer Standard: leer, solange die App keine Benutzerautorisierung braucht (eine App, die nur mit Installationstoken arbeitet, braucht keine).
- Carpuncle-Regel: https, keine Wildcards, keine Duplikate, nie eine Lana-Domain oder ein Lana-Worker (`LANA_RUNTIME_GUARD`, Prüfung M08 FAIL).
- Manifest-Schlüssel: `callback_urls` (Liste; Prüfung M04 bis M08).

#### Wildcard-Abgleich erlauben (Checkbox je Redirect URI)

- Bedeutung: lässt für die Redirect URI einen Platzhalter-Abgleich statt exakter Übereinstimmung zu. `Formulartext laut Auftrag`; Verhalten im Detail nicht live geprüft.
- Sicherer Standard: aus. Ein Wildcard-Abgleich vergrössert die Menge gültiger Rückleitungsziele und damit die Angriffsfläche für umgeleitete Autorisierungscodes.
- Carpuncle-Regel: aus; das Manifest darf keine `*` in URLs enthalten (Prüfung M06).
- Manifest-Schlüssel: keiner bekannt; nach der Anlage in der Oberfläche prüfen.

#### Endgültige Benutzerautorisierungstoken (Expire user authorization tokens)

- Bedeutung: Die deutsche Beschriftung ist eine Fehlübersetzung. Gemeint ist: Benutzerzugriffstoken laufen ab und werden über ein `refresh_token` erneuert.
- Fakten: Zugriffstoken gelten 8 Stunden, Refresh-Token 6 Monate. `DOCUMENTED (Modellwissen, nicht live geprüft)`
- Sicherer Standard: an.
- Carpuncle-Regel: an; ein abgeschaltetes Ablaufdatum nur mit schriftlicher Begründung im Formularblatt.
- Manifest-Schlüssel: keiner; nach der Anlage in der Oberfläche setzen und im Readback prüfen.

#### Benutzerautorisierung (OAuth) während der Installation anfordern (Request user authorization (OAuth) during installation)

- Bedeutung: Bei der Installation muss der Benutzer die App zusätzlich autorisieren.
- Fakten: Ist dieses Feld aktiv, steht die Setup-URL nicht zur Verfügung; Benutzer werden stattdessen über die Callback-URL geleitet. `DOCUMENTED (Modellwissen, nicht live geprüft)`
- Sicherer Standard: aus.
- Carpuncle-Regel: nur mit Callback-URL ausserhalb der Lana-Domains; nie zusammen mit `setup_url` (Prüfung M14).
- Manifest-Schlüssel: `request_oauth_on_install`.

#### Gerätefluss aktivieren (Enable Device Flow)

- Bedeutung: erlaubt die Benutzerautorisierung über einen Gerätecode, etwa für Kommandozeilenwerkzeuge ohne Browser-Rückleitung.
- Sicherer Standard: aus (der Gerätecode-Ablauf ist anfälliger für Phishing über untergeschobene Codes).
- Carpuncle-Regel: nur mit konkretem Verbraucher und Begründung.
- Manifest-Schlüssel: keiner; nach der Anlage in der Oberfläche prüfen.

### Abschnitt "Nach der Installation" (Post installation)

#### Setup-URL (optional)

- Bedeutung: Ziel, an das Benutzer nach der Installation weitergeleitet werden, wenn weitere Einrichtung nötig ist.
- Fakten: nicht verfügbar, wenn "Benutzerautorisierung (OAuth) während der Installation anfordern" aktiv ist. `DOCUMENTED (Modellwissen, nicht live geprüft)`
- Sicherer Standard: leer.
- Carpuncle-Regel: nie eine Lana-Domain (`LANA_RUNTIME_GUARD`, Prüfung M08 FAIL); https (M04).
- Manifest-Schlüssel: `setup_url`.

#### Weiterleitung bei Update (Redirect on update)

- Bedeutung: leitet Benutzer nach einer Änderung der Installation (zum Beispiel weitere Repositories) erneut zur Setup-URL.
- Sicherer Standard: aus.
- Carpuncle-Regel: nur zusammen mit einer zulässigen Setup-URL (Prüfung M15).
- Manifest-Schlüssel: `setup_on_update`.

### Abschnitt "Webhook"

#### Aktiv (Active)

- Bedeutung: GitHub liefert Ereignisse an die Webhook-URL.
- Fakten: In der GitHub-Oberfläche ist "Aktiv" vorausgewählt; im Manifest ist `hook_attributes.active` standardmässig `true`. `DOCUMENTED (Modellwissen, nicht live geprüft)`
- Sicherer Standard: aus, solange kein abgenommener Empfänger existiert (abgenommen heisst: ein echtes Ereignis wurde über den vorgesehenen Eingang verarbeitet).
- Carpuncle-Regel: Haken aktiv entfernen. Im Manifest `hook_attributes` weglassen (Prüfung M09 meldet INFO "Webhook aus").
- Manifest-Schlüssel: `hook_attributes.active`.

#### Webhook-URL

- Bedeutung: Empfänger der Ereignisse.
- Sicherer Standard: leer (Webhook aus).
- Carpuncle-Regel: nie eine Lana-Domain, nie ein Lana-Worker; Hosts unter `workers.dev` prüfen (`LANA_RUNTIME_GUARD`, Prüfung M08). https Pflicht (M04, M09).
- Manifest-Schlüssel: `hook_attributes.url`.

#### Geheimnis (Webhook secret)

- Bedeutung: gemeinsames Geheimnis, mit dem GitHub jede Lieferung signiert.
- Fakten: Signatur im Header `X-Hub-Signature-256`, Wert `sha256=` plus HMAC-SHA256 des Rohinhalts als Hex. `DOCUMENTED (Modellwissen, nicht live geprüft)`
- Sicherer Standard: nur bei aktivem Webhook setzen; Wert mit `scripts/New-GitHubAppWebhookSecret.ps1` erzeugen (32 Zufallsbytes, 64 Hex-Zeichen), nur in `env\github.env` ablegen, per Zwischenablage ins Formular übertragen.
- Carpuncle-Regel: Wert nie im Chat, in Berichten, im Manifest oder in Protokollen. Der Empfänger vergleicht die Signatur konstantzeitig.
- Manifest-Schlüssel: keiner (im Manifest-Ablauf erzeugt GitHub selbst ein `webhook_secret`; siehe `manifest.md`).

#### SSL-Überprüfung (SSL verification), falls angezeigt

- Sicherer Standard: aktiviert lassen.
- Manifest-Schlüssel: keiner.

### Berechtigungen (Permissions)

Drei Gruppen: Repository-Berechtigungen, Organisationsberechtigungen, Kontoberechtigungen (Account permissions). Stufen in der Oberfläche: "Kein Zugriff", "Nur lesen", "Lesen und schreiben" (No access, Read-only, Read and write).

- Fakten: Metadata "Nur lesen" wird bei Repository-Berechtigungen automatisch gesetzt. `DOCUMENTED (Modellwissen, nicht live geprüft)`
- Sicherer Standard: überall "Kein Zugriff"; nur die für den Zweck nötige Berechtigung auf "Nur lesen".
- Carpuncle-Regel: "Lesen und schreiben" nur mit Begründung im Formularblatt (Prüfung M12 WARN); `admin` nie (M12 FAIL). Berechtigungen auf Geheimnisse oder Tokens (Namen mit `secret`, `token`, `password`, `private_key` oder `pem`, zum Beispiel `secrets`, `secret_scanning_alerts`) sind nicht zulässig (M10 FAIL).
- Manifest-Schlüssel: `default_permissions` (Objekt Berechtigung zu `read` oder `write`, zum Beispiel `"issues": "read"`).

### Ereignisse abonnieren (Subscribe to events)

- Bedeutung: Ereignisarten, die an die Webhook-URL geliefert werden.
- Sicherer Standard: keine.
- Carpuncle-Regel: nur mit aktivem, abgenommenem Webhook ausserhalb der Lana-Domains (Prüfung M13 WARN ohne aktiven Webhook).
- Manifest-Schlüssel: `default_events`.

### Wo kann diese GitHub-App installiert werden? (Where can this GitHub App be installed?)

- Auswahl: "Nur in diesem Konto" (Only on this account) oder "Jedes Konto" (Any account).
- Sicherer Standard: Nur in diesem Konto.
- Carpuncle-Regel: Nur in diesem Konto; im Manifest `public` auf `false` oder weglassen (Prüfung M11).
- Manifest-Schlüssel: `public`.

## Prüfungen des Skripts im Überblick

| ID | Prüfung |
|---|---|
| M01 | JSON lesbar, Wurzel ist Objekt |
| M02 | Pflichtfelder `name`, `url` vorhanden |
| M03 | `name` 1 bis 34 Zeichen |
| M04 | alle URL-Felder absolut und https |
| M05 | keine Platzhalter-Hosts oder Platzhalter-Texte |
| M06 | kein `*` in URLs |
| M07 | `callback_urls` höchstens 10, keine Duplikate |
| M08 | `LANA_RUNTIME_GUARD`: keine Lana-Ziele in Laufzeit-URLs |
| M09 | `hook_attributes` schlüssig |
| M10 | keine Geheimnisse (nur JSON-Pfade werden gemeldet) |
| M11 | `public` false oder fehlt |
| M12 | `default_permissions` nur read oder write |
| M13 | `default_events` nur mit aktivem Webhook |
| M14 | `request_oauth_on_install` nicht zusammen mit `setup_url` |
| M15 | `setup_on_update` nur mit `setup_url` |
| M16 | keine unbekannten Wurzelschlüssel |

Grenze von M08: Das Skript erkennt Lana-Ziele an den Domainnamen. Direkte IP-Adressen von Carpuncle-Servern kennt es nicht; solche Ziele im Formularblatt von Hand ausschliessen.
