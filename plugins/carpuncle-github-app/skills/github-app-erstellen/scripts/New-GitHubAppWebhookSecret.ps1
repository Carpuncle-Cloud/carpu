#Requires -Version 7
<#
.SYNOPSIS
    Erzeugt ein Webhook-Geheimnis fuer eine GitHub-App und legt es nur in der env-Datei ab.

.DESCRIPTION
    Standard ist DryRun: prueft die env-Datei, zeigt den Plan (ohne Wert) und schreibt nichts.

    Mit -Apply:
      1. Sicherung der env-Datei IM env-Ordner (Dateiname plus .bak- plus yyyyMMdd-HHmmss).
         Keine Kopie nach audit, weil Zugangsdaten nur im env-Ordner liegen duerfen.
      2. 32 Zufallsbytes aus dem Kryptografie-Zufallsgenerator auf ein byte[32], als Hex (64 Zeichen).
      3. Zeile NAME=wert an die Datei anhaengen. Bestehende Bytes bleiben unveraendert (Kodierung,
         BOM und Zeilenende bleiben erhalten); ein fehlender Abschluss-Zeilenumbruch wird vorher ergaenzt.
      4. Readback: Schluessel genau einmal vorhanden, Wertlaenge 64, alle vorherigen Bytes unveraendert.
         Bei Readback-Fehler wird die Datei aus der Sicherung wiederhergestellt; Ergebnis FAIL.
      5. Audit-JSON ohne Wert nach audit\github-app-secret-yyyyMMdd-HHmmss.json.

    Mit -InZwischenablage (nur zusammen mit -Apply wirksam): Wert in die Zwischenablage, Warten auf
    Enter, danach Zwischenablage leeren.

    Der Wert wird nie ausgegeben und nie protokolliert.

    Exitcodes:
      0 = DryRun-Pruefung bestanden oder Apply mit Readback PASS
      1 = FAIL (Sicherung, Schreiben oder Readback fehlgeschlagen; bei Readback-Fehler wiederhergestellt)
      3 = STOP, Schluessel existiert bereits; nichts ueberschrieben
      4 = STOP, env-Datei oder env-Ordner fehlt, liegt nicht im Ordner env oder liegt in einem Git-Arbeitsverzeichnis
      5 = STOP, Kodierung der env-Datei wird nicht unterstuetzt

.PARAMETER SchluesselName
    Name des env-Schluessels, Muster GITHUB_APP_..._WEBHOOK_SECRET (nur Grossbuchstaben, Ziffern, Unterstriche).

.PARAMETER EnvDatei
    Ziel-env-Datei. Muss im Ordner env liegen; weder der env-Ordner noch ein uebergeordneter Ordner darf
    ein Git-Arbeitsverzeichnis sein (.git-Ordner oder .git-Datei).

.PARAMETER AuditOrdner
    Ordner fuer das Audit-JSON (ohne Wert).

.PARAMETER Apply
    Schreibt tatsaechlich. Ohne diesen Schalter nur DryRun.

.PARAMETER InZwischenablage
    Legt den Wert nach erfolgreichem Readback in die Zwischenablage und leert sie nach Enter.

.EXAMPLE
    pwsh -NoProfile -File .\New-GitHubAppWebhookSecret.ps1 -SchluesselName GITHUB_APP_CARPUNCLE_ISSUES_LESEN_WEBHOOK_SECRET

.EXAMPLE
    pwsh -NoProfile -File .\New-GitHubAppWebhookSecret.ps1 -SchluesselName GITHUB_APP_CARPUNCLE_ISSUES_LESEN_WEBHOOK_SECRET -Apply -InZwischenablage
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    # \z statt $: In .NET passt $ auch vor einem abschliessenden Zeilenumbruch.
    [ValidatePattern('^GITHUB_APP_[A-Z0-9_]{1,50}_WEBHOOK_SECRET\z', Options = 'None')]
    [string]$SchluesselName,

    [string]$EnvDatei = 'C:\Carpuncle Cloud\Lana KI\env\github.env',

    [string]$AuditOrdner = 'C:\Carpuncle Cloud\Lana KI\audit',

    [switch]$Apply,

    [switch]$InZwischenablage
)

$ErrorActionPreference = 'Stop'

# ---------------------------------------------------------------------------
# Zustand des Laufs (enthaelt nie den Wert)
# ---------------------------------------------------------------------------

