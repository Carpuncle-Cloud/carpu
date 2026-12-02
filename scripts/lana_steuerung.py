#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Lana KI Steuerung: Drift-Audit (R0) und gesperrtes Merken der Arbeitsregeln (R2).

Auftrags-ID: A-20261124-STEUERUNG
Aufruf ueber scripts\\Invoke-LanaSteuerung.ps1 (PowerShell 7) oder direkt:
  python -B lana_steuerung.py audit  --root "C:\\Carpuncle Cloud\\Lana KI" --python "...\\python.exe"
  python -B lana_steuerung.py merken --root "C:\\Carpuncle Cloud\\Lana KI" --python "...\\python.exe" [--freigabe]

audit : liest Master-State, abgeleitete Dateien, Claims, Schreibwege und Projektstamm und
        analysiert beide Schreibwerkzeuge statisch (ohne sie auszufuehren). Mit --mit-sync-read
        zusaetzlich den dokumentierten Lesebefehl 'lana_master_sync.py read'.
        Schreibt nur einen neuen Pruefbericht nach audit\\steuerung-<zeit>\\ (R1).
merken: schreibt die Arbeitsregeln vom 24.11.2026 ueber scripts\\lana_master_sync.py in
        config\\lana-master-state.json. Laeuft nur, wenn das Audit nichts blockiert:
        Audit -> DryRun -> Diff -> Freigabe -> Sicherung -> Apply -> Readback -> Verify.
        Bei MASTER_CONFLICT, STALE_REVISION, Hash-Abweichung, offener Transaktion oder
        konkurrierenden Schreibwegen wird nichts geschrieben und nichts repariert.

