#Requires -Version 7
<#
.SYNOPSIS
    Prueft ein GitHub-App-Manifest (JSON) gegen die Carpuncle-Regeln. Nur lesend, ohne Netzwerk.

.DESCRIPTION
    Fuehrt die Pruefungen M01 bis M16 aus und meldet je Pruefung PASS, FAIL, WARN oder INFO.
    M08 ist der LANA_RUNTIME_GUARD: Webhook-, Callback-, Redirect- und Setup-URLs duerfen nicht
    auf Lana-Domains (inklusive Subdomains) zeigen; Hosts unter workers.dev werden als WARN gemeldet.

    Das Skript gibt keine vollstaendigen Manifestinhalte aus. Bei Geheimnis-Verdacht (M10) und
    Platzhaltern (M05) wird nur der JSON-Pfad genannt, nie der Wert.

    Exitcodes:
      0 = kein FAIL
      1 = mindestens ein FAIL
      2 = Datei fehlt oder unlesbar (inklusive ungueltiges JSON oder Wurzel kein Objekt)

    Exitcode 0 belegt nur die Manifestpruefung, keinen Funktionsnachweis der App.

.PARAMETER ManifestPath
    Pfad zur Manifestdatei, ueblicherweise
    C:\Carpuncle Cloud\Lana KI\config\github-app-SLUG.manifest.json

.PARAMETER LanaDomains
    Domains, die als Lana-/Carpuncle-Infrastruktur gelten (jeweils inklusive Subdomains).
    Standard: Cloudflare-Zonen laut Stand 20.11.2026.

.PARAMETER AsJson
    Ergebnis als JSON statt als Tabelle ausgeben.

.EXAMPLE
    pwsh -NoProfile -File .\Test-GitHubAppManifest.ps1 -ManifestPath 'C:\Carpuncle Cloud\Lana KI\config\github-app-carpuncle-issues-lesen.manifest.json'
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string]$ManifestPath,

    [string[]]$LanaDomains = @('lana-ki.de', 'lana-ki.app', 'carpu.org', 'carpu.eu', 'carpuncle.de', 'carpuncle.eu'),

    [switch]$AsJson
)

$ErrorActionPreference = 'Stop'

# ---------------------------------------------------------------------------
# Grundlagen
# ---------------------------------------------------------------------------

$script:ergebnisse = [System.Collections.Generic.List[object]]::new()

$bekannteWurzelschluessel = @(
    'name', 'url', 'hook_attributes', 'redirect_url', 'callback_urls', 'setup_url',
    'description', 'public', 'default_events', 'default_permissions',
    'request_oauth_on_install', 'setup_on_update'
)

# Bei Aufruf per 'pwsh -File' kommt eine Liste als ein Text mit Kommas an; daher zusaetzlich trennen.
$normierteLanaDomains = @(
    $LanaDomains |
        ForEach-Object { $_ -split ',' } |
        Where-Object { -not [string]::IsNullOrWhiteSpace($_) } |
        ForEach-Object { $_.Trim().Trim('.').ToLowerInvariant() } |
        Select-Object -Unique
)

function Add-Ergebnis {
    param(
        [Parameter(Mandatory)][string]$Id,
        [Parameter(Mandatory)][ValidateSet('PASS', 'FAIL', 'WARN', 'INFO')][string]$Status,
        [Parameter(Mandatory)][string]$Meldung
    )
    $script:ergebnisse.Add([pscustomobject]@{
            ID      = $Id
            Status  = $Status
            Meldung = $Meldung
        })
}

function Test-IstText {
    param($Wert)
    return ($Wert -is [string]) -and -not [string]::IsNullOrWhiteSpace($Wert)
}

function Get-KindPfad {
    param([string]$Pfad, [string]$Schluessel)
    if ($Schluessel -match '^[A-Za-z_][A-Za-z0-9_]*$') {
        return ('{0}.{1}' -f $Pfad, $Schluessel)
    }
    return ("{0}['{1}']" -f $Pfad, ($Schluessel -replace "'", "''"))
}