$zeitstempel = Get-Date -Format 'yyyyMMdd-HHmmss'
$script:lauf = [ordered]@{
    zeitpunkt        = (Get-Date).ToString('o')
    skript           = 'New-GitHubAppWebhookSecret.ps1'
    modus            = $(if ($Apply) { 'Apply' } else { 'DryRun' })
    schluesselName   = $SchluesselName
    datei            = $null
    sicherungspfad   = $null
    kodierung        = $null
    zeilenende       = $null
    zufallsMethode   = $null
    zwischenablage   = 'nicht verwendet'
    readback         = 'NOT_RUN'
    changesApplied   = $false
    ergebnis         = 'FAIL'
    exitcode         = 1
    meldungen        = [System.Collections.Generic.List[string]]::new()
}

function Write-Meldung {
    param([Parameter(Mandatory)][string]$Text)
    $script:lauf.meldungen.Add($Text)
    Write-Output $Text
}

function Write-AuditDatei {
    # Nur mit -Apply; der DryRun schreibt nichts.
    if (-not $Apply) {
        return
    }
    try {
        if (-not (Test-Path -LiteralPath $AuditOrdner -PathType Container)) {
            Write-Output ('WARN: Audit-Ordner fehlt, kein Audit-JSON geschrieben: {0}' -f $AuditOrdner)
            return
        }
        $auditPfad = Join-Path -Path $AuditOrdner -ChildPath ('github-app-secret-{0}.json' -f $zeitstempel)
        if (Test-Path -LiteralPath $auditPfad) {
            $auditPfad = Join-Path -Path $AuditOrdner -ChildPath ('github-app-secret-{0}-{1}.json' -f $zeitstempel, [guid]::NewGuid().ToString('N').Substring(0, 8))
        }
        $json = $script:lauf | ConvertTo-Json -Depth 4
        [System.IO.File]::WriteAllText($auditPfad, $json, [System.Text.UTF8Encoding]::new($false))
        Write-Output ('Audit-JSON (ohne Wert): {0}' -f $auditPfad)
    }
    catch {
        Write-Output ('WARN: Audit-JSON nicht geschrieben ({0})' -f $_.Exception.GetType().Name)
    }
}

function Stop-Lauf {
    param(
        [Parameter(Mandatory)][string]$Status,
        [Parameter(Mandatory)][int]$ExitCode
    )
    $script:lauf.ergebnis = $Status
    $script:lauf.exitcode = $ExitCode
    Write-AuditDatei
    $textChanges = $script:lauf.changesApplied.ToString().ToLowerInvariant()
    $textDryRun = (-not $Apply).ToString().ToLowerInvariant()
    Write-Output ('status={0} | changes_applied={1} | dry_run={2} | readback={3} | secrets_printed=false' -f $Status, $textChanges, $textDryRun, $script:lauf.readback)
    exit $ExitCode
}

function Get-Kodierung {
    param([byte[]]$Bytes)
    if ($Bytes.Length -ge 4 -and $Bytes[0] -eq 0xFF -and $Bytes[1] -eq 0xFE -and $Bytes[2] -eq 0x00 -and $Bytes[3] -eq 0x00) {
        return [pscustomobject]@{ Name = 'utf32le-bom'; Praeambel = 4; Unterstuetzt = $false }
    }
    if ($Bytes.Length -ge 3 -and $Bytes[0] -eq 0xEF -and $Bytes[1] -eq 0xBB -and $Bytes[2] -eq 0xBF) {
        return [pscustomobject]@{ Name = 'utf8-bom'; Praeambel = 3; Unterstuetzt = $true }
    }
    if ($Bytes.Length -ge 2 -and $Bytes[0] -eq 0xFF -and $Bytes[1] -eq 0xFE) {
        return [pscustomobject]@{ Name = 'utf16le-bom'; Praeambel = 2; Unterstuetzt = $true }
    }
    if ($Bytes.Length -ge 2 -and $Bytes[0] -eq 0xFE -and $Bytes[1] -eq 0xFF) {
        return [pscustomobject]@{ Name = 'utf16be-bom'; Praeambel = 2; Unterstuetzt = $true }
    }
    return [pscustomobject]@{ Name = 'utf8-ohne-bom-oder-einbyte'; Praeambel = 0; Unterstuetzt = $true }
}

