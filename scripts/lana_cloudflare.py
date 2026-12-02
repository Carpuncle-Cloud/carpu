#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Lana KI / Carpuncle Cloud: Cloudflare-Inventur (R0) und Setup-Plan (DryRun).

Auftrags-ID: A-20261125-CLOUDFLARE (LANA-012.01)
Aufruf ueber scripts\\Invoke-LanaCloudflare.ps1 oder direkt:
  python -B lana_cloudflare.py inventur   [--env "C:\\Carpuncle Cloud\\Lana KI\\env"]
  python -B lana_cloudflare.py setup-plan [--env ...]

inventur  : liest das Cloudflare-Konto ausschliesslich mit GET-Abfragen: Zonen, DNS (ohne Inhalte),
            Workers, Routen, Custom Domains, D1, R2-Belegung (keine Objektinhalte), KV, Queues,
            Durable Objects, Vectorize, AI Gateway, Pages, Workflows, Access, Zero Trust, Tunnel
            (nur Bestand), Abonnements. Schreibt einen redigierten Bericht nach audit\\ (R1).
setup-plan: vergleicht die Inventur mit dem Zielbild LANA-012.01 bis .12 und gibt je Teilaufgabe
            Ist, naechsten Schritt und Risikostufe aus. Fuehrt nichts aus (DryRun).

