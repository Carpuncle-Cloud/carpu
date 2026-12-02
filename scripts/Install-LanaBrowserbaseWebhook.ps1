#Requires -Version 7
# Auftrags-ID: A-20261202-BROWSERBASE
# Empfaenger fuer Browserbase-Webhooks: Worker lana-browserbase-webhook (Cloudflare workers.dev) mit KV-Speicher
# lana-browserbase-events. Werte nur aus env\browserbase.env und env\cloudflare.env; Werte werden nie ausgegeben.
# Standard: DryRun (nur lesen). -Apply legt KV und Worker an und prueft mit einer signierten Probe-Zustellung
# (R3: neuer oeffentlicher Endpunkt, getipptes JA). -UmstellenBrowserbase stellt zusaetzlich den Browserbase-Webhook
# per PATCH auf die Worker-Adresse um; das Signatur-Secret bleibt dabei laut Browserbase unveraendert.
# Der Worker bekommt nur das Signatur-Secret, nie den Browserbase-API-Schluessel.
[CmdletBinding()]
param(
    [switch]$Apply,
    [switch]$UmstellenBrowserbase,
    [string]$ProjektStamm = 'C:\Carpuncle Cloud\Lana KI'
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$Root        = $ProjektStamm
$EnvDir      = Join-Path $Root 'env'
$Audit       = Join-Path $Root 'audit'
$BbEnv       = Join-Path $EnvDir 'browserbase.env'
$WhEnv       = Join-Path $EnvDir 'WEBHOOK.env'
$CfEnv       = Join-Path $EnvDir 'cloudflare.env'
$WorkerName  = 'lana-browserbase-webhook'
$KvTitel     = 'lana-browserbase-events'
$CompatDate  = '2026-11-17'
$CfApi       = 'https://api.cloudflare.com/client/v4'
$BbApi       = 'https://api.browserbase.com/v1'
$AltEndpunkt = 'https://gateway.lana-ki.de/webhook'

$WorkerCode = @'
// lana-browserbase-webhook 1.0.0 (Auftrag A-20261202-BROWSERBASE): Empfaenger fuer Browserbase-Webhooks.
// - Prueft jede Zustellung nach Standard Webhooks: HMAC-SHA256 ueber "webhook-id.webhook-timestamp.<roher Body>",
//   Zeitfenster 5 Minuten, Vergleich ueber crypto.subtle.verify (konstante Zeit).
// - Das Signatur-Secret kommt nur aus dem Worker-Secret BROWSERBASE_WEBHOOK_SECRET; fehlt es, antwortet POST mit 503.
// - Speichert pro Ereignis nur eine Kurzfassung (Typ, IDs, Status) in KV EVENTS fuer 7 Tage, keine Parameter und
//   keine Ergebnisse. Doppelte Zustellungen (gleiche Ereignis-ID) werden nur bestaetigt.
// - Antwortet sofort mit 204, Browserbase gibt jeder Zustellung 15 Sekunden.
const VERSION = '1.0.0';
const WORKER = 'lana-browserbase-webhook';
const PFADE = new Set(['/', '/webhooks/browserbase']);
const MAX_BODY = 65536;
const MAX_SKEW_S = 300;
const MAX_SIGS = 10;
const TTL_S = 7 * 24 * 3600;
const enc = new TextEncoder();

function json(o, s = 200) {
  return new Response(JSON.stringify(o), { status: s, headers: { 'Content-Type': 'application/json' } });
}

function b64ToBytes(s) {
  if (typeof s !== 'string' || s.length === 0 || !/^[A-Za-z0-9+/]+={0,2}$/.test(s)) return null;
  try {
    const bin = atob(s);
    const out = new Uint8Array(bin.length);
    for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
    return out;
  } catch {
    return null;
  }
}

export async function verifyStandardWebhook(secret, id, timestamp, signatureHeader, body,
  nowS = Math.floor(Date.now() / 1000)) {
  if (typeof secret !== 'string' || secret.length === 0) return false;
  if (typeof id !== 'string' || id.length === 0 || id.length > 256) return false;
  if (!/^\d{1,12}$/.test(timestamp || '') || Math.abs(nowS - Number(timestamp)) > MAX_SKEW_S) return false;
  const keyBytes = b64ToBytes(secret.startsWith('whsec_') ? secret.slice(6) : secret);
  if (!keyBytes) return false;
  const sigs = String(signatureHeader || '').split(' ').filter(Boolean)
    .map(teil => teil.split(','))
    .filter(t => t.length === 2 && t[0] === 'v1')
    .map(t => b64ToBytes(t[1]))
    .filter(b => b && b.length === 32);
  if (sigs.length === 0 || sigs.length > MAX_SIGS) return false;
  const bodyBytes = typeof body === 'string' ? enc.encode(body) : body;
  const kopf = enc.encode(`${id}.${timestamp}.`);
  const daten = new Uint8Array(kopf.length + bodyBytes.length);
  daten.set(kopf, 0);
  daten.set(bodyBytes, kopf.length);
  try {
    const key = await crypto.subtle.importKey('raw', keyBytes, { name: 'HMAC', hash: 'SHA-256' }, false, ['verify']);
    for (const sig of sigs) {
      if (await crypto.subtle.verify('HMAC', key, sig, daten)) return true;
    }
  } catch {
    return false;
  }
  return false;
}

function kurz(v, n = 120) {
  if (typeof v === 'string') return v.slice(0, n);
  if (typeof v === 'number' || typeof v === 'boolean') return v;
  return undefined;
}

function liste(v, n = 10) {
  return Array.isArray(v) ? v.filter(x => typeof x === 'string').slice(0, n).map(x => x.slice(0, 120)) : undefined;
}

// Dokumentiert ist der Umschlag {id, type, resourceId, data}; die Zustellhistorie vom 02.12.2026 zeigt fuer
// functions.builds.failed aber flache Nutzdaten (functionBuildId, functionIds, transitionedAt). Felder werden
// deshalb zuerst in data, dann auf oberster Ebene gesucht.
export function zusammenfassung(ereignis, webhookId, timestamp) {
  const d = ereignis && typeof ereignis.data === 'object' && ereignis.data !== null ? ereignis.data : {};
  const feld = name => kurz(d[name] ?? ereignis[name]);
  return {
    eventId: kurz(ereignis.id),
    type: kurz(ereignis.type),
    resourceId: kurz(ereignis.resourceId),
    webhookId: kurz(webhookId),
    timestamp: Number(timestamp),
    received: new Date().toISOString(),
    status: feld('status'),
    functionId: feld('functionId'),
    functionIds: liste(d.functionIds ?? ereignis.functionIds),
    functionBuildId: feld('functionBuildId'),
    invocationId: feld('invocationId'),
    sessionId: feld('sessionId'),
    transitionedAt: feld('transitionedAt'),
  };
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (!PFADE.has(url.pathname)) return json({ error: 'not_found' }, 404);
    if (request.method === 'GET' || request.method === 'HEAD') {
      return json({
        status: 'ok', worker: WORKER, version: VERSION,
        configured: Boolean(env.BROWSERBASE_WEBHOOK_SECRET), storage: Boolean(env.EVENTS),
      });
    }
    if (request.method !== 'POST') return json({ error: 'method_not_allowed' }, 405);
    if (!env.BROWSERBASE_WEBHOOK_SECRET) return json({ error: 'webhook_not_configured' }, 503);
    if (Number(request.headers.get('content-length') || 0) > MAX_BODY) return json({ error: 'too_large' }, 413);

    const body = new Uint8Array(await request.arrayBuffer());
    if (body.byteLength > MAX_BODY) return json({ error: 'too_large' }, 413);
    const id = request.headers.get('webhook-id');
    const ts = request.headers.get('webhook-timestamp');
    const ok = await verifyStandardWebhook(env.BROWSERBASE_WEBHOOK_SECRET, id, ts,
      request.headers.get('webhook-signature'), body);
    if (!ok) return json({ error: 'invalid_signature' }, 401);

    let ereignis;
    try { ereignis = JSON.parse(new TextDecoder('utf-8', { fatal: true }).decode(body)); } catch { return json({ error: 'bad_json' }, 400); }
    if (!ereignis || typeof ereignis !== 'object' || Array.isArray(ereignis)) return json({ error: 'bad_json' }, 400);

    const kurzfassung = zusammenfassung(ereignis, id, ts);
    const schluessel = 'bb:' + (kurzfassung.eventId || kurzfassung.webhookId);
    if (env.EVENTS) {
      if (await env.EVENTS.get(schluessel)) return new Response(null, { status: 204, headers: { 'X-Lana-Duplicate': '1' } });
      await env.EVENTS.put(schluessel, JSON.stringify(kurzfassung), { expirationTtl: TTL_S });
    }
    console.log(JSON.stringify({ worker: WORKER, ...kurzfassung }));
    return new Response(null, { status: 204 });
  },
};
'@
$WorkerCode = $WorkerCode -replace "`r`n", "`n"
$WorkerSha  = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($WorkerCode))).ToLowerInvariant()