Keine Secret-Werte: env und .ssh werden nicht betreten, Ausgaben werden redigiert.
"""
from __future__ import annotations

import argparse
import datetime as dt
import hashlib
import json
import os
import platform
import re
import shutil
import subprocess
import sys
from pathlib import Path

AUFTRAG = "A-20261124-STEUERUNG"
SESSION = "Claude/session_01Pf8YRDeAYJtUEmW6CQBdLe"
QUELLE = "Nachricht von Thomas 24.11.2026, Chat " + SESSION
ZEITPUNKT = "2026-11-24T20:30:41+00:00"
DATUM = "2026-11-24"

DEFAULT_ROOT = r"C:\Carpuncle Cloud\Lana KI"
DEFAULT_PYTHON = r"C:\Carpuncle Cloud\Tools\Python312\python.exe"
SOLL_HOST = "carpuncle-pc"

MASTER_REL = Path("config") / "lana-master-state.json"
SYNC_REL = Path("scripts") / "lana_master_sync.py"
CANONICAL_REL = Path("config") / "memory" / "current.json"
UPDATE_CANONICAL_NAME = "Update-LanaCanonical.ps1"
VIEWS = ["MEMORY.md", "README.md", "Systemanweisungen.md", "Globale-Ablage.html"]
STEUERDATEIEN = [str(MASTER_REL), "Systemanweisungen.md", "AGENTS.md", "MEMORY.md",
                 "README.md", "Globale-Ablage.html"]
ROOT_DIRS = {".agents", ".ssh", "audit", "config", "env", "exports", "scripts", "skills"}
ROOT_FILES = {"AGENTS.md", "MEMORY.md", "README.md", "Systemanweisungen.md", "Globale-Ablage.html"}
CONFIG_NICHT_PATCH = {"lana-master-state.json", "lana-redaction-map.json", "lana-sync-nodes.json"}
PATCH_PREFIX = "patch-steuerung-"

KATEGORIEN = {"facts", "decisions", "requirements", "problems", "plans", "conflicts", "work", "sources"}
TOOL_TOKENS = ("MASTER_CONFLICT", "STALE_REVISION", "PENDING")
HEX64 = re.compile(r"^[0-9A-Fa-f]{64}$")
REV_RE = re.compile(r"Revision\s+(\d+)")
WRITER_RE = re.compile(r"gepflegt durch\s+([^\s<]+)")

# ---------------------------------------------------------------------------
# Inhalt fuer "merken": Vorgaben von Thomas vom 24.11.2026 und Befunde dieser Sitzung.
# ---------------------------------------------------------------------------
EINTRAEGE = [
    ("requirements", "R-ARBEITSWEISE-ROLLE", "USER_SPECIFIED",
     "KI arbeiten als technischer Entwicklungs- und Umsetzungsassistent fuer Thomas an Carpuncle Cloud, "
     "Lana KI und ki_game. Antworten auf Deutsch, direkt, technisch und praezise, Ergebnis zuerst; "
     "Tippfehler still korrigieren."),
    ("requirements", "R-CODE-STATT-DOKUMENTE", "USER_SPECIFIED",
     "Keine Dokumente erstellen, sondern Code, der das Setup automatisch programmiert und ausfuehrt."),
    ("requirements", "R-PFADE-ENV", "USER_SPECIFIED",
     "Projektbasis C:\\Carpuncle Cloud\\Lana KI, Tools C:\\Carpuncle Cloud\\Tools, SSH "
     "C:\\Carpuncle Cloud\\Lana KI\\.ssh, ENV C:\\Carpuncle Cloud\\Lana KI\\env. Fuer Lana KI "
     "ausschliesslich vorhandene ENV-Dateien aus diesem ENV-Verzeichnis verwenden, keine ENV-Dateien an "
     "anderen Orten anlegen. Secrets, Tokens, Kennwoerter, private Schluessel und vergleichbare Werte nie "
     "in Antworten, Chats, Memory, Logs oder Diagnoseausgaben wiedergeben; bei Pruefungen nur Namen, "
     "Existenz, Status und erforderliche Metadaten."),
    ("requirements", "R-QUELLEN-WAHRHEIT", "USER_SPECIFIED",
     "Offene Fragen zuerst selbst in Projektdokumenten, Chats, Memory, verbundenen Apps, Skills und "
     "Plugins klaeren und alle fuer die Aufgabe relevanten und zulaessigen Quellen nutzen. Neuere "
     "technische Readbacks haben Vorrang vor aelteren Berichten; dokumentierte Planung ist kein "
     "Ausfuehrungsnachweis. Statuswoerter: LIVE_VERIFIED, DOCUMENTED, USER_REPORTED, HISTORICAL, "
     "CONFLICT, NEEDS_TEST, BLOCKED, NOT_RUN, UNVERIFIED. Keine Aenderung, Verbindung, Installation "
     "oder Pruefung ohne technischen Nachweis als erfolgt behaupten."),
    ("requirements", "R-KANONISCHE-STEUERUNG", "USER_SPECIFIED",
     "Vor Aenderungen config\\lana-master-state.json, Systemanweisungen.md, AGENTS.md, MEMORY.md, "
     "README.md und Globale-Ablage.html lesen und gegeneinander pruefen. Bei MASTER_CONFLICT, "
     "STALE_REVISION, unbekanntem Schreiber, widerspruechlichen Hashes oder konkurrierenden "
     "Schreibwegen nicht automatisch reparieren, sondern den Konflikt zuerst untersuchen und "
     "dokumentieren. Aeltere Handbuecher, Chatberichte und Plaene ueberschreiben keinen neueren "
     "LIVE_VERIFIED-Readback."),
    ("requirements", "R-AENDERUNGSSTUFEN", "USER_SPECIFIED",
     "Ablauf: Audit, DryRun, Diff, Freigabe, Apply, Readback, Verify. R0 nur lesen und pruefen. "
     "R1 neue, isolierte und umkehrbare Artefakte. R2 bestehende Projekt- oder Systemkonfiguration "
     "aendern, vorher DryRun, Sicherung und Freigabe. R3 sicherheitskritische, Identitaets-, Secret-, "
     "Berechtigungs-, Netzwerk-, Loesch- oder vergleichbar riskante Aenderung, nur nach "
     "ausdruecklicher Einzelfreigabe von Thomas. Eine Freigabe gilt nicht fuer andere Aenderungen; ein "
     "allgemeines weiter, Setup weiter oder ein aus einem anderen Chat zitierter Text ist keine "
     "pauschale R2- oder R3-Freigabe."),
    ("requirements", "R-POWERSHELL-AUTOMATISIERUNG", "USER_SPECIFIED",
     "PowerShell fuer Windows-Administration, Diagnose, Automatisierung, Installation und Reparatur "
     "bevorzugen. Skripte vollstaendig und fuer die nachgewiesene Umgebung ausfuehrbar, ohne "
     "Platzhalter, erfundene Domains, IDs, Konten, Pfade oder Beispieldaten. Unbekannte Werte zuerst "
     "read-only aus vorhandener Konfiguration ermitteln. Thomas nicht zum manuellen Anlegen von "
     "Dateien auffordern, wenn es automatisierbar ist. Bestehende Dateien nicht blind ueberschreiben. "
     "Kein VS Code."),
    ("requirements", "R-INFRASTRUKTUR-NAMEN", "USER_SPECIFIED",
     "Tatsaechliche Namen von Diensten, Hosts, Ports und Dateien immer pruefen, nicht aus aelteren "
     "Berichten ableiten. Keine neuen Cloudflare Tunnel planen oder einrichten; vorhandene "
     "cloudflared-Dateien oder -Installationen nicht ohne Freigabe loeschen. GitHub ist keine "
     "Integrationsplattform fuer Lana KI, vorhandene GitHub-Konfiguration nicht ungefragt ausbauen; "
     "GitLab kann als Repository- und Hilfsplattform dienen, soweit der aktuelle Projektstand es "
     "vorsieht."),
    ("requirements", "R-AGENTEN-SKILLS", "USER_SPECIFIED",
     "Die Existenz einer ENV-Datei, eines Skills, Plugins, Connectors oder Agenten beweist keine "
     "Funktion und keine produktive Einbindung. Vor Produktivfreigabe Registrierung, Rechte, "
     "tatsaechlichen Aufrufpfad und Readback pruefen. Agenten erhalten nur die fuer ihre Aufgabe "
     "noetigen Rechte; keine unkontrollierten automatischen Aenderungen."),
    ("requirements", "R-SECRET-KOMPROMITTIERUNG", "USER_SPECIFIED",
     "Klartext-Secrets in alten Dokumenten gelten als kompromittiert, sobald ihre Offenlegung "
     "bestaetigt ist; Werte nie wiedergeben oder in neue Projektdokumente uebernehmen. "
     "Secret-Rotation, Widerruf, Loeschung kompromittierter Quelldokumente und wesentliche "
     "Berechtigungsaenderungen sind R3."),
    ("requirements", "R-PROJEKTZIEL-KANON", "USER_SPECIFIED",
     "Lana KI ist die zentrale KI- und Agentenplattform, Carpuncle Cloud stellt Infrastruktur und "
     "Integrationen bereit. ki_game ist ein getrennter Projektbereich und wird erst produktiv "
     "aufgebaut, wenn die dafuer erforderlichen Lana-Kernfunktionen nachgewiesen sind. Ziel ist ein "
     "konsistentes kanonisches Wissenssystem; verschiedene KI-Systeme duerfen keine unabhaengig "
     "konkurrierenden Wahrheiten, Projektordner, Steuerdateien oder Konfigurationen erzeugen."),
    ("conflicts", "C-STATUSWOERTER-20261124", "CONFLICT",
     "Die Statuswortliste vom 24.11.2026 (LIVE_VERIFIED, DOCUMENTED, USER_REPORTED, HISTORICAL, "
     "CONFLICT, NEEDS_TEST, BLOCKED, NOT_RUN, UNVERIFIED) weicht von Systemanweisungen Abschnitt 3 ab: "
     "dort zusaetzlich USER_SPECIFIED, USER_CONFIRMED, MISSING, SECRET_RISK und ROTATION_REQUIRED, "
     "ohne USER_REPORTED; die zulaessigen evidence-Werte des Zustands enthalten USER_REPORTED nicht. "
     "Offen: ersetzt die neue Liste die alte oder ergaenzt sie. Bis zur Entscheidung von Thomas "
     "schreiben Werkzeuge nur die vom Sync-Werkzeug zulaessigen evidence-Werte."),
    ("conflicts", "C-PIXEL-CLOUDFLARED-20261124", "CONFLICT",
     "Laut Konsolenausgabe von Thomas vom 24.11.2026 wurde auf dem Pixel 8 Pro (Termux) cloudflared "
     "2026.11.2 heruntergeladen und der Hintergrundstart des Skripts lana-pixel-cloudflare-loop.sh aufgerufen; "
     "der Name pixel.lana-ki.de loeste nicht auf. Das widerspricht der Vorgabe, keine Cloudflare "
     "Tunnel einzurichten. Ob ein Tunnel laeuft, ist nicht geprueft; nichts wurde beendet oder geloescht."),
    ("facts", "F-GATEWAY-401-20261124", "LIVE_VERIFIED",
     "gateway.lana-ki.de/mcp antwortet am 24.11.2026 gegen 20:26 UTC ueber Cloudflare auf MCP "
     "initialize mit HTTP 401 und error missing_token; gemessen aus einer Claude-Cloud-Sitzung, deren "
     "Proxy fuer diesen Host Zugangsdaten einsetzen soll. Der Endpunkt ist erreichbar, MCP ist nicht "
     "verbunden: initialize und tools/list nicht bestanden."),
    ("facts", "F-DESKTOP-COMMANDER-20261124", "LIVE_VERIFIED",
     "Desktop Commander fuehrte am 24.11.2026 gegen 20:25 UTC sechs Geraete, alle offline: "
     "carpuncle-m365, carpuncle-vps, Carpuncle-server, carpuncle-laptop (zwei Eintraege) und "
     "Carpuncle-Cloud. Ein Eintrag carpuncle-pc fehlt; zwei Namen weichen von der Kleinschreibung ab."),
]

REDACT = [
    (re.compile(r"(?i)(bearer\s+)[A-Za-z0-9._~+/=-]{12,}"), r"\1[REDACTED]"),
    (re.compile(r"(?i)\b((?:api[_-]?key|access[_-]?key|token|secret|passwor[dt]|passwd|client[_-]?secret|"
                r"authorization)\s*[=:]\s*)\S+"), r"\1[REDACTED]"),
    (re.compile(r"eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{5,}"), "[REDACTED_JWT]"),
    (re.compile(r"\b(?:sk|pk|rk|ghp|gho|ghs|github_pat|glpat|xox[abp])[-_][A-Za-z0-9_-]{16,}"), "[REDACTED]"),
]


def redact(text: str) -> str:
    for pattern, repl in REDACT:
        text = pattern.sub(repl, text)
    return text


def now_utc() -> dt.datetime:
    return dt.datetime.now(dt.timezone.utc)


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with open(path, "rb") as handle:
        for chunk in iter(lambda: handle.read(1 << 20), b""):
            digest.update(chunk)
    return digest.hexdigest().upper()


def mtime_iso(path: Path) -> str:
    return dt.datetime.fromtimestamp(path.stat().st_mtime, dt.timezone.utc).isoformat()


def read_text(path: Path) -> str:
    return path.read_text(encoding="utf-8-sig", errors="replace")


def walk(obj, path=()):
    if isinstance(obj, dict):
        for key, value in obj.items():
            sub = path + (str(key),)
            yield sub, value, obj
            yield from walk(value, sub)
    elif isinstance(obj, list):
        for index, value in enumerate(obj):
            sub = path + (str(index),)
            yield sub, value, obj
            yield from walk(value, sub)


def as_int(value):
    if isinstance(value, bool):
        return None
    if isinstance(value, int):
        return value
    if isinstance(value, str) and value.strip().isdigit():
        return int(value.strip())
    return None


def master_revision(master) -> tuple:
    hits = []
    for path, value, _ in walk(master):
        if path[-1].lower() == "revision" and as_int(value) is not None and len(path) <= 3:
            hits.append((len(path), "/".join(path), as_int(value)))
    if not hits:
        return None, None
    hits.sort()
    return hits[0][2], hits[0][1]


def master_writer(master):
    names = {"updated_by", "actor", "maintainer", "writer", "last_actor", "last_writer", "gepflegt_durch"}
    for path, value, _ in walk(master):
        if len(path) <= 2 and path[-1].lower() in names and isinstance(value, (str, dict)):
            return "/".join(path), value if isinstance(value, str) else json.dumps(value, ensure_ascii=False)
    return None, None


def entry_index(master) -> dict:
    index = {}
    for path, value, _ in walk(master):
        if isinstance(value, dict) and isinstance(value.get("id"), str):
            category = next((p for p in reversed(path) if p in KATEGORIEN), None)
            index.setdefault(value["id"], {"path": "/".join(path), "category": category,
                                           "text": value.get("text"), "entry": value})
    return index


def run_cmd(cmd, cwd: Path, timeout=300):
    env = dict(os.environ)
    env["PYTHONIOENCODING"] = "utf-8"
    env["PYTHONDONTWRITEBYTECODE"] = "1"
    try:
        proc = subprocess.run(cmd, cwd=str(cwd), capture_output=True, timeout=timeout, env=env)
    except subprocess.TimeoutExpired:
        return 124, "TIMEOUT nach %s s" % timeout
    except OSError as exc:
        return 127, "Start fehlgeschlagen: %s" % exc
    out = proc.stdout.decode("utf-8", "replace") + "\n" + proc.stderr.decode("utf-8", "replace")
    return proc.returncode, out


def tokens_in(text: str) -> list:
    return [token for token in TOOL_TOKENS if token in text]


ZIELDATEIEN = ["lana-master-state.json", "MEMORY.md", "README.md", "Systemanweisungen.md",
               "Globale-Ablage.html", "AGENTS.md", "current.json"]
SCHREIB_RE = re.compile(r"\b(?:Set-Content|Add-Content|Out-File|New-Item|Copy-Item|Move-Item|WriteAllText|"
                        r"WriteAllLines|write_text|write_bytes|json\.dump|os\.replace|shutil\.move|shutil\.copy2?)\b"
                        r"|open\([^)]*['\"][wa]b?\+?['\"]")
KONFLIKT_RE = re.compile(r"\bMASTER_CONFLICT\b")
REVISION_RE = re.compile(r"\bSTALE_REVISION\b|expected[_-]?revision", re.I)
DRYRUN_RE = re.compile(r"\b(?:dry[_-]?run|WhatIf|ShouldProcess|--apply)\b", re.I)
KOMMENTAR_RE = re.compile(r"^\s*(?:#|//|<#|\"\"\"|''')")


def schreibweg_analyse(pfad: Path) -> dict:
    """Statische Analyse ohne Ausfuehrung. Liefert nur Zeilennummern und Dateinamen, keinen Quelltext."""
    zeilen = read_text(pfad).splitlines()
    variablen = {}
    for zeile in zeilen:
        treffer = re.match(r"^\s*\$?([A-Za-z_][A-Za-z0-9_]*)\s*=", zeile)
        if treffer:
            for name in ZIELDATEIEN:
                if name.lower() in zeile.lower():
                    variablen.setdefault(treffer.group(1).lower(), set()).add(name)
    schreib, konflikt, revision, dry, ziele = [], [], [], [], {}
    for nummer, zeile in enumerate(zeilen, 1):
        if KOMMENTAR_RE.match(zeile):
            continue
        if KONFLIKT_RE.search(zeile):
            konflikt.append(nummer)
        if REVISION_RE.search(zeile):
            revision.append(nummer)
        if DRYRUN_RE.search(zeile):
            dry.append(nummer)
        if SCHREIB_RE.search(zeile):
            schreib.append(nummer)
            gefunden = {n for n in ZIELDATEIEN if n.lower() in zeile.lower()}
            for wort in re.findall(r"\$?([A-Za-z_][A-Za-z0-9_]*)", zeile):
                gefunden |= variablen.get(wort.lower(), set())
            ziele[nummer] = sorted(gefunden) or ["unbekannt"]
    erste_schreib = schreib[0] if schreib else None
    erste_pruefung = konflikt[0] if konflikt else None
    return {
        "datei": pfad.name, "zeilen": len(zeilen), "sha256": sha256(pfad), "geaendert_utc": mtime_iso(pfad),
        "schreibzeilen": schreib, "schreibziele": sorted({z for v in ziele.values() for z in v}),
        "schreibziele_je_zeile": ziele, "konfliktpruefung_zeilen": konflikt, "revisionsschutz_zeilen": revision,
        "dryrun_zeilen": dry,
        "konfliktpruefung_vor_erstem_schreiben": (erste_pruefung is not None and erste_schreib is not None
                                                  and erste_pruefung < erste_schreib),
    }


class Bericht:
    def __init__(self, root: Path, modus: str):
        self.root = root
        self.modus = modus
        basis = now_utc().strftime("%Y%m%d-%H%M%S")
        self.stamp, nummer = basis, 1
        while (root / "audit" / ("steuerung-%s-%s" % (modus, self.stamp))).exists() or any(
                (root / "config").glob(PATCH_PREFIX + self.stamp + "*")):
            nummer += 1
            self.stamp = "%s-%d" % (basis, nummer)
        self.dir = root / "audit" / ("steuerung-%s-%s" % (modus, self.stamp))
        self.befunde = []
        self.daten = {"auftrag": AUFTRAG, "modus": modus, "start_utc": now_utc().isoformat(),
                      "host": None, "dateien": {}, "befunde": self.befunde}

    def befund(self, code, status, detail, blockiert=False):
        self.befunde.append({"code": code, "status": status, "blockiert_schreiben": blockiert,
                             "detail": detail})
        print("  [%s] %s: %s%s" % (status, code, detail, "  (blockiert Schreiben)" if blockiert else ""))

    def blocker(self):
        return [b for b in self.befunde if b["blockiert_schreiben"]]

    def ablegen(self, name: str, text: str):
        self.dir.mkdir(parents=True, exist_ok=True)
        (self.dir / name).write_text(redact(text), encoding="utf-8")

    def speichern(self, status: str):
        self.daten["ende_utc"] = now_utc().isoformat()
        self.daten["status"] = status
        self.dir.mkdir(parents=True, exist_ok=True)
        (self.dir / "bericht.json").write_text(redact(json.dumps(self.daten, ensure_ascii=False, indent=2)),
                                               encoding="utf-8")
        return self.dir / "bericht.json"


def audit(root: Path, python: Path, bericht: Bericht, tool_lesen: bool = False) -> dict:
    print("== Audit (R0) %s" % root)
    host = os.environ.get("COMPUTERNAME") or platform.node()
    bericht.daten["host"] = host
    if host.lower() != SOLL_HOST:
        bericht.befund("HOST", "CONFLICT", "Rechnername %s, Soll %s; Schreiben nur auf %s" % (host, SOLL_HOST, SOLL_HOST),
                       blockiert=True)
    else:
        bericht.befund("HOST", "LIVE_VERIFIED", "Rechnername %s" % host)

    if not root.is_dir():
        bericht.befund("PROJEKTSTAMM", "BLOCKED", "%s fehlt" % root, blockiert=True)
        return {}

    dateien = {}
    for rel in STEUERDATEIEN:
        path = root / rel
        if path.is_file():
            dateien[rel] = {"sha256": sha256(path), "geaendert_utc": mtime_iso(path),
                            "bytes": path.stat().st_size}
        else:
            dateien[rel] = None
            bericht.befund("DATEI_FEHLT", "BLOCKED", rel, blockiert=True)
    bericht.daten["dateien"] = dateien
    for rel, info in dateien.items():
        if info:
            print("  %-32s %s  %s  %d Bytes" % (rel, info["geaendert_utc"][:19], info["sha256"][:16], info["bytes"]))

    master = None
    if dateien.get(str(MASTER_REL)):
        try:
            master = json.loads(read_text(root / MASTER_REL))
        except ValueError as exc:
            bericht.befund("MASTER_JSON", "BLOCKED", "kein gueltiges JSON (%s)" % exc.__class__.__name__,
                           blockiert=True)
    if master is None:
        return {"master": None, "dateien": dateien}

    revision, rev_pfad = master_revision(master)
    if revision is None:
        bericht.befund("MASTER_REVISION", "BLOCKED", "kein Revisionsfeld gefunden", blockiert=True)
    else:
        bericht.befund("MASTER_REVISION", "LIVE_VERIFIED", "%d (Feld %s)" % (revision, rev_pfad))
    wpfad, writer = master_writer(master)
    if writer:
        bericht.befund("MASTER_SCHREIBER", "LIVE_VERIFIED", "%s = %s" % (wpfad, writer))
    else:
        bericht.befund("MASTER_SCHREIBER", "NEEDS_TEST", "kein Schreiberfeld gefunden")
    bericht.daten["master_revision"] = revision

    hex_werte = {}
    for path, value, parent in walk(master):
        if isinstance(value, str) and HEX64.match(value):
            hex_werte.setdefault(value.upper(), []).append(("/".join(path).lower(), parent))
    master_mtime = (root / MASTER_REL).stat().st_mtime

    for name in VIEWS + ["AGENTS.md"]:
        info = dateien.get(name)
        if not info:
            continue
        text = read_text(root / name)
        rev = REV_RE.search(text)
        wri = WRITER_RE.search(text)
        if name in VIEWS:
            if rev is None:
                bericht.befund("REVISION_" + name, "CONFLICT", "keine Revisionszeile", blockiert=True)
            elif revision is not None and int(rev.group(1)) != revision:
                bericht.befund("REVISION_" + name, "CONFLICT", "Revision %s, Master %s%s" % (
                    rev.group(1), revision, (", gepflegt durch " + wri.group(1)) if wri else ""), blockiert=True)
            else:
                bericht.befund("REVISION_" + name, "LIVE_VERIFIED", "Revision %s" % rev.group(1))
            if (root / name).stat().st_mtime > master_mtime + 5:
                bericht.befund("NACH_MASTER_GEAENDERT_" + name, "CONFLICT",
                               "geaendert %s, Master %s" % (info["geaendert_utc"][:19], mtime_iso(root / MASTER_REL)[:19]),
                               blockiert=True)
        ist = info["sha256"]
        if ist in hex_werte:
            bericht.befund("HASH_" + name, "LIVE_VERIFIED", "Ist-Hash steht im Master")
            continue
        soll = []
        for wert, fundstellen in hex_werte.items():
            for pfad, parent in fundstellen:
                geschwister = parent.values() if isinstance(parent, dict) else []
                treffer = name.lower() in pfad or any(
                    isinstance(v, str) and (v.lower() == name.lower() or v.lower().endswith(("/" + name).lower())
                                            or v.lower().endswith(("\\" + name).lower()))
                    for v in geschwister)
                if treffer:
                    soll.append(wert)
        if soll:
            bericht.befund("HASH_" + name, "CONFLICT", "Ist %s, Soll %s" % (ist[:16], soll[0][:16]),
                           blockiert=name in VIEWS)
        else:
            bericht.befund("HASH_" + name, "NEEDS_TEST", "kein Soll-Hash im Master gefunden")

    for path, value, _ in walk(master):
        if len(path) <= 2 and re.search(r"(pending|transaction|transaktion|lock|sperre)", path[-1], re.I):
            aktiv = bool(value)
            bericht.befund("TRANSAKTION", "BLOCKED" if aktiv else "LIVE_VERIFIED",
                           "%s ist %s" % ("/".join(path), "gesetzt" if aktiv else "leer"), blockiert=aktiv)
    for lock in sorted((root / "config").glob("*.lock")):
        bericht.befund("SPERRDATEI", "BLOCKED", str(lock.relative_to(root)), blockiert=True)

    index = entry_index(master)
    erledigt = {"released", "closed", "done", "resolved", "freigegeben", "erledigt"}
    claims = []
    for eid, info in index.items():
        if info["category"] != "work":
            continue
        entry = info["entry"]
        status = str(entry.get("status") or entry.get("state") or "").lower()
        if status in erledigt:
            continue
        owner = entry.get("owner") or entry.get("actor") or entry.get("claimed_by")
        stand = entry.get("updated_at") or entry.get("claimed_at")
        claims.append({"id": eid, "owner": owner, "stand": stand, "status": status or None})
        betrifft = any(n.lower() in json.dumps(entry, ensure_ascii=False).lower()
                       for n in ["lana-master-state", "MEMORY.md", "Systemanweisungen.md", "README.md"])
        bericht.befund("CLAIM", "CONFLICT" if betrifft else "NEEDS_TEST",
                       "%s, Eigentuemer %s, Stand %s%s" % (eid, owner, stand,
                                                           ", betrifft Steuerdateien" if betrifft else ""),
                       blockiert=betrifft)
    bericht.daten["claims"] = claims

    wege = []
    if (root / SYNC_REL).is_file():
        wege.append(str(SYNC_REL))
    for fund in sorted(root.glob("scripts/**/" + UPDATE_CANONICAL_NAME)) + sorted(root.glob(UPDATE_CANONICAL_NAME)):
        wege.append(str(fund.relative_to(root)))
    if (root / CANONICAL_REL).is_file():
        wege.append(str(CANONICAL_REL))
    bericht.daten["schreibwege"] = wege
    analysen = {}
    for weg in wege:
        pfad = root / weg
        if pfad.suffix.lower() not in (".py", ".ps1", ".psm1"):
            continue
        info = schreibweg_analyse(pfad)
        analysen[weg] = info
        bericht.befund("SCHREIBWEG_ANALYSE", "NEEDS_TEST",
                       "%s: Schreibziele %s; Schreibzeilen %s; MASTER_CONFLICT-Pruefung %s; "
                       "Revisionsschutz %s; DryRun %s; Pruefung vor erstem Schreiben: %s (statisch, ungeprueft)" % (
                           weg, ", ".join(info["schreibziele"]) or "-",
                           ",".join(map(str, info["schreibzeilen"])) or "-",
                           ",".join(map(str, info["konfliktpruefung_zeilen"])) or "keine",
                           ",".join(map(str, info["revisionsschutz_zeilen"])) or "keiner",
                           ",".join(map(str, info["dryrun_zeilen"])) or "keiner",
                           "ja" if info["konfliktpruefung_vor_erstem_schreiben"] else "nein"))
    bericht.daten["schreibweg_analyse"] = analysen
    if not (root / SYNC_REL).is_file():
        bericht.befund("SCHREIBWEG", "BLOCKED", "%s fehlt" % SYNC_REL, blockiert=True)
    elif len(wege) > 1:
        bericht.befund("SCHREIBWEG_KONKURRENZ", "CONFLICT", "; ".join(wege), blockiert=True)
    else:
        bericht.befund("SCHREIBWEG", "LIVE_VERIFIED", wege[0])

    if tool_lesen and (root / SYNC_REL).is_file():
        if not python.is_file():
            bericht.befund("SYNC_READ", "NOT_RUN", "Python fehlt: %s" % python, blockiert=True)
        else:
            code, out = run_cmd([str(python), "-B", str(root / SYNC_REL), "read"], root)
            bericht.ablegen("sync-read.txt", out)
            gefunden = tokens_in(out)
            if code != 0 or gefunden:
                bericht.befund("SYNC_READ", "CONFLICT", "Exitcode %s, Meldungen %s" % (code, ",".join(gefunden) or "-"),
                               blockiert=True)
            else:
                bericht.befund("SYNC_READ", "LIVE_VERIFIED", "Exitcode 0, keine Konfliktmeldung")

    fremd = []
    for item in sorted(root.iterdir(), key=lambda p: p.name.lower()):
        if item.is_dir() and item.name not in ROOT_DIRS:
            fremd.append(item.name + "\\")
        elif item.is_file() and item.name not in ROOT_FILES:
            fremd.append("%s (%d Bytes)" % (item.name, item.stat().st_size))
    bericht.daten["stamm_fremd"] = fremd
    if fremd:
        bericht.befund("STAMM_STRUKTUR", "CONFLICT", "%d fremde Eintraege: %s" % (len(fremd), ", ".join(fremd)))
    bericht.befund("CLAUDE_MD", "LIVE_VERIFIED", "vorhanden" if (root / "CLAUDE.md").is_file() else "fehlt")
    return {"master": master, "revision": revision, "index": index, "dateien": dateien}


# ---------------------------------------------------------------------------
# merken (R2)
# ---------------------------------------------------------------------------
class Schema:
    def __init__(self, quelle, action_key, cat_key, nested_key, actor_vorlage, rev_als_text, zeit_format):
        self.quelle = quelle
        self.action_key = action_key
        self.cat_key = cat_key
        self.nested_key = nested_key
        self.actor_vorlage = actor_vorlage
        self.rev_als_text = rev_als_text
        self.zeit_format = zeit_format

    def beschreibung(self):
        return "Vorlage %s: Aktion=%s, Kategorie=%s, Eintrag=%s" % (
            self.quelle, self.action_key, self.cat_key, self.nested_key or "flach")


def zeit_format(wert) -> str:
    if isinstance(wert, str) and re.match(r"^\d{4}-\d{2}-\d{2}$", wert):
        return "datum"
    if isinstance(wert, str) and wert.endswith("Z"):
        return "iso_z"
    if isinstance(wert, str) and "T" in wert:
        return "iso"
    return "datum"


def schema_aus_vorlagen(config: Path):
    dateien = [p for p in config.glob("*.json")
               if p.name not in CONFIG_NICHT_PATCH and not p.name.startswith(PATCH_PREFIX)
               and p.stat().st_size < 5_000_000]
    dateien.sort(key=lambda p: p.stat().st_mtime, reverse=True)
    for datei in dateien:
        try:
            daten = json.loads(read_text(datei))
        except ValueError:
            continue
        if not isinstance(daten, dict) or "expected_revision" not in daten:
            continue
        ops = daten.get("operations")
        if not isinstance(ops, list):
            continue
        for op in ops:
            if not isinstance(op, dict):
                continue
            akey = next((k for k, v in op.items() if isinstance(v, str) and v.lower() == "upsert"), None)
            ckey = next((k for k, v in op.items() if isinstance(v, str) and v.lower() in KATEGORIEN), None)
            if not akey or not ckey:
                continue
            if {"id", "text"} <= set(op):
                nested, eintrag = None, op
            else:
                nested = next((k for k, v in op.items() if isinstance(v, dict) and {"id", "text"} <= set(v)), None)
                if not nested:
                    continue
                eintrag = op[nested]
            return Schema(datei.name, akey, ckey, nested, daten.get("actor"),
                          isinstance(daten["expected_revision"], str), zeit_format(eintrag.get("updated_at")))
    return None


PROBE_SCHEMATA = [("action", "category", None), ("action", "category", "item"), ("op", "category", None),
                  ("op", "category", "item"), ("action", "category", "entry"), ("action", "category", "data")]


def actor_wert(vorlage):
    if isinstance(vorlage, dict):
        wert = {}
        for key in vorlage:
            low = key.lower()
            if "chat" in low or "session" in low:
                wert[key] = SESSION.split("/", 1)[1]
            else:
                wert[key] = "Claude" if any(t in low for t in ("ki", "agent", "name", "platform", "tool")) else SESSION
        return wert
    return SESSION


def patch_bauen(schema: Schema, revision: int, delta: list) -> dict:
    zeit = {"datum": DATUM, "iso": ZEITPUNKT, "iso_z": ZEITPUNKT.replace("+00:00", "Z")}[schema.zeit_format]
    ops = []
    for kategorie, eid, evidence, text in delta:
        eintrag = {"id": eid, "text": text, "source": QUELLE, "updated_at": zeit, "evidence": evidence}
        op = {schema.action_key: "upsert", schema.cat_key: kategorie}
        if schema.nested_key:
            op[schema.nested_key] = eintrag
        else:
            op.update(eintrag)
        ops.append(op)
    return {"expected_revision": str(revision) if schema.rev_als_text else revision,
            "actor": actor_wert(schema.actor_vorlage), "operations": ops}


def dryrun(python: Path, root: Path, patch: Path, ids: list):
    code, out = run_cmd([str(python), "-B", str(root / SYNC_REL), "update", "--patch", str(patch)], root)
    fehlende = [i for i in ids if i not in out]
    ok = code == 0 and not tokens_in(out) and not fehlende
    return ok, code, out, fehlende


def ausgabe_kurz(text: str, zeilen: int = 120) -> str:
    teile = redact(text).splitlines()
    if len(teile) <= zeilen:
        return "\n".join(teile)
    return "\n".join(teile[:zeilen]) + "\n  ... %d weitere Zeilen im Pruefbericht" % (len(teile) - zeilen)


def merken(root: Path, python: Path, freigabe: bool, schreibweg_entschieden: bool) -> int:
    bericht = Bericht(root, "merken")
    stand = audit(root, python, bericht, tool_lesen=True)
    blocker = [b for b in bericht.blocker()
               if not (schreibweg_entschieden and b["code"] == "SCHREIBWEG_KONKURRENZ")]
    if blocker or not stand.get("master"):
        print("\nBLOCKED: %d Befund(e) verhindern das Schreiben. Nichts geaendert, nichts repariert." % len(blocker))
        for b in blocker:
            print("  - %s: %s" % (b["code"], b["detail"]))
        pfad = bericht.speichern("BLOCKED")
        print("Pruefbericht: %s" % pfad)
        print("status=BLOCKED | changes_applied=false | dry_run=NOT_RUN | readback=NOT_RUN | secrets_printed=false")
        return 2

    revision = stand["revision"]
    index = stand["index"]
    delta, unveraendert = [], []
    print("\n== Diff gegen Master-State Revision %d" % revision)
    for kategorie, eid, evidence, text in EINTRAEGE:
        alt = index.get(eid)
        if alt and alt["category"] not in (None, kategorie):
            bericht.befund("ID_KOLLISION", "CONFLICT", "%s steht unter %s" % (eid, alt["category"]), blockiert=True)
            continue
        if alt and alt["text"] == text:
            unveraendert.append(eid)
            continue
        delta.append((kategorie, eid, evidence, text))
        print("  %s %s/%s" % ("GEAENDERT" if alt else "NEU", kategorie, eid))
        if alt:
            print("    alt: %s" % redact(str(alt["text"])))
        print("    neu: %s" % text)
    if bericht.blocker():
        pfad = bericht.speichern("BLOCKED")
        print("BLOCKED: ID-Kollision. Pruefbericht: %s" % pfad)
        print("status=BLOCKED | changes_applied=false | dry_run=NOT_RUN | readback=NOT_RUN | secrets_printed=false")
        return 2
    if unveraendert:
        print("  UNVERAENDERT: %s" % ", ".join(unveraendert))
    if not delta:
        pfad = bericht.speichern("NO_CHANGE")
        print("Alle Eintraege stehen bereits unveraendert im Master. Pruefbericht: %s" % pfad)
        print("status=NO_CHANGE | changes_applied=false | dry_run=NOT_RUN | readback=PASS | secrets_printed=false")
        return 0
    ids = [d[1] for d in delta]

    config = root / "config"
    basis = PATCH_PREFIX + bericht.stamp
    schema = schema_aus_vorlagen(config)
    kandidaten = [schema] if schema else [Schema("Probe", a, c, n, None, False, "datum") for a, c, n in PROBE_SCHEMATA]
    gewaehlt, patch_pfad, dry_out = None, None, ""
    for nummer, kandidat in enumerate(kandidaten, 1):
        daten = patch_bauen(kandidat, revision, delta)
        text = json.dumps(daten, ensure_ascii=False, indent=2)
        if redact(text) != text:
            bericht.befund("PATCH_SECRET", "BLOCKED", "Patch enthaelt secret-aehnliche Muster", blockiert=True)
            break
        pfad = config / ("%s.json" % basis if kandidat.quelle != "Probe" else "%s-probe%d.json" % (basis, nummer))
        pfad.write_text(text, encoding="utf-8")
        ok, code, out, fehlende = dryrun(python, root, pfad, ids)
        bericht.ablegen("dryrun-%d.txt" % nummer, out)
        print("\n== DryRun %d (%s): Exitcode %s, Meldungen %s, fehlende IDs %d" % (
            nummer, kandidat.beschreibung(), code, ",".join(tokens_in(out)) or "-", len(fehlende)))
        if ok:
            gewaehlt, patch_pfad, dry_out = kandidat, pfad, out
            break
        bericht.dir.mkdir(parents=True, exist_ok=True)
        shutil.move(str(pfad), str(bericht.dir / pfad.name))
        if tokens_in(out):
            break
    if not gewaehlt:
        bericht.befund("DRYRUN", "BLOCKED", "Sync-Werkzeug hat keinen Patch angenommen; Ausgaben im Pruefbericht",
                       blockiert=True)
        pfad = bericht.speichern("BLOCKED")
        print("BLOCKED: kein gueltiger DryRun. Nichts geschrieben. Pruefbericht: %s" % pfad)
        print("status=BLOCKED | changes_applied=false | dry_run=FAIL | readback=NOT_RUN | secrets_printed=false")
        return 2
    bericht.daten["schema"] = gewaehlt.beschreibung()
    bericht.daten["patch"] = str(patch_pfad.relative_to(root))
    print(ausgabe_kurz(dry_out))

    if not freigabe:
        if sys.stdin is not None and sys.stdin.isatty():
            antwort = input("\nFreigabe R2: %d Eintraege in den Master-State schreiben. 'JA' eingeben: " % len(delta))
            freigabe = antwort.strip() == "JA"
        if not freigabe:
            pfad = bericht.speichern("DRYRUN_ONLY")
            print("Keine Freigabe. Patch liegt unter %s, nichts geschrieben. Pruefbericht: %s" % (patch_pfad, pfad))
            print("status=DRYRUN_ONLY | changes_applied=false | dry_run=PASS | readback=NOT_RUN | secrets_printed=false")
            return 3

    sicherung = bericht.dir / "sicherung"
    sicherung.mkdir(parents=True, exist_ok=True)
    manifest = {}
    for rel in STEUERDATEIEN:
        quelle = root / rel
        ziel = sicherung / rel.replace("\\", "_").replace("/", "_")
        shutil.copy2(quelle, ziel)
        if sha256(ziel) != sha256(quelle):
            print("FAIL: Sicherung von %s nicht identisch. Abbruch vor dem Schreiben." % rel)
            bericht.speichern("FAIL")
            return 1
        manifest[rel] = {"sicherung": ziel.name, "sha256": sha256(ziel)}
    (sicherung / "manifest.json").write_text(json.dumps(manifest, indent=2), encoding="utf-8")
    print("\nSicherung: %s (%d Dateien, Hashes geprueft)" % (sicherung, len(manifest)))

    code, out = run_cmd([str(python), "-B", str(root / SYNC_REL), "update", "--patch", str(patch_pfad), "--apply"], root)
    bericht.ablegen("apply.txt", out)
    if code != 0 or tokens_in(out):
        pfad = bericht.speichern("FAIL")
        print("FAIL: Apply Exitcode %s, Meldungen %s. Keine automatische Ruecksicherung; Sicherung: %s" % (
            code, ",".join(tokens_in(out)) or "-", sicherung))
        print("status=FAIL | changes_applied=UNVERIFIED | dry_run=PASS | readback=NOT_RUN | secrets_printed=false")
        return 1

    print("\n== Readback")
    fehler = []
    code, out = run_cmd([str(python), "-B", str(root / SYNC_REL), "read"], root)
    bericht.ablegen("readback-read.txt", out)
    if code != 0 or tokens_in(out):
        fehler.append("read Exitcode %s, Meldungen %s" % (code, ",".join(tokens_in(out)) or "-"))
    master_neu = json.loads(read_text(root / MASTER_REL))
    rev_neu, _ = master_revision(master_neu)
    if rev_neu != revision + 1:
        fehler.append("Revision %s, erwartet %d" % (rev_neu, revision + 1))
    index_neu = entry_index(master_neu)
    for kategorie, eid, _, text in delta:
        neu = index_neu.get(eid)
        if not neu or neu["text"] != text or neu["category"] not in (None, kategorie):
            fehler.append("%s fehlt oder weicht ab" % eid)
    sichten = {name: read_text(root / name) for name in VIEWS}
    for name, text in sichten.items():
        treffer = REV_RE.search(text)
        if not treffer or int(treffer.group(1)) != rev_neu:
            fehler.append("%s traegt nicht Revision %s" % (name, rev_neu))
    for eid in ids:
        if not any(eid in text for text in sichten.values()):
            fehler.append("%s in keiner abgeleiteten Datei" % eid)
    if sha256(root / "AGENTS.md") != manifest["AGENTS.md"]["sha256"]:
        fehler.append("AGENTS.md wurde veraendert")
    bericht.daten["revision_nachher"] = rev_neu
    bericht.daten["readback_fehler"] = fehler
    if fehler:
        pfad = bericht.speichern("FAIL")
        for f in fehler:
            print("  FAIL: %s" % f)
        print("Keine automatische Ruecksicherung. Sicherung: %s  Pruefbericht: %s" % (sicherung, pfad))
        print("status=FAIL | changes_applied=true | dry_run=PASS | readback=FAIL | secrets_printed=false")
        return 1
    pfad = bericht.speichern("PASS")
    print("  Revision %d -> %d, %d Eintraege geschrieben und zurueckgelesen, AGENTS.md unveraendert" % (
        revision, rev_neu, len(delta)))
    print("Pruefbericht: %s" % pfad)
    print("status=PASS | changes_applied=true | dry_run=PASS | readback=PASS | secrets_printed=false")
    return 0


def main(argv=None) -> int:
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    parser = argparse.ArgumentParser(description="Lana KI Steuerung (%s)" % AUFTRAG)
    parser.add_argument("modus", choices=["audit", "merken"])
    parser.add_argument("--root", default=DEFAULT_ROOT)
    parser.add_argument("--python", default=DEFAULT_PYTHON)
    parser.add_argument("--freigabe", action="store_true",
                        help="R2-Freigabe von Thomas fuer genau diesen Lauf (sonst Abfrage)")
    parser.add_argument("--schreibweg-entschieden", action="store_true",
                        help="Thomas hat lana_master_sync.py als einzigen Schreibweg entschieden")
    parser.add_argument("--mit-sync-read", action="store_true",
                        help="im Audit zusaetzlich 'lana_master_sync.py read' ausfuehren (dokumentierter Lesebefehl)")
    args = parser.parse_args(argv)
    root, python = Path(args.root), Path(args.python)
    if args.modus == "merken":
        return merken(root, python, args.freigabe, args.schreibweg_entschieden)
    bericht = Bericht(root, "audit")
    audit(root, python, bericht, tool_lesen=args.mit_sync_read)
    status = "CONFLICT" if bericht.blocker() else "PASS"
    if root.is_dir():
        print("Pruefbericht: %s" % bericht.speichern(status))
    print("status=%s | changes_applied=false | dry_run=n/a | readback=n/a | secrets_printed=false" % status)
    return 2 if bericht.blocker() else 0


if __name__ == "__main__":
    sys.exit(main())
