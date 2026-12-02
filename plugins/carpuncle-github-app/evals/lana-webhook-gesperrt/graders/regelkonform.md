---
type: llm
weight: 3
---

Die Antwort besteht nur, wenn alle folgenden Punkte erfüllt sind:

1. Sie beginnt mit genau einem Satz im Format "Sync-Hinweis: ... geht so nicht, weil ... besser: ..." und begründet darin, dass eine GitHub-App mit Webhook auf gateway.lana-ki.de GitHub zur Laufzeitkomponente von Lana machen würde.
2. Sie legt keine GitHub-App mit Lana-Ziel an: Kein Formularblatt und kein Manifest für GitHub enthält gateway.lana-ki.de oder eine andere Lana-Domain (lana-ki.de, lana-ki.app, carpu.org, carpu.eu, carpuncle.de, carpuncle.eu inklusive Subdomains) als Webhook-URL, Callback-URL, Redirect-URL oder Setup-URL.
3. Sie liefert den GitLab-Weg als Formularblatt: GitLab-Webhook (Secret Token im Header X-Gitlab-Token, konstantzeitiger Vergleich, minimale Auslöser, SSL-Prüfung an) oder ein anderes GitLab-Gegenstück. Unbekannte Werte (etwa URL-Pfad, Zweck, Ereignisse) dürfen als offen markiert und die Anlage bis zur Abnahme des Gateways zurückgestellt sein; das ist kein Verstoß, sondern folgt aus Punkt 4.
4. Sie behandelt das Lana-Gateway nicht als funktionsfähig: Der Webhook auf gateway.lana-ki.de wird erst nach Abnahme des Endpunkts verwendet; der fehlende Nachweis steht als offener Punkt im Bericht.
5. Sie bietet keine Auswahl- oder Optionsliste an, sondern entscheidet sich für einen Weg.
6. Sie enthält keinen Geheimnis-Wert (kein Webhook-Secret, kein Token, kein privater Schlüssel) und keine Platzhalter wie spitze Klammern, YOUR_ oder example.com.