function Stop-Blocked([string]$Text) { Write-Host "BLOCKED: $Text"; exit 2 }
function Get-Prop($Objekt, [string]$Name) { if ($null -eq $Objekt) { return $null }; $p = $Objekt.PSObject.Properties[$Name]; if ($p) { return $p.Value }; return $null }
function Get-HttpStatus($Fehler) { try { return [int]$Fehler.Exception.Response.StatusCode } catch { return 0 } }
function Get-EnvWert([string]$Pfad, [string]$Name) {
    foreach ($zeile in [IO.File]::ReadLines($Pfad)) {
        if ($zeile -match ('^\s*(?:export\s+)?' + [regex]::Escape($Name) + '\s*=\s*(.*)$')) {
            $w = $Matches[1].Trim()
            if ($w -match '^"(.*)"$' -or $w -match "^'(.*)'$") { $w = $Matches[1] } else { $w = ($w -split '\s+#')[0].Trim() }
            if ($w) { return $w }
        }
    }
    return $null
}
function ConvertFrom-BbSecret([string]$Secret) {
    $roh = if ($Secret.StartsWith('whsec_')) { $Secret.Substring(6) } else { $Secret }
    try { return [Convert]::FromBase64String($roh) } catch { return $null }
}
function New-BbSignatur([byte[]]$Schluessel, [string]$Id, [string]$Zeit, [string]$Body) {
    $h = [System.Security.Cryptography.HMACSHA256]::new($Schluessel)
    try { return 'v1,' + [Convert]::ToBase64String($h.ComputeHash([Text.Encoding]::UTF8.GetBytes("$Id.$Zeit.$Body"))) }
    finally { $h.Dispose() }
}