function Get-JsonEintraege {
    # Liefert alle Schluessel (Art 'Schluessel') und alle Textwerte (Art 'Text') mit JSON-Pfad.
    param($Wert, [string]$Pfad)
    if ($Wert -is [System.Collections.IDictionary]) {
        foreach ($schluessel in @($Wert.get_Keys())) {
            $kindPfad = Get-KindPfad -Pfad $Pfad -Schluessel ([string]$schluessel)
            [pscustomobject]@{ Art = 'Schluessel'; Pfad = $kindPfad; ElternPfad = $Pfad; Name = [string]$schluessel; Wert = $null }
            Get-JsonEintraege -Wert $Wert[$schluessel] -Pfad $kindPfad
        }
    }
    elseif ($Wert -is [string]) {
        [pscustomobject]@{ Art = 'Text'; Pfad = $Pfad; ElternPfad = $null; Name = $null; Wert = $Wert }
    }
    elseif ($Wert -is [System.Collections.IList]) {
        for ($i = 0; $i -lt $Wert.Count; $i++) {
            Get-JsonEintraege -Wert $Wert[$i] -Pfad ('{0}[{1}]' -f $Pfad, $i)
        }
    }
}

function Get-UrlObjekt {
    # Absolute URL oder $null.
    param([string]$Text)
    $uri = $null
    if ([uri]::TryCreate($Text, [System.UriKind]::Absolute, [ref]$uri)) {
        return $uri
    }
    return $null
}

function Get-UrlHost {
    # Host einer URL, auch wenn das Schema fehlt (fuer den LANA_RUNTIME_GUARD); sonst $null.
    param([string]$Text)
    $kandidaten = @($Text.Trim())
    if ($Text -notmatch '^[A-Za-z][A-Za-z0-9+.-]*://') {
        $kandidaten += ('https://' + $Text.Trim())
    }
    foreach ($kandidat in $kandidaten) {
        $uri = Get-UrlObjekt -Text $kandidat
        if ($null -ne $uri -and -not [string]::IsNullOrEmpty($uri.Host)) {
            return $uri.IdnHost.ToLowerInvariant().TrimEnd('.')
        }
    }
    return $null
}

function Get-PassendeDomain {
    # Liefert die Domain aus der Liste, unter der der Host liegt (gleich oder Subdomain), sonst $null.
    param([string]$HostName, [string[]]$Domains)
    foreach ($domain in $Domains) {
        if ($HostName -eq $domain -or $HostName.EndsWith('.' + $domain)) {
            return $domain
        }
    }
    return $null
}

function Write-Bericht {
    param([int]$ExitCode)
    $anzahl = [ordered]@{
        PASS = @($script:ergebnisse | Where-Object Status -EQ 'PASS').Count
        FAIL = @($script:ergebnisse | Where-Object Status -EQ 'FAIL').Count
        WARN = @($script:ergebnisse | Where-Object Status -EQ 'WARN').Count
        INFO = @($script:ergebnisse | Where-Object Status -EQ 'INFO').Count
    }
    if ($AsJson) {
        [ordered]@{
            manifest        = $ManifestPath
            ergebnisse      = @($script:ergebnisse)
            zusammenfassung = [ordered]@{
                PASS     = $anzahl.PASS
                FAIL     = $anzahl.FAIL
                WARN     = $anzahl.WARN
                INFO     = $anzahl.INFO
                exitcode = $ExitCode
            }
        } | ConvertTo-Json -Depth 5 | Write-Output
    }
    else {
        Write-Output ('Manifest: {0}' -f $ManifestPath)
        $script:ergebnisse |
            Format-Table -Property ID, Status, Meldung -AutoSize -Wrap |
            Out-String -Width 220 |
            Write-Output
        Write-Output ('Zusammenfassung: PASS={0} FAIL={1} WARN={2} INFO={3} | Exitcode {4}' -f $anzahl.PASS, $anzahl.FAIL, $anzahl.WARN, $anzahl.INFO, $ExitCode)
        Write-Output 'Hinweis: Exitcode 0 belegt nur die Manifestpruefung, keinen Funktionsnachweis der App.'
    }
}

# ---------------------------------------------------------------------------
# M01 JSON lesbar, Wurzel ist Objekt
# ---------------------------------------------------------------------------