function ConvertTo-EnvText {
    param([byte[]]$Bytes, $Kodierung)
    $laenge = $Bytes.Length - $Kodierung.Praeambel
    if ($laenge -le 0) {
        return ''
    }
    switch ($Kodierung.Name) {
        'utf16le-bom' { return [System.Text.Encoding]::Unicode.GetString($Bytes, $Kodierung.Praeambel, $laenge) }
        'utf16be-bom' { return [System.Text.Encoding]::BigEndianUnicode.GetString($Bytes, $Kodierung.Praeambel, $laenge) }
        default {
            try {
                return [System.Text.UTF8Encoding]::new($false, $true).GetString($Bytes, $Kodierung.Praeambel, $laenge)
            }
            catch {
                # Kein gueltiges UTF-8 (zum Beispiel ANSI): fuer die Zeilenanalyse byteweise lesen.
                return [System.Text.Encoding]::GetEncoding(28591).GetString($Bytes, $Kodierung.Praeambel, $laenge)
            }
        }
    }
}

function ConvertTo-AnhangBytes {
    param([string]$Text, $Kodierung)
    switch ($Kodierung.Name) {
        'utf16le-bom' { return [System.Text.Encoding]::Unicode.GetBytes($Text) }
        'utf16be-bom' { return [System.Text.Encoding]::BigEndianUnicode.GetBytes($Text) }
        default { return [System.Text.Encoding]::ASCII.GetBytes($Text) }
    }
}

function Get-SchluesselTreffer {
    param([string]$Text)
    $muster = '(?im)^[ \t]*(?:export[ \t]+)?' + [regex]::Escape($SchluesselName) + '[ \t]*=[ \t]*([^\r\n]*)'
    return [regex]::Matches($Text, $muster)
}

function Test-BytesGleich {
    param([byte[]]$Erwartet, [byte[]]$Ist, [int]$Versatz)
    if ($Ist.Length -lt $Versatz + $Erwartet.Length) {
        return $false
    }
    for ($i = 0; $i -lt $Erwartet.Length; $i++) {
        if ($Ist[$Versatz + $i] -ne $Erwartet[$i]) {
            return $false
        }
    }
    return $true
}

function Restore-EnvDatei {
    param([string]$Ziel, [string]$Sicherung, [string]$ErwarteterHash)
    try {
        Copy-Item -LiteralPath $Sicherung -Destination $Ziel -Force
        $hashNachher = (Get-FileHash -LiteralPath $Ziel -Algorithm SHA256).Hash
        if ($hashNachher -eq $ErwarteterHash) {
            $script:lauf.changesApplied = $false
            Write-Meldung 'Wiederherstellung aus der Sicherung: PASS (Datei entspricht wieder dem Stand vor dem Lauf)'
        }
        else {
            Write-Meldung ('Wiederherstellung aus der Sicherung: FAIL (Pruefsumme weicht ab); Sicherung liegt unter {0}' -f $Sicherung)
        }
    }
    catch {
        Write-Meldung ('Wiederherstellung aus der Sicherung: FAIL ({0}); Sicherung liegt unter {1}' -f $_.Exception.GetType().Name, $Sicherung)
    }
}

# ---------------------------------------------------------------------------
# 1. env-Datei pruefen
# ---------------------------------------------------------------------------

$EnvDatei = [System.IO.Path]::GetFullPath($EnvDatei)
$script:lauf.datei = $EnvDatei
$envOrdner = Split-Path -Path $EnvDatei -Parent

Write-Output ('Modus: {0}' -f $script:lauf.modus)
Write-Output ('env-Datei: {0}' -f $EnvDatei)
Write-Output ('Schluessel: {0}' -f $SchluesselName)

if ((Split-Path -Path $envOrdner -Leaf) -ne 'env') {
    Write-Meldung 'STOP: Die env-Datei muss im Ordner env liegen (Zugangsdaten nur im env-Ordner).'
    Stop-Lauf -Status 'STOP' -ExitCode 4
}
if (-not (Test-Path -LiteralPath $envOrdner -PathType Container)) {
    Write-Meldung 'STOP: env-Ordner nicht gefunden; Pfad pruefen. Das Skript legt keine Projektordner an.'
    Stop-Lauf -Status 'STOP' -ExitCode 4
}
$pruefOrdner = $envOrdner
while (-not [string]::IsNullOrEmpty($pruefOrdner)) {
    if (Test-Path -LiteralPath (Join-Path -Path $pruefOrdner -ChildPath '.git')) {
        Write-Meldung 'STOP: Die env-Datei liegt in einem Git-Arbeitsverzeichnis; Zugangsdaten duerfen nicht in ein Repository gelangen.'
        Stop-Lauf -Status 'STOP' -ExitCode 4
    }
    $elternOrdner = Split-Path -Path $pruefOrdner -Parent
    if ($elternOrdner -eq $pruefOrdner) {
        break
    }
    $pruefOrdner = $elternOrdner
}
if (-not (Test-Path -LiteralPath $EnvDatei -PathType Leaf)) {
    Write-Meldung 'STOP: env-Datei nicht gefunden; Pfad pruefen oder -EnvDatei angeben. Neuanlage ist nicht Teil dieses Skripts.'
    Stop-Lauf -Status 'STOP' -ExitCode 4
}

