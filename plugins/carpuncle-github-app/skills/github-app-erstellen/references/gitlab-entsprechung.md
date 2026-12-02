# GitLab-Entsprechung für Lana-Integrationen

Lana-Integrationen laufen über GitLab, nicht über GitHub-Apps. Diese Datei nennt die GitLab-Gegenstücke zu den Bausteinen einer GitHub-App.

Prüfstand: GitLab-Angaben sind `DOCUMENTED (Modellwissen, nicht live geprüft)`. Beschriftungen und Verfügbarkeit hängen von GitLab-Version und Tarif ab; vor der Anlage in der eigenen GitLab-Oberfläche abgleichen.

## Rahmen

- Stand 30.11.2026: Der GitLab-Connector der Erstellungsumgebung war nicht autorisiert (Anmeldung erforderlich). Vor Verwendung erneut prüfen; als verbunden gilt er erst nach erfolgreicher Initialisierung und Werkzeugabfrage. Bis dahin erfolgt die Anlage durch den Produktverantwortlichen in der GitLab-Oberfläche; Claude liefert das Formularblatt und prüft danach per Readback (Feld für Feld, PASS, FAIL oder NOT_RUN).
- Zugangsdaten nur in `C:\Carpuncle Cloud\Lana KI\env\gitlab.env`; Werte nie ausgeben.
- Keine kostenpflichtige GitLab-Stufe ohne nachgewiesene Deckung und wirksamen Kostenstopp.

## Gegenüberstellung

| GitHub-App-Baustein | GitLab-Gegenstück |
|---|---|
| Benutzerautorisierung, Redirect URI | OAuth-Anwendung (Applications) |
| Webhook mit Geheimnis | Projekt- oder Gruppen-Webhook mit Secret Token |
| Installationstoken mit Berechtigungen | Projekt- oder Gruppen-Zugriffstoken mit Rolle und Scopes |

## OAuth-Anwendung

Ort: Benutzereinstellungen > Applications, für Gruppen Gruppeneinstellungen > Applications, instanzweit im Admin-Bereich.

| Feld | Sicherer Standard | Begründung |
|---|---|---|
| Name | Zweck im Namen, keine Personennamen | erscheint im Zustimmungsdialog |
| Redirect URI | eine URI je Zeile, nur https, nur bekannte Ziele | jede zusätzliche URI erweitert die Angriffsfläche |
| Trusted | aus (nur instanzweit angeboten) | Benutzer sehen den Zustimmungsdialog |
| Confidential | an | Client-Secret bleibt auf dem Server |
| Scopes | minimal, zum Beispiel `read_user` oder `openid`; nicht `api` | `api` gewährt vollen Lese- und Schreibzugriff |

Application ID und Secret erst erzeugen lassen, wenn ein konkreter Verbraucher existiert; dann nur in `env\gitlab.env` ablegen.

## Webhook

Ort: Projekt > Settings > Webhooks (Gruppen-Webhooks je nach Tarif).

| Feld | Sicherer Standard | Begründung |
|---|---|---|
| URL | abgenommener Empfänger, https | siehe Lana-Webhook-Ziel unten |
| Secret token | 32 Zufallsbytes als Hex, nur in `env\gitlab.env` | GitLab sendet den Wert im Header `X-Gitlab-Token` |
| Trigger | nur die Ereignisse, die der Zweck braucht | weniger Ereignisse, weniger Daten im Umlauf |
| SSL verification | an | verhindert Lieferung an Empfänger mit ungültigem Zertifikat |

- GitLab signiert nicht wie GitHub per HMAC, sondern sendet das Secret Token im Klartext-Header `X-Gitlab-Token`. Der Empfänger vergleicht den Header konstantzeitig mit dem hinterlegten Wert (in Cloudflare Workers etwa mit `crypto.subtle.timingSafeEqual` auf gleich langen Byte-Folgen) und lehnt jede Abweichung mit 401 ab.
- Ein Webhook gilt erst als funktionsfähig, wenn ein echtes Ereignis über den vorgesehenen Eingang verarbeitet wurde. HTTP 200 beim Testversand ist kein Nachweis.

## Projekt- und Gruppen-Zugriffstoken

Ort: Projekt > Settings > Access tokens beziehungsweise Gruppe > Settings > Access tokens.

| Feld | Sicherer Standard | Begründung |
|---|---|---|
| Token name | Zweck im Namen | Zuordnung bei Rotation |
| Expiration date | immer setzen, so kurz wie praktikabel | begrenzt den Schaden bei Abfluss |
| Role | niedrigste Rolle, die für den Zweck reicht | kein Maintainer oder Owner ohne Begründung |
| Scopes | minimal, zum Beispiel `read_api` oder `read_repository` statt `api` | Lesezugriff reicht für die meisten Integrationen |

- Verfügbarkeit: Auf GitLab.com setzen Projekt- und Gruppen-Zugriffstoken je nach Stand einen kostenpflichtigen Tarif voraus. Vor der Planung prüfen; ohne Deckung und Kostenstopp keinen Tarifwechsel einplanen.
- Ablage nur in `env\gitlab.env`; Ablaufdatum im Bericht nennen, den Wert nie.

## Lana-Webhook-Ziel

- Laut Plugin `carpuncle-lana` sollen eingehende Webhooks gebündelt unter dem Pfad `/webhook/` des Gateways `gateway.lana-ki.de` laufen, gefolgt vom Namen des liefernden Dienstes. Ein Pfad für GitLab ist dort nicht festgelegt: im Formularblatt die URL als `offen` führen und nicht mit einem erfundenen oder geklammerten Pfad ausschreiben.
- Dieses Ziel nur verwenden, wenn der Endpunkt abgenommen ist. Stand 01.12.2026 (Bericht anderer Sitzungen, hier nicht selbst gemessen, DOCUMENTED): Das Gateway läuft live, `/health` liefert 200, `/mcp` ohne Token 401; der einzige Webhook-Eingang ist `/webhooks/cloudflare`. Ein GitLab-Eingang existiert nicht. Die Pfadangabe `/webhook/` aus `carpuncle-lana` ist überholt.
- Bis zur Abnahme: GitLab-Webhook im Formularblatt als "noch nicht anlegen" führen, Ursache und Abnahmekriterium als offenen Punkt nennen.
- Offener Punkt: Die Anbieterliste des Gateways in `carpuncle-lana` enthält `gitlab` nicht. Der Pfad für GitLab-Lieferungen ist festzulegen, bevor ein GitLab-Webhook auf das Gateway zeigt.
- `WIDERSPRUCH`: Dieselbe Anbieterliste führt `github`. Nach der festen Entscheidung (GitHub nie Laufzeitkomponente von Lana) ist ein GitHub-Webhook auf das Gateway unzulässig; das Prüfskript sperrt ihn (M08). Klärung durch den Produktverantwortlichen.
