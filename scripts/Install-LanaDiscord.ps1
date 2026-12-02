#Requires -Version 7
# Auftrags-ID: A-20261201-DISCORD
# Bindet Discord an Lana KI an: Worker lana-discord (Cloudflare workers.dev), Slash-Befehl /lana-status und
# Interactions-Endpunkt der Discord-App. Werte nur aus env\discord.env und env\cloudflare.env; Werte werden nie ausgegeben.
# Standard: DryRun (nur lesen). -Apply schreibt erst nach getipptem JA (R3: neuer oeffentlicher Endpunkt).
# Der Worker bekommt kein Secret, nur den oeffentlichen Schluessel DISCORD_PUBLIC_KEY. Der Bot-Token bleibt auf dem PC.
# Sperre: Steht der Bot-Token noch in weiteren Dateien unter env\ (Kopien), gilt er als kompromittiert -> kein Apply.
[CmdletBinding()]
param([switch]$Apply)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$Root       = 'C:\Carpuncle Cloud\Lana KI'
$EnvDir     = Join-Path $Root 'env'
$Audit      = Join-Path $Root 'audit'
$DcEnv      = Join-Path $EnvDir 'discord.env'
$CfEnv      = Join-Path $EnvDir 'cloudflare.env'
$WorkerName = 'lana-discord'
$CompatDate = '2026-11-17'
$CfApi      = 'https://api.cloudflare.com/client/v4'
$DcApi      = 'https://discord.com/api/v10'
$Befehl     = [ordered]@{ name = 'lana-status'; type = 1; description = 'Status von Lana KI (nur fuer dich sichtbar)'; default_member_permissions = '0'; contexts = @(0) }

$WorkerCode = @'
// lana-discord 1.0.0 (Auftrag A-20261201-DISCORD): Discord-Interaktionen fuer Lana KI.
// - Prueft jede POST-Anfrage mit Ed25519 gegen DISCORD_PUBLIC_KEY (Pflicht laut Discord), Zeitfenster 5 Minuten.
// - Antwortet auf PING und auf den Slash-Befehl /lana-status (Antwort nur fuer den Aufrufer sichtbar).
// - Speichert keine Secrets: Der Bot-Token bleibt in env\discord.env und wird nur vom Setup-Skript auf dem PC benutzt.
// - Gateway-Status ueber die Service-Bindung GATEWAY (ai-gateway-proxy), sonst ueber die oeffentliche Adresse.
const VERSION = '1.0.0';
const GATEWAY_HEALTH = 'https://gateway.lana-ki.de/health';
const MAX_BODY = 65536;
const MAX_SKEW_S = 300;
const enc = new TextEncoder();

function json(o, s = 200) {
  return new Response(JSON.stringify(o), { status: s, headers: { 'Content-Type': 'application/json' } });
}

function hexToBytes(hex) {
  if (typeof hex !== 'string' || hex.length === 0 || hex.length % 2 !== 0 || !/^[0-9a-fA-F]+$/.test(hex)) return null;
  const out = new Uint8Array(hex.length / 2);
  for (let i = 0; i < out.length; i++) out[i] = parseInt(hex.slice(i * 2, i * 2 + 2), 16);
  return out;
}

export async function verifyDiscord(publicKeyHex, signatureHex, timestamp, body, nowS = Math.floor(Date.now() / 1000)) {
  const key = hexToBytes(publicKeyHex);
  const sig = hexToBytes(signatureHex);
  if (!key || key.length !== 32 || !sig || sig.length !== 64) return false;
  if (!/^\d{1,12}$/.test(timestamp || '') || Math.abs(nowS - Number(timestamp)) > MAX_SKEW_S) return false;
  try {
    const k = await crypto.subtle.importKey('raw', key, { name: 'Ed25519' }, false, ['verify']);
    return await crypto.subtle.verify({ name: 'Ed25519' }, k, sig, enc.encode(timestamp + body));
  } catch {
    return false;
  }
}

async function gatewayZeile(env) {
  try {
    const req = new Request(GATEWAY_HEALTH, { headers: { 'User-Agent': 'lana-discord/' + VERSION } });
    const r = env.GATEWAY ? await env.GATEWAY.fetch(req) : await fetch(req, { signal: AbortSignal.timeout(2500) });
    const d = await r.json().catch(() => ({}));
    return r.ok && d.status === 'ok' ? `Gateway: ok (${d.gateway || 'ohne Namen'})` : `Gateway: HTTP ${r.status}`;
  } catch {
    return 'Gateway: nicht erreichbar';
  }
}

