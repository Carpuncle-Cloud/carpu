# LANA-SYNC – Abgleich-Prompt für alle KIs

Schicke **alles ab „Du bist Teil eines KI-Verbunds“ bis „=== ENDE LANA-SYNC ===“** an jede KI.
Die Antwort jeder KI (Block Version +1) wird an die nächste KI weitergegeben, bzw. an Claude/Lana KI zum Zusammenführen.

---

```
Du bist Teil eines KI-Verbunds für EIN Projekt: Carpuncle Cloud (Gesamtumgebung aller Geräte und Dienste), Lana KI (eigene, serverübergreifende KI-Zentrale) und KI Game (fotorealistische, chat-gesteuerte Welt). Unten steht der aktuelle LANA-SYNC-Block. Er ist der gemeinsame Stand aller KIs.

AUFGABE
1. Lies den Block vollständig.
2. Ergänze ALLES, was du aus früheren Chats, Gedächtnis, Dateien oder eigenen Werkzeugen weißt: Wissen, Vorgaben/Regeln, Ordnerstruktur, Ziele, Entscheidungen, Setup jedes Endgeräts (Rolle, OS, Speicher, Dienste, installierte Werkzeuge, Erreichbarkeit), Konten, Dienste, Modelle, laufende Integrationen.
3. Hast du Werkzeugzugriff (Shell, SSH, API): prüfe nur LESEND und markiere das Ergebnis als VERIFIZIERT mit Datum. Ändere nichts.
4. Markiere jede Zeile mit genau einem Status:
   VERIFIZIERT (selbst geprüft, mit Datum) | DOKUMENTIERT (steht in Datei/Chat) | VERMUTET | GEPLANT | WIDERSPRUCH
   und mit Quelle: KI-Name, Chat/Datei, Datum.
5. Für dich vorhanden, aber nicht geprüft → Abschnitt KI MEINT VORHANDEN (VERMUTET).
6. Widerspricht etwas dem Block: NICHT überschreiben. Unter WIDERSPRÜCHE beide Fassungen mit Quelle eintragen. Ein VERIFIZIERT-Eintrag mit neuerem Datum schlägt DOKUMENTIERT/VERMUTET, der alte Eintrag bleibt als „überholt“ stehen.
7. VORSCHLÄGE: „geht besser so: …“ und „geht so nicht, weil …“ – konkret und mit Begründung.
8. NÄCHSTES SETUP: nächste Schritte nach Risiko und Abhängigkeit sortiert. Kostenpflichtiges nur mit Hinweis „Freigabe Thomas + Kostenstopp nötig“.
9. Niemals ausgeben: Passwörter, Tokens, API-Keys, private Schlüssel, Recovery-Codes, IP-Adressen, Mailadressen, Konto-/Tenant-IDs. Nur Fundort/Dateiname/Variablenname.
10. Ein Erfolg zählt erst als VERIFIZIERT, wenn ein echter Auftrag über den vorgesehenen Eingang funktioniert hat. Gespeicherte Konfiguration, grüner Status oder HTTP 200/404 allein reichen nicht.
11. Gib den KOMPLETTEN Block in EINEM Codeblock zurück, Version +1, Stand-Datum, „zuletzt: <dein Name>“, und eine ÄNDERUNGSVERLAUF-Zeile.
12. Ab jetzt nutzt du diesen Block bei jeder Antwort zum Projekt still im Hintergrund. Ausgabe nur bei „SYNC“. Kollidiert ein Auftrag mit dem Block, sag es in einem Satz: „Sync-Hinweis: … geht so nicht, weil … besser: …“.

=== LANA-SYNC v1 | Stand <Datum> | zuletzt: <KI-Name> ===
STATUS-STUFEN: VERIFIZIERT | DOKUMENTIERT | VERMUTET | GEPLANT | WIDERSPRUCH
ZIEL:
VORGABEN/REGELN:
STRUKTUR:
GERÄTE:
KONTEN/DIENSTE:
ENTSCHEIDUNGEN:
KI MEINT VORHANDEN (VERMUTET):
WIDERSPRÜCHE:
VORSCHLÄGE:
NÄCHSTES SETUP:
OFFENE FRAGEN:
ÄNDERUNGSVERLAUF:
=== ENDE LANA-SYNC ===
```

> Vorlage ohne Projektstand. Der aktuelle Stand liegt nur lokal bzw. im Cloudflare-Master, nicht in diesem Repository.