$manifest = $null
$m01Fehler = $null
try {
    if (-not (Test-Path -LiteralPath $ManifestPath -PathType Leaf)) {
        $m01Fehler = 'Datei nicht gefunden'
    }
    else {
        $text = Get-Content -LiteralPath $ManifestPath -Raw -Encoding utf8
        if ([string]::IsNullOrWhiteSpace($text)) {
            $m01Fehler = 'Datei ist leer'
        }
        else {
            $manifest = ConvertFrom-Json -InputObject $text -AsHashtable -NoEnumerate
            if ($manifest -isnot [System.Collections.IDictionary]) {
                $manifest = $null
                $m01Fehler = 'Wurzel ist kein JSON-Objekt'
            }
        }
    }
}
catch {
    # Fehlermeldungen des JSON-Parsers koennen Inhaltsausschnitte enthalten; nur den Fehlertyp melden.
    $manifest = $null
    $m01Fehler = 'JSON nicht lesbar ({0})' -f $_.Exception.GetType().Name
}

if ($null -ne $m01Fehler) {
    Add-Ergebnis -Id 'M01' -Status 'FAIL' -Meldung $m01Fehler
    Write-Bericht -ExitCode 2
    exit 2
}
Add-Ergebnis -Id 'M01' -Status 'PASS' -Meldung 'JSON lesbar, Wurzel ist ein Objekt'

$eintraege = @(Get-JsonEintraege -Wert $manifest -Pfad '$')
$textEintraege = @($eintraege | Where-Object Art -EQ 'Text')
$schluesselEintraege = @($eintraege | Where-Object Art -EQ 'Schluessel')

# ---------------------------------------------------------------------------
# M02 Pflichtfelder name, url
# ---------------------------------------------------------------------------

$m02Fehler = 0
foreach ($pflicht in @('name', 'url')) {
    if (-not $manifest.Contains($pflicht)) {
        Add-Ergebnis -Id 'M02' -Status 'FAIL' -Meldung ('Pflichtfeld fehlt: {0}' -f $pflicht)
        $m02Fehler++
    }
    elseif (-not (Test-IstText $manifest[$pflicht])) {
        Add-Ergebnis -Id 'M02' -Status 'FAIL' -Meldung ('Pflichtfeld leer oder kein Text: {0}' -f $pflicht)
        $m02Fehler++
    }
}
if ($m02Fehler -eq 0) {
    Add-Ergebnis -Id 'M02' -Status 'PASS' -Meldung 'Pflichtfelder name und url vorhanden'
}

# ---------------------------------------------------------------------------
# M03 name 1-34 Zeichen
# ---------------------------------------------------------------------------

if ($manifest.Contains('name') -and $manifest['name'] -is [string]) {
    $laenge = $manifest['name'].Length
    if ($laenge -ge 1 -and $laenge -le 34) {
        Add-Ergebnis -Id 'M03' -Status 'PASS' -Meldung ('name hat {0} Zeichen (erlaubt 1 bis 34)' -f $laenge)
    }
    else {
        Add-Ergebnis -Id 'M03' -Status 'FAIL' -Meldung ('name hat {0} Zeichen (erlaubt 1 bis 34)' -f $laenge)
    }
}
else {
    Add-Ergebnis -Id 'M03' -Status 'INFO' -Meldung 'nicht pruefbar, name fehlt oder ist kein Text (siehe M02)'
}

# ---------------------------------------------------------------------------
# URL-Felder sammeln (Rolle Startseite oder Laufzeit)
# ---------------------------------------------------------------------------

$urlFelder = [System.Collections.Generic.List[object]]::new()
$m07Typfehler = $false

if ($manifest.Contains('url')) {
    $urlFelder.Add([pscustomobject]@{ Pfad = '$.url'; Wert = $manifest['url']; Rolle = 'Startseite' })
}
foreach ($feld in @('redirect_url', 'setup_url')) {
    if ($manifest.Contains($feld)) {
        $urlFelder.Add([pscustomobject]@{ Pfad = ('$.{0}' -f $feld); Wert = $manifest[$feld]; Rolle = 'Laufzeit' })
    }
}
if ($manifest.Contains('callback_urls')) {
    $callbacks = $manifest['callback_urls']
    if ($callbacks -is [System.Collections.IList]) {
        for ($i = 0; $i -lt $callbacks.Count; $i++) {
            $urlFelder.Add([pscustomobject]@{ Pfad = ('$.callback_urls[{0}]' -f $i); Wert = $callbacks[$i]; Rolle = 'Laufzeit' })
        }
    }
    else {
        $m07Typfehler = $true
        if ($callbacks -is [string]) {
            $urlFelder.Add([pscustomobject]@{ Pfad = '$.callback_urls'; Wert = $callbacks; Rolle = 'Laufzeit' })
        }
    }
}
$hook = $null
if ($manifest.Contains('hook_attributes') -and $manifest['hook_attributes'] -is [System.Collections.IDictionary]) {
    $hook = $manifest['hook_attributes']
    if ($hook.Contains('url')) {
        $urlFelder.Add([pscustomobject]@{ Pfad = '$.hook_attributes.url'; Wert = $hook['url']; Rolle = 'Laufzeit' })
    }
}