$originalBytes = [System.IO.File]::ReadAllBytes($EnvDatei)
$originalHash = (Get-FileHash -LiteralPath $EnvDatei -Algorithm SHA256).Hash
$kodierung = Get-Kodierung -Bytes $originalBytes
$script:lauf.kodierung = $kodierung.Name
if (-not $kodierung.Unterstuetzt) {
    Write-Meldung ('STOP: Kodierung {0} wird nicht unterstuetzt; Datei bleibt unveraendert.' -f $kodierung.Name)
    Stop-Lauf -Status 'STOP' -ExitCode 5
}

$originalText = ConvertTo-EnvText -Bytes $originalBytes -Kodierung $kodierung
$anzahlCrLf = [regex]::Matches($originalText, '\r\n').Count
$anzahlLf = [regex]::Matches($originalText, '(?<!\r)\n').Count
$zeilenende = if ($anzahlLf -gt $anzahlCrLf) { "`n" } else { "`r`n" }
$script:lauf.zeilenende = $(if ($zeilenende -eq "`n") { 'LF' } else { 'CRLF' })
$abschlussFehlt = ($originalText.Length -gt 0) -and -not $originalText.EndsWith("`n")

$vorhandeneTreffer = @(Get-SchluesselTreffer -Text $originalText)
if ($vorhandeneTreffer.Count -gt 0) {
    Write-Meldung ('STOP: Schluessel existiert bereits ({0} Treffer, Gross-/Kleinschreibung ignoriert); nichts ueberschrieben.' -f $vorhandeneTreffer.Count)
    Stop-Lauf -Status 'STOP' -ExitCode 3
}

$sicherungsPfad = '{0}.bak-{1}' -f $EnvDatei, $zeitstempel
$script:lauf.sicherungspfad = $sicherungsPfad

# ---------------------------------------------------------------------------
# 2. Plan (ohne Wert)
# ---------------------------------------------------------------------------

Write-Output 'Plan:'
Write-Output ('  Kodierung: {0}; Zeilenende: {1}; fehlender Abschluss-Zeilenumbruch wird ergaenzt: {2}' -f $kodierung.Name, $script:lauf.zeilenende, $(if ($abschlussFehlt) { 'ja' } else { 'nein' }))
Write-Output ('  Sicherung im env-Ordner: {0}' -f $sicherungsPfad)
Write-Output ('  Neue Zeile: {0}=(64 Hex-Zeichen aus 32 Zufallsbytes, Wert wird nicht angezeigt)' -f $SchluesselName)
Write-Output ('  Zwischenablage: {0}' -f $(if ($InZwischenablage) { 'ja, nach Readback; danach leeren' } else { 'nein' }))
Write-Output ('  Audit-JSON ohne Wert: {0}' -f (Join-Path -Path $AuditOrdner -ChildPath ('github-app-secret-{0}.json' -f $zeitstempel)))

if (-not $Apply) {
    Write-Meldung 'DryRun: nichts geschrieben. Zum Ausfuehren denselben Aufruf mit -Apply wiederholen.'
    Stop-Lauf -Status 'PASS' -ExitCode 0
}

# ---------------------------------------------------------------------------
# 3. Sicherung im env-Ordner
# ---------------------------------------------------------------------------

if (Test-Path -LiteralPath $sicherungsPfad) {
    Write-Meldung 'FAIL: Sicherungsdatei existiert bereits; nichts geschrieben.'
    Stop-Lauf -Status 'FAIL' -ExitCode 1
}
$sicherungsFehler = $null
try {
    Copy-Item -LiteralPath $EnvDatei -Destination $sicherungsPfad
    $sicherungsHash = (Get-FileHash -LiteralPath $sicherungsPfad -Algorithm SHA256).Hash
    if ($sicherungsHash -ne $originalHash) {
        $sicherungsFehler = 'Sicherung weicht vom Original ab'
    }
}
catch {
    $sicherungsFehler = 'Sicherung nicht moeglich ({0})' -f $_.Exception.GetType().Name
}
if ($null -ne $sicherungsFehler) {
    Write-Meldung ('FAIL: {0}; nichts geschrieben.' -f $sicherungsFehler)
    Stop-Lauf -Status 'FAIL' -ExitCode 1
}
Write-Meldung 'Sicherung: PASS (Pruefsumme gleich)'