export default {
  async fetch(request, env) {
    if (request.method === 'GET' || request.method === 'HEAD') {
      return json({ status: 'ok', worker: 'lana-discord', version: VERSION });
    }
    if (request.method !== 'POST') return json({ error: 'method_not_allowed' }, 405);

    const body = await request.text();
    if (body.length > MAX_BODY) return json({ error: 'too_large' }, 413);
    const ok = await verifyDiscord(env.DISCORD_PUBLIC_KEY, request.headers.get('X-Signature-Ed25519'),
      request.headers.get('X-Signature-Timestamp'), body);
    if (!ok) return new Response('invalid request signature', { status: 401 });

    let i;
    try { i = JSON.parse(body); } catch { return json({ error: 'bad_json' }, 400); }

    if (i.type === 1) return json({ type: 1 });
    if (i.type === 2 && i.data && i.data.name === 'lana-status') {
      const zeilen = [`Lana KI · lana-discord ${VERSION}`, await gatewayZeile(env), `Zeit (UTC): ${new Date().toISOString()}`];
      return json({ type: 4, data: { content: zeilen.join('\n'), flags: 64 } });
    }
    if (i.type === 2) return json({ type: 4, data: { content: 'Unbekannter Befehl.', flags: 64 } });
    return json({ error: 'unsupported_interaction' }, 400);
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

$befunde = [Collections.Generic.List[object]]::new()
function Add-Befund([string]$Pruefung, [string]$Status, [string]$Detail) {
    $befunde.Add([pscustomobject]@{ Pruefung = $Pruefung; Status = $Status; Detail = $Detail })
}

# 1. Dateien und Werte (nur Existenz und Format)
foreach ($p in @($Root, $EnvDir, $Audit, $DcEnv, $CfEnv)) { if (-not (Test-Path -LiteralPath $p)) { Stop-Blocked "nicht gefunden: $p" } }
$PubKey = Get-EnvWert $DcEnv 'DISCORD_PUBLIC_KEY'
$AppId  = Get-EnvWert $DcEnv 'DISCORD_APP_ID'
if (-not $AppId) { $AppId = Get-EnvWert $DcEnv 'DISCORD_CLIENT_ID' }
$BotTok = Get-EnvWert $DcEnv 'DISCORD_BOT_TOKEN'
if (-not $PubKey -or $PubKey -notmatch '^[0-9a-fA-F]{64}$') { Stop-Blocked 'DISCORD_PUBLIC_KEY fehlt in env\discord.env oder hat nicht 64 Hex-Zeichen' }
if (-not $AppId -or $AppId -notmatch '^\d{17,20}$') { Stop-Blocked 'DISCORD_APP_ID / DISCORD_CLIENT_ID fehlt in env\discord.env oder ist keine Discord-ID' }
if (-not $BotTok) { Stop-Blocked 'DISCORD_BOT_TOKEN fehlt in env\discord.env' }
Add-Befund 'env\discord.env' 'OK' 'Public Key, App-ID und Bot-Token vorhanden (Werte nicht ausgegeben)'

# 2. Kopien des Bot-Tokens unter env\ (Rotationspruefung, nur Vergleich im Speicher)
$kopien = 0
foreach ($f in Get-ChildItem -LiteralPath $EnvDir -File -Recurse) {
    if ($f.FullName -ieq $DcEnv) { continue }
    try { foreach ($zeile in [IO.File]::ReadLines($f.FullName)) { if ($zeile.Contains($BotTok)) { $kopien++; break } } } catch { }
}
if ($kopien -gt 0) {
    Add-Befund 'Bot-Token-Kopien' 'CONFLICT' "derselbe Token steht in $kopien weiteren Dateien unter env\ -> gilt als kompromittiert; in der Discord-Entwicklerkonsole neu setzen und nur in env\discord.env eintragen"
} else {
    Add-Befund 'Bot-Token-Kopien' 'OK' 'keine weitere Datei unter env\ enthaelt diesen Token'
}

# 3. Discord lesen (App, Public Key, bisheriger Endpunkt)
function Invoke-Dc([string]$Methode, [string]$Pfad, $Body = $null) {
    $p = @{ Method = $Methode; Uri = ($DcApi + $Pfad); Headers = @{ Authorization = "Bot $BotTok" }; UserAgent = 'DiscordBot (https://lana-ki.de, 1.0)'; TimeoutSec = 30 }
    if ($null -ne $Body) { $p.ContentType = 'application/json'; $p.Body = ($Body | ConvertTo-Json -Depth 6 -Compress) }
    Invoke-RestMethod @p
}
try { $app = Invoke-Dc 'GET' '/applications/@me' }
catch { Stop-Blocked "Discord lehnt den Bot-Token ab (HTTP $(Get-HttpStatus $_))" }
$appIdLive = [string](Get-Prop $app 'id')
$verifyKey = [string](Get-Prop $app 'verify_key')
$altUrl    = [string](Get-Prop $app 'interactions_endpoint_url')
Add-Befund 'Discord-App' ($(if ($appIdLive -eq $AppId) { 'OK' } else { 'CONFLICT' })) ($(if ($appIdLive -eq $AppId) { "App '$(Get-Prop $app 'name')' passt zur App-ID in env" } else { 'Bot-Token gehoert zu einer anderen App als DISCORD_APP_ID' }))
Add-Befund 'Public Key' ($(if ($verifyKey -ieq $PubKey) { 'OK' } else { 'CONFLICT' })) ($(if ($verifyKey -ieq $PubKey) { 'env-Wert gleich dem Schluessel der App' } else { 'DISCORD_PUBLIC_KEY in env passt nicht zur App' }))
Add-Befund 'Bisheriger Endpunkt' 'INFO' ($(if ($altUrl) { $altUrl } else { 'keiner gesetzt' }))

# 4. Cloudflare lesen (Konto, workers.dev-Subdomain, vorhandener Worker)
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
    $marke = @($s.bindings | Where-Object { $_ -and $_.name -eq 'LANA_DISCORD_SHA' } | ForEach-Object { Get-Prop $_ 'text' })
    $workerStand = if ($marke.Count -gt 0 -and $marke[0] -eq $WorkerSha) { 'VORHANDEN_GLEICH' } else { 'CONFLICT' }
} catch {
    if ((Get-HttpStatus $_) -ne 404) { Stop-Blocked "Worker $WorkerName nicht pruefbar (HTTP $(Get-HttpStatus $_))" }
}
Add-Befund "Worker $WorkerName" ($(if ($workerStand -eq 'CONFLICT') { 'CONFLICT' } else { 'OK' })) ($(switch ($workerStand) { 'NEU' { 'existiert noch nicht, wird angelegt' } 'VORHANDEN_GLEICH' { 'existiert mit genau diesem Code' } default { 'existiert mit anderem Code, wird nicht ueberschrieben' } }))
Add-Befund 'Endpunkt-Adresse' 'INFO' $Url

Write-Host ''
Write-Host "Cloudflare-Konto '$($cf.KontoName)', Token $($cf.TokenName) (Wert nicht ausgegeben); Worker-Code SHA-256 $WorkerSha"
$befunde | Format-Table -AutoSize -Wrap

$bericht = [ordered]@{
    auftrag = 'A-20261201-DISCORD'; erstellt = (Get-Date).ToString('o'); modus = $(if ($Apply) { 'Apply' } else { 'DryRun' })
    worker = $WorkerName; worker_sha256 = $WorkerSha; endpunkt = $Url; bisheriger_endpunkt = $altUrl
    befunde = $befunde; schritte = [Collections.Generic.List[object]]::new()
}
function Save-Bericht([string]$Status) {
    $bericht.status = $Status
    $out = Join-Path $Audit ('discord-setup-{0}.json' -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
    if (-not (Test-Path -LiteralPath $out)) { $bericht | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $out -Encoding utf8NoBOM }
    return $out
}

$konflikte = @($befunde | Where-Object { $_.Status -eq 'CONFLICT' })
if (-not $Apply) {
    Write-Host 'Geplant bei -Apply:'
    Write-Host "  1. Worker $WorkerName hochladen (nur wenn NEU), Bindungen: DISCORD_PUBLIC_KEY, LANA_DISCORD_SHA, Service GATEWAY -> ai-gateway-proxy"
    Write-Host "  2. workers.dev-Adresse einschalten und auf Antwort warten: $Url"
    Write-Host '  3. Slash-Befehl /lana-status registrieren (nur Server-Admins, Antwort nur fuer den Aufrufer)'
    Write-Host '  4. Interactions-Endpunkt der App auf die Worker-Adresse setzen (Discord prueft sofort per Signatur-PING)'
    Write-Host '  5. Readback: Endpunkt, Befehl und Worker-Marke'
    if ($konflikte.Count -gt 0) { Write-Host "  Apply ist gesperrt: $($konflikte.Count) CONFLICT oben zuerst loesen." }
    $out = Save-Bericht 'DRYRUN'
    Write-Host "status=DRYRUN | changes_applied=false | secrets_printed=false | bericht=$out"
    exit 3
}

if ($konflikte.Count -gt 0) { $null = Save-Bericht 'BLOCKED'; Stop-Blocked "$($konflikte.Count) CONFLICT; nichts geaendert" }
if ((Read-Host 'Oeffentlichen Discord-Endpunkt anlegen? Zum Ausfuehren JA eingeben') -cne 'JA') { $null = Save-Bericht 'ABGEBROCHEN'; Write-Host 'Abgebrochen, nichts geaendert.'; exit 1 }

# 5a. Worker hochladen
if ($workerStand -eq 'NEU') {
    $meta = [ordered]@{
        main_module = 'worker.mjs'; compatibility_date = $CompatDate
        bindings = @(
            [ordered]@{ type = 'plain_text'; name = 'DISCORD_PUBLIC_KEY'; text = $PubKey },
            [ordered]@{ type = 'plain_text'; name = 'LANA_DISCORD_SHA'; text = $WorkerSha },
            [ordered]@{ type = 'service'; name = 'GATEWAY'; service = 'ai-gateway-proxy' }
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
        $txt = $resp.Content.ReadAsStringAsync().GetAwaiter().GetResult()
    } finally { $client.Dispose() }
    if (-not $resp.IsSuccessStatusCode) {
        $null = Save-Bericht 'FAIL'
        Stop-Blocked "Worker-Upload abgelehnt (HTTP $([int]$resp.StatusCode)); fehlt dem Token das Recht Workers Scripts: Edit?"
    }
    $bericht.schritte.Add('worker_hochgeladen')
    Write-Host "Worker $WorkerName hochgeladen."
}

# 5b. workers.dev einschalten und warten
try { $null = Invoke-Cf 'POST' "/accounts/$($cf.Konto)/workers/scripts/$WorkerName/subdomain" $cf.Token ([ordered]@{ enabled = $true; previews_enabled = $false }) }
catch { $null = Save-Bericht 'FAIL'; Stop-Blocked "workers.dev-Adresse nicht einschaltbar (HTTP $(Get-HttpStatus $_))" }
$bereit = $false
for ($i = 0; $i -lt 24 -and -not $bereit; $i++) {
    try { $h = Invoke-RestMethod -Uri $Url -TimeoutSec 10; $bereit = ((Get-Prop $h 'worker') -eq $WorkerName) } catch { }
    if (-not $bereit) { Start-Sleep -Seconds 5 }
}
if (-not $bereit) { $null = Save-Bericht 'FAIL'; Stop-Blocked "Worker antwortet nach 2 Minuten nicht unter $Url" }
$bericht.schritte.Add('workers_dev_erreichbar')

# 5c. Slash-Befehl registrieren (gleicher Name ersetzt den alten Eintrag)
try { $null = Invoke-Dc 'POST' "/applications/$AppId/commands" $Befehl }
catch { $null = Save-Bericht 'FAIL'; Stop-Blocked "Slash-Befehl nicht registriert (HTTP $(Get-HttpStatus $_))" }
$bericht.schritte.Add('befehl_registriert')

# 5d. Interactions-Endpunkt setzen (Discord sendet sofort einen signierten PING an den Worker)
try { $null = Invoke-Dc 'PATCH' '/applications/@me' @{ interactions_endpoint_url = $Url } }
catch {
    $null = Save-Bericht 'FAIL'
    $msg = if ($_.ErrorDetails -and $_.ErrorDetails.Message) { $_.ErrorDetails.Message.Substring(0, [Math]::Min(300, $_.ErrorDetails.Message.Length)) } else { '' }
    Stop-Blocked "Discord hat den Endpunkt nicht angenommen (HTTP $(Get-HttpStatus $_)) $msg"
}
$bericht.schritte.Add('endpunkt_gesetzt')

# 6. Readback
$app2  = Invoke-Dc 'GET' '/applications/@me'
$cmds  = @(Invoke-Dc 'GET' "/applications/$AppId/commands" | ForEach-Object { $_ })
$s2    = (Invoke-Cf 'GET' "/accounts/$($cf.Konto)/workers/scripts/$WorkerName/settings" $cf.Token).result
$marke = @($s2.bindings | Where-Object { $_ -and $_.name -eq 'LANA_DISCORD_SHA' } | ForEach-Object { Get-Prop $_ 'text' })
$rb = [ordered]@{
    endpunkt = ([string](Get-Prop $app2 'interactions_endpoint_url') -eq $Url)
    befehl   = (@($cmds | Where-Object { (Get-Prop $_ 'name') -eq 'lana-status' }).Count -eq 1)
    worker   = ($marke.Count -gt 0 -and $marke[0] -eq $WorkerSha)
}
$bericht.readback = $rb
$rb.GetEnumerator() | ForEach-Object { [pscustomobject]@{ Readback = $_.Key; OK = $_.Value } } | Format-Table -AutoSize
$alle = -not ($rb.Values -contains $false)
$out = Save-Bericht $(if ($alle) { 'APPLIED_READBACK_OK' } else { 'READBACK_FAIL' })
Write-Host 'Abnahme: In Discord auf einem Server mit der App /lana-status eingeben. Erst die Antwort dort gilt als Nachweis.'
Write-Host "Ruecknahme: bisheriger Endpunkt steht im Bericht; in der Discord-Entwicklerkonsole zuruecksetzen."
Write-Host "status=$(if ($alle) { 'APPLIED' } else { 'READBACK_FAIL' }) | changes_applied=true | secrets_printed=false | bericht=$out"
exit $(if ($alle) { 0 } else { 1 })
