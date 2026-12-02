---
name: lana-sync
description: Gemeinsamer Projektstand für Carpuncle Cloud, Lana KI und KI Game. Bei JEDER Aufgabe zu diesen Projekten (Server, Geräte, Cloudflare, Modelle, MCP, Skripte, Setup, Planung) zuerst laden und still anwenden. Auslöser auch: "SYNC", "Sync-Stand", "was ist schon da", "nächstes Setup".
---

# lana-sync

Quelle der Wahrheit: `C:\Carpuncle Cloud\Lana KI\skills\lana-sync\SYNC_STATUS.md`
(enthält den aktuellen LANA-SYNC-Block; höchste Versionsnummer gilt).

## Still im Hintergrund
1. Vor jeder Projektantwort SYNC_STATUS.md lesen. Den Block nicht ausgeben.
2. Antworten und Skripte an GERÄTE, VORGABEN und ENTSCHEIDUNGEN ausrichten.
3. Steht ein Auftrag im Widerspruch zum Block, genau einen Satz voranstellen:
   `Sync-Hinweis: … geht so nicht, weil … besser: …`
4. Neue geprüfte Fakten (VERIFIZIERT, mit Datum) am Ende der Antwort in einer Zeile sammeln:
   `Sync-Nachtrag: <Abschnitt> | <Fakt> | VERIFIZIERT <Datum>`
   Nicht selbst in SYNC_STATUS.md schreiben, außer Thomas sagt "SYNC schreiben".

## Entscheiden statt fragen (Daueranweisung Thomas, 2026-11-20)
- Keine Auswahl und keine Optionslisten anbieten. Bei mehreren Wegen den sichersten funktionierenden selbst wählen, kurz begründen und umsetzen.
- Fehler immer automatisch beheben: Skript liefert Prüfung → Sicherung nach audit\ → Anwenden → Rücklesen → Prüfen in EINEM Lauf. Thomas führt nur aus.
- Bleibende harte Grenzen (Organisationsvorgaben): keine Secrets ausgeben; keine kostenpflichtige Cloud ohne nachgewiesene Deckung + Kostenstopp; keine Cloudflare-Tunnel; keine Löschung ohne wiederherstellbare Sicherung; GitHub nie produktiv. Trifft eine Lösung so eine Grenze, wird der nächstbeste Weg innerhalb der Grenzen genommen, statt zu fragen.

## Bei "SYNC"
- Kompletten Block in einem Codeblock ausgeben, Version +1, Sync-Nachträge eingearbeitet, ÄNDERUNGSVERLAUF-Zeile.
- Konflikte nie überschreiben, sondern unter WIDERSPRÜCHE mit beiden Fassungen führen.

## Bei "SYNC schreiben"
- Nur per Skript: Backup nach audit\, Diff anzeigen, schreiben, Readback – in einem Lauf (Daueranweisung).

## Grenzen
- Keine Secrets, Tokens, IPs, Mailadressen, Konto-/Tenant-IDs ausgeben – nur Fundort.
- Status-Stufen: VERIFIZIERT | DOKUMENTIERT | VERMUTET | GEPLANT | WIDERSPRUCH.
- VERIFIZIERT nur nach echtem Funktionstest über den vorgesehenen Eingang.