# ---------------------------------------------------------------------------
# 4. Wert erzeugen (bleibt nur im Speicher und in der env-Datei)
# ---------------------------------------------------------------------------

$puffer = [byte[]]::new(32)
try {
    [System.Security.Cryptography.RandomNumberGenerator]::Fill($puffer)
    $script:lauf.zufallsMethode = 'RandomNumberGenerator.Fill(byte[32])'
}
catch {
    $script:lauf.zufallsMethode = $null
}
$pufferBelegt = @($puffer | Where-Object { $_ -ne 0 }).Count -gt 0
if ($null -eq $script:lauf.zufallsMethode -or -not $pufferBelegt) {
    # Fill erwartet einen Span-Parameter; kann die PowerShell-Version das byte[] nicht binden, fuellt dieselbe
    # Kryptografie-Quelle den Puffer ueber die Instanzmethode GetBytes(byte[]).
    $generator = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    try {
        $generator.GetBytes($puffer)
    }
    finally {
        $generator.Dispose()
    }
    $script:lauf.zufallsMethode = 'RandomNumberGenerator.Create().GetBytes(byte[32]) (Ersatz, Fill nicht nutzbar)'
    $pufferBelegt = @($puffer | Where-Object { $_ -ne 0 }).Count -gt 0
}
if ($puffer.Length -ne 32 -or -not $pufferBelegt) {
    Write-Meldung 'FAIL: Zufallswert konnte nicht erzeugt werden; nichts geschrieben.'
    Stop-Lauf -Status 'FAIL' -ExitCode 1
}
Write-Meldung ('Zufallsquelle: {0}' -f $script:lauf.zufallsMethode)

$wert = -join ($puffer | ForEach-Object { $_.ToString('x2') })
[System.Array]::Clear($puffer, 0, $puffer.Length)
if ($wert.Length -ne 64) {
    $wert = $null
    Write-Meldung 'FAIL: Wertlaenge ungleich 64; nichts geschrieben.'
    Stop-Lauf -Status 'FAIL' -ExitCode 1
}

# ---------------------------------------------------------------------------
# 5. Zeile anhaengen (vorhandene Bytes bleiben unveraendert)
# ---------------------------------------------------------------------------

$anhangText = $(if ($abschlussFehlt) { $zeilenende } else { '' }) + $SchluesselName + '=' + $wert + $zeilenende
[byte[]]$anhangBytes = ConvertTo-AnhangBytes -Text $anhangText -Kodierung $kodierung
$anhangText = $null