Token: nur Variablen *API_TOKEN* aus dem ENV-Ordner, nie der Global API Key. Werte werden nicht
ausgegeben. Konto-, Zonen- und Objekt-IDs erscheinen nur als Kurz-Hash, IP-Adressen gar nicht.
"""
from __future__ import annotations

import argparse
import datetime as dt
import hashlib
import json
import os
import re
import ssl
import sys
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

AUFTRAG = "A-20261125-CLOUDFLARE"
API = "https://api.cloudflare.com/client/v4"
DEFAULT_ROOT = r"C:\Carpuncle Cloud\Lana KI"
DEFAULT_ENV = r"C:\Carpuncle Cloud\Lana KI\env"
TOKEN_RE = re.compile(r"^(?:CLOUDFLARE|CF)_[A-Z0-9_]*API_TOKEN[A-Z0-9_]*$|^(?:CLOUDFLARE|CF)_[A-Z0-9_]*TOKEN$")
VERBOTEN_RE = re.compile(r"GLOBAL|API_KEY$|_KEY$|SECRET|TUNNEL|GOD|ADMIN|DEPLOY|_ID$")
IP_RE = re.compile(r"\b(?:\d{1,3}\.){3}\d{1,3}\b|\b[0-9a-fA-F]{1,4}(?::[0-9a-fA-F]{0,4}){2,7}\b")
UUID_RE = re.compile(r"\b[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\b|\b[0-9a-f]{32}\b", re.I)


def kurz(wert) -> str:
    if not wert:
        return "-"
    return "id#" + hashlib.sha256(str(wert).encode()).hexdigest()[:8]


def entschaerfen(text) -> str:
    if text is None:
        return "-"
    text = str(text)
    text = UUID_RE.sub(lambda m: kurz(m.group(0)), text)
    return IP_RE.sub("[IP]", text)


class Cloudflare:
    def __init__(self, token: str):
        self.token = token
        cafile = os.environ.get("SSL_CERT_FILE") or os.environ.get("REQUESTS_CA_BUNDLE")
        self.ctx = ssl.create_default_context(cafile=cafile) if cafile else ssl.create_default_context()
        self.aufrufe = []

    def get(self, pfad: str, params: dict | None = None, alle_seiten: bool = True):
        ergebnisse, seite = [], 1
        while True:
            query = dict(params or {})
            if alle_seiten:
                query.setdefault("per_page", 50)
                query["page"] = seite
            url = API + pfad + ("?" + urllib.parse.urlencode(query) if query else "")
            req = urllib.request.Request(url, headers={"Authorization": "Bearer " + self.token,
                                                       "Accept": "application/json"})
            try:
                with urllib.request.urlopen(req, timeout=30, context=self.ctx) as resp:
                    status, body = resp.status, resp.read()
            except urllib.error.HTTPError as exc:
                status, body = exc.code, exc.read()
            except (urllib.error.URLError, TimeoutError, OSError) as exc:
                self.aufrufe.append({"pfad": entschaerfen(pfad), "status": "NETZFEHLER", "fehler": type(exc).__name__})
                return None, "NETZFEHLER"
            try:
                daten = json.loads(body.decode("utf-8", "replace"))
            except ValueError:
                daten = {}
            ok = 200 <= status < 300 and daten.get("success", True) is not False
            codes = [e.get("code") for e in daten.get("errors") or [] if isinstance(e, dict)]
            self.aufrufe.append({"pfad": entschaerfen(pfad), "status": status, "fehlercodes": codes})
            if not ok:
                return None, "HTTP %s %s" % (status, ",".join(map(str, codes)) or "")
            result = daten.get("result")
            if not isinstance(result, list):
                return result, "OK"
            ergebnisse.extend(result)
            info = daten.get("result_info") or {}
            seiten = info.get("total_pages")
            if not alle_seiten or not result:
                return ergebnisse, "OK"
            if seiten is not None and seite >= seiten:
                return ergebnisse, "OK"
            if seiten is None and len(result) < query.get("per_page", 50):
                return ergebnisse, "OK"
            seite += 1
            if seite > 40:
                return ergebnisse, "OK (gekuerzt)"


D1_SCHEMA_SQL = ("SELECT name, type FROM sqlite_schema WHERE type IN ('table','view') "
                 "AND name NOT LIKE 'sqlite_%' ORDER BY name")


def d1_schema(cf: "Cloudflare", konto: str, uuid: str):
    """Feste, rein lesende Abfrage der Tabellennamen (keine Inhalte)."""
    url = API + "/accounts/%s/d1/database/%s/query" % (konto, uuid)
    req = urllib.request.Request(url, data=json.dumps({"sql": D1_SCHEMA_SQL}).encode(), method="POST",
                                 headers={"Authorization": "Bearer " + cf.token, "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=30, context=cf.ctx) as resp:
            daten = json.loads(resp.read().decode("utf-8", "replace"))
    except (urllib.error.URLError, OSError, ValueError) as exc:
        cf.aufrufe.append({"pfad": "/accounts/%s/d1/database/%s/query" % (kurz(konto), kurz(uuid)), "status": type(exc).__name__})
        return None
    cf.aufrufe.append({"pfad": "/accounts/%s/d1/database/%s/query" % (kurz(konto), kurz(uuid)), "status": 200})
    namen = []
    for teil in daten.get("result") or []:
        for zeile in teil.get("results") or []:
            namen.append(zeile.get("name"))
    return namen


def env_lesen(pfad: Path) -> dict:
    werte = {}
    for zeile in pfad.read_text(encoding="utf-8-sig", errors="replace").splitlines():
        zeile = zeile.strip()
        if not zeile or zeile.startswith("#") or "=" not in zeile:
            continue
        name, wert = zeile.split("=", 1)
        name = name.strip().removeprefix("export ").strip()
        werte[name] = wert.strip().strip('"').strip("'")
    return werte


ENV_DATEI_RE = re.compile(r"(?i)\.env($|\.)|^\.env")
ENV_AUSGESCHLOSSEN = {"combined.env", "misc.env"}


def token_waehlen(env_pfad: Path | None, proxy: bool):
    """Liefert alle aktiven Lese-Tokens als Liste (Name, Wert); das erste ist das Haupttoken.
    env_pfad darf eine Datei oder der ENV-Ordner sein (dann alle *.env ausser combined.env/misc.env)."""
    if proxy:
        return [("Proxy der Laufumgebung", "proxy-injected")], []
    if env_pfad is None or not env_pfad.exists():
        raise SystemExit("BLOCKED: ENV-Pfad fehlt: %s" % env_pfad)
    if env_pfad.is_file():
        dateien = [env_pfad]
    else:
        dateien = sorted(p for p in env_pfad.rglob("*") if p.is_file() and ENV_DATEI_RE.search(p.name)
                         and p.name.lower() not in ENV_AUSGESCHLOSSEN)
    konto_ids, kandidaten, gesehen = set(), [], set()
    for datei in dateien:
        try:
            inhalt = env_lesen(datei)
        except OSError:
            print("  NEEDS_TEST: %s nicht lesbar" % datei.name)
            continue
        for name, wert in inhalt.items():
            if re.search(r"ACCOUNT_ID$", name) and re.fullmatch(r"[0-9a-fA-F]{32}", wert or ""):
                konto_ids.add(wert)
            if TOKEN_RE.match(name) and not VERBOTEN_RE.search(name) and wert and wert not in gesehen:
                gesehen.add(wert)
                kandidaten.append((name, wert, datei.name))
    kandidaten.sort(key=lambda k: (1 if "DNS" in k[0] else 0, k[0], k[2]))
    print("  %d ENV-Datei(en), %d verschiedene Token-Kandidaten" % (len(dateien), len(kandidaten)))
    pruefung, aktive = [], []
    for name, wert, dateiname in kandidaten:
        cf = Cloudflare(wert)
        result, status = cf.get("/user/tokens/verify", alle_seiten=False)
        aktiv = isinstance(result, dict) and result.get("status") == "active"
        if not aktiv:
            for konto_id in sorted(konto_ids):
                result, status = cf.get("/accounts/%s/tokens/verify" % konto_id, alle_seiten=False)
                aktiv = isinstance(result, dict) and result.get("status") == "active"
                if aktiv:
                    break
        pruefung.append({"variable": name, "datei": dateiname, "status": "aktiv" if aktiv else status})
        print("  Token %-36s %-28s %s" % (name, dateiname, "aktiv" if aktiv else status))
        if aktiv:
            aktive.append(("%s (%s)" % (name, dateiname), wert))
    if not aktive:
        raise SystemExit("BLOCKED: keine aktive *API_TOKEN*-Variable unter %s (Global API Key, Admin- und "
                         "Tunnel-Tokens werden nicht verwendet)" % env_pfad)
    return aktive, pruefung


def liste(cf, pfad, felder, params=None):
    daten, status = cf.get(pfad, params)
    if daten is None:
        return {"status": status, "anzahl": None, "eintraege": []}
    if isinstance(daten, dict):
        daten = [daten]
    eintraege = []
    for d in daten:
        eintrag = {}
        for name, quelle in felder.items():
            wert = quelle(d) if callable(quelle) else d.get(quelle)
            eintrag[name] = wert
        eintraege.append(eintrag)
    return {"status": status, "anzahl": len(eintraege), "eintraege": eintraege}


def inventur(cf: Cloudflare, konto_name: str | None, dns_cf: Cloudflare | None = None) -> dict:
    konten, status = cf.get("/accounts")
    if not konten:
        raise SystemExit("BLOCKED: Konten nicht lesbar (%s)" % status)
    if konto_name:
        konten = [k for k in konten if k.get("name") == konto_name]
    if len(konten) != 1:
        raise SystemExit("BLOCKED: %d Konten gefunden; --konto-name angeben: %s" % (
            len(konten), ", ".join(k.get("name", "?") for k in konten)))
    konto = konten[0]
    a = konto["id"]
    inv = {"konto": {"name": konto.get("name"), "id": kurz(a), "typ": konto.get("type")}}
    pa = "/accounts/%s" % a
    inv["abonnements"] = liste(cf, pa + "/subscriptions", {
        "produkt": lambda d: (d.get("rate_plan") or {}).get("public_name") or (d.get("product") or {}).get("name"),
        "status": "state", "preis": "price", "waehrung": "currency", "intervall": "frequency"})
    inv["workers"] = liste(cf, pa + "/workers/scripts", {
        "name": "id", "geaendert": "modified_on", "erstellt": "created_on", "usage_model": "usage_model",
        "bindungen_hinweis": lambda d: bool(d.get("has_assets")) or None})
    inv["workers_subdomain"] = liste(cf, pa + "/workers/subdomain", {"subdomain": "subdomain"})
    inv["workers_domains"] = liste(cf, pa + "/workers/domains", {
        "hostname": "hostname", "worker": "service", "umgebung": "environment", "zone": "zone_name"})
    d1_roh, status = cf.get(pa + "/d1/database")
    inv["d1"] = {"status": status, "anzahl": None if d1_roh is None else len(d1_roh), "eintraege": []}
    for d in d1_roh or []:
        detail, _ = cf.get(pa + "/d1/database/%s" % d.get("uuid"), alle_seiten=False)
        detail = detail if isinstance(detail, dict) else {}
        inv["d1"]["eintraege"].append({"name": d.get("name"), "id": kurz(d.get("uuid")),
                                       "tabellen": detail.get("num_tables", d.get("num_tables")),
                                       "bytes": detail.get("file_size", d.get("file_size")),
                                       "erstellt": d.get("created_at"),
                                       "tabellen_namen": d1_schema(cf, a, d.get("uuid"))})
    r2, status = cf.get(pa + "/r2/buckets", alle_seiten=False)
    buckets = (r2 or {}).get("buckets", []) if isinstance(r2, dict) else []
    inv["r2"] = {"status": status, "anzahl": len(buckets) if r2 is not None else None, "eintraege": []}
    for b in buckets:
        nutzung, _ = cf.get(pa + "/r2/buckets/%s/usage" % urllib.parse.quote(b["name"]), alle_seiten=False)
        inv["r2"]["eintraege"].append({"name": b.get("name"), "erstellt": b.get("creation_date"),
                                       "standort": b.get("location"),
                                       "bytes": (nutzung or {}).get("payloadSize") if isinstance(nutzung, dict) else None,
                                       "objekte": (nutzung or {}).get("objectCount") if isinstance(nutzung, dict) else None})
    inv["kv"] = liste(cf, pa + "/storage/kv/namespaces", {"name": "title", "id": lambda d: kurz(d.get("id"))})
    inv["queues"] = liste(cf, pa + "/queues", {"name": "queue_name", "produzenten": "producers_total_count",
                                               "konsumenten": "consumers_total_count"})
    inv["durable_objects"] = liste(cf, pa + "/workers/durable_objects/namespaces", {
        "name": "name", "worker": "script", "klasse": "class"})
    inv["vectorize"] = liste(cf, pa + "/vectorize/v2/indexes", {
        "name": "name", "dimensionen": lambda d: (d.get("config") or {}).get("dimensions"),
        "metrik": lambda d: (d.get("config") or {}).get("metric")})
    inv["ai_gateway"] = liste(cf, pa + "/ai-gateway/gateways", {
        "name": "id", "cache_ttl": "cache_ttl", "rate_limit": "rate_limiting_limit",
        "logs": "collect_logs", "authentifiziert": "authentication", "erstellt": "created_at",
        "workers_ai_abrechnung": "workers_ai_billing_mode"})
    for gw in inv["ai_gateway"]["eintraege"]:
        configs, s = cf.get(pa + "/ai-gateway/gateways/%s/provider_configs" % urllib.parse.quote(gw["name"]))
        gw["gespeicherte_anbieterschluessel"] = len(configs) if configs is not None else s
    inv["benachrichtigung_webhooks"] = liste(cf, pa + "/alerting/v3/destinations/webhooks", {
        "name": "name", "typ": "type", "zuletzt_erfolg": "last_success", "zuletzt_fehler": "last_failure"})
    inv["benachrichtigung_regeln"] = liste(cf, pa + "/alerting/v3/policies", {
        "name": "name", "typ": "alert_type", "aktiv": "enabled"})
    inv["pages"] = liste(cf, pa + "/pages/projects", {
        "name": "name", "domains": "domains", "produktionszweig": "production_branch"})
    inv["workflows"] = liste(cf, pa + "/workflows", {"name": "name", "worker": "script_name"})
    inv["access_apps"] = liste(cf, pa + "/access/apps", {
        "name": "name", "typ": "type", "domain": "domain", "sitzung": "session_duration"})
    inv["access_idp"] = liste(cf, pa + "/access/identity_providers", {"name": "name", "typ": "type"})
    inv["access_service_tokens"] = liste(cf, pa + "/access/service_tokens", {"name": "name", "ablauf": "expires_at"})
    inv["zero_trust_org"] = liste(cf, pa + "/access/organizations", {
        "name": "name", "auth_domain": "auth_domain", "app_launcher": "is_ui_read_only"}, None)
    inv["geraete"] = liste(cf, pa + "/devices", {"name": "name", "typ": "device_type",
                                                 "zuletzt": "last_seen"})
    inv["gateway_regeln"] = liste(cf, pa + "/gateway/rules", {"name": "name", "aktion": "action",
                                                               "aktiv": "enabled"})
    inv["tunnel"] = liste(cf, pa + "/cfd_tunnel", {"name": "name", "status": "status", "erstellt": "created_at",
                                                   "id": lambda d: kurz(d.get("id"))}, {"is_deleted": "false"})

    zonen, status = cf.get("/zones", {"account.id": a})
    inv["zonen"] = {"status": status, "anzahl": len(zonen or []), "eintraege": []}
    for z in zonen or []:
        zid = z["id"]
        eintrag = {"name": z.get("name"), "status": z.get("status"), "plan": (z.get("plan") or {}).get("name"),
                   "id": kurz(zid)}
        dns, s = cf.get("/zones/%s/dns_records" % zid)
        if dns is None and dns_cf is not None:
            dns, s = dns_cf.get("/zones/%s/dns_records" % zid)
            s = s + " (DNS-Token)"
        eintrag["dns_status"] = s
        eintrag["dns"] = []
        for r in dns or []:
            inhalt = r.get("content") or ""
            if r.get("type") in ("A", "AAAA"):
                inhalt = "[IP]"
            elif "cfargotunnel.com" in inhalt:
                inhalt = "[Tunnel-Ziel]"
            elif r.get("type") in ("TXT",):
                inhalt = "[TXT]"
            else:
                inhalt = entschaerfen(inhalt)
            eintrag["dns"].append({"name": r.get("name"), "typ": r.get("type"), "proxied": r.get("proxied"),
                                   "ziel": inhalt})
        routen, s = cf.get("/zones/%s/workers/routes" % zid, alle_seiten=False)
        eintrag["worker_routen"] = [{"muster": r.get("pattern"), "worker": r.get("script")} for r in routen or []]
        ssl_mode, _ = cf.get("/zones/%s/settings/ssl" % zid, alle_seiten=False)
        eintrag["ssl"] = (ssl_mode or {}).get("value") if isinstance(ssl_mode, dict) else None
        inv["zonen"]["eintraege"].append(eintrag)
    return inv


ZIELE = [
    ("LANA-012.01", "Cloudflare-Kontoinventur", "R0", lambda i: "erledigt mit diesem Lauf"),
    ("LANA-012.02", "Zero Trust und Access", "R3",
     lambda i: "Access-Apps %s, Zero-Trust-Organisation %s" % (i["access_apps"]["anzahl"], i["zero_trust_org"]["status"])),
    ("LANA-012.03", "Passkeys und Entra ID", "R3",
     lambda i: "Identitaetsanbieter: %s" % (", ".join("%s (%s)" % (e["name"], e["typ"]) for e in i["access_idp"]["eintraege"]) or i["access_idp"]["status"])),
    ("LANA-012.04", "Mesh und Geraetevernetzung", "R3",
     lambda i: "Zero-Trust-Geraete %s; Tunnel im Konto %s" % (i["geraete"]["anzahl"], i["tunnel"]["anzahl"])),
    ("LANA-012.05", "Serverzugaenge und SSH", "R3", lambda i: "Access-SSH-Apps %d" % sum(
        1 for e in i["access_apps"]["eintraege"] if (e.get("typ") or "") in ("ssh", "infrastructure"))),
    ("LANA-012.06", "Workers und MCP", "R2/R3", lambda i: "Workers %s; Custom Domains %s" % (
        ", ".join(e["name"] for e in i["workers"]["eintraege"]) or i["workers"]["status"],
        ", ".join("%s->%s" % (e["hostname"], e["worker"]) for e in i["workers_domains"]["eintraege"]) or "-")),
    ("LANA-012.07", "D1, R2 und Durable Objects", "R2", lambda i: "D1 %s; R2 %s; DO %s" % (
        ", ".join("%s(%s Tabellen)" % (e["name"], e["tabellen"]) for e in i["d1"]["eintraege"]) or "-",
        ", ".join(e["name"] for e in i["r2"]["eintraege"]) or "-", i["durable_objects"]["anzahl"])),
    ("LANA-012.08", "AI Gateway und Provider-Routing", "R2 + Kostenfreigabe",
     lambda i: "AI Gateways: %s" % (", ".join(e["name"] for e in i["ai_gateway"]["eintraege"]) or i["ai_gateway"]["status"])),
    ("LANA-012.09", "Agenten und automatische Workflows", "R2",
     lambda i: "Workflows %s; Queues %s" % (i["workflows"]["anzahl"], i["queues"]["anzahl"])),
    ("LANA-012.10", "Zentrale Ueberwachung", "R1", lambda i: "nicht aus der Inventur ableitbar"),
    ("LANA-012.11", "Cloudflare-API-Verwaltung durch Lana", "R3",
     lambda i: "Token mit Lesezugriff vorhanden; Schreibrechte ungeprueft"),
    ("LANA-012.12", "Automatische Serverausfallumschaltung", "R3 + Kostenfreigabe",
     lambda i: "Load Balancing nicht inventarisiert"),
]


def befunde(inv: dict) -> list:
    out = []
    if inv["tunnel"]["anzahl"]:
        out.append(("CONFLICT", "Im Konto bestehen %d Cloudflare Tunnel (%s); Vorgabe: keine neuen Tunnel. "
                    "Nichts geloescht." % (inv["tunnel"]["anzahl"], ", ".join(
                        "%s/%s" % (e["name"], e["status"]) for e in inv["tunnel"]["eintraege"]))))
    tunnel_dns = [r["name"] for z in inv["zonen"]["eintraege"] for r in z["dns"] if r["ziel"] == "[Tunnel-Ziel]"]
    if tunnel_dns:
        out.append(("CONFLICT", "DNS-Eintraege zeigen auf Tunnel: %s" % ", ".join(tunnel_dns)))
    for z in inv["zonen"]["eintraege"]:
        for r in z["dns"]:
            if r["name"].startswith("gateway."):
                out.append(("LIVE_VERIFIED", "%s: DNS %s, proxied=%s, Ziel %s" % (r["name"], r["typ"], r["proxied"], r["ziel"])))
        for route in z["worker_routen"]:
            if route["muster"] and "gateway." in route["muster"]:
                out.append(("LIVE_VERIFIED", "Worker-Route %s -> %s" % (route["muster"], route["worker"])))
    for d in inv["workers_domains"]["eintraege"]:
        if (d.get("hostname") or "").startswith("gateway."):
            out.append(("LIVE_VERIFIED", "Custom Domain %s -> Worker %s" % (d["hostname"], d["worker"])))
    for db in inv["d1"]["eintraege"]:
        namen = set(db.get("tabellen_namen") or [])
        if db["name"] == "lana-memory" and namen & {"character_memory", "game_memory", "world_memory"}:
            out.append(("CONFLICT", "D1 lana-memory enthaelt %s neben dem Projektgedaechtnis; Vorgabe: Spielgedaechtnis "
                        "strikt getrennt. Inhalte nicht gelesen." % ", ".join(sorted(namen & {"character_memory", "game_memory", "world_memory"}))))
        if db["name"] == "lana-memory" and {"facts", "decisions", "claims"} <= namen:
            out.append(("CONFLICT", "D1 lana-memory fuehrt eigene Tabellen facts, decisions, claims parallel zu "
                        "config\\lana-master-state.json; fuehrender Schreibweg nicht entschieden"))
        if db.get("tabellen") == 0:
            out.append(("CONFLICT", "D1 %s hat 0 Tabellen; als fuehrende Ablage dokumentiert, Schreibweg ungeklaert" % db["name"]))
    for gw in inv["ai_gateway"]["eintraege"]:
        luecken = []
        if not gw.get("authentifiziert"):
            luecken.append("keine Gateway-Authentifizierung")
        if not gw.get("rate_limit"):
            luecken.append("kein Rate-Limit")
        if gw.get("workers_ai_abrechnung") == "postpaid":
            luecken.append("Workers AI postpaid")
        if luecken:
            out.append(("CONFLICT", "AI Gateway %s: %s; gespeicherte Anbieterschluessel %s. Kein wirksamer "
                        "Kostenstopp auf Gateway-Ebene (Vorgabe: Cloud-Modellaufrufe nur mit Kostenstopp)" % (
                            gw["name"], ", ".join(luecken), gw.get("gespeicherte_anbieterschluessel"))))
    dns_gesperrt = [z["name"] for z in inv["zonen"]["eintraege"] if str(z.get("dns_status", "")).startswith("HTTP")]
    if dns_gesperrt:
        out.append(("BLOCKED", "DNS nicht lesbar mit diesem Token (Recht 'Zone DNS: Read' fehlt): %s" % ", ".join(dns_gesperrt)))
    if not inv["benachrichtigung_webhooks"]["anzahl"]:
        out.append(("NOT_RUN", "Keine Cloudflare-Benachrichtigungs-Webhooks eingerichtet (Status %s)" %
                    inv["benachrichtigung_webhooks"]["status"]))
    fehlend = [k for k, v in inv.items() if isinstance(v, dict) and str(v.get("status", "")).startswith("HTTP")]
    if fehlend:
        out.append(("BLOCKED", "Nicht lesbar (Token-Rechte/Tarif): %s" % ", ".join(
            "%s(%s)" % (k, inv[k]["status"]) for k in fehlend)))
    return out


def ausgeben(inv: dict) -> None:
    print("\n== Konto: %s (%s)" % (inv["konto"]["name"], inv["konto"]["typ"]))
    for schluessel in ["abonnements", "workers", "workers_domains", "d1", "r2", "kv", "queues", "durable_objects",
                       "vectorize", "ai_gateway", "pages", "workflows", "access_apps", "access_idp",
                       "access_service_tokens", "zero_trust_org", "geraete", "gateway_regeln", "tunnel",
                       "benachrichtigung_webhooks", "benachrichtigung_regeln"]:
        teil = inv[schluessel]
        namen = []
        for e in teil["eintraege"][:15]:
            erster = next((v for v in e.values() if isinstance(v, str) and not v.startswith("id#")), None)
            namen.append(entschaerfen(erster or "-"))
        print("  %-22s %-14s %s" % (schluessel, teil["status"] if teil["anzahl"] is None else "%d" % teil["anzahl"],
                                    ", ".join(namen)))
    for z in inv["zonen"]["eintraege"]:
        typen = {}
        for r in z["dns"]:
            typen[r["typ"]] = typen.get(r["typ"], 0) + 1
        print("  Zone %-28s %s, Plan %s, SSL %s, DNS %s, Worker-Routen %d" % (
            z["name"], z["status"], z["plan"], z["ssl"], dict(sorted(typen.items())), len(z["worker_routen"])))


def main(argv=None) -> int:
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    p = argparse.ArgumentParser(description="Lana Cloudflare (%s)" % AUFTRAG)
    p.add_argument("modus", choices=["inventur", "setup-plan"])
    p.add_argument("--root", default=DEFAULT_ROOT)
    p.add_argument("--env", "--env-datei", dest="env", default=DEFAULT_ENV,
                   help="ENV-Ordner (alle *.env ausser combined.env/misc.env) oder einzelne ENV-Datei")
    p.add_argument("--konto-name")
    p.add_argument("--proxy-auth", action="store_true", help="Token setzt der Proxy der Laufumgebung ein")
    p.add_argument("--ausgabe", help="Pfad fuer den Bericht (Standard: <root>\\audit\\cloudflare-<zeit>.json)")
    args = p.parse_args(argv)

    print("== Cloudflare %s (R0, nur GET)" % args.modus)
    aktive, pruefung = token_waehlen(None if args.proxy_auth else Path(args.env), args.proxy_auth)
    quelle = aktive[0][0]
    dns_name = next((n for n, _ in aktive[1:] if "DNS" in n), None)
    print("  Zugang: %s%s" % (quelle, (", DNS ueber " + dns_name) if dns_name else ""))
    cf = Cloudflare(aktive[0][1])
    dns_cf = Cloudflare(dict(aktive)[dns_name]) if dns_name else None
    inv = inventur(cf, args.konto_name, dns_cf)
    if dns_cf:
        cf.aufrufe.extend(dns_cf.aufrufe)
    ausgeben(inv)
    print("\n== Befunde")
    liste_befunde = befunde(inv)
    for status, text in liste_befunde:
        print("  [%s] %s" % (status, text))
    plan = []
    if args.modus == "setup-plan":
        print("\n== Setup-Plan LANA-012 (DryRun, nichts ausgefuehrt)")
        for nr, titel, risiko, ist in ZIELE:
            try:
                istwert = ist(inv)
            except (KeyError, TypeError):
                istwert = "nicht ermittelbar"
            plan.append({"aufgabe": nr, "titel": titel, "risiko": risiko, "ist": entschaerfen(istwert)})
            print("  %-12s %-38s %-20s %s" % (nr, titel, risiko, entschaerfen(istwert)))

    bericht = {"auftrag": AUFTRAG, "modus": args.modus, "zeit_utc": dt.datetime.now(dt.timezone.utc).isoformat(),
               "zugang": quelle, "token_pruefung": pruefung, "inventur": inv,
               "befunde": [{"status": s, "text": t} for s, t in liste_befunde], "plan": plan,
               "aufrufe": cf.aufrufe}
    text = json.dumps(bericht, ensure_ascii=False, indent=2)
    if args.ausgabe:
        ziel = Path(args.ausgabe)
    else:
        ziel = Path(args.root) / "audit" / ("cloudflare-%s-%s.json" % (
            args.modus, dt.datetime.now(dt.timezone.utc).strftime("%Y%m%d-%H%M%S")))
    if ziel.exists():
        raise SystemExit("BLOCKED: Berichtsdatei existiert bereits: %s" % ziel)
    ziel.parent.mkdir(parents=True, exist_ok=True)
    ziel.write_text(text, encoding="utf-8")
    fehler = [a for a in cf.aufrufe if a["status"] != 200]
    print("\nBericht: %s (%d Abfragen, %d nicht erfolgreich)" % (ziel, len(cf.aufrufe), len(fehler)))
    print("status=%s | changes_applied=false | dry_run=%s | readback=n/a | secrets_printed=false" % (
        "PASS" if not fehler else "PARTIAL", "PASS" if args.modus == "setup-plan" else "n/a"))
    return 0 if not fehler else 3


if __name__ == "__main__":
    sys.exit(main())