# ---------------------------------------------------------------------------
# M04 URL-Felder absolut und https
# ---------------------------------------------------------------------------

$m04Befunde = 0
foreach ($feld in $urlFelder) {
    if ($feld.Wert -isnot [string]) {
        Add-Ergebnis -Id 'M04' -Status 'FAIL' -Meldung ('{0}: kein Text' -f $feld.Pfad)
        $m04Befunde++
        continue
    }
    if ([string]::IsNullOrWhiteSpace($feld.Wert)) {
        if ($feld.Pfad -ne '$.url') {
            Add-Ergebnis -Id 'M04' -Status 'WARN' -Meldung ('{0}: leerer Wert, Schluessel weglassen' -f $feld.Pfad)
            $m04Befunde++
        }
        continue
    }
    $uri = Get-UrlObjekt -Text $feld.Wert
    if ($null -eq $uri -or [string]::IsNullOrEmpty($uri.Host)) {
        Add-Ergebnis -Id 'M04' -Status 'FAIL' -Meldung ('{0}: keine absolute URL' -f $feld.Pfad)
        $m04Befunde++
    }
    elseif ($uri.Scheme -ne 'https') {
        Add-Ergebnis -Id 'M04' -Status 'FAIL' -Meldung ('{0}: Schema {1} statt https' -f $feld.Pfad, $uri.Scheme)
        $m04Befunde++
    }
}
if ($m04Befunde -eq 0) {
    Add-Ergebnis -Id 'M04' -Status 'PASS' -Meldung ('{0} URL-Feld(er) absolut und https' -f $urlFelder.Count)
}

# ---------------------------------------------------------------------------
# M05 keine Platzhalter
# ---------------------------------------------------------------------------

$platzhalterMuster = @(
    @{ Bezeichnung = 'Platzhalter-Host example.com/.org/.net'; Muster = '(?i)(^|[^a-z0-9.-])([a-z0-9-]+\.)*example\.(com|org|net)($|[^a-z0-9-])' }
    @{ Bezeichnung = 'Platzhalter-Host localhost'; Muster = '(?i)(^|[^a-z0-9.-])localhost($|[^a-z0-9-])' }
    @{ Bezeichnung = 'Platzhalter-Host 127.0.0.1'; Muster = '(^|[^0-9.])127\.0\.0\.1($|[^0-9])' }
    @{ Bezeichnung = 'Platzhaltertext YOUR_'; Muster = '(?i)YOUR_' }
    @{ Bezeichnung = 'Platzhaltertext CHANGEME'; Muster = '(?i)CHANGEME' }
    @{ Bezeichnung = 'Platzhaltertext TODO'; Muster = '\bTODO\b' }
    @{ Bezeichnung = 'spitze Klammern'; Muster = '<[^<>]+>' }
)
$m05Befunde = 0
foreach ($eintrag in $textEintraege) {
    foreach ($muster in $platzhalterMuster) {
        if ($eintrag.Wert -match $muster.Muster) {
            Add-Ergebnis -Id 'M05' -Status 'FAIL' -Meldung ('{0}: {1}' -f $eintrag.Pfad, $muster.Bezeichnung)
            $m05Befunde++
        }
    }
}
if ($m05Befunde -eq 0) {
    Add-Ergebnis -Id 'M05' -Status 'PASS' -Meldung 'keine Platzhalter gefunden'
}

# ---------------------------------------------------------------------------
# M06 kein * in URLs
# ---------------------------------------------------------------------------