$schreibFehler = $null
try {
    $strom = [System.IO.File]::Open($EnvDatei, [System.IO.FileMode]::Append, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
    try {
        $script:lauf.changesApplied = $true
        $strom.Write($anhangBytes, 0, $anhangBytes.Length)
        $strom.Flush($true)
    }
    finally {
        $strom.Dispose()
    }
}
catch {
    $schreibFehler = $_.Exception.GetType().Name
}
if ($null -ne $schreibFehler) {
    $wert = $null
    Write-Meldung ('FAIL: Schreiben fehlgeschlagen ({0}); Wiederherstellung wird versucht.' -f $schreibFehler)
    Restore-EnvDatei -Ziel $EnvDatei -Sicherung $sicherungsPfad -ErwarteterHash $originalHash
    Stop-Lauf -Status 'FAIL' -ExitCode 1
}
Write-Meldung 'Schreiben: PASS (Zeile angehaengt)'

# ---------------------------------------------------------------------------
# 6. Readback
# ---------------------------------------------------------------------------

$readbackFehler = [System.Collections.Generic.List[string]]::new()
try {
    $neueBytes = [System.IO.File]::ReadAllBytes($EnvDatei)
    if ($neueBytes.Length -ne ($originalBytes.Length + $anhangBytes.Length)) {
        $readbackFehler.Add('Dateilaenge stimmt nicht')
    }
    if (-not (Test-BytesGleich -Erwartet $originalBytes -Ist $neueBytes -Versatz 0)) {
        $readbackFehler.Add('vorherige Zeilen veraendert')
    }
    if (-not (Test-BytesGleich -Erwartet $anhangBytes -Ist $neueBytes -Versatz $originalBytes.Length)) {
        $readbackFehler.Add('angehaengte Zeile weicht ab')
    }
    $neuerText = ConvertTo-EnvText -Bytes $neueBytes -Kodierung $kodierung
    $treffer = @(Get-SchluesselTreffer -Text $neuerText)
    if ($treffer.Count -ne 1) {
        $readbackFehler.Add(('Schluessel {0}-mal statt genau einmal vorhanden' -f $treffer.Count))
    }
    else {
        $gelesen = $treffer[0].Groups[1].Value.Trim()
        if ($gelesen.Length -ne 64) {
            $readbackFehler.Add('Wertlaenge ungleich 64')
        }
        elseif (-not ($gelesen -ceq $wert)) {
            $readbackFehler.Add('gelesener Wert weicht vom erzeugten ab')
        }
        $gelesen = $null
    }
    $neuerText = $null
}
catch {
    $readbackFehler.Add(('Lesefehler {0}' -f $_.Exception.GetType().Name))
}

if ($readbackFehler.Count -gt 0) {
    $wert = $null
    $script:lauf.readback = 'FAIL'
    Write-Meldung ('Readback: FAIL ({0}); Wiederherstellung aus der Sicherung.' -f ($readbackFehler -join '; '))
    Restore-EnvDatei -Ziel $EnvDatei -Sicherung $sicherungsPfad -ErwarteterHash $originalHash
    Stop-Lauf -Status 'FAIL' -ExitCode 1
}
$script:lauf.readback = 'PASS'
Write-Meldung 'Readback: PASS (Schluessel genau einmal, Wertlaenge 64, vorherige Zeilen unveraendert)'

# ---------------------------------------------------------------------------
# 7. Zwischenablage (optional)
# ---------------------------------------------------------------------------

if ($InZwischenablage) {
    try {
        $verlauf = Get-ItemProperty -Path 'HKCU:\Software\Microsoft\Clipboard' -ErrorAction Stop
        if ($verlauf.EnableClipboardHistory -eq 1) {
            Write-Meldung 'WARN: Windows-Zwischenablageverlauf ist aktiv; der Wert kann dort verbleiben. Verlauf nach dem Einfuegen pruefen.'
        }
        if ($verlauf.EnableCloudClipboard -eq 1) {
            Write-Meldung 'WARN: Zwischenablage-Synchronisierung ist aktiv; der Wert kann auf andere Geraete gelangen.'
        }
    }
    catch {
        # Kein Verlaufsschluessel vorhanden oder kein Windows: nichts zu melden.
    }

    $script:lauf.zwischenablage = 'verwendet'
    try {
        # ShouldProcess von Set-Clipboard nennt die ersten 20 Zeichen des Inhalts (Verbose, WhatIf, Confirm);
        # deshalb alle drei ausdruecklich abschalten.
        Set-Clipboard -Value $wert -Verbose:$false -WhatIf:$false -Confirm:$false
        [void](Read-Host 'Nach dem Einfuegen in das GitHub-Formular Enter druecken')
    }
    catch {
        Write-Meldung ('WARN: Zwischenablage oder Bestaetigung nicht moeglich ({0}); Wert liegt nur in der env-Datei.' -f $_.Exception.GetType().Name)
    }
    finally {
        $geleert = $false
        foreach ($leerwert in @($null, '', ' ')) {
            try {
                Set-Clipboard -Value $leerwert -Verbose:$false -WhatIf:$false -Confirm:$false
                $geleert = $true
                break
            }
            catch {
                continue
            }
        }
        try {
            if ((Get-Clipboard -Raw) -ceq $wert) {
                $geleert = $false
            }
        }
        catch {
            # Lesen der Zwischenablage nicht moeglich; Ergebnis des Leerens bleibt massgeblich.
        }
        if ($geleert) {
            $script:lauf.zwischenablage = 'verwendet und geleert'
            Write-Meldung 'Zwischenablage: geleert'
        }
        else {
            $script:lauf.zwischenablage = 'verwendet, Leeren fehlgeschlagen'
            Write-Meldung 'WARN: Zwischenablage konnte nicht geleert werden; bitte manuell leeren.'
        }
    }
}

$wert = $null
Write-Meldung ('Ergebnis: Schluessel {0} in {1} angelegt; Wert nicht ausgegeben.' -f $SchluesselName, $EnvDatei)
Stop-Lauf -Status 'PASS' -ExitCode 0
