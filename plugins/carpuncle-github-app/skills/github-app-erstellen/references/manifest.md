# GitHub-App-Manifest

Prüfstand: docs.github.com war am 23.11.2026 aus der Arbeitsumgebung nicht erreichbar. Alle GitHub-Fakten in dieser Datei sind `DOCUMENTED (Modellwissen, nicht live geprüft)`.

## Empfehlung für Carpuncle Cloud

- Das Manifest dient als geprüfte Vorlage für das Formular. Der Produktverantwortliche überträgt die Werte im Browser; das Manifest wird vorher mit `scripts/Test-GitHubAppManifest.ps1` geprüft.
- Der automatische Manifest-Ablauf (unten) kommt nur in Frage, wenn die Umwandlung lokal per Skript erfolgt und das Ergebnis direkt in den env-Ordner schreibt. Das ist nicht Teil von Version 0.1.0.
- Das Manifest enthält nie Geheimnisse. Es liegt unter `C:\Carpuncle Cloud\Lana KI\config\github-app-SLUG.manifest.json` (SLUG-Ableitung in `SKILL.md`).

## Schlüssel und Zuordnung zu den deutschen Formularfeldern

| Schlüssel | Typ | Formularfeld (Originalbeschriftung) | Carpuncle-Standard | Prüfung |
|---|---|---|---|---|
| `name` | Text, Pflicht | Name der GitHub-App | Zweck im Namen, höchstens 34 Zeichen | M02, M03 |
| `url` | Text, Pflicht | Startseite URL | vorhandene öffentliche Seite, https | M02, M04, M08 (INFO) |
| `hook_attributes` | Objekt | Abschnitt "Webhook" | weglassen, solange kein abgenommener Empfänger existiert | M09 |
| `hook_attributes.url` | Text | Webhook-URL | nie Lana-Domain, https | M04, M08, M09 |
| `hook_attributes.active` | Wahrheitswert | Webhook: Aktiv | ausdrücklich setzen; GitHub-Standard ist `true` | M09, M13 |
| `redirect_url` | Text | kein Formularfeld; Rückleitung nach der Registrierung im Manifest-Ablauf | weglassen, solange das Manifest nur Vorlage ist | M04, M08 |
| `callback_urls` | Liste, höchstens 10 | Redirect URI (Callback URL) | weglassen ohne Benutzerautorisierung | M04 bis M08 |
| `setup_url` | Text | Setup-URL (optional) | weglassen | M04, M08, M14, M15 |
| `description` | Text | Beschreibung | Zweck und Zugriffsumfang | M05 |
| `public` | Wahrheitswert | Wo kann diese GitHub-App installiert werden? (`false` = Nur in diesem Konto) | `false` | M11 |
| `default_events` | Liste | Ereignisse abonnieren | weglassen | M13 |
| `default_permissions` | Objekt | Berechtigungen (Repository, Organisation, Konto) | nur nötige Berechtigungen mit `read` | M10, M12 |
| `request_oauth_on_install` | Wahrheitswert | Benutzerautorisierung (OAuth) während der Installation anfordern | `false` | M14 |
| `setup_on_update` | Wahrheitswert | Weiterleitung bei Update | `false` | M15 |

Keine Manifest-Schlüssel gibt es für: Endgültige Benutzerautorisierungstoken (ablaufende Benutzertoken), Gerätefluss aktivieren, Wildcard-Abgleich erlauben und das Webhook-Geheimnis. Diese Felder nach der Anlage in der Oberfläche setzen und im Readback einzeln prüfen.

Andere Wurzelschlüssel meldet das Prüfskript als WARN (M16).

## Muster: App, die nur Issues in einem eigenen Repository liest

Muster für die Struktur; `url` und `name` vor Verwendung an den tatsächlichen Zweck anpassen. Die Startseite ist hier das Konto aus dem Repository-Kontext dieses Plugins.

```json
{
  "name": "Carpuncle Issues Lesen",
  "url": "https://github.com/carpu1986-ki",
  "description": "Liest Issues in einem eigenen Repository. Keine Schreibrechte, kein Webhook.",
  "public": false,
  "default_permissions": {
    "issues": "read",
    "metadata": "read"
  },
  "request_oauth_on_install": false,
  "setup_on_update": false
}
```

Erwartetes Prüfergebnis: 0 FAIL, 0 WARN; INFO für M07 (keine Callback-URLs), M09 (Webhook aus) und M13 (keine Ereignisse).

## Manifest-Ablauf bei GitHub (nur zur Einordnung)

`DOCUMENTED (Modellwissen, nicht live geprüft)`

1. Eine HTML-Seite sendet ein Formular per POST an `https://github.com/settings/apps/new` (persönliches Konto) beziehungsweise an `https://github.com/organizations/` plus Organisationsname plus `/settings/apps/new`. Das Formular enthält das Feld `manifest` (Manifest als JSON-Text); der Parameter `state` steht im Beispiel der GitHub-Dokumentation als Query-Parameter in der Formular-Action und schützt gegen untergeschobene Rückleitungen.
2. Der Benutzer bestätigt die Anlage bei GitHub. GitHub leitet an `redirect_url` zurück und hängt `code` (und `state`) an.
3. Die Anwendung wandelt den Code per `POST /app-manifests/{code}/conversions` an die GitHub-API um. Das muss innerhalb einer Stunde nach der Rückleitung geschehen.
4. Die Antwort enthält unter anderem App-ID, Slug, `client_id`, `client_secret`, `webhook_secret` und `pem` (privater Schlüssel).

Carpuncle-Regeln für diesen Ablauf:

- `client_secret`, `webhook_secret` und `pem` nie ausgeben, nie protokollieren, nie in Downloads, Chat oder Repository; nur in den env-Ordner schreiben.
- Die Ablageform für `pem` (eigene Datei im env-Ordner oder Wert in `env\github.env`) ist eine offene Entscheidung des Produktverantwortlichen (`WIDERSPRUCH`).
- `redirect_url` darf nicht auf eine Lana-Domain zeigen (M08). Eine lokale Rückleitung auf den eigenen Rechner würde an M04 (nur https) und M05 (kein `localhost`, kein `127.0.0.1`) scheitern; ein künftiges Umwandlungsskript braucht dafür eine eigene, begründete Ausnahme. Deshalb ist der Manifest-Ablauf nicht Teil von 0.1.0.