$m06Befunde = 0
foreach ($feld in $urlFelder) {
    if ($feld.Wert -is [string] -and $feld.Wert.Contains('*')) {
        Add-Ergebnis -Id 'M06' -Status 'FAIL' -Meldung ('{0}: enthaelt *' -f $feld.Pfad)
        $m06Befunde++
    }
}
if ($m06Befunde -eq 0) {
    Add-Ergebnis -Id 'M06' -Status 'PASS' -Meldung 'keine Wildcards in URLs'
}

# ---------------------------------------------------------------------------
# M07 callback_urls hoechstens 10, keine Duplikate
# ---------------------------------------------------------------------------

if (-not $manifest.Contains('callback_urls')) {
    Add-Ergebnis -Id 'M07' -Status 'INFO' -Meldung 'keine callback_urls (keine Benutzerautorisierung)'
}
elseif ($m07Typfehler) {
    Add-Ergebnis -Id 'M07' -Status 'FAIL' -Meldung 'callback_urls ist keine Liste'
}
else {
    $callbacks = $manifest['callback_urls']
    $m07Befunde = 0
    if ($callbacks.Count -gt 10) {
        Add-Ergebnis -Id 'M07' -Status 'FAIL' -Meldung ('{0} callback_urls, erlaubt sind hoechstens 10' -f $callbacks.Count)
        $m07Befunde++
    }
    $gesehen = @{}
    for ($i = 0; $i -lt $callbacks.Count; $i++) {
        $schluessel = ([string]$callbacks[$i]).Trim().ToLowerInvariant()
        if ($gesehen.ContainsKey($schluessel)) {
            Add-Ergebnis -Id 'M07' -Status 'FAIL' -Meldung ('$.callback_urls[{0}]: Duplikat von $.callback_urls[{1}]' -f $i, $gesehen[$schluessel])
            $m07Befunde++
        }
        else {
            $gesehen[$schluessel] = $i
        }
    }
    if ($m07Befunde -eq 0) {
        Add-Ergebnis -Id 'M07' -Status 'PASS' -Meldung ('{0} callback_urls, keine Duplikate' -f $callbacks.Count)
    }
}

# ---------------------------------------------------------------------------
# M08 LANA_RUNTIME_GUARD
# ---------------------------------------------------------------------------

$m08Befunde = 0
foreach ($feld in $urlFelder) {
    if (-not (Test-IstText $feld.Wert)) {
        continue
    }
    $hostName = Get-UrlHost -Text $feld.Wert
    if ($null -eq $hostName) {
        continue
    }
    $lanaTreffer = Get-PassendeDomain -HostName $hostName -Domains $normierteLanaDomains
    $workersTreffer = Get-PassendeDomain -HostName $hostName -Domains @('workers.dev')
    if ($feld.Rolle -eq 'Laufzeit') {
        if ($null -ne $lanaTreffer) {
            Add-Ergebnis -Id 'M08' -Status 'FAIL' -Meldung ('LANA_RUNTIME_GUARD: {0} zeigt auf Lana-Domain {1}; GitHub darf keine Laufzeitkomponente von Lana sein, GitLab-Weg nutzen' -f $feld.Pfad, $lanaTreffer)
            $m08Befunde++
        }
        elseif ($null -ne $workersTreffer) {
            Add-Ergebnis -Id 'M08' -Status 'WARN' -Meldung ('LANA_RUNTIME_GUARD: {0} liegt unter workers.dev; pruefen, ob Lana-Worker' -f $feld.Pfad)
            $m08Befunde++
        }
    }
    else {
        if ($null -ne $lanaTreffer) {
            Add-Ergebnis -Id 'M08' -Status 'INFO' -Meldung ('LANA_RUNTIME_GUARD: Startseite auf Lana-Domain {0}; nur Verweis, keine Laufzeitwirkung' -f $lanaTreffer)
            $m08Befunde++
        }
        elseif ($null -ne $workersTreffer) {
            Add-Ergebnis -Id 'M08' -Status 'INFO' -Meldung 'LANA_RUNTIME_GUARD: Startseite unter workers.dev; nur Verweis, keine Laufzeitwirkung'
            $m08Befunde++
        }
    }
}
if ($m08Befunde -eq 0) {
    Add-Ergebnis -Id 'M08' -Status 'PASS' -Meldung 'LANA_RUNTIME_GUARD: keine Lana-Ziele'
}