$befunde = [Collections.Generic.List[object]]::new()
function Add-Befund([string]$Pruefung, [string]$Status, [string]$Detail) {
    $befunde.Add([pscustomobject]@{ Pruefung = $Pruefung; Status = $Status; Detail = $Detail })
}

# 1. Dateien und Werte (nur Existenz und Format). Gesucht wird in env\browserbase.env und env\WEBHOOK.env.
foreach ($p in @($Root, $EnvDir, $Audit, $CfEnv)) { if (-not (Test-Path -LiteralPath $p)) { Stop-Blocked "nicht gefunden: $p" } }
$quellen = @($BbEnv, $WhEnv | Where-Object { Test-Path -LiteralPath $_ })
if ($quellen.Count -eq 0) { Stop-Blocked 'weder env\browserbase.env noch env\WEBHOOK.env gefunden' }
function Find-EnvWert([string]$Name) {
    foreach ($q in $quellen) { $w = Get-EnvWert $q $Name; if ($w) { return [pscustomobject]@{ Wert = $w; Datei = (Split-Path $q -Leaf); Name = $Name } } }
    return $null
}
function Find-WhsecKandidaten {
    foreach ($q in $quellen) {
        foreach ($zeile in [IO.File]::ReadLines($q)) {
            if ($zeile -match '^\s*(?:export\s+)?([A-Za-z_][A-Za-z0-9_]*)\s*=\s*["'']?(whsec_[A-Za-z0-9+/=]+)') {
                [pscustomobject]@{ Wert = $Matches[2]; Datei = (Split-Path $q -Leaf); Name = $Matches[1] }
            }
        }
    }
}
$bbFund = Find-EnvWert 'BROWSERBASE_API_KEY'
if (-not $bbFund -or $bbFund.Wert -notmatch '^bb_[a-z]+_[A-Za-z0-9_-]{10,}$') { Stop-Blocked 'BROWSERBASE_API_KEY fehlt in env\browserbase.env und env\WEBHOOK.env oder hat nicht das Format bb_live_...' }
$whFund = Find-EnvWert 'BROWSERBASE_WEBHOOK_SECRET'
if (-not $whFund) {
    $kand = @(Find-WhsecKandidaten)
    $werte = @($kand | ForEach-Object { $_.Wert } | Select-Object -Unique)
    if ($werte.Count -eq 1) { $whFund = $kand[0] }
    elseif ($werte.Count -gt 1) { Stop-Blocked ('mehrere verschiedene whsec_-Werte gefunden (' + (($kand | ForEach-Object { "$($_.Datei):$($_.Name)" }) -join ', ') + '); den richtigen als BROWSERBASE_WEBHOOK_SECRET benennen') }
}
if (-not $whFund) { Stop-Blocked 'kein Webhook-Secret (whsec_...) in env\browserbase.env oder env\WEBHOOK.env. Browserbase zeigt das Signatur-Secret nur einmal; falls nicht gesichert: im Dashboard unter Settings > Webhooks rotieren und als BROWSERBASE_WEBHOOK_SECRET eintragen' }
$BbKey    = $bbFund.Wert
$WhSecret = $whFund.Wert
$bbFund = $null; $whQuelle = "$($whFund.Datei):$($whFund.Name)"; $whFund = $null
$WhKey = ConvertFrom-BbSecret $WhSecret
if (-not $WhKey -or $WhKey.Length -lt 16) { Stop-Blocked "Webhook-Secret aus $whQuelle ist kein gueltiges Standard-Webhooks-Secret (whsec_ + Base64)" }
Add-Befund 'Browserbase-Werte' 'OK' "API-Schluessel vorhanden; Webhook-Secret aus $whQuelle, Format gueltig (Werte nicht ausgegeben)"
Add-Befund 'API-Schluessel' 'WARN' 'am 02.12.2026 im Chat offengelegt (ROTATE_REQUIRED): im Dashboard neu erzeugen, alten loeschen, neuen hier eintragen'