# ---------------------------------------------------------------------------
# M09 hook_attributes
# ---------------------------------------------------------------------------

$webhookAktiv = $false
if (-not $manifest.Contains('hook_attributes')) {
    Add-Ergebnis -Id 'M09' -Status 'INFO' -Meldung 'Webhook aus (hook_attributes fehlt)'
}
elseif ($null -eq $hook) {
    Add-Ergebnis -Id 'M09' -Status 'FAIL' -Meldung 'hook_attributes ist kein Objekt'
}
else {
    $aktivWert = $true
    $aktivGueltig = $true
    if ($hook.Contains('active')) {
        if ($hook['active'] -is [bool]) {
            $aktivWert = $hook['active']
        }
        else {
            $aktivGueltig = $false
            Add-Ergebnis -Id 'M09' -Status 'FAIL' -Meldung '$.hook_attributes.active ist kein Wahrheitswert (true/false)'
        }
    }
    else {
        Add-Ergebnis -Id 'M09' -Status 'WARN' -Meldung '$.hook_attributes.active fehlt; GitHub-Standard ist true, ausdruecklich setzen'
    }

    if ($aktivGueltig) {
        if ($aktivWert) {
            $webhookAktiv = $true
            if (-not (Test-IstText $hook['url'])) {
                Add-Ergebnis -Id 'M09' -Status 'FAIL' -Meldung 'Webhook aktiv, aber $.hook_attributes.url fehlt oder ist leer'
            }
            else {
                $hookUri = Get-UrlObjekt -Text $hook['url']
                if ($null -eq $hookUri -or $hookUri.Scheme -ne 'https') {
                    Add-Ergebnis -Id 'M09' -Status 'FAIL' -Meldung 'Webhook aktiv, aber $.hook_attributes.url ist keine https-URL'
                }
                else {
                    Add-Ergebnis -Id 'M09' -Status 'PASS' -Meldung 'Webhook aktiv mit https-URL; Empfaenger muss abgenommen sein'
                }
            }
        }
        else {
            Add-Ergebnis -Id 'M09' -Status 'INFO' -Meldung 'Webhook aus (active=false)'
            if (-not $hook.Contains('url')) {
                Add-Ergebnis -Id 'M09' -Status 'WARN' -Meldung 'hook_attributes ohne url; bei abgeschaltetem Webhook den Abschnitt ganz weglassen'
            }
        }
    }
}

# ---------------------------------------------------------------------------
# M10 keine Geheimnisse (nur JSON-Pfade melden, nie Werte)
# ---------------------------------------------------------------------------

$geheimnisSchluesselMuster = '(?i)(secret|password|token|private_key|pem|client_secret)'
$geheimnisWertMuster = @(
    @{ Bezeichnung = 'GitHub-Token-Praefix'; Muster = '^\s*(ghp_|gho_|ghu_|ghs_|ghr_|github_pat_)' }
    @{ Bezeichnung = 'Schluesselblock (-----BEGIN)'; Muster = '-----BEGIN' }
)
$m10Befunde = 0
foreach ($eintrag in $schluesselEintraege) {
    # Rekursiv ohne Ausnahme: auch Berechtigungsnamen unter default_permissions (zum Beispiel secrets,
    # secret_scanning_alerts, organization_personal_access_tokens) ergeben FAIL.
    if ($eintrag.Name -match $geheimnisSchluesselMuster) {
        if ($eintrag.ElternPfad -ceq '$.default_permissions') {
            $m10Meldung = '{0}: Berechtigung auf Geheimnisse oder Tokens; nicht zulaessig' -f $eintrag.Pfad
        }
        else {
            $m10Meldung = '{0}: Schluesselname deutet auf ein Geheimnis' -f $eintrag.Pfad
        }
        Add-Ergebnis -Id 'M10' -Status 'FAIL' -Meldung $m10Meldung
        $m10Befunde++
    }
}
foreach ($eintrag in $textEintraege) {
    foreach ($muster in $geheimnisWertMuster) {
        if ($eintrag.Wert -match $muster.Muster) {
            Add-Ergebnis -Id 'M10' -Status 'FAIL' -Meldung ('{0}: Wert sieht nach Geheimnis aus ({1}); Wert nicht angezeigt' -f $eintrag.Pfad, $muster.Bezeichnung)
            $m10Befunde++
        }
    }
}
foreach ($feld in $urlFelder) {
    if (-not (Test-IstText $feld.Wert)) {
        continue
    }
    $uri = Get-UrlObjekt -Text $feld.Wert
    if ($null -eq $uri) {
        continue
    }
    if (-not [string]::IsNullOrEmpty($uri.UserInfo)) {
        Add-Ergebnis -Id 'M10' -Status 'FAIL' -Meldung ('{0}: URL enthaelt Zugangsdaten (Benutzerinfo); Wert nicht angezeigt' -f $feld.Pfad)
        $m10Befunde++
    }
    if (-not [string]::IsNullOrEmpty($uri.Query)) {
        $parameterNamen = @(
            $uri.Query.TrimStart('?').Split('&') |
                ForEach-Object { ($_ -split '=', 2)[0] } |
                Where-Object { $_ -match $geheimnisSchluesselMuster }
        )
        if ($parameterNamen.Count -gt 0) {
            Add-Ergebnis -Id 'M10' -Status 'FAIL' -Meldung ('{0}: URL-Parameter deutet auf ein Geheimnis; Wert nicht angezeigt' -f $feld.Pfad)
            $m10Befunde++
        }
    }
}
if ($m10Befunde -eq 0) {
    Add-Ergebnis -Id 'M10' -Status 'PASS' -Meldung 'keine Geheimnisse gefunden'
}