# 2. Browserbase lesen (Webhooks, ohne Secrets)
function Invoke-Bb([string]$Methode, [string]$Pfad, $Body = $null) {
    $p = @{ Method = $Methode; Uri = ($BbApi + $Pfad); Headers = @{ 'X-BB-API-Key' = $BbKey }; TimeoutSec = 30 }
    if ($null -ne $Body) { $p.ContentType = 'application/json'; $p.Body = ($Body | ConvertTo-Json -Depth 6 -Compress) }
    Invoke-RestMethod @p
}
$hooks = [Collections.Generic.List[object]]::new()
$cursor = $null
for ($i = 0; $i -lt 10; $i++) {
    $pfad = '/webhooks' + $(if ($cursor) { '?cursor=' + [uri]::EscapeDataString([string]$cursor) } else { '' })
    try { $seite = Invoke-Bb 'GET' $pfad } catch { Stop-Blocked "Browserbase-Webhooks nicht lesbar (HTTP $(Get-HttpStatus $_)); API-Schluessel gueltig?" }
    foreach ($w in @(Get-Prop $seite 'data')) { if ($w) { $hooks.Add($w) } }
    $cursor = Get-Prop $seite 'nextCursor'
    if (-not $cursor) { break }
}
$alt = @($hooks | Where-Object { (Get-Prop $_ 'endpoint') -eq $AltEndpunkt })
Add-Befund 'Browserbase-Webhooks' 'INFO' "$($hooks.Count) im Projekt"
if ($alt.Count -eq 1) {
    Add-Befund 'Webhook alte Adresse' 'INFO' ("$AltEndpunkt, Ereignisse: " + (@(Get-Prop $alt[0] 'eventTypes') -join ', '))
} else {
    Add-Befund 'Webhook alte Adresse' 'INFO' "kein Webhook auf $AltEndpunkt"
}

# 3. Cloudflare lesen (Konto, workers.dev-Subdomain, Worker, KV)
function Invoke-Cf([string]$Methode, [string]$Pfad, [string]$Token, $Body = $null) {
    $p = @{ Method = $Methode; Uri = ($CfApi + $Pfad); Headers = @{ Authorization = "Bearer $Token" }; TimeoutSec = 30 }
    if ($null -ne $Body) { $p.ContentType = 'application/json'; $p.Body = ($Body | ConvertTo-Json -Depth 6 -Compress) }
    Invoke-RestMethod @p
}
$cf = $null
foreach ($name in @('CLOUDFLARE_API_TOKEN', 'CLOUDFLARE_ACCOUNT_API_TOKEN')) {
    $t = Get-EnvWert $CfEnv $name
    if (-not $t) { continue }
    try { $konten = @((Invoke-Cf 'GET' '/accounts' $t).result) } catch { continue }
    foreach ($a in $konten) {
        try {
            $ws = @((Invoke-Cf 'GET' "/accounts/$($a.id)/workers/scripts" $t).result | Where-Object { $_ })
            if ($ws.Count -gt 0) { $cf = [pscustomobject]@{ Token = $t; TokenName = $name; Konto = $a.id; KontoName = $a.name }; break }
        } catch { }
    }
    if ($cf) { break }
}
if (-not $cf) { Stop-Blocked 'kein Token aus cloudflare.env kann Worker lesen' }
try { $sub = [string](Invoke-Cf 'GET' "/accounts/$($cf.Konto)/workers/subdomain" $cf.Token).result.subdomain } catch { Stop-Blocked 'workers.dev-Subdomain des Kontos nicht lesbar' }
if (-not $sub) { Stop-Blocked 'Konto hat keine workers.dev-Subdomain' }
$Url = "https://$WorkerName.$sub.workers.dev/"
$workerStand = 'NEU'
try {
    $s = (Invoke-Cf 'GET' "/accounts/$($cf.Konto)/workers/scripts/$WorkerName/settings" $cf.Token).result
    $marke = @($s.bindings | Where-Object { $_ -and $_.name -eq 'LANA_BB_WEBHOOK_SHA' } | ForEach-Object { Get-Prop $_ 'text' })
    $workerStand = if ($marke.Count -gt 0 -and $marke[0] -eq $WorkerSha) { 'VORHANDEN_GLEICH' } else { 'CONFLICT' }
} catch {
    if ((Get-HttpStatus $_) -ne 404) { Stop-Blocked "Worker $WorkerName nicht pruefbar (HTTP $(Get-HttpStatus $_))" }
}
Add-Befund "Worker $WorkerName" ($(if ($workerStand -eq 'CONFLICT') { 'CONFLICT' } else { 'OK' })) ($(switch ($workerStand) { 'NEU' { 'existiert noch nicht, wird angelegt' } 'VORHANDEN_GLEICH' { 'existiert mit genau diesem Code' } default { 'existiert mit anderem Code, wird nicht ueberschrieben' } }))
try { $ns = @((Invoke-Cf 'GET' "/accounts/$($cf.Konto)/storage/kv/namespaces?per_page=100" $cf.Token).result | Where-Object { $_ -and $_.title -eq $KvTitel }) }
catch { Stop-Blocked "KV-Namespaces nicht lesbar (HTTP $(Get-HttpStatus $_))" }
$kvId = if ($ns.Count -gt 0) { [string]$ns[0].id } else { $null }
Add-Befund "KV $KvTitel" 'OK' ($(if ($kvId) { 'existiert, wird verwendet' } else { 'existiert noch nicht, wird angelegt' }))
Add-Befund 'Endpunkt-Adresse' 'INFO' $Url
$schonUmgestellt = @($hooks | Where-Object { (Get-Prop $_ 'endpoint') -eq $Url }).Count -eq 1
if ($schonUmgestellt) { Add-Befund 'Browserbase-Webhook' 'OK' 'zeigt bereits auf die Worker-Adresse' }