# ---------------------------------------------------------------------------
# M11 public false oder fehlt
# ---------------------------------------------------------------------------

if (-not $manifest.Contains('public')) {
    Add-Ergebnis -Id 'M11' -Status 'PASS' -Meldung 'public fehlt (Installation nur in diesem Konto)'
}
elseif ($manifest['public'] -is [bool] -and -not $manifest['public']) {
    Add-Ergebnis -Id 'M11' -Status 'PASS' -Meldung 'public=false (Installation nur in diesem Konto)'
}
else {
    Add-Ergebnis -Id 'M11' -Status 'FAIL' -Meldung 'public muss false sein oder fehlen'
}

# ---------------------------------------------------------------------------
# M12 default_permissions nur read oder write
# ---------------------------------------------------------------------------

if (-not $manifest.Contains('default_permissions')) {
    Add-Ergebnis -Id 'M12' -Status 'INFO' -Meldung 'keine default_permissions (Metadata nur lesen setzt GitHub automatisch)'
}
elseif ($manifest['default_permissions'] -isnot [System.Collections.IDictionary]) {
    Add-Ergebnis -Id 'M12' -Status 'FAIL' -Meldung 'default_permissions ist kein Objekt'
}
else {
    $berechtigungen = $manifest['default_permissions']
    $m12Befunde = 0
    foreach ($name in @($berechtigungen.get_Keys())) {
        $pfad = Get-KindPfad -Pfad '$.default_permissions' -Schluessel ([string]$name)
        $wert = $berechtigungen[$name]
        if ($wert -isnot [string]) {
            Add-Ergebnis -Id 'M12' -Status 'FAIL' -Meldung ('{0}: Wert ist kein Text (erlaubt read oder write)' -f $pfad)
            $m12Befunde++
            continue
        }
        switch -CaseSensitive ($wert) {
            'read' {
                break
            }
            'write' {
                Add-Ergebnis -Id 'M12' -Status 'WARN' -Meldung ('{0}: write, im Formularblatt begruenden' -f $pfad)
                $m12Befunde++
                break
            }
            'admin' {
                Add-Ergebnis -Id 'M12' -Status 'FAIL' -Meldung ('{0}: admin ist nicht zulaessig' -f $pfad)
                $m12Befunde++
                break
            }
            default {
                Add-Ergebnis -Id 'M12' -Status 'FAIL' -Meldung ('{0}: unzulaessiger Wert (erlaubt read oder write); Wert nicht angezeigt' -f $pfad)
                $m12Befunde++
            }
        }
    }
    if ($m12Befunde -eq 0) {
        Add-Ergebnis -Id 'M12' -Status 'PASS' -Meldung ('{0} Berechtigung(en), nur read' -f @($berechtigungen.get_Keys()).Count)
    }
}

# ---------------------------------------------------------------------------
# M13 default_events ohne aktiven Webhook
# ---------------------------------------------------------------------------

if (-not $manifest.Contains('default_events')) {
    Add-Ergebnis -Id 'M13' -Status 'INFO' -Meldung 'keine default_events'
}
elseif ($manifest['default_events'] -isnot [System.Collections.IList]) {
    Add-Ergebnis -Id 'M13' -Status 'FAIL' -Meldung 'default_events ist keine Liste'
}
elseif ($manifest['default_events'].Count -eq 0) {
    Add-Ergebnis -Id 'M13' -Status 'INFO' -Meldung 'default_events ist leer'
}
elseif (-not $webhookAktiv) {
    Add-Ergebnis -Id 'M13' -Status 'WARN' -Meldung ('{0} default_events ohne aktiven Webhook' -f $manifest['default_events'].Count)
}
else {
    Add-Ergebnis -Id 'M13' -Status 'PASS' -Meldung ('{0} default_events mit aktivem Webhook' -f $manifest['default_events'].Count)
}

# ---------------------------------------------------------------------------
# M14 request_oauth_on_install und setup_url
# ---------------------------------------------------------------------------

$setupUrlGesetzt = $manifest.Contains('setup_url') -and (Test-IstText $manifest['setup_url'])
if ($manifest.Contains('request_oauth_on_install') -and $manifest['request_oauth_on_install'] -isnot [bool]) {
    Add-Ergebnis -Id 'M14' -Status 'FAIL' -Meldung 'request_oauth_on_install ist kein Wahrheitswert (true/false)'
}
elseif ($manifest['request_oauth_on_install'] -eq $true -and $setupUrlGesetzt) {
    Add-Ergebnis -Id 'M14' -Status 'FAIL' -Meldung 'request_oauth_on_install=true und setup_url gesetzt; GitHub bietet die Setup-URL dann nicht an'
}
else {
    Add-Ergebnis -Id 'M14' -Status 'PASS' -Meldung 'request_oauth_on_install und setup_url schliessen sich nicht aus'
    if ($manifest['request_oauth_on_install'] -eq $true -and -not $manifest.Contains('callback_urls')) {
        Add-Ergebnis -Id 'M14' -Status 'WARN' -Meldung 'request_oauth_on_install=true ohne callback_urls'
    }
}

# ---------------------------------------------------------------------------
# M15 setup_on_update ohne setup_url
# ---------------------------------------------------------------------------

if ($manifest.Contains('setup_on_update') -and $manifest['setup_on_update'] -isnot [bool]) {
    Add-Ergebnis -Id 'M15' -Status 'FAIL' -Meldung 'setup_on_update ist kein Wahrheitswert (true/false)'
}
elseif ($manifest['setup_on_update'] -eq $true -and -not $setupUrlGesetzt) {
    Add-Ergebnis -Id 'M15' -Status 'FAIL' -Meldung 'setup_on_update=true ohne setup_url'
}
else {
    Add-Ergebnis -Id 'M15' -Status 'PASS' -Meldung 'setup_on_update schluessig'
}

# ---------------------------------------------------------------------------
# M16 unbekannte Wurzelschluessel
# ---------------------------------------------------------------------------

$m16Befunde = 0
foreach ($schluessel in @($manifest.get_Keys())) {
    if ($bekannteWurzelschluessel -cnotcontains [string]$schluessel) {
        Add-Ergebnis -Id 'M16' -Status 'WARN' -Meldung ('unbekannter Wurzelschluessel: {0}' -f (Get-KindPfad -Pfad '$' -Schluessel ([string]$schluessel)))
        $m16Befunde++
    }
}
if ($m16Befunde -eq 0) {
    Add-Ergebnis -Id 'M16' -Status 'PASS' -Meldung 'nur bekannte Wurzelschluessel'
}

# ---------------------------------------------------------------------------
# Ausgabe und Exitcode
# ---------------------------------------------------------------------------

$failAnzahl = @($script:ergebnisse | Where-Object Status -EQ 'FAIL').Count
$exitCode = if ($failAnzahl -gt 0) { 1 } else { 0 }
Write-Bericht -ExitCode $exitCode
exit $exitCode