Write-Host ''
Write-Host "Cloudflare-Konto '$($cf.KontoName)', Token $($cf.TokenName) (Wert nicht ausgegeben); Worker-Code SHA-256 $WorkerSha"
$befunde | Format-Table -AutoSize -Wrap

$bericht = [ordered]@{
    auftrag = 'A-20261202-BROWSERBASE'; erstellt = (Get-Date).ToString('o'); modus = $(if ($Apply) { 'Apply' } else { 'DryRun' })
    worker = $WorkerName; worker_sha256 = $WorkerSha; endpunkt = $Url; bisheriger_endpunkt = $(if ($alt.Count -eq 1) { $AltEndpunkt } else { $null })
    befunde = $befunde; schritte = [Collections.Generic.List[object]]::new()
}
function Save-Bericht([string]$Status) {
    $bericht.status = $Status
    $out = Join-Path $Audit ('browserbase-webhook-{0}.json' -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
    if (-not (Test-Path -LiteralPath $out)) { $bericht | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $out -Encoding utf8NoBOM }
    return $out
}

$konflikte = @($befunde | Where-Object { $_.Status -eq 'CONFLICT' })
if (-not $Apply) {
    Write-Host 'Geplant bei -Apply:'
    Write-Host "  1. KV-Namespace $KvTitel anlegen (nur wenn er fehlt)"
    Write-Host "  2. Worker $WorkerName hochladen (nur wenn NEU), Bindungen: Secret BROWSERBASE_WEBHOOK_SECRET, KV EVENTS, Marke LANA_BB_WEBHOOK_SHA"
    Write-Host "  3. workers.dev-Adresse einschalten und warten, bis $Url configured=true und storage=true meldet"
    Write-Host '  4. Selbsttest: signierte Probe-Zustellung -> 204, Wiederholung -> 204 als Duplikat, falsche Signatur -> 401'
    Write-Host "  5. Nur mit -UmstellenBrowserbase: Browserbase-Webhook von $AltEndpunkt auf die Worker-Adresse umstellen und zuruecklesen"
    if ($konflikte.Count -gt 0) { Write-Host "  Apply ist gesperrt: $($konflikte.Count) CONFLICT oben zuerst loesen." }
    $out = Save-Bericht 'DRYRUN'
    Write-Host "status=DRYRUN | changes_applied=false | secrets_printed=false | bericht=$out"
    exit 3
}

if ($konflikte.Count -gt 0) { $null = Save-Bericht 'BLOCKED'; Stop-Blocked "$($konflikte.Count) CONFLICT; nichts geaendert" }
$frage = if ($UmstellenBrowserbase) { 'Worker anlegen UND Browserbase-Webhook umstellen?' } else { 'Oeffentlichen Webhook-Empfaenger anlegen?' }
if ((Read-Host "$frage Zum Ausfuehren JA eingeben") -cne 'JA') { $null = Save-Bericht 'ABGEBROCHEN'; Write-Host 'Abgebrochen, nichts geaendert.'; exit 1 }

# 4a. KV-Namespace
if (-not $kvId) {
    try { $kvId = [string](Invoke-Cf 'POST' "/accounts/$($cf.Konto)/storage/kv/namespaces" $cf.Token @{ title = $KvTitel }).result.id }
    catch { $null = Save-Bericht 'FAIL'; Stop-Blocked "KV-Namespace nicht angelegt (HTTP $(Get-HttpStatus $_)); fehlt dem Token das Recht Workers KV Storage: Edit?" }
    $bericht.schritte.Add('kv_angelegt')
    Write-Host "KV-Namespace $KvTitel angelegt."
}

# 4b. Worker hochladen
if ($workerStand -eq 'NEU') {
    $meta = [ordered]@{
        main_module = 'worker.mjs'; compatibility_date = $CompatDate
        bindings = @(
            [ordered]@{ type = 'secret_text'; name = 'BROWSERBASE_WEBHOOK_SECRET'; text = $WhSecret },
            [ordered]@{ type = 'kv_namespace'; name = 'EVENTS'; namespace_id = $kvId },
            [ordered]@{ type = 'plain_text'; name = 'LANA_BB_WEBHOOK_SHA'; text = $WorkerSha }
        )
    } | ConvertTo-Json -Depth 5
    $client = [System.Net.Http.HttpClient]::new()
    try {
        $mp = [System.Net.Http.MultipartFormDataContent]::new()
        $mp.Add([System.Net.Http.StringContent]::new($meta, [Text.Encoding]::UTF8, 'application/json'), 'metadata')
        $code = [System.Net.Http.ByteArrayContent]::new([Text.Encoding]::UTF8.GetBytes($WorkerCode))
        $code.Headers.ContentType = [System.Net.Http.Headers.MediaTypeHeaderValue]::Parse('application/javascript+module')
        $mp.Add($code, 'worker.mjs', 'worker.mjs')
        $req = [System.Net.Http.HttpRequestMessage]::new([System.Net.Http.HttpMethod]::Put, "$CfApi/accounts/$($cf.Konto)/workers/scripts/$WorkerName")
        $req.Headers.Authorization = [System.Net.Http.Headers.AuthenticationHeaderValue]::new('Bearer', $cf.Token)
        $req.Content = $mp
        $resp = $client.SendAsync($req).GetAwaiter().GetResult()
    } finally { $client.Dispose() }
    $meta = $null
    if (-not $resp.IsSuccessStatusCode) {
        $null = Save-Bericht 'FAIL'
        Stop-Blocked "Worker-Upload abgelehnt (HTTP $([int]$resp.StatusCode)); fehlt dem Token das Recht Workers Scripts: Edit?"
    }
    $bericht.schritte.Add('worker_hochgeladen')
    Write-Host "Worker $WorkerName hochgeladen."
}

# 4c. workers.dev einschalten und warten
try { $null = Invoke-Cf 'POST' "/accounts/$($cf.Konto)/workers/scripts/$WorkerName/subdomain" $cf.Token ([ordered]@{ enabled = $true; previews_enabled = $false }) }
catch { $null = Save-Bericht 'FAIL'; Stop-Blocked "workers.dev-Adresse nicht einschaltbar (HTTP $(Get-HttpStatus $_))" }
$bereit = $false
for ($i = 0; $i -lt 24 -and -not $bereit; $i++) {
    try { $h = Invoke-RestMethod -Uri $Url -TimeoutSec 10; $bereit = ((Get-Prop $h 'worker') -eq $WorkerName -and (Get-Prop $h 'configured') -eq $true -and (Get-Prop $h 'storage') -eq $true) } catch { }
    if (-not $bereit) { Start-Sleep -Seconds 5 }
}
if (-not $bereit) { $null = Save-Bericht 'FAIL'; Stop-Blocked "Worker meldet nach 2 Minuten nicht configured=true und storage=true unter $Url" }
$bericht.schritte.Add('workers_dev_erreichbar')

# 4d. Selbsttest mit signierter Probe-Zustellung (Typ lana.selftest, wird 7 Tage in KV gehalten)
function Test-BbEmpfaenger([string]$Ziel, [byte[]]$Schluessel) {
    $probeId = 'lana-selftest-' + [guid]::NewGuid().ToString('N')
    $probe   = ([ordered]@{ id = $probeId; type = 'lana.selftest'; resourceId = 'lana'; data = [ordered]@{ status = 'SELFTEST' } } | ConvertTo-Json -Compress)
    $zeit    = [string][DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    $msgId   = 'msg_' + $probeId
    $senden = {
        param([string]$Signatur)
        $kopf = @{ 'webhook-id' = $msgId; 'webhook-timestamp' = $zeit; 'webhook-signature' = $Signatur }
        Invoke-WebRequest -Method Post -Uri $Ziel -Headers $kopf -ContentType 'application/json' -Body $probe -SkipHttpErrorCheck -TimeoutSec 20
    }
    $sig = New-BbSignatur $Schluessel $msgId $zeit $probe
    $r1 = & $senden $sig
    $r2 = & $senden $sig
    $r3 = & $senden (New-BbSignatur ([byte[]](1..32)) $msgId $zeit $probe)
    $dup = @($r2.Headers.GetEnumerator() | Where-Object { $_.Key -ieq 'X-Lana-Duplicate' } | ForEach-Object { $_.Value }) -contains '1'
    return [ordered]@{ gueltig_204 = ([int]$r1.StatusCode -eq 204); duplikat_erkannt = ([int]$r2.StatusCode -eq 204 -and $dup); falsch_401 = ([int]$r3.StatusCode -eq 401) }
}
$selbsttest = Test-BbEmpfaenger $Url $WhKey
$bericht.selbsttest = $selbsttest
$selbsttest.GetEnumerator() | ForEach-Object { [pscustomobject]@{ Selbsttest = $_.Key; OK = $_.Value } } | Format-Table -AutoSize
if ($selbsttest.Values -contains $false) { $null = Save-Bericht 'SELBSTTEST_FAIL'; Stop-Blocked 'Selbsttest fehlgeschlagen; Browserbase-Webhook wurde nicht umgestellt' }
$bericht.schritte.Add('selbsttest_ok')

# 4e. Browserbase-Webhook umstellen (nur mit eigenem Schalter)
$umgestellt = $schonUmgestellt
if ($UmstellenBrowserbase -and -not $schonUmgestellt) {
    if ($alt.Count -ne 1) { $null = Save-Bericht 'BLOCKED'; Stop-Blocked "kein Browserbase-Webhook auf $AltEndpunkt gefunden; nichts umgestellt" }
    $hookId = [string](Get-Prop $alt[0] 'id')
    try { $null = Invoke-Bb 'PATCH' "/webhooks/$hookId" @{ endpoint = $Url } }
    catch { $null = Save-Bericht 'FAIL'; Stop-Blocked "Browserbase hat die neue Adresse nicht angenommen (HTTP $(Get-HttpStatus $_))" }
    $umgestellt = ([string](Get-Prop (Invoke-Bb 'GET' "/webhooks/$hookId") 'endpoint')) -eq $Url
    $bericht.schritte.Add('browserbase_umgestellt')
}

# 5. Readback
$s2    = (Invoke-Cf 'GET' "/accounts/$($cf.Konto)/workers/scripts/$WorkerName/settings" $cf.Token).result
$marke = @($s2.bindings | Where-Object { $_ -and $_.name -eq 'LANA_BB_WEBHOOK_SHA' } | ForEach-Object { Get-Prop $_ 'text' })
$h2    = Invoke-RestMethod -Uri $Url -TimeoutSec 10
$rb = [ordered]@{
    worker     = ($marke.Count -gt 0 -and $marke[0] -eq $WorkerSha)
    konfig     = ((Get-Prop $h2 'configured') -eq $true -and (Get-Prop $h2 'storage') -eq $true)
    browserbase_auf_worker = $umgestellt
}
$bericht.readback = $rb
$rb.GetEnumerator() | ForEach-Object { [pscustomobject]@{ Readback = $_.Key; OK = $_.Value } } | Format-Table -AutoSize
$pflicht = @($rb.worker, $rb.konfig) + $(if ($UmstellenBrowserbase) { @($rb.browserbase_auf_worker) } else { @() })
$alle = -not ($pflicht -contains $false)
$out = Save-Bericht $(if ($alle) { 'APPLIED_READBACK_OK' } else { 'READBACK_FAIL' })
if (-not $UmstellenBrowserbase -and -not $umgestellt) { Write-Host "Browserbase-Webhook zeigt weiter auf $AltEndpunkt. Umstellen: erneut mit -Apply -UmstellenBrowserbase." }
Write-Host 'Abnahme: eine Function aufrufen; das Ereignis muss in der Webhook-Historie von Browserbase als erfolgreich und im KV lana-browserbase-events erscheinen.'
Write-Host "Ruecknahme: Browserbase-Webhook per PATCH zurueck auf $AltEndpunkt (oder im Dashboard); Worker und KV koennen bleiben oder im Dashboard geloescht werden."
Write-Host "status=$(if ($alle) { 'APPLIED' } else { 'READBACK_FAIL' }) | changes_applied=true | secrets_printed=false | bericht=$out"
exit $(if ($alle) { 0 } else { 1 })
