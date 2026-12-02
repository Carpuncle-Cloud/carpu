#Requires -Version 7
<#
.SYNOPSIS
    Lesende Ist-Erhebung fuer die Aufgaben A1 bis A6 (Auftrags-ID LANA-20261123-A1A6) mit Bericht im Ordner audit.

.DESCRIPTION
    Das Skript erhebt auf dem Windows-PC den Ist-Zustand fuer:
      A1  WinHttpAutoProxySvc, Wcmsvc, WlanSvc: Dienststatus, ImagePath-Rohwert, svchost-Gruppen, Ereignisse, netsh wlan
      A2  SSH-Alias carpuncle-laptop: wirksame Konfiguration, Definitionsort, geplanter HostName-Ersatz, TCP getrennt
      A3  Inventar der lokalen Richtlinienzweige (HKLM/HKCU), zusaetzlich als richtlinien.csv
      A4  Sync-Wurzeln und OneDrive-Konten, Konflikt mit dem Projektstamm, Fehlerzeilen aus SyncDiagnostics.log
      A5  WMI-Klasse MSFT_NetAdapter und Provider NetAdapterCim getrennt bewertet
      A6  Zusatzserver: Alias-Aufloesung, DNS, TCP-Port, bei offenem Port nur "hostname" per SSH

    Standard ist ein reiner Lese- und Pruefdurchlauf (dry_run). Die einzige moegliche Aenderung ist A2 mit
    dem Schalter -ApplyA2: Ersatz genau einer HostName-Zeile in der Projekt-SSH-Konfiguration, mit
    Byte-Sicherung daneben, Readback und automatischer Wiederherstellung bei Readback-Fehler.

    Ausgabe: <ProjektStamm>\audit\a1-a6-<yyyyMMdd-HHmmss>\bericht.md, bericht.json (UTF-8 ohne BOM) und
    richtlinien.csv. Ausserhalb dieses Ordners wird nichts geschrieben, ausgenommen A2 mit -ApplyA2.

    Nicht enthalten und verboten: Dienst-Neustarts, Set-Service, Registry-Schreibzugriffe, mofcomp,
    winmgmt /resetrepository oder /salvagerepository, Loesch- oder Verschiebeoperationen.

    Exitcode 0: Skript ist durchgelaufen (unabhaengig von den Befunden). Exitcode 1: fataler Fehler.

.PARAMETER ProjektStamm
    Projektstamm von Lana KI. Fehlt er, bricht das Skript mit Exitcode 1 ab.

.PARAMETER SshConfig
    Projekt-SSH-Konfiguration. Leer bedeutet <ProjektStamm>\.ssh\config.

.PARAMETER LaptopAlias
    SSH-Alias fuer A2.

.PARAMETER LaptopNeuerHostName
    Neuer HostName fuer A2. Kein Vorgabewert, weil die Laptop-Adresse ungeklaert ist. Wird nur mit
    -ApplyA2 geschrieben; -ApplyA2 ohne diesen Parameter bleibt BLOCKED.

.PARAMETER ZusatzAliase
    SSH-Aliase fuer A6. Mehrere Aliase durch Komma getrennt. Bei 'pwsh -File' kommt die Liste als ein
    einziges Argument an; das Skript trennt sie selbst an den Kommas.

.PARAMETER TcpTimeoutMs
    Zeitlimit je TCP-Verbindungsversuch und je DNS-Abfrage in Millisekunden.

.PARAMETER SshConnectTimeoutSec
    Wert fuer die SSH-Option ConnectTimeout in A6.

.PARAMETER SshProzessTimeoutSec
    Harte Obergrenze je SSH-Prozess in A6; danach wird der Prozess beendet (Status TIMEOUT).

.PARAMETER ApplyA2
    Schreibt in A2 den neuen HostName, wenn alle Vorbedingungen erfuellt sind. Ohne Schalter: dry_run.

.EXAMPLE
    pwsh -NoProfile -File "C:\Carpuncle Cloud\Lana KI\scripts\Invoke-LanaA1A6Audit.ps1"
    Lesender Durchlauf (dry_run) mit Bericht unter audit\a1-a6-<Zeitstempel>.

.EXAMPLE
    pwsh -NoProfile -File "C:\Carpuncle Cloud\Lana KI\scripts\Invoke-LanaA1A6Audit.ps1" -ApplyA2 -LaptopNeuerHostName (bestaetigte Adresse)
    Erst nach bestaetigter Laptop-Adresse; der Wert wird beim Aufruf ausdruecklich angegeben. Wie oben, zusaetzlich wird in A2 die HostName-Zeile des Alias carpuncle-laptop ersetzt (mit Sicherung und Readback).

.EXAMPLE
    pwsh -NoProfile -File "C:\Carpuncle Cloud\Lana KI\scripts\Invoke-LanaA1A6Audit.ps1" -ZusatzAliase carpuncle-cloud,carpuncle-vps -TcpTimeoutMs 5000
    Lesender Durchlauf, A6 nur fuer zwei Aliase und mit laengerem TCP-Zeitlimit.

.NOTES
    Auftrags-ID: LANA-20261123-A1A6
    Ablage: <ProjektStamm>\scripts\Invoke-LanaA1A6Audit.ps1
    Aufruf immer ueber: pwsh -NoProfile -File <Pfad>
#>
[CmdletBinding()]
param(
    [string]$ProjektStamm = 'C:\Carpuncle Cloud\Lana KI',

    # Leer = Join-Path $ProjektStamm '.ssh\config'
    [string]$SshConfig = '',

    [string]$LaptopAlias = 'carpuncle-laptop',

    # Kein Vorgabewert: die Laptop-Adresse ist ungeklaert (Auftrag A2 nennt 192.168.178.101,
    # die Konsole vom 01.12.2026 zeigt 192.168.2.x). Ohne Angabe: kein Ersatz, TCP-Test NOT_RUN.
    [ValidatePattern('^$|^[A-Za-z0-9.:-]{1,253}$')]
    [string]$LaptopNeuerHostName = '',

    [string[]]$ZusatzAliase = @('carpuncle-cloud', 'carpuncle-server', 'carpuncle-vps', 'carpuncle-gpu2'),

    [ValidateRange(100, 120000)]
    [int]$TcpTimeoutMs = 3000,

    [ValidateRange(1, 300)]
    [int]$SshConnectTimeoutSec = 10,

    [ValidateRange(1, 600)]
    [int]$SshProzessTimeoutSec = 20,

    [switch]$ApplyA2
)

$ErrorActionPreference = 'Stop'

# ---------------------------------------------------------------------------
# Konstanten
# ---------------------------------------------------------------------------
$script:AuftragsId = 'LANA-20261123-A1A6'

# Verbindliche Geraetenamen laut R-NAMING (Systemanweisungen.md Abschnitt 8, Stand 31.10.2026)
$script:RNamingListe = @('carpuncle-pc', 'carpuncle-vps', 'carpuncle-cloud', 'carpuncle-server', 'carpuncle-pixel')

# Registry-Wertnamen, deren Daten nie ausgegeben werden
$script:RedaktionsMuster = '(?i)token|secret|password|passwd|pwd|key|credential|enroll'

# Laufzeitkontext (wird im Hauptteil befuellt)
$script:K = [ordered]@{}

# Konsistente Pseudonyme fuer GUIDs innerhalb eines Laufs
$script:GuidZuordnung = [System.Collections.Generic.Dictionary[string, string]]::new([System.StringComparer]::OrdinalIgnoreCase)

# Regex fuer den Benutzerprofilpfad (wird beim ersten Aufruf von Protect-Text berechnet)
$script:MusterProfil = $null

# ===========================================================================
# Hilfsfunktionen
# ===========================================================================

function Get-PfadMuster {
    <# Regex fuer einen Windows-Pfad, der beide Trennzeichen (\ und /, auch doppelt) zulaesst. #>
    param([string]$Pfad)
    $teile = @($Pfad.TrimEnd('\', '/') -split '[\\/]+' | Where-Object { $_ -ne '' })
    return ((@($teile | ForEach-Object { [regex]::Escape($_) })) -join '[\\/]+')
}

function Protect-Text {
    <# Maskiert E-Mail-Adressen (lokaler Teil -> ***), Secrets, SIDs, Benutzerprofilpfad,
       MAC-Adressen und optional GUIDs; kuerzt auf MaxLaenge. #>
    [CmdletBinding()]
    param(
        [AllowNull()][AllowEmptyString()][string]$Text,
        [int]$MaxLaenge = 0,
        [switch]$MaskiereGuid
    )
    if ([string]::IsNullOrEmpty($Text)) { return $Text }
    $t = $Text

    # Private Schluesselbloecke
    $t = [regex]::Replace($t, '(?s)-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----.*?(-----END [A-Z0-9 ]*PRIVATE KEY-----|$)', '[REDACTED privater Schluessel]')
    # E-Mail-Adressen: lokaler Teil -> ***
    $t = [regex]::Replace($t, '[A-Za-z0-9._%+\-]+@([A-Za-z0-9\-]+(?:\.[A-Za-z0-9\-]+)*\.[A-Za-z]{2,})\b', '***@$1')
    # Authorization-Header und JWT
    $t = [regex]::Replace($t, '(?i)\b(bearer|basic)\s+[A-Za-z0-9\-._~+/]+=*', '$1 [REDACTED]')
    $t = [regex]::Replace($t, 'eyJ[A-Za-z0-9_\-]{8,}\.[A-Za-z0-9_\-]{8,}\.[A-Za-z0-9_\-]*', '[REDACTED jwt]')
    # Name=Wert bzw. Name: Wert mit verdaechtigem Namen
    $t = [regex]::Replace($t, '(?i)\b([A-Za-z0-9_\-]*(?:token|secret|password|passwd|pwd|credential|(?:api|access|private|account|client|subscription)[_\-]?key)[A-Za-z0-9_\-]*)(\s*[:=]\s*)("[^"]*"|''[^'']*''|[^\s;&,]+)', '$1$2[REDACTED]')
    # SAS-Signaturen
    $t = [regex]::Replace($t, '(?i)([?&]sig=)[^&\s]+', '$1[REDACTED]')
    # Lange opake Zeichenketten (moegliche Tokens oder Schluessel)
    $t = [regex]::Replace($t, '(?<![A-Za-z0-9+/=_\-\\.])[A-Za-z0-9+/_\-]{40,}={0,2}', [System.Text.RegularExpressions.MatchEvaluator]{
            param($m) "[REDACTED len=$($m.Value.Length)]"
        })
    # Benutzer-SIDs (Konto-Kennung)
    $t = [regex]::Replace($t, 'S-1-5-21(-\d+){3,4}', 'S-1-5-21-***')
    # Benutzerprofilpfad (beide Trennzeichen, auch doppelte Backslashes) und Kontoname mit Domaene
    if ($env:USERPROFILE) {
        if ($null -eq $script:MusterProfil) { $script:MusterProfil = (Get-PfadMuster -Pfad $env:USERPROFILE) + '(?![\w\-.])' }
        $t = [regex]::Replace($t, $script:MusterProfil, '%USERPROFILE%', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
    }
    if ($env:USERDOMAIN -and $env:USERNAME) {
        $t = [regex]::Replace($t, [regex]::Escape($env:USERDOMAIN) + '\\{1,2}' + [regex]::Escape($env:USERNAME) + '(?![\w\-.])', '[KONTO]', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
    }
    # Organisationsname in OneDrive-Ordnernamen
    $t = [regex]::Replace($t, '(?i)(OneDrive - )([^\\/\r\n"]+)', '$1***')
    # MAC-Adressen
    $t = [regex]::Replace($t, '\b([0-9A-Fa-f]{2}[:\-]){5}[0-9A-Fa-f]{2}\b', '[MAC]')
    # GUIDs (z. B. Tenant- oder Konto-IDs) durch laufbezogene Pseudonyme ersetzen
    if ($MaskiereGuid) {
        $t = [regex]::Replace($t, '\{?[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}\}?', [System.Text.RegularExpressions.MatchEvaluator]{
                param($m)
                $schluessel = $m.Value.Trim('{', '}')
                if (-not $script:GuidZuordnung.ContainsKey($schluessel)) {
                    $script:GuidZuordnung[$schluessel] = "[GUID-$($script:GuidZuordnung.Count + 1)]"
                }
                $script:GuidZuordnung[$schluessel]
            })
    }
    if ($MaxLaenge -gt 0 -and $t.Length -gt $MaxLaenge) {
        $t = $t.Substring(0, $MaxLaenge) + ' ...[gekuerzt]'
    }
    return $t
}

function Get-Eigenschaft {
    <# Liest eine Eigenschaft robust (ohne Fehler bei fehlender Eigenschaft). #>
    param($Objekt, [string]$Name)
    if ($null -eq $Objekt) { return $null }
    if ($Objekt -is [System.Collections.IDictionary]) {
        if ($Objekt.Contains($Name)) { return $Objekt[$Name] } else { return $null }
    }
    $p = $Objekt.PSObject.Properties[$Name]
    if ($null -eq $p) { return $null }
    try { return $p.Value } catch { return $null }
}

function Get-FehlerText {
    <# Liefert eine maskierte Kurzbeschreibung eines Fehlers (innerste Ausnahme). #>
    param($Fehler, [int]$MaxLaenge = 400)
    $ex = if ($Fehler -is [System.Management.Automation.ErrorRecord]) { $Fehler.Exception } else { $Fehler }
    $innen = $ex
    while ($null -ne $innen.InnerException) { $innen = $innen.InnerException }
    $text = "$($innen.GetType().Name): $($innen.Message)"
    if ($Fehler -is [System.Management.Automation.ErrorRecord] -and $Fehler.InvocationInfo -and $Fehler.InvocationInfo.ScriptLineNumber) {
        $text += " (Zeile $($Fehler.InvocationInfo.ScriptLineNumber))"
    }
    return (Protect-Text -Text $text -MaxLaenge $MaxLaenge -MaskiereGuid)
}

function New-Ergebnis {
    <# Einheitliches Ergebnisobjekt je Aufgabe. #>
    param([string]$Id, [string]$Titel, [string]$IstLautAuftrag)
    [ordered]@{
        aufgabe           = $Id
        titel             = $Titel
        status            = 'NOT_RUN'
        ist_laut_auftrag  = $IstLautAuftrag
        ist_gemessen      = [System.Collections.Generic.List[string]]::new()
        befunde           = [System.Collections.Generic.List[string]]::new()
        tests             = [ordered]@{}
        daten             = [ordered]@{}
        naechster_schritt = ''
        fehler            = $null
        _md               = [System.Collections.Generic.List[string]]::new()
    }
}

function Add-Test {
    <# Testergebnis getrennt vom Aufgabenstatus: nur PASS, FAIL oder NOT_RUN. #>
    param(
        [Parameter(Mandatory)]$Ergebnis,
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][ValidateSet('PASS', 'FAIL', 'NOT_RUN')][string]$Wert,
        [string]$Detail = ''
    )
    $Ergebnis.tests[$Name] = [ordered]@{ ergebnis = $Wert; detail = $Detail }
}

function Format-MdZelle {
    <# Text fuer eine Markdown-Tabellenzelle aufbereiten. #>
    param([AllowNull()]$Wert)
    if ($null -eq $Wert) { return '' }
    $s = [string]$Wert
    $s = $s -replace '\r?\n', ' ' -replace '\|', '\|'
    return $s
}

function Get-Sha256Hex {
    param([byte[]]$Bytes)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try { return ([System.BitConverter]::ToString($sha.ComputeHash($Bytes)) -replace '-', '') }
    finally { $sha.Dispose() }
}

function Test-IstAdmin {
    try {
        $id = [System.Security.Principal.WindowsIdentity]::GetCurrent()
        $pr = [System.Security.Principal.WindowsPrincipal]::new($id)
        return $pr.IsInRole([System.Security.Principal.WindowsBuiltInRole]::Administrator)
    } catch { return $false }
}

function Get-OemKodierung {
    <# OEM-Codepage fuer Konsolenprogramme wie netsh oder winmgmt. #>
    try { [System.Text.Encoding]::RegisterProvider([System.Text.CodePagesEncodingProvider]::Instance) } catch { $null = $_ }
    try { return [System.Text.Encoding]::GetEncoding([System.Globalization.CultureInfo]::CurrentCulture.TextInfo.OEMCodePage) }
    catch { return [System.Text.Encoding]::UTF8 }
}

function Invoke-Prozess {
    <# Startet ein Programm mit ArgumentList (Pfade mit Leerzeichen bleiben ein Argument),
       liest stdout/stderr asynchron und beendet den Prozessbaum bei Zeitueberschreitung. #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Datei,
        [string[]]$Argumente = @(),
        [int]$TimeoutSec = 30,
        [System.Text.Encoding]$Kodierung = [System.Text.UTF8Encoding]::new($false)
    )
    $ergebnis = [ordered]@{
        status    = 'NOT_RUN'   # EXITED, TIMEOUT, START_FEHLER
        exitcode  = $null
        stdout    = ''
        stderr    = ''
        dauer_ms  = 0
        fehler    = $null
    }
    $psi = [System.Diagnostics.ProcessStartInfo]::new()
    $psi.FileName = $Datei
    foreach ($a in $Argumente) { $psi.ArgumentList.Add([string]$a) }
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.RedirectStandardInput = $true
    $psi.CreateNoWindow = $true
    $psi.StandardOutputEncoding = $Kodierung
    $psi.StandardErrorEncoding = $Kodierung

    $proc = [System.Diagnostics.Process]::new()
    $proc.StartInfo = $psi
    $uhr = [System.Diagnostics.Stopwatch]::StartNew()
    try {
        $null = $proc.Start()
        # Keine Eingabe: stdin sofort schliessen, damit nichts auf Eingaben wartet
        try { $proc.StandardInput.Close() } catch { $null = $_ }
        $outTask = $proc.StandardOutput.ReadToEndAsync()
        $errTask = $proc.StandardError.ReadToEndAsync()
        if ($proc.WaitForExit([int]($TimeoutSec * 1000))) {
            $proc.WaitForExit()
            $ergebnis.exitcode = $proc.ExitCode
            $ergebnis.status = 'EXITED'
        } else {
            try { $proc.Kill($true) } catch { $null = $_ }
            $null = $proc.WaitForExit(5000)
            $ergebnis.status = 'TIMEOUT'
        }
        try { if ($outTask.Wait(5000)) { $ergebnis.stdout = $outTask.Result } } catch { $null = $_ }
        try { if ($errTask.Wait(5000)) { $ergebnis.stderr = $errTask.Result } } catch { $null = $_ }
    } catch {
        $ergebnis.status = 'START_FEHLER'
        $ergebnis.fehler = Get-FehlerText $_
    } finally {
        $uhr.Stop()
        $ergebnis.dauer_ms = [int]$uhr.ElapsedMilliseconds
        $proc.Dispose()
    }
    return [pscustomobject]$ergebnis
}

function Test-TcpPort {
    <# TCP-Verbindungstest mit Zeitlimit. Ergebnis: OFFEN, GESCHLOSSEN, TIMEOUT, DNS_FEHLER, FEHLER. #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Ziel,
        [Parameter(Mandatory)][int]$Port,
        [int]$TimeoutMs = 3000
    )
    $r = [ordered]@{ ziel = $Ziel; port = $Port; ergebnis = 'FEHLER'; dauer_ms = 0; detail = '' }
    $client = [System.Net.Sockets.TcpClient]::new()
    $uhr = [System.Diagnostics.Stopwatch]::StartNew()
    try {
        $task = $client.ConnectAsync($Ziel, $Port)
        if ($task.Wait($TimeoutMs)) {
            if ($client.Connected) { $r.ergebnis = 'OFFEN' } else { $r.ergebnis = 'FEHLER'; $r.detail = 'nicht verbunden' }
        } else {
            $r.ergebnis = 'TIMEOUT'
            $r.detail = "keine Antwort innerhalb $TimeoutMs ms"
        }
    } catch {
        $ex = $_.Exception
        while ($null -ne $ex.InnerException) { $ex = $ex.InnerException }
        if ($ex -is [System.Net.Sockets.SocketException]) {
            switch ($ex.SocketErrorCode.ToString()) {
                'ConnectionRefused' { $r.ergebnis = 'GESCHLOSSEN' }
                'TimedOut' { $r.ergebnis = 'TIMEOUT' }
                'HostNotFound' { $r.ergebnis = 'DNS_FEHLER' }
                'NoData' { $r.ergebnis = 'DNS_FEHLER' }
                'TryAgain' { $r.ergebnis = 'DNS_FEHLER' }
                default { $r.ergebnis = 'FEHLER' }
            }
            $r.detail = "$($ex.SocketErrorCode)"
        } else {
            $r.ergebnis = 'FEHLER'
            $r.detail = Protect-Text -Text $ex.Message -MaxLaenge 200
        }
    } finally {
        $uhr.Stop()
        $r.dauer_ms = [int]$uhr.ElapsedMilliseconds
        $client.Dispose()
    }
    return [pscustomobject]$r
}

function Resolve-DnsMitTimeout {
    <# DNS-Aufloesung mit Zeitlimit. Ergebnis: OK, TIMEOUT, FEHLER. #>
    param([string]$Name, [int]$TimeoutMs = 3000)
    $r = [ordered]@{ name = $Name; ergebnis = 'FEHLER'; adressen = @(); detail = '' }
    try {
        $task = [System.Net.Dns]::GetHostAddressesAsync($Name)
        if ($task.Wait($TimeoutMs)) {
            $r.adressen = @($task.Result | ForEach-Object { $_.ToString() })
            $r.ergebnis = if ($r.adressen.Count -gt 0) { 'OK' } else { 'FEHLER' }
        } else {
            $r.ergebnis = 'TIMEOUT'
            $r.detail = "keine Antwort innerhalb $TimeoutMs ms"
        }
    } catch {
        $r.ergebnis = 'FEHLER'
        $r.detail = Get-FehlerText $_ 200
    }
    return [pscustomobject]$r
}

function Test-IstIpLiteral {
    param([string]$Wert)
    $ip = $null
    return [System.Net.IPAddress]::TryParse(($Wert -replace '^\[|\]$', ''), [ref]$ip)
}

# ---------------------------------------------------------------------------
# Registry (nur lesend, ueber .NET, 64-Bit-Ansicht)
# ---------------------------------------------------------------------------

function Get-RegBasis {
    param([ValidateSet('HKLM', 'HKCU')][string]$Hive)
    $sicht = [Microsoft.Win32.RegistryView]::Registry64
    if ($Hive -eq 'HKLM') {
        return [Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::LocalMachine, $sicht)
    }
    return [Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::CurrentUser, $sicht)
}

function Open-RegLesend {
    <# Oeffnet einen Schluessel nur lesend. Liefert $null, wenn er fehlt. #>
    param([ValidateSet('HKLM', 'HKCU')][string]$Hive, [string]$Pfad)
    $basis = Get-RegBasis -Hive $Hive
    return $basis.OpenSubKey($Pfad, $false)
}

function Get-RegWert {
    <# Rohwert (Umgebungsvariablen nicht expandiert) und Werttyp eines Registry-Werts. #>
    param($Schluessel, [string]$Name)
    $r = [ordered]@{ vorhanden = $false; typ = $null; roh = $null }
    if ($null -eq $Schluessel) { return $r }
    $namen = @($Schluessel.GetValueNames())
    if (-not ($namen -contains $Name)) { return $r }
    $r.typ = $Schluessel.GetValueKind($Name).ToString()
    $r.roh = $Schluessel.GetValue($Name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
    $r.vorhanden = $true
    return $r
}

function Format-RegDaten {
    <# Registry-Daten fuer den Bericht: Strings gekuerzt, Binaer nur Laenge, Redaktion nach Wertname. #>
    param([string]$Name, [string]$Typ, $Daten, [int]$MaxLaenge = 200)
    $laenge = 0
    if ($null -ne $Daten) {
        if ($Daten -is [byte[]]) { $laenge = $Daten.Length }
        elseif ($Daten -is [string[]]) { $laenge = ($Daten -join '|').Length }
        else { $laenge = ([string]$Daten).Length }
    }
    if ($Name -match $script:RedaktionsMuster) { return "[REDACTED len=$laenge]" }
    switch ($Typ) {
        'Binary' { return "binaer len=$laenge" }
        'None' { return "ohne Typ len=$laenge" }
        'Unknown' { return "unbekannt len=$laenge" }
        'DWord' { $u = [System.BitConverter]::ToUInt32([System.BitConverter]::GetBytes([int32]$Daten), 0); return ('{0} (0x{0:X8})' -f $u) }
        'QWord' { return ('{0}' -f $Daten) }
        'MultiString' { return (Protect-Text -Text ((@($Daten) -join ' | ')) -MaxLaenge $MaxLaenge -MaskiereGuid) }
        default { return (Protect-Text -Text ([string]$Daten) -MaxLaenge $MaxLaenge -MaskiereGuid) }
    }
}

# ---------------------------------------------------------------------------
# Textdateien (Kodierung und Zeilenenden erhalten)
# ---------------------------------------------------------------------------

function Read-TextDatei {
    <# Liest eine Datei byte-genau, erkennt BOM und dekodiert streng.
       Ergebnis: bytes, bom_laenge, kodierung, kodierung_name, text, fehler, roundtrip_ok. #>
    param([string]$Pfad)
    $r = [ordered]@{ bytes = $null; bom_laenge = 0; kodierung = $null; kodierung_name = ''; text = ''; fehler = $null; roundtrip_ok = $false }
    $bytes = [System.IO.File]::ReadAllBytes($Pfad)
    $r.bytes = $bytes
    if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) {
        $r.kodierung = [System.Text.UTF8Encoding]::new($true, $true); $r.bom_laenge = 3; $r.kodierung_name = 'UTF-8 mit BOM'
    } elseif ($bytes.Length -ge 2 -and $bytes[0] -eq 0xFF -and $bytes[1] -eq 0xFE) {
        $r.kodierung = [System.Text.UnicodeEncoding]::new($false, $true, $true); $r.bom_laenge = 2; $r.kodierung_name = 'UTF-16 LE mit BOM'
    } elseif ($bytes.Length -ge 2 -and $bytes[0] -eq 0xFE -and $bytes[1] -eq 0xFF) {
        $r.kodierung = [System.Text.UnicodeEncoding]::new($true, $true, $true); $r.bom_laenge = 2; $r.kodierung_name = 'UTF-16 BE mit BOM'
    } else {
        $r.kodierung = [System.Text.UTF8Encoding]::new($false, $true); $r.bom_laenge = 0; $r.kodierung_name = 'UTF-8 ohne BOM'
    }
    try {
        $r.text = $r.kodierung.GetString($bytes, $r.bom_laenge, $bytes.Length - $r.bom_laenge)
        $zurueck = $r.kodierung.GetBytes($r.text)
        $original = [byte[]]::new($bytes.Length - $r.bom_laenge)
        [System.Array]::Copy($bytes, $r.bom_laenge, $original, 0, $original.Length)
        $r.roundtrip_ok = ((Get-Sha256Hex $zurueck) -eq (Get-Sha256Hex $original))
    } catch {
        # Nicht als UTF-8 dekodierbar: zum Parsen Latin-1 verwenden, Schreiben ist dann gesperrt
        $r.fehler = 'Datei ist nicht gueltig in der erkannten Kodierung dekodierbar'
        $r.text = [System.Text.Encoding]::GetEncoding(28591).GetString($bytes, $r.bom_laenge, $bytes.Length - $r.bom_laenge)
        $r.roundtrip_ok = $false
    }
    return $r
}

function Split-ZeilenMitEnde {
    <# Teilt Text in Zeilen, die ihr Zeilenende behalten (CRLF bzw. LF). #>
    param([string]$Text)
    return , ([regex]::Split($Text, '(?<=\n)'))
}

# ---------------------------------------------------------------------------
# SSH
# ---------------------------------------------------------------------------

function Protect-SshAusgabe {
    <# Maskiert ssh-Meldungen (stderr) zusaetzlich zu Protect-Text: Meldungen zu Schluessel- und
       Berechtigungsdateien werden auf den Meldungstyp gekuerzt, Pfade mit einem Segment .ssh und
       Schluesseldateinamen durch [SSH-DATEI], der Windows-Kontoname durch [KONTO] ersetzt. #>
    param([AllowNull()][AllowEmptyString()][string]$Text, [int]$MaxLaenge = 300)
    if ([string]::IsNullOrEmpty($Text)) { return $Text }
    $ic = [System.Text.RegularExpressions.RegexOptions]::IgnoreCase
    $typen = @(
        @{ muster = '(?i)no such identity'; text = 'no such identity: [SSH-DATEI] (IdentityFile nicht vorhanden)' }
        @{ muster = '(?i)\bLoad key\b'; text = 'Load key [SSH-DATEI]: Schluesseldatei nicht ladbar' }
        @{ muster = '(?i)Permissions for .* are too open|UNPROTECTED PRIVATE KEY FILE'; text = 'Permissions for [SSH-DATEI] are too open' }
        @{ muster = '(?i)Bad permissions|Bad owner or permissions'; text = 'Bad permissions: [SSH-DATEI] (Berechtigungen der Datei pruefen)' }
        @{ muster = '(?i)identity file .* not accessible'; text = 'Identity file [SSH-DATEI] not accessible' }
    )
    $projektSsh = $null
    if ($script:K.Contains('ProjektStamm') -and $script:K.ProjektStamm) { $projektSsh = Get-PfadMuster -Pfad (Join-Path $script:K.ProjektStamm '.ssh') }
    $aus = [System.Collections.Generic.List[string]]::new()
    foreach ($z in ($Text -split '\r?\n')) {
        if (-not $z.Trim()) { continue }
        $ersatz = $null
        foreach ($ty in $typen) { if ($z -match $ty.muster) { $ersatz = $ty.text; break } }
        if ($ersatz) {
            if (-not $aus.Contains($ersatz)) { $aus.Add($ersatz) }
            continue
        }
        $t = Protect-Text -Text $z -MaskiereGuid
        # Projekt-.ssh-Ordner (Pfad mit Leerzeichen) und jeder andere Pfad mit Segment .ssh
        if ($projektSsh) { $t = [regex]::Replace($t, $projektSsh + '(?:[\\/]+[^\\/\s"'',:;]+)*', '[SSH-DATEI]', $ic) }
        $t = [regex]::Replace($t, '[^\s"'',;]*[\\/]\.ssh(?:[\\/]+[^\\/\s"'',:;]+)*', '[SSH-DATEI]', $ic)
        # Schluesseldateinamen ohne Ordner
        $t = [regex]::Replace($t, '[^\s"'',;\\/]*id_(?:rsa|dsa|ecdsa|ed25519)[^\s"'',;\\/]*', '[SSH-DATEI]', $ic)
        $t = [regex]::Replace($t, '[^\s"'',;\\/]+\.(?:pem|ppk)\b', '[SSH-DATEI]', $ic)
        # Windows-Kontoname als ganzes Wort
        if ($env:USERNAME) { $t = [regex]::Replace($t, '(?<![\w\-.])' + [regex]::Escape($env:USERNAME) + '(?![\w\-.])', '[KONTO]', $ic) }
        $aus.Add($t)
    }
    $ergebnis = $aus -join ' | '
    if ($MaxLaenge -gt 0 -and $ergebnis.Length -gt $MaxLaenge) { $ergebnis = $ergebnis.Substring(0, $MaxLaenge) + ' ...[gekuerzt]' }
    return $ergebnis
}

function Get-SshInfo {
    <# Ermittelt ssh.exe (Pfad) und Version (ssh -V schreibt auf stderr). Ergebnis wird zwischengespeichert. #>
    if ($script:K.Contains('ssh_info') -and $null -ne $script:K.ssh_info) { return $script:K.ssh_info }
    $info = [ordered]@{ pfad = $null; version = $null; fehler = $null }
    $cmd = Get-Command -Name 'ssh' -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($null -eq $cmd) {
        $info.fehler = 'ssh nicht gefunden (Get-Command ssh)'
    } else {
        $info.pfad = $cmd.Source
        $v = Invoke-Prozess -Datei $cmd.Source -Argumente @('-V') -TimeoutSec 10
        $info.version = Protect-Text -Text (($v.stderr + ' ' + $v.stdout).Trim()) -MaxLaenge 200
    }
    $script:K.ssh_info = [pscustomobject]$info
    return $script:K.ssh_info
}

function Get-SshEffektiv {
    <# Wertet 'ssh [-F config] -G alias' aus (Schluessel kleingeschrieben). Baut keine Verbindung auf.
       Ausgegeben werden nur hostname, user, port, proxyjump, proxycommand und die Anzahl identityfile. #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$SshExe,
        [Parameter(Mandatory)][string]$Alias,
        [string]$Config = ''
    )
    $argListe = [System.Collections.Generic.List[string]]::new()
    if ($Config) { $argListe.Add('-F'); $argListe.Add($Config) }
    $argListe.Add('-G'); $argListe.Add($Alias)
    $p = Invoke-Prozess -Datei $SshExe -Argumente $argListe.ToArray() -TimeoutSec 15
    $werte = [System.Collections.Generic.Dictionary[string, System.Collections.Generic.List[string]]]::new()
    foreach ($zeile in ($p.stdout -split '\r?\n')) {
        if ($zeile -match '^\s*(\S+)\s+(.*?)\s*$') {
            $k = $Matches[1].ToLowerInvariant()
            if (-not $werte.ContainsKey($k)) { $werte[$k] = [System.Collections.Generic.List[string]]::new() }
            $werte[$k].Add($Matches[2])
        }
    }
    $hole = {
        param($n)
        if ($werte.ContainsKey($n) -and $werte[$n].Count -gt 0) { return $werte[$n][0] } else { return $null }
    }
    $proxyJump = & $hole 'proxyjump'
    $proxyCmd = & $hole 'proxycommand'
    return [pscustomobject][ordered]@{
        config             = if ($Config) { Protect-Text $Config } else { '(Benutzer-Standardconfig)' }
        ok                 = ($p.status -eq 'EXITED' -and $p.exitcode -eq 0 -and $werte.ContainsKey('hostname'))
        prozess_status     = $p.status
        exitcode           = $p.exitcode
        stderr             = Protect-SshAusgabe -Text ("$($p.stderr)".Trim()) -MaxLaenge 300
        hostname           = & $hole 'hostname'
        user               = & $hole 'user'
        port               = & $hole 'port'
        proxyjump          = if ($proxyJump -and $proxyJump -ne 'none') { $proxyJump } else { $null }
        proxycommand       = if ($proxyCmd -and $proxyCmd -ne 'none') { '[gesetzt]' } else { $null }
        identityfile_anzahl = if ($werte.ContainsKey('identityfile')) { $werte['identityfile'].Count } else { 0 }
    }
}

function Split-SshTokens {
    <# Zerlegt die Argumente einer Konfigurationszeile (Anfuehrungszeichen beachtet). Ein Argument, das
       ausserhalb von Anfuehrungszeichen mit '#' beginnt, leitet wie bei OpenSSH (argv_split) einen
       Kommentar ein; der Rest der Zeile wird ignoriert. Mit -Roh bleiben Anfuehrungszeichen erhalten. #>
    param([string]$Wert, [switch]$Roh)
    $liste = [System.Collections.Generic.List[string]]::new()
    foreach ($m in [regex]::Matches($Wert, '"[^"]*"|\S+')) {
        if ($m.Value.StartsWith('#')) { break }
        if ($Roh) { $liste.Add($m.Value) } else { $liste.Add($m.Value.Trim('"')) }
    }
    return , $liste.ToArray()
}

function Test-SshMuster {
    <# OpenSSH-Muster (*, ?) gross-/kleinschreibungsgenau gegen einen Namen pruefen. #>
    param([string]$Muster, [string]$Name)
    $rx = '^' + (([regex]::Escape($Muster)) -replace '\\\*', '.*' -replace '\\\?', '.') + '$'
    return ($Name -cmatch $rx)
}

function Resolve-SshInclude {
    <# Loest ein Include-Argument in Dateipfade auf. Relative Pfade gelten fuer Benutzerconfigs relativ zu ~/.ssh. #>
    param([string]$Muster)
    $m = $Muster.Trim('"')
    if ($m -match '^~[\\/]') {
        $m = Join-Path $HOME $m.Substring(2)
    } elseif (-not [System.IO.Path]::IsPathRooted($m)) {
        $m = Join-Path (Join-Path $HOME '.ssh') $m
    }
    $m = $m -replace '/', '\'
    if ($m -match '[\*\?]') {
        $ordner = Split-Path -Path $m -Parent
        $blatt = Split-Path -Path $m -Leaf
        if ($ordner -match '[\*\?]') {
            return @(Get-ChildItem -Path $m -File -Force -ErrorAction SilentlyContinue | Sort-Object FullName | ForEach-Object { $_.FullName })
        }
        if (-not (Test-Path -LiteralPath $ordner -PathType Container)) { return @() }
        return @(Get-ChildItem -LiteralPath $ordner -Filter $blatt -File -Force -ErrorAction SilentlyContinue | Sort-Object Name | ForEach-Object { $_.FullName })
    }
    if (Test-Path -LiteralPath $m -PathType Leaf) { return @((Get-Item -LiteralPath $m -Force).FullName) }
    return @()
}

function Read-SshConfigRekursiv {
    <# Interner Parser fuer Find-SshHostBlock: liest eine Datei und folgt Include-Zeilen (Tiefe <= 5).
       Wie bei OpenSSH beginnt eine eingebundene Datei im Zustand des umgebenden Host-/Match-Blocks
       (StartBlock); Zeilen vor ihrer ersten Host- oder Match-Zeile gehoeren zu diesem Block. Nach dem
       Include gilt in der einbindenden Datei wieder deren eigener Block. #>
    param([string]$Datei, [int]$Tiefe, [string]$Alias, $Sammlung, $StartBlock = $null)
    $voll = [System.IO.Path]::GetFullPath($Datei)
    if ($Tiefe -gt 5) { $Sammlung.fehler.Add("Include-Tiefe groesser 5, nicht gelesen: $(Protect-Text $voll)"); return }
    # Zyklusschutz nur entlang der aktuellen Include-Kette; dieselbe Datei darf in anderem Kontext erneut gelesen werden
    if (-not $Sammlung.kette.Add($voll)) { $Sammlung.fehler.Add("Include-Zyklus, nicht erneut gelesen: $(Protect-Text $voll)"); return }
    try {
        try {
            $inhalt = Read-TextDatei -Pfad $voll
        } catch {
            $Sammlung.fehler.Add("Nicht lesbar: $(Protect-Text $voll) - $(Get-FehlerText $_ 200)")
            return
        }
        if ($Sammlung.dateien -notcontains $voll) { $Sammlung.dateien.Add($voll) }
        Read-SshConfigZeilen -Text $inhalt.text -Voll $voll -Tiefe $Tiefe -Alias $Alias -Sammlung $Sammlung -StartBlock $StartBlock
    } finally {
        $null = $Sammlung.kette.Remove($voll)
    }
}

function Read-SshConfigZeilen {
    <# Interner Zeilenparser fuer Read-SshConfigRekursiv ($Voll = vollstaendiger Pfad der gelesenen Datei). #>
    param([string]$Text, [string]$Voll, [int]$Tiefe, [string]$Alias, $Sammlung, $StartBlock)
    $zeilen = $Text -split '\r?\n'
    $block = $StartBlock
    for ($i = 0; $i -lt $zeilen.Count; $i++) {
        $z = $zeilen[$i]
        $nr = $i + 1
        if ($z -match '^\s*(#|$)') { continue }
        if ($z -notmatch '^\s*([A-Za-z]+)\s*(?:=\s*|\s+)(.*?)\s*$') { continue }
        $kw = $Matches[1]
        $wert = $Matches[2]
        if ($kw -ieq 'Host') {
            $tokens = Split-SshTokens -Wert $wert
            $exakt = $false; $wild = $false; $negiert = $false
            foreach ($t in $tokens) {
                if ($t.StartsWith('!')) {
                    if (Test-SshMuster -Muster $t.Substring(1) -Name $Alias) { $negiert = $true }
                } elseif ($t -ceq $Alias) {
                    $exakt = $true
                } elseif ($t -match '[\*\?]' -and (Test-SshMuster -Muster $t -Name $Alias)) {
                    $wild = $true
                }
            }
            $block = [ordered]@{
                typ             = 'Host'
                datei           = $voll
                host_zeile_nr   = $nr
                host_zeile      = $z.Trim()
                exakt           = ($exakt -and -not $negiert)
                wildcard        = ($wild -and -not $exakt -and -not $negiert)
                negiert         = $negiert
                hostname_zeilen = [System.Collections.Generic.List[object]]::new()
                relevante_zeilen = [System.Collections.Generic.List[string]]::new()
                identityfile_anzahl = 0
            }
            $block.relevante_zeilen.Add("${nr}: $($z.Trim())")
            $Sammlung.bloecke.Add($block)
            continue
        }
        if ($kw -ieq 'Match') {
            $block = [ordered]@{ typ = 'Match'; datei = $voll; host_zeile_nr = $nr }
            continue
        }
        if ($kw -ieq 'Include') {
            $Sammlung.include_zeilen.Add("$(Protect-Text $voll):${nr}: $(Protect-Text $z.Trim())")
            foreach ($tok in (Split-SshTokens -Wert $wert)) {
                $treffer = @(Resolve-SshInclude -Muster $tok)
                if ($treffer.Count -eq 0) {
                    $Sammlung.fehler.Add("Include ohne Treffer: $(Protect-Text $tok) ($(Protect-Text $voll):$nr)")
                }
                foreach ($f in $treffer) {
                    $fVoll = [System.IO.Path]::GetFullPath($f)
                    $bisher = 0
                    if ($Sammlung.include_anzahl.ContainsKey($fVoll)) { $bisher = $Sammlung.include_anzahl[$fVoll] }
                    $Sammlung.include_anzahl[$fVoll] = $bisher + 1
                    # Eingebundene Datei beginnt im aktuellen Block (bedingte Einbindung wie bei OpenSSH)
                    Read-SshConfigRekursiv -Datei $f -Tiefe ($Tiefe + 1) -Alias $Alias -Sammlung $Sammlung -StartBlock $block
                }
            }
            continue
        }
        if ($null -eq $block -or $block.typ -ne 'Host') { continue }
        # Zeilen aus einer eingebundenen Datei mit Dateiangabe kennzeichnen
        $ort = if ($block.datei -ieq $voll) { "$nr" } else { "${voll}:$nr" }
        if ($kw -ieq 'HostName') {
            # Wert = erstes Argument (Kommentar ab '#' am Argumentanfang ignoriert); wert_roh mit Anfuehrungszeichen
            # Ohne @(): Split-SshTokens liefert das Array als ein Objekt (return , ...)
            $argsRoh = Split-SshTokens -Wert $wert -Roh
            $ersterRoh = if ($argsRoh.Count) { [string]$argsRoh[0] } else { '' }
            $block.hostname_zeilen.Add([ordered]@{ datei = $voll; zeile_nr = $nr; wert_roh = $ersterRoh; wert = $ersterRoh.Trim('"'); argumente = $argsRoh.Count; text = $z })
            $block.relevante_zeilen.Add("${ort}: $($z.Trim())")
        } elseif ($kw -ieq 'User' -or $kw -ieq 'Port' -or $kw -ieq 'ProxyJump') {
            $block.relevante_zeilen.Add("${ort}: $($z.Trim())")
        } elseif ($kw -ieq 'IdentityFile') {
            $block['identityfile_anzahl'] = [int]$block['identityfile_anzahl'] + 1
        }
    }
}

function Find-SshHostBlock {
    <# Parst Config und Include-Dateien und liefert alle Host-Bloecke, die den Alias exakt
       (Token, gross-/kleinschreibungsgenau) oder nur ueber Wildcards treffen. #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Config,
        [Parameter(Mandatory)][string]$Alias
    )
    $sammlung = [ordered]@{
        kette          = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        dateien        = [System.Collections.Generic.List[string]]::new()
        bloecke        = [System.Collections.Generic.List[object]]::new()
        include_zeilen = [System.Collections.Generic.List[string]]::new()
        include_anzahl = [System.Collections.Generic.Dictionary[string, int]]::new([System.StringComparer]::OrdinalIgnoreCase)
        fehler         = [System.Collections.Generic.List[string]]::new()
    }
    Read-SshConfigRekursiv -Datei $Config -Tiefe 0 -Alias $Alias -Sammlung $sammlung
    $exakt = @($sammlung.bloecke | Where-Object { $_.typ -eq 'Host' -and $_.exakt })
    $wild = @($sammlung.bloecke | Where-Object { $_.typ -eq 'Host' -and $_.wildcard })
    return [pscustomobject][ordered]@{
        alias          = $Alias
        dateien        = $sammlung.dateien.ToArray()
        exakt          = $exakt
        wildcard       = $wild
        include_zeilen = $sammlung.include_zeilen.ToArray()
        include_anzahl = $sammlung.include_anzahl
        fehler         = $sammlung.fehler.ToArray()
    }
}

function Format-SshBlockZeilen {
    <# Nur Host/HostName/User/Port/ProxyJump-Zeilen eines Blocks; IdentityFile nur als Anzahl. #>
    param($Block)
    $kopf = "$(Protect-Text $Block.datei) (IdentityFile-Zeilen: $($Block.identityfile_anzahl))"
    $zeilen = @($Block.relevante_zeilen | ForEach-Object { '    ' + (Protect-Text -Text $_ -MaxLaenge 200) })
    return @($kopf) + $zeilen
}

function Test-PfadUnterhalb {
    <# Liegt Pfad innerhalb von Basis (normalisiert, ohne Beachtung der Gross-/Kleinschreibung)? #>
    param([string]$Pfad, [string]$Basis)
    $p = [System.IO.Path]::GetFullPath($Pfad).TrimEnd('\') + '\'
    $b = [System.IO.Path]::GetFullPath($Basis).TrimEnd('\') + '\'
    return $p.StartsWith($b, [System.StringComparison]::OrdinalIgnoreCase)
}

function Get-LinkBefund {
    <# Prueft die Datei und jeden Ordner von der Datei bis einschliesslich Basis auf symbolische Links,
       Junctions und andere Reparse-Punkte (nur lesend). Liefert die Befunde; leer = keine.
       Nur aufrufen, wenn Test-PfadUnterhalb fuer Pfad und Basis wahr ist. #>
    param([string]$Pfad, [string]$Basis)
    $befunde = [System.Collections.Generic.List[string]]::new()
    $basisVoll = [System.IO.Path]::GetFullPath($Basis).TrimEnd('\')
    $aktuell = [System.IO.Path]::GetFullPath($Pfad).TrimEnd('\')
    for ($schritt = 0; $schritt -lt 64 -and $aktuell; $schritt++) {
        try {
            $it = Get-Item -LiteralPath $aktuell -Force -ErrorAction Stop
            $ziel = Get-Eigenschaft $it 'LinkTarget'
            $istReparse = ([int]($it.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0)
            if ($ziel) {
                $befunde.Add("$(Protect-Text $aktuell) ist ein Link oder eine Junction (Ziel: $(Protect-Text ([string](@($ziel)[0]))))")
            } elseif ($istReparse) {
                $befunde.Add("$(Protect-Text $aktuell) ist ein Reparse-Punkt ohne Linkziel (z. B. Cloud-Datei eines Sync-Dienstes)")
            }
        } catch {
            $befunde.Add("$(Protect-Text $aktuell) nicht pruefbar: $(Get-FehlerText $_ 150)")
        }
        if ([string]::Equals($aktuell, $basisVoll, [System.StringComparison]::OrdinalIgnoreCase)) { break }
        $eltern = [System.IO.Path]::GetDirectoryName($aktuell)
        if ([string]::IsNullOrEmpty($eltern) -or $eltern -eq $aktuell) { break }
        $aktuell = $eltern.TrimEnd('\')
    }
    return , $befunde.ToArray()
}

# ===========================================================================
# A1: WinHttpAutoProxySvc, Wcmsvc, WlanSvc
# ===========================================================================

function Invoke-A1 {
    $e = New-Ergebnis -Id 'A1' -Titel 'Dienste WinHttpAutoProxySvc, Wcmsvc, WlanSvc und svchost-Gruppen' `
        -IstLautAuftrag 'Laut Auftrag verwendet WinHttpAutoProxySvc die Gruppe LocalServiceNetworkRestricted statt LocalServiceHttp. Laut Anhang liefen Wcmsvc und WlanSvc nicht.'
    try {
        $dienste = @('WinHttpAutoProxySvc', 'Wcmsvc', 'WlanSvc')
        $startText = @{ 0 = 'Boot'; 1 = 'System'; 2 = 'Automatisch'; 3 = 'Manuell'; 4 = 'Deaktiviert' }
        $svchostPfad = 'SOFTWARE\Microsoft\Windows NT\CurrentVersion\Svchost'
        $svchost = Open-RegLesend -Hive HKLM -Pfad $svchostPfad
        $gruppenNamen = [System.Collections.Generic.List[string]]::new()
        $gruppenNamen.Add('LocalServiceHttp')
        $gruppenNamen.Add('LocalServiceNetworkRestricted')
        $dienstDaten = [ordered]@{}

        foreach ($name in $dienste) {
            $d = [ordered]@{
                name = $name; displayname = $null; state = $null; startmode = $null; pathname = $null
                exitcode = $null; servicespecificexitcode = $null; processid = $null
                get_service_status = $null; dependent_services = @(); services_depended_on = @()
                imagepath_roh = $null; imagepath_typ = $null; svchost_gruppe = $null; schalter_p = $false
                servicedll_roh = $null; servicedll_typ = $null; registry = [ordered]@{}
                mitglied_in = @(); gruppe_fuehrt_dienst = $null; fehler = [System.Collections.Generic.List[string]]::new()
            }
            # Win32_Service
            try {
                $ws = Get-CimInstance -ClassName Win32_Service -Filter "Name='$name'" -ErrorAction Stop | Select-Object -First 1
                if ($null -eq $ws) {
                    $d.fehler.Add('Win32_Service: Dienst nicht gefunden')
                } else {
                    $d.displayname = Get-Eigenschaft $ws 'DisplayName'
                    $d.state = Get-Eigenschaft $ws 'State'
                    $d.startmode = Get-Eigenschaft $ws 'StartMode'
                    $d.pathname = Protect-Text -Text (Get-Eigenschaft $ws 'PathName') -MaxLaenge 300
                    $d.exitcode = Get-Eigenschaft $ws 'ExitCode'
                    $d.servicespecificexitcode = Get-Eigenschaft $ws 'ServiceSpecificExitCode'
                    $d.processid = Get-Eigenschaft $ws 'ProcessId'
                }
            } catch { $d.fehler.Add("Win32_Service: $(Get-FehlerText $_ 200)") }
            # Get-Service: Abhaengigkeiten
            try {
                $gs = Get-Service -Name $name -ErrorAction Stop
                $d.get_service_status = $gs.Status.ToString()
                $d.dependent_services = @($gs.DependentServices | ForEach-Object { $_.Name })
                $d.services_depended_on = @($gs.ServicesDependedOn | ForEach-Object { $_.Name })
            } catch { $d.fehler.Add("Get-Service: $(Get-FehlerText $_ 200)") }
            # Registry-Rohwerte
            $k = $null
            try {
                $k = Open-RegLesend -Hive HKLM -Pfad "SYSTEM\CurrentControlSet\Services\$name"
                if ($null -eq $k) {
                    $d.fehler.Add('Dienstschluessel in HKLM\SYSTEM\CurrentControlSet\Services fehlt')
                } else {
                    $img = Get-RegWert -Schluessel $k -Name 'ImagePath'
                    if ($img.vorhanden) {
                        $d.imagepath_roh = Protect-Text -Text ([string]$img.roh) -MaxLaenge 300
                        $d.imagepath_typ = $img.typ
                        if ([string]$img.roh -match '(?i)(?:^|\s)-k\s+("?)([^\s"]+)\1') {
                            $d.svchost_gruppe = $Matches[2]
                            if (-not ($gruppenNamen -contains $d.svchost_gruppe)) { $gruppenNamen.Add($d.svchost_gruppe) }
                        }
                        $d.schalter_p = ([string]$img.roh -match '(?i)(?:^|\s)-p(?:\s|$)')
                    } else {
                        $d.fehler.Add('ImagePath fehlt')
                    }
                    foreach ($wn in @('ObjectName', 'Start', 'Type', 'ServiceSidType', 'RequiredPrivileges', 'DependOnService')) {
                        $w = Get-RegWert -Schluessel $k -Name $wn
                        if ($w.vorhanden) {
                            $txt = Format-RegDaten -Name $wn -Typ $w.typ -Daten $w.roh -MaxLaenge 600
                            if ($wn -eq 'Start' -and $startText.ContainsKey([int]$w.roh)) { $txt += " = $($startText[[int]$w.roh])" }
                            $d.registry[$wn] = "$txt [$($w.typ)]"
                        } else {
                            $d.registry[$wn] = '(fehlt)'
                        }
                    }
                    $kp = Open-RegLesend -Hive HKLM -Pfad "SYSTEM\CurrentControlSet\Services\$name\Parameters"
                    if ($null -ne $kp) {
                        $sd = Get-RegWert -Schluessel $kp -Name 'ServiceDll'
                        if ($sd.vorhanden) {
                            $d.servicedll_roh = Protect-Text -Text ([string]$sd.roh) -MaxLaenge 300
                            $d.servicedll_typ = $sd.typ
                        }
                        $kp.Dispose()
                    }
                }
            } catch { $d.fehler.Add("Registry: $(Get-FehlerText $_ 200)") }
            finally { if ($null -ne $k) { $k.Dispose() } }
            $dienstDaten[$name] = $d
        }

        # svchost-Gruppen
        $gruppen = [ordered]@{}
        foreach ($g in $gruppenNamen) {
            $w = Get-RegWert -Schluessel $svchost -Name $g
            $mitglieder = @()
            if ($w.vorhanden -and $null -ne $w.roh) { $mitglieder = @($w.roh | ForEach-Object { [string]$_ } | Where-Object { $_ -ne '' }) }
            $unter = $null
            $unterWerte = @()
            if ($null -ne $svchost) { $unter = $svchost.OpenSubKey($g, $false) }
            if ($null -ne $unter) { $unterWerte = @($unter.GetValueNames()); $unter.Dispose() }
            $gruppen[$g] = [ordered]@{
                vorhanden                 = $w.vorhanden
                typ                       = $w.typ
                typ_erwartet              = 'MultiString'
                typ_ok                    = ($w.typ -eq 'MultiString')
                mitglieder                = $mitglieder
                unterschluessel_vorhanden = ($null -ne $unter)
                unterschluessel_wertnamen = $unterWerte
            }
        }
        if ($null -ne $svchost) { $svchost.Dispose() }

        # Mitgliedschaft je Dienst (Gross-/Kleinschreibung ignorieren)
        foreach ($name in $dienste) {
            $d = $dienstDaten[$name]
            $in = @()
            foreach ($g in $gruppen.Keys) {
                if (@($gruppen[$g].mitglieder | Where-Object { $_ -ieq $name }).Count -gt 0) { $in += $g }
            }
            $d.mitglied_in = $in
            if ($d.svchost_gruppe) { $d.gruppe_fuehrt_dienst = [bool](@($in | Where-Object { $_ -ieq $d.svchost_gruppe }).Count -gt 0) }
        }

        # Ereignisse Service Control Manager (7 Tage)
        $ereignisse = [System.Collections.Generic.List[object]]::new()
        $ereignisFehler = $null
        $roh = @()
        try {
            $filter = @{
                LogName      = 'System'
                ProviderName = 'Service Control Manager'
                Id           = @(7000, 7001, 7009, 7011, 7022, 7023, 7024, 7031, 7034)
                StartTime    = (Get-Date).AddDays(-7)
            }
            $roh = @(Get-WinEvent -FilterHashtable $filter -MaxEvents 5000 -ErrorAction Stop)
        } catch {
            if ("$($_.FullyQualifiedErrorId)" -like 'NoMatchingEventsFound*') { $roh = @() }
            else { $ereignisFehler = Get-FehlerText $_ 300 }
        }
        foreach ($ev in $roh) {
            if ($ereignisse.Count -ge 30) { break }
            $meldung = $null
            try { $meldung = $ev.Message } catch { $meldung = $null }
            $props = (@($ev.Properties | ForEach-Object { [string]$_.Value }) -join ' ')
            $gesamt = "$meldung $props"
            $treffer = $null
            foreach ($name in $dienste) {
                $begriffe = @($name, $dienstDaten[$name].displayname) | Where-Object { $_ }
                foreach ($b in $begriffe) {
                    if ($gesamt.IndexOf($b, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) { $treffer = $name; break }
                }
                if ($treffer) { break }
            }
            if ($treffer) {
                $text = if ($meldung) { $meldung } else { $props }
                $ereignisse.Add([ordered]@{
                        zeit    = $ev.TimeCreated.ToString('yyyy-MM-dd HH:mm:ss')
                        id      = $ev.Id
                        dienst  = $treffer
                        meldung = Protect-Text -Text $text -MaxLaenge 300 -MaskiereGuid
                    })
            }
        }

        # netsh wlan show interfaces
        $netshExe = Join-Path $env:SystemRoot 'System32\netsh.exe'
        $np = Invoke-Prozess -Datei $netshExe -Argumente @('wlan', 'show', 'interfaces') -TimeoutSec 20 -Kodierung (Get-OemKodierung)
        $netshZeilen = [System.Collections.Generic.List[string]]::new()
        foreach ($z in (($np.stdout + "`n" + $np.stderr) -split '\r?\n')) {
            if (-not $z.Trim()) { continue }
            if ($netshZeilen.Count -ge 40) { $netshZeilen.Add('...[gekuerzt]'); break }
            if ($z -match '^(\s*(?:SSID|BSSID|AP BSSID|Profil|Profile|Physische Adresse|Physical address)\s*):') {
                $netshZeilen.Add("$($Matches[1]): [MASKIERT]")
            } else {
                $netshZeilen.Add((Protect-Text -Text $z -MaxLaenge 200 -MaskiereGuid))
            }
        }

        $e.daten.dienste = $dienstDaten
        $e.daten.svchost_gruppen = $gruppen
        $e.daten.ereignisse = $ereignisse.ToArray()
        $e.daten.ereignisse_fehler = $ereignisFehler
        $e.daten.netsh = [ordered]@{ status = $np.status; exitcode = $np.exitcode; ausgabe = $netshZeilen.ToArray() }

        # Bewertung
        $konflikt = $false
        foreach ($name in $dienste) {
            $d = $dienstDaten[$name]
            $e.ist_gemessen.Add("${name}: State=$($d.state), StartMode=$($d.startmode), Get-Service=$($d.get_service_status), ExitCode=$($d.exitcode)/$($d.servicespecificexitcode), ImagePath-Gruppe=$($d.svchost_gruppe) [$($d.imagepath_typ)], Mitglied in: $(if ($d.mitglied_in.Count) { $d.mitglied_in -join ', ' } else { 'keiner der geprueften Gruppen' })")
            foreach ($f in $d.fehler) { $e.befunde.Add("${name}: $f") }
            if ($d.svchost_gruppe -and $d.gruppe_fuehrt_dienst -eq $false) {
                $konflikt = $true
                $e.befunde.Add("CONFLICT ${name}: ImagePath verweist auf Gruppe '$($d.svchost_gruppe)', diese fuehrt den Dienst nicht als Mitglied.")
            }
            if ($d.state) {
                Add-Test -Ergebnis $e -Name "dienst_laeuft_$name" -Wert $(if ($d.state -eq 'Running') { 'PASS' } else { 'FAIL' }) -Detail "State=$($d.state), StartMode=$($d.startmode)"
            } else {
                Add-Test -Ergebnis $e -Name "dienst_laeuft_$name" -Wert 'NOT_RUN' -Detail 'Status nicht ermittelbar'
            }
            if ($d.svchost_gruppe) {
                Add-Test -Ergebnis $e -Name "gruppe_konsistent_$name" -Wert $(if ($d.gruppe_fuehrt_dienst) { 'PASS' } else { 'FAIL' }) -Detail "Gruppe $($d.svchost_gruppe)"
            }
        }
        foreach ($g in $gruppen.Keys) {
            $gi = $gruppen[$g]
            if (-not $gi.vorhanden) { $e.befunde.Add("svchost-Gruppe '$g' ist unter HKLM\$svchostPfad nicht vorhanden.") }
            elseif (-not $gi.typ_ok) { $e.befunde.Add("svchost-Gruppe '$g' hat Typ $($gi.typ), erwartet MultiString.") }
        }
        $netshOk = ($np.status -eq 'EXITED' -and $np.exitcode -eq 0)
        Add-Test -Ergebnis $e -Name 'netsh_wlan_show_interfaces' -Wert $(if ($np.status -eq 'START_FEHLER') { 'NOT_RUN' } elseif ($netshOk) { 'PASS' } else { 'FAIL' }) -Detail "status=$($np.status), exitcode=$($np.exitcode)"
        if ($ereignisFehler) { $e.befunde.Add("Ereignisabfrage fehlgeschlagen: $ereignisFehler") }
        $e.befunde.Add("SCM-Ereignisse (7 Tage, gefiltert auf die drei Dienste): $($ereignisse.Count) Treffer (hoechstens 30).")

        # Geplante Aenderung nur als Text
        $w = $dienstDaten['WinHttpAutoProxySvc']
        $httpFuehrt = (@($gruppen['LocalServiceHttp'].mitglieder | Where-Object { $_ -ieq 'WinHttpAutoProxySvc' }).Count -gt 0)
        if ($w.svchost_gruppe -and $w.gruppe_fuehrt_dienst) {
            $plan = "Keine Aenderung abgeleitet: Die Gruppe '$($w.svchost_gruppe)' im ImagePath fuehrt WinHttpAutoProxySvc als Mitglied. Die Annahme aus dem Auftrag ist durch diesen Befund nicht gedeckt."
        } elseif ($w.svchost_gruppe -and $httpFuehrt -and $w.svchost_gruppe -ine 'LocalServiceHttp') {
            $plan = "Geplante Aenderung (nicht Teil dieses Skripts): ImagePath von WinHttpAutoProxySvc nur im Gruppenteil von '-k $($w.svchost_gruppe)' auf '-k LocalServiceHttp' aendern; restlicher Rohwert und Werttyp $($w.imagepath_typ) bleiben. Ablauf: Sicherung des Dienstschluessels nach audit, DryRun, Aenderung, Readback, Funktionstest (Dienststatus, netsh wlan show interfaces). Kein automatischer Neustart."
        } elseif ($w.svchost_gruppe) {
            $plan = "Keine Aenderung ableitbar: LocalServiceHttp $(if ($gruppen['LocalServiceHttp'].vorhanden) { 'fuehrt WinHttpAutoProxySvc nicht als Mitglied' } else { 'ist nicht vorhanden' }). Ursache gesondert klaeren."
        } else {
            $plan = 'Keine Aenderung ableitbar: Gruppe im ImagePath nicht ermittelbar.'
        }
        $e.daten.geplante_aenderung_text = $plan
        $e.befunde.Add($plan)

        $nichtLaufend = @($dienste | Where-Object { $dienstDaten[$_].state -and $dienstDaten[$_].state -ne 'Running' })
        $e.status = if ($konflikt) { 'CONFLICT' } else { 'AUDIT_DONE' }
        $schritte = [System.Collections.Generic.List[string]]::new()
        if ($konflikt) { $schritte.Add('Gruppenzuordnung gemaess geplanter Aenderung in einem eigenen Auftrag mit Sicherung, DryRun, Readback und Funktionstest umsetzen; kein automatischer Neustart.') }
        if ($nichtLaufend.Count) { $schritte.Add("Nicht laufende Dienste ($($nichtLaufend -join ', ')): StartMode, ExitCodes und SCM-Ereignisse oben auswerten; Start nur manuell nach Freigabe.") }
        if (-not $schritte.Count) { $schritte.Add('Keine Aenderung aus A1 ableitbar; Befunde an Thomas berichten.') }
        $e.naechster_schritt = $schritte -join ' '

        # Markdown-Details
        $e._md.Add('| Dienst | State | StartMode | ExitCode | ImagePath (Rohwert) | Typ | Gruppe | Mitglied in | ServiceDll |')
        $e._md.Add('|---|---|---|---|---|---|---|---|---|')
        foreach ($name in $dienste) {
            $d = $dienstDaten[$name]
            $e._md.Add("| $name | $(Format-MdZelle $d.state) | $(Format-MdZelle $d.startmode) | $(Format-MdZelle "$($d.exitcode)/$($d.servicespecificexitcode)") | $(Format-MdZelle $d.imagepath_roh) | $(Format-MdZelle $d.imagepath_typ) | $(Format-MdZelle $d.svchost_gruppe) | $(Format-MdZelle ($d.mitglied_in -join ', ')) | $(Format-MdZelle "$($d.servicedll_roh) [$($d.servicedll_typ)]") |")
        }
        $e._md.Add('')
        foreach ($name in $dienste) {
            $d = $dienstDaten[$name]
            $e._md.Add("- ${name}: " + (($d.registry.Keys | ForEach-Object { "$_=$($d.registry[$_])" }) -join '; ') + "; abhaengig von: $($d.services_depended_on -join ', '); abhaengige Dienste: $($d.dependent_services -join ', ')")
        }
        $e._md.Add('')
        $e._md.Add('| svchost-Gruppe | vorhanden | Typ (erwartet MultiString) | Mitglieder | Unterschluessel |')
        $e._md.Add('|---|---|---|---|---|')
        foreach ($g in $gruppen.Keys) {
            $gi = $gruppen[$g]
            $e._md.Add("| $g | $($gi.vorhanden) | $(Format-MdZelle $gi.typ) | $(Format-MdZelle ($gi.mitglieder -join ', ')) | $($gi.unterschluessel_vorhanden) $(if ($gi.unterschluessel_wertnamen.Count) { '(' + ($gi.unterschluessel_wertnamen -join ', ') + ')' }) |")
        }
        $e._md.Add('')
        $e._md.Add("SCM-Ereignisse (letzte 7 Tage, hoechstens 30): $($ereignisse.Count)")
        foreach ($ev in $ereignisse) { $e._md.Add("- $($ev.zeit) ID $($ev.id) [$($ev.dienst)]: $(Format-MdZelle $ev.meldung)") }
        $e._md.Add('')
        $e._md.Add("netsh wlan show interfaces: status=$($np.status), exitcode=$($np.exitcode)")
        $e._md.Add('```text')
        foreach ($z in $netshZeilen) { $e._md.Add($z) }
        $e._md.Add('```')
    } catch {
        $e.status = 'FAIL'
        $e.fehler = Get-FehlerText $_
        $e.naechster_schritt = 'Fehler beheben und A1 erneut ausfuehren.'
    }
    return $e
}

# ===========================================================================
# A2: SSH-Alias carpuncle-laptop
# ===========================================================================

function Invoke-A2Schreiben {
    <# Ersetzt genau den Wert einer HostName-Zeile. Byte-Sicherung neben der Datei, Kodierung (BOM) und
       Zeilenenden bleiben erhalten. Readback: Datei byte- und zeilenweise, danach 'ssh -F ... -G'.
       Bei Schreib- oder Readback-Fehler Wiederherstellung aus der Sicherung, sofern die Datei vom Stand
       vor dem Schreiben abweicht. 'geschrieben' bedeutet: Schreibversuch auf die Zieldatei erfolgt. #>
    param(
        [string]$Datei, [int]$ZeileNr, [string]$AltWert, [string]$NeuWert,
        [string]$SshExe, [string]$Config, [string]$Alias, [string]$Zeitstempel
    )
    $r = [ordered]@{ ok = $false; geschrieben = $false; sicherung = $null; readback = 'NOT_RUN'; wiederhergestellt = $null; meldungen = [System.Collections.Generic.List[string]]::new() }

    $inhalt = Read-TextDatei -Pfad $Datei
    if ($inhalt.fehler -or -not $inhalt.roundtrip_ok) {
        $r.meldungen.Add("Kodierung ($($inhalt.kodierung_name)) nicht verlustfrei lesbar; nichts geschrieben.")
        return $r
    }
    if ($inhalt.text -match '\r(?!\n)') {
        $r.meldungen.Add('Datei enthaelt einzelne CR-Zeichen (gemischte Zeilenenden); nichts geschrieben.')
        return $r
    }
    $zeilen = Split-ZeilenMitEnde -Text $inhalt.text
    $idx = $ZeileNr - 1
    if ($idx -lt 0 -or $idx -ge $zeilen.Count) {
        $r.meldungen.Add("Zeile $ZeileNr nicht vorhanden; nichts geschrieben.")
        return $r
    }
    $m = [regex]::Match($zeilen[$idx], '^(?<koerper>.*?)(?<ende>\r?\n)?$', [System.Text.RegularExpressions.RegexOptions]::Singleline)
    $koerper = $m.Groups['koerper'].Value
    $ende = $m.Groups['ende'].Value
    # Wert = erstes Argument (in Anfuehrungszeichen oder ohne Leerzeichen); Rest der Zeile (Leerzeichen,
    # Kommentar) bleibt in 'nach' unveraendert erhalten. Schluesselwort-Schreibweise und Trenner bleiben in 'vor'.
    $hm = [regex]::Match($koerper, '^(?<vor>\s*HostName(?:\s*=\s*|\s+))(?<wert>"[^"]*"|[^\s"#]\S*)(?<nach>.*)$', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
    if (-not $hm.Success -or $hm.Groups['wert'].Value -cne $AltWert) {
        $r.meldungen.Add("Zeile $ZeileNr entspricht nicht dem erwarteten HostName-Eintrag; nichts geschrieben.")
        return $r
    }
    $wertNeu = if ($hm.Groups['wert'].Value.StartsWith('"')) { '"' + $NeuWert + '"' } else { $NeuWert }
    $zeileNeu = $hm.Groups['vor'].Value + $wertNeu + $hm.Groups['nach'].Value + $ende
    $neueZeilen = [string[]]$zeilen.Clone()
    $neueZeilen[$idx] = $zeileNeu
    $neuText = -join $neueZeilen
    $kb = $inhalt.kodierung.GetBytes($neuText)
    $neuBytes = [byte[]]::new($inhalt.bom_laenge + $kb.Length)
    [System.Array]::Copy($inhalt.bytes, 0, $neuBytes, 0, $inhalt.bom_laenge)
    [System.Array]::Copy($kb, 0, $neuBytes, $inhalt.bom_laenge, $kb.Length)
    $hashAlt = Get-Sha256Hex $inhalt.bytes

    # Byte-Sicherung neben der Datei (bleibt im .ssh-Ordner)
    $bak = "$Datei.bak-a2-$Zeitstempel"
    if (Test-Path -LiteralPath $bak) {
        $r.meldungen.Add('Sicherungsdatei existiert bereits; nichts geschrieben.')
        return $r
    }
    try {
        [System.IO.File]::WriteAllBytes($bak, $inhalt.bytes)
        if ((Get-Sha256Hex ([System.IO.File]::ReadAllBytes($bak))) -ne $hashAlt) {
            $r.meldungen.Add("Sicherung ist nicht byte-identisch ($(Protect-Text $bak)); Zieldatei nicht geschrieben.")
            return $r
        }
        $r.sicherung = $bak
        $r.meldungen.Add("Sicherung angelegt: $(Protect-Text $bak) (SHA-256 identisch).")

        # Datei seit dem Lesen unveraendert?
        if ((Get-Sha256Hex ([System.IO.File]::ReadAllBytes($Datei))) -ne $hashAlt) {
            $r.meldungen.Add('Datei wurde seit dem Lesen veraendert; nichts geschrieben.')
            return $r
        }
    } catch {
        $r.meldungen.Add("Sicherung oder Vorpruefung fehlgeschlagen: $(Get-FehlerText $_ 200). Zieldatei nicht geschrieben$(if (Test-Path -LiteralPath $bak) { "; Sicherungsdatei vorhanden: $(Protect-Text $bak)" }).")
        return $r
    }

    # Schreiben und Readback in einem gemeinsamen try: jede Ausnahme nach dem Anlegen der Sicherung
    # fuehrt in die Wiederherstellung (readback=FAIL).
    $readbackOk = $false
    try {
        # Ab hier kann die Zieldatei veraendert sein (WriteAllBytes kuerzt die Datei beim Oeffnen)
        $r.geschrieben = $true
        [System.IO.File]::WriteAllBytes($Datei, $neuBytes)
        $r.meldungen.Add("Geschrieben: Zeile $ZeileNr, Kodierung $($inhalt.kodierung_name), Zeilenende $(if ($ende -eq "`r`n") { 'CRLF' } elseif ($ende -eq "`n") { 'LF' } else { 'ohne (letzte Zeile)' }).")

        $rb = Read-TextDatei -Pfad $Datei
        $okBytes = ((Get-Sha256Hex $rb.bytes) -eq (Get-Sha256Hex $neuBytes))
        $rbZeilen = Split-ZeilenMitEnde -Text $rb.text
        $okZeilen = ($rbZeilen.Count -eq $zeilen.Count)
        if ($okZeilen) {
            for ($i = 0; $i -lt $zeilen.Count; $i++) {
                $soll = if ($i -eq $idx) { $zeileNeu } else { $zeilen[$i] }
                if ($rbZeilen[$i] -cne $soll) { $okZeilen = $false; break }
            }
        }
        $g = Get-SshEffektiv -SshExe $SshExe -Alias $Alias -Config $Config
        $okSsh = ($g.ok -and ($g.hostname -ieq $NeuWert))
        $r.meldungen.Add("Readback Datei: bytes=$okBytes, zeilen=$okZeilen; ssh -G hostname=$($g.hostname) (erwartet $NeuWert) -> $okSsh")
        $readbackOk = ($okBytes -and $okZeilen -and $okSsh)
    } catch {
        $r.meldungen.Add("Schreib- oder Readback-Fehler: $(Get-FehlerText $_ 300)")
        $readbackOk = $false
    }

    if ($readbackOk) {
        $r.readback = 'PASS'
        $r.ok = $true
        return $r
    }

    # Wiederherstellung aus der Sicherung (nur wenn die Datei vom Stand vor dem Schreiben abweicht)
    $r.readback = 'FAIL'
    $hashJetzt = $null
    try { $hashJetzt = Get-Sha256Hex ([System.IO.File]::ReadAllBytes($Datei)) }
    catch { $r.meldungen.Add("Datei nach dem Fehler nicht lesbar: $(Get-FehlerText $_ 200)") }
    if ($hashJetzt -and $hashJetzt -eq $hashAlt) {
        $r.wiederhergestellt = $true
        $r.meldungen.Add('Datei ist byte-identisch mit dem Stand vor dem Schreiben; Wiederherstellung nicht noetig.')
        return $r
    }
    try {
        $sich = [System.IO.File]::ReadAllBytes($bak)
        [System.IO.File]::WriteAllBytes($Datei, $sich)
        $r.wiederhergestellt = ((Get-Sha256Hex ([System.IO.File]::ReadAllBytes($Datei))) -eq $hashAlt)
        $r.meldungen.Add("Wiederherstellung aus Sicherung: $(if ($r.wiederhergestellt) { 'byte-identisch' } else { 'NICHT identisch - manuell pruefen' }).")
    } catch {
        $r.wiederhergestellt = $false
        $r.meldungen.Add("Wiederherstellung fehlgeschlagen: $(Get-FehlerText $_ 300)")
    }
    return $r
}

function Invoke-A2 {
    $alias = $script:K.LaptopAlias
    $neu = $script:K.LaptopNeuerHostName
    $cfg = $script:K.SshConfig
    $sshOrdner = Join-Path $script:K.ProjektStamm '.ssh'
    $e = New-Ergebnis -Id 'A2' -Titel "SSH-Alias $alias (HostName)" `
        -IstLautAuftrag 'Laut Anhang zeigt carpuncle-laptop auf 192.168.1.74, Benutzer carpu, Port 22. Der TCP-Test zu 192.168.178.101:22 war negativ.'
    $e.daten.modus = if ($script:K.ApplyA2) { 'apply' } else { 'dry_run' }
    $e.daten.aenderung = 'keine'
    $e.daten.readback = 'NOT_RUN'
    $e.daten.ssh_config = Protect-Text $cfg
    try {
        if (-not ($script:RNamingListe -contains $alias)) {
            $e.befunde.Add("Hinweis: '$alias' steht nicht in der Namensliste R-NAMING (Stand 31.10.2026).")
        }
        $ssh = Get-SshInfo
        $e.daten.ssh_exe = [ordered]@{ pfad = (Protect-Text $ssh.pfad); version = $ssh.version; fehler = $ssh.fehler }
        if (-not $ssh.pfad) {
            $e.status = 'BLOCKED'
            $e.befunde.Add('ssh.exe nicht gefunden; A2 nicht pruefbar.')
            Add-Test -Ergebnis $e -Name 'alias_readback' -Wert 'NOT_RUN' -Detail 'ssh fehlt'
            $e.naechster_schritt = 'OpenSSH-Client bereitstellen und A2 erneut ausfuehren.'
            return $e
        }
        $e.ist_gemessen.Add("ssh: $(Protect-Text $ssh.pfad), Version: $($ssh.version)")
        if (-not (Test-Path -LiteralPath $cfg -PathType Leaf)) {
            $namen = @()
            if (Test-Path -LiteralPath $sshOrdner -PathType Container) { $namen = @(Get-ChildItem -LiteralPath $sshOrdner -Force -Name) }
            $e.daten.ssh_ordner_dateinamen = $namen
            $e.status = 'BLOCKED'
            $e.befunde.Add("Projekt-SSH-Config fehlt: $(Protect-Text $cfg). Dateinamen im .ssh-Ordner: $(if ($namen.Count) { $namen -join ', ' } else { '(keine oder Ordner fehlt)' })")
            Add-Test -Ergebnis $e -Name 'alias_readback' -Wert 'NOT_RUN' -Detail 'Config fehlt'
            $e.naechster_schritt = 'Pfad der tatsaechlich verwendeten SSH-Config klaeren und mit -SshConfig angeben.'
            return $e
        }

        # Wirksame Konfiguration: Projekt-Config (-F) und Benutzer-Standardconfig
        $gF = Get-SshEffektiv -SshExe $ssh.pfad -Alias $alias -Config $cfg
        $gU = Get-SshEffektiv -SshExe $ssh.pfad -Alias $alias
        $e.daten.effektiv_projekt_config = $gF
        $e.daten.effektiv_standard_config = $gU
        $e.ist_gemessen.Add("ssh -F <Projekt-Config> -G ${alias}: hostname=$($gF.hostname), user=$($gF.user), port=$($gF.port), proxyjump=$($gF.proxyjump), identityfile=$($gF.identityfile_anzahl) (ok=$($gF.ok))")
        $e.ist_gemessen.Add("ssh -G $alias (Standardconfig): hostname=$($gU.hostname), user=$($gU.user), port=$($gU.port), proxyjump=$($gU.proxyjump), identityfile=$($gU.identityfile_anzahl) (ok=$($gU.ok))")
        $unterschiede = @()
        foreach ($f in @('hostname', 'user', 'port', 'proxyjump', 'identityfile_anzahl')) {
            if ("$($gF.$f)" -ne "$($gU.$f)") { $unterschiede += "${f}: Projekt=$($gF.$f) / Standard=$($gU.$f)" }
        }
        $e.daten.unterschiede_projekt_standard = $unterschiede
        if ($unterschiede.Count) {
            $e.befunde.Add("Projekt-Config und Benutzer-Standardconfig liefern unterschiedliche Werte: $($unterschiede -join '; '). Gilt nur bei Aufruf mit -F <Projekt-Config>.")
        }
        if (-not $gF.ok) { $e.befunde.Add("ssh -F ... -G fehlgeschlagen: status=$($gF.prozess_status), exitcode=$($gF.exitcode), stderr=$($gF.stderr)") }

        # Definitionsort
        $fund = Find-SshHostBlock -Config $cfg -Alias $alias
        $e.daten.definition = [ordered]@{
            gelesene_dateien  = @($fund.dateien | ForEach-Object { Protect-Text $_ })
            exakte_bloecke    = @($fund.exakt | ForEach-Object { "$(Protect-Text $_.datei):$($_.host_zeile_nr)" })
            wildcard_bloecke  = @($fund.wildcard | ForEach-Object { "$(Protect-Text $_.datei):$($_.host_zeile_nr)" })
            include_zeilen    = $fund.include_zeilen
            parser_hinweise   = $fund.fehler
        }
        foreach ($h in $fund.fehler) { $e.befunde.Add("Parser: $h") }
        if ($fund.wildcard.Count) {
            $e.befunde.Add("Wildcard-Treffer (werden nicht geaendert): $(@($fund.wildcard | ForEach-Object { "$(Protect-Text $_.datei):$($_.host_zeile_nr) '$($_.host_zeile)'" }) -join '; ')")
        }

        # TCP getrennt fuer aktuellen und neuen Host (beeinflusst den A2-Status nicht)
        $port = 22
        if ($gF.port -and ($gF.port -as [int])) { $port = [int]$gF.port }
        $tcpAlt = $null
        if ($gF.hostname) { $tcpAlt = Test-TcpPort -Ziel $gF.hostname -Port $port -TimeoutMs $script:K.TcpTimeoutMs }
        $tcpNeu = $null
        if ($neu) { $tcpNeu = Test-TcpPort -Ziel $neu -Port $port -TimeoutMs $script:K.TcpTimeoutMs }
        $e.daten.tcp = [ordered]@{ aktueller_host = $tcpAlt; neuer_host = $tcpNeu; hinweis = 'TCP-Ergebnis beeinflusst den A2-Status nicht.' }
        if ($tcpAlt) {
            Add-Test -Ergebnis $e -Name 'tcp_aktueller_host' -Wert $(if ($tcpAlt.ergebnis -eq 'OFFEN') { 'PASS' } else { 'FAIL' }) -Detail "$($tcpAlt.ziel):$port -> $($tcpAlt.ergebnis) $($tcpAlt.detail)"
        } else {
            Add-Test -Ergebnis $e -Name 'tcp_aktueller_host' -Wert 'NOT_RUN' -Detail 'kein hostname aus ssh -G'
        }
        if ($tcpNeu) {
            Add-Test -Ergebnis $e -Name 'tcp_neuer_host' -Wert $(if ($tcpNeu.ergebnis -eq 'OFFEN') { 'PASS' } else { 'FAIL' }) -Detail "${neu}:$port -> $($tcpNeu.ergebnis) $($tcpNeu.detail)"
        } else {
            Add-Test -Ergebnis $e -Name 'tcp_neuer_host' -Wert 'NOT_RUN' -Detail 'kein -LaptopNeuerHostName angegeben (Adresse ungeklaert)'
        }
        if ($gF.proxyjump) { $e.befunde.Add("ProxyJump ist gesetzt ($($gF.proxyjump)); direkter TCP-Test ist fuer den Alias nur eingeschraenkt aussagekraeftig.") }

        # Vorbedingungen fuer den Ersatz
        $gruende = [System.Collections.Generic.List[string]]::new()
        $blk = $null
        $kandidat = $null
        if (-not $gF.ok) { $gruende.Add('ssh -G mit Projekt-Config fehlgeschlagen') }
        if ($fund.exakt.Count -eq 0) {
            $gruende.Add('kein Host-Block mit exaktem Alias-Token gefunden')
        } elseif ($fund.exakt.Count -gt 1) {
            # Mehrdeutigkeit bleibt als Grund erhalten; Status laut Vorgabe BLOCKED
            $gruende.Add("mehrere Host-Bloecke mit exaktem Alias-Token ($($fund.exakt.Count))")
        } else {
            $blk = $fund.exakt[0]
            if ($blk.hostname_zeilen.Count -ne 1) { $gruende.Add("Host-Block enthaelt $($blk.hostname_zeilen.Count) HostName-Zeilen (erwartet genau 1)") }
            if ($blk.hostname_zeilen.Count -eq 1) { $kandidat = $blk.hostname_zeilen[0] }
        }
        if (-not $neu) {
            $e.befunde.Add('Kein neuer HostName angegeben; die Laptop-Adresse ist ungeklaert. Es wird nichts ersetzt.')
            if ($script:K.ApplyA2) { $gruende.Add('-ApplyA2 ohne -LaptopNeuerHostName') }
        }
        $altWert = $null
        if ($kandidat) {
            # Zieldatei ist die Datei der HostName-Zeile (kann eine Include-Datei sein)
            $zielDatei = $kandidat.datei
            $altWert = $kandidat.wert
            if (-not (Test-PfadUnterhalb -Pfad $zielDatei -Basis $sshOrdner)) {
                $gruende.Add('Definitionsdatei liegt nicht im Projekt-.ssh-Ordner')
            } else {
                foreach ($lb in (Get-LinkBefund -Pfad $zielDatei -Basis $sshOrdner)) { $gruende.Add("Definitionsdatei oder .ssh-Ordner ist ein Link bzw. Reparse-Punkt: $lb") }
            }
            if ($zielDatei -ine $blk.datei) {
                $e.befunde.Add("HostName-Zeile stammt aus einer eingebundenen Datei: $(Protect-Text $zielDatei):$($kandidat.zeile_nr)")
                $anz = 0
                if ($fund.include_anzahl.ContainsKey($zielDatei)) { $anz = $fund.include_anzahl[$zielDatei] }
                if ($anz -gt 1) { $gruende.Add("eingebundene Datei wird $anz-mal eingebunden; Ersatz wuerde weitere Bloecke betreffen") }
            }
            if ($kandidat.argumente -ne 1) { $gruende.Add("HostName-Zeile hat $($kandidat.argumente) Argumente (erwartet genau 1)") }
            if ($altWert -match '%') { $gruende.Add('HostName enthaelt %-Platzhalter') }
            elseif ($gF.hostname -and ($gF.hostname -ine $altWert)) {
                $gruende.Add("ssh -G liefert hostname '$($gF.hostname)', die Zeile enthaelt '$altWert' (Zeile ist nicht die wirksame Quelle)")
            }
            $e.daten.diff = "$(Protect-Text $zielDatei):$($kandidat.zeile_nr) HostName $altWert -> $(if ($neu) { $neu } else { '(nicht angegeben)' })"
        } else {
            $e.daten.diff = 'nicht ermittelbar'
        }
        $e.daten.vorbedingungen_offen = $gruende.ToArray()

        if ($gruende.Count -gt 0) {
            $e.status = 'BLOCKED'
            $e.befunde.Add("Ersatz nicht moeglich: $($gruende -join '; '). Nichts geschrieben.")
            Add-Test -Ergebnis $e -Name 'alias_readback' -Wert 'NOT_RUN' -Detail 'Vorbedingungen nicht erfuellt'
            $e.naechster_schritt = 'Definition des Alias in der Projekt-Config bereinigen bzw. klaeren (genau ein Host-Block mit genau einer HostName-Zeile), dann A2 erneut ausfuehren.'
        } elseif ($altWert -ieq $neu) {
            $e.status = 'AUDIT_DONE'
            $e.daten.readback = if ($gF.hostname -ieq $neu) { 'PASS' } else { 'FAIL' }
            Add-Test -Ergebnis $e -Name 'alias_readback' -Wert $e.daten.readback -Detail "Wert bereits gesetzt; ssh -G hostname=$($gF.hostname)"
            $e.befunde.Add('HostName entspricht bereits dem neuen Wert; nichts geschrieben.')
            $e.naechster_schritt = 'Keine Alias-Aenderung noetig. Erreichbarkeit des Laptops getrennt klaeren (siehe TCP-Tests).'
        } elseif (-not $script:K.ApplyA2) {
            $e.status = 'AUDIT_DONE'
            Add-Test -Ergebnis $e -Name 'alias_readback' -Wert 'NOT_RUN' -Detail 'dry_run'
            $e.befunde.Add("dry_run: geplanter Ersatz $($e.daten.diff). Nichts geschrieben.")
            $e.naechster_schritt = 'Diff pruefen; bei Freigabe mit -ApplyA2 erneut ausfuehren (Sicherung, Ersatz, Readback in einem Lauf).'
        } else {
            $res = Invoke-A2Schreiben -Datei $kandidat.datei -ZeileNr $kandidat.zeile_nr -AltWert $kandidat.wert_roh -NeuWert $neu `
                -SshExe $ssh.pfad -Config $cfg -Alias $alias -Zeitstempel $script:K.Zeitstempel
            $e.daten.schreiben = [ordered]@{
                sicherung         = if ($res.sicherung) { Protect-Text $res.sicherung } else { $null }
                readback          = $res.readback
                wiederhergestellt = $res.wiederhergestellt
                meldungen         = $res.meldungen.ToArray()
            }
            foreach ($mm in $res.meldungen) { $e.befunde.Add($mm) }
            $e.daten.readback = $res.readback
            if ($res.ok) {
                $e.status = 'CHANGED'
                $e.daten.aenderung = $e.daten.diff
                $script:K.AenderungAngewendet = $true
                Add-Test -Ergebnis $e -Name 'alias_readback' -Wert 'PASS' -Detail "ssh -G hostname=$neu"
                $e.naechster_schritt = 'Erreichbarkeit des Laptops getrennt klaeren (TCP-Test neuer Host). Sicherung bleibt neben der Datei.'
            } elseif ($res.geschrieben) {
                $e.status = 'FAIL'
                Add-Test -Ergebnis $e -Name 'alias_readback' -Wert 'FAIL' -Detail 'Schreiben oder Readback fehlgeschlagen, Wiederherstellung siehe Befunde'
                if ($res.wiederhergestellt -eq $true) {
                    $e.naechster_schritt = 'Schreib- bzw. Readback-Fehler untersuchen; die Datei entspricht byte-genau dem Stand vor dem Lauf (siehe Befunde).'
                } else {
                    # Datei veraendert oder in unbekanntem Zustand: als angewendete Aenderung ausweisen
                    $script:K.AenderungAngewendet = $true
                    $e.daten.aenderung = 'Datei veraendert oder Zustand unbekannt; Wiederherstellung fehlgeschlagen'
                    $e.befunde.Add("Datei veraendert oder Zustand unbekannt, Wiederherstellung fehlgeschlagen. Sicherung: $(if ($res.sicherung) { Protect-Text $res.sicherung } else { '(keine)' })")
                    $e.naechster_schritt = 'Sofort manuell pruefen: Datei aus der genannten Sicherung zurueckholen und mit ssh -F <Projekt-Config> -G kontrollieren.'
                }
            } else {
                $e.status = 'BLOCKED'
                Add-Test -Ergebnis $e -Name 'alias_readback' -Wert 'NOT_RUN' -Detail 'nicht geschrieben'
                $e.naechster_schritt = 'Ursache laut Befund beheben und A2 erneut ausfuehren.'
            }
        }

        # Markdown-Details
        $e._md.Add('| Quelle | hostname | user | port | proxyjump | identityfile (Anzahl) | ok |')
        $e._md.Add('|---|---|---|---|---|---|---|')
        foreach ($g in @($gF, $gU)) {
            $e._md.Add("| $(Format-MdZelle (Protect-Text $g.config)) | $(Format-MdZelle $g.hostname) | $(Format-MdZelle $g.user) | $(Format-MdZelle $g.port) | $(Format-MdZelle $g.proxyjump) | $($g.identityfile_anzahl) | $($g.ok) |")
        }
        $e._md.Add('')
        $e._md.Add('Definitionsort (nur Host/HostName/User/Port/ProxyJump; IdentityFile nur als Anzahl):')
        $e._md.Add('```text')
        foreach ($b in @($fund.exakt) + @($fund.wildcard)) {
            foreach ($z in (Format-SshBlockZeilen -Block $b)) { $e._md.Add($z) }
        }
        foreach ($z in $fund.include_zeilen) { $e._md.Add("Include: $z") }
        $e._md.Add('```')
        $e._md.Add("Diff: $(Format-MdZelle $e.daten.diff)")
        $e._md.Add('')
        $e._md.Add("TCP aktueller Host: $(if ($tcpAlt) { "$($tcpAlt.ziel):$port -> $($tcpAlt.ergebnis) ($($tcpAlt.dauer_ms) ms) $($tcpAlt.detail)" } else { 'NOT_RUN' })")
        $e._md.Add("TCP neuer Host: ${neu}:$port -> $($tcpNeu.ergebnis) ($($tcpNeu.dauer_ms) ms) $($tcpNeu.detail)")
    } catch {
        $e.status = 'FAIL'
        $e.fehler = Get-FehlerText $_
        $e.naechster_schritt = 'Fehler beheben und A2 erneut ausfuehren.'
    }
    return $e
}

# ===========================================================================
# A3: Inventar der lokalen Richtlinienzweige
# ===========================================================================

function Invoke-A3 {
    $e = New-Ergebnis -Id 'A3' -Titel 'Inventar lokaler Richtlinienzweige (HKLM/HKCU)' `
        -IstLautAuftrag 'Der Auftrag nennt einzelne lokale Richtlinienwerte und leere Schluessel; ein vollstaendiges Inventar liegt nicht vor.'
    try {
        $wurzeln = @(
            [ordered]@{ hive = 'HKLM'; pfad = 'SOFTWARE\Policies' },
            [ordered]@{ hive = 'HKLM'; pfad = 'SOFTWARE\WOW6432Node\Policies' },
            [ordered]@{ hive = 'HKLM'; pfad = 'SOFTWARE\Microsoft\Windows\CurrentVersion\Policies' },
            [ordered]@{ hive = 'HKCU'; pfad = 'SOFTWARE\Policies' },
            [ordered]@{ hive = 'HKCU'; pfad = 'SOFTWARE\Microsoft\Windows\CurrentVersion\Policies' }
        )
        $maxSchluessel = 20000
        $csv = [System.Collections.Generic.List[object]]::new()
        $leereSchluessel = [System.Collections.Generic.List[string]]::new()
        $werteListe = [System.Collections.Generic.List[object]]::new()
        $fehlerListe = [System.Collections.Generic.List[string]]::new()
        $wurzelInfo = [System.Collections.Generic.List[object]]::new()
        $sumSchluessel = 0; $sumWerte = 0
        $abgebrochen = $false

        $neueZeile = {
            param($Hive, $Pfad, $Art, $Name, $Typ, $Daten, $AnzW, $AnzU, $Leer, $Fehler)
            [pscustomobject][ordered]@{
                Hive = $Hive; Pfad = $Pfad; Art = $Art; Name = $Name; Typ = $Typ; Daten = $Daten
                AnzahlWerte = $AnzW; AnzahlUnterschluessel = $AnzU; Leer = $Leer; Fehler = $Fehler
            }
        }

        foreach ($w in $wurzeln) {
            $basis = Get-RegBasis -Hive $w.hive
            $stapel = [System.Collections.Generic.Stack[string]]::new()
            $stapel.Push($w.pfad)
            $wS = 0; $wW = 0; $wL = 0
            $vorhanden = $true
            while ($stapel.Count -gt 0) {
                if ($sumSchluessel -ge $maxSchluessel) { $abgebrochen = $true; break }
                $pfad = $stapel.Pop()
                $anzeige = Protect-Text -Text "$($w.hive)\$pfad" -MaskiereGuid
                $k = $null
                try {
                    $k = $basis.OpenSubKey($pfad, $false)
                } catch {
                    $f = Get-FehlerText $_ 200
                    $fehlerListe.Add("${anzeige}: $f")
                    $csv.Add((& $neueZeile $w.hive $anzeige 'Fehler' '' '' '' '' '' '' $f))
                    continue
                }
                if ($null -eq $k) {
                    if ($pfad -eq $w.pfad) { $vorhanden = $false }
                    else { $fehlerListe.Add("${anzeige}: waehrend der Erhebung nicht mehr vorhanden") }
                    continue
                }
                try {
                    $wertNamen = @()
                    $unterNamen = @()
                    try { $wertNamen = @($k.GetValueNames()) } catch { $fehlerListe.Add("${anzeige}: Werte nicht lesbar - $(Get-FehlerText $_ 150)") }
                    try { $unterNamen = @($k.GetSubKeyNames()) } catch { $fehlerListe.Add("${anzeige}: Unterschluessel nicht lesbar - $(Get-FehlerText $_ 150)") }
                    $leer = ($wertNamen.Count -eq 0 -and $unterNamen.Count -eq 0)
                    $sumSchluessel++; $wS++
                    if ($leer) { $wL++; $leereSchluessel.Add($anzeige) }
                    $csv.Add((& $neueZeile $w.hive $anzeige 'Schluessel' '' '' '' $wertNamen.Count $unterNamen.Count $(if ($leer) { 'ja' } else { 'nein' }) ''))
                    foreach ($wn in $wertNamen) {
                        $nameAnzeige = if ($wn -eq '') { '(Standard)' } else { Protect-Text -Text $wn -MaxLaenge 200 -MaskiereGuid }
                        try {
                            $typ = $k.GetValueKind($wn).ToString()
                            $daten = $k.GetValue($wn, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
                            $datenAnzeige = Format-RegDaten -Name $wn -Typ $typ -Daten $daten -MaxLaenge 200
                            $csv.Add((& $neueZeile $w.hive $anzeige 'Wert' $nameAnzeige $typ $datenAnzeige '' '' '' ''))
                            $werteListe.Add([ordered]@{ pfad = $anzeige; name = $nameAnzeige; typ = $typ; daten = $datenAnzeige })
                            $sumWerte++; $wW++
                        } catch {
                            $f = Get-FehlerText $_ 150
                            $fehlerListe.Add("${anzeige} [$nameAnzeige]: $f")
                            $csv.Add((& $neueZeile $w.hive $anzeige 'Fehler' $nameAnzeige '' '' '' '' '' $f))
                        }
                    }
                    for ($i = $unterNamen.Count - 1; $i -ge 0; $i--) { $stapel.Push("$pfad\$($unterNamen[$i])") }
                } finally {
                    $k.Dispose()
                }
            }
            $wurzelInfo.Add([ordered]@{ wurzel = "$($w.hive)\$($w.pfad)"; vorhanden = $vorhanden; schluessel = $wS; werte = $wW; leere_schluessel = $wL })
            if ($abgebrochen) { break }
        }

        # CSV schreiben (nur im Auditordner)
        $csvPfad = Join-Path $script:K.AuditOrdner 'richtlinien.csv'
        if ($csv.Count -gt 0) {
            $csv | Export-Csv -LiteralPath $csvPfad -NoTypeInformation -Encoding utf8NoBOM -Delimiter ';'
        } else {
            [System.IO.File]::WriteAllText($csvPfad, '"Hive";"Pfad";"Art";"Name";"Typ";"Daten";"AnzahlWerte";"AnzahlUnterschluessel";"Leer";"Fehler"' + "`r`n", [System.Text.UTF8Encoding]::new($false))
        }
        $script:K.Dateien.Add($csvPfad)

        # Domaene und MDM-Hinweis
        $teilDomaene = $null
        try { $teilDomaene = Get-Eigenschaft (Get-CimInstance -ClassName Win32_ComputerSystem -ErrorAction Stop) 'PartOfDomain' }
        catch { $fehlerListe.Add("Win32_ComputerSystem: $(Get-FehlerText $_ 150)") }
        $enr = [ordered]@{ vorhanden = $false; unterschluessel = 0; guid_unterschluessel = 0; provider_ids = @() }
        try {
            $ek = Open-RegLesend -Hive HKLM -Pfad 'SOFTWARE\Microsoft\Enrollments'
            if ($null -ne $ek) {
                $enr.vorhanden = $true
                $namen = @($ek.GetSubKeyNames())
                $enr.unterschluessel = $namen.Count
                $guidNamen = @($namen | Where-Object { $_ -match '^\{?[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}\}?$' })
                $enr.guid_unterschluessel = $guidNamen.Count
                $pids = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
                foreach ($gn in $guidNamen) {
                    try {
                        $sk = $ek.OpenSubKey($gn, $false)
                        if ($null -ne $sk) {
                            $pv = Get-RegWert -Schluessel $sk -Name 'ProviderID'
                            if ($pv.vorhanden -and $pv.roh) { $null = $pids.Add((Protect-Text -Text ([string]$pv.roh) -MaxLaenge 80 -MaskiereGuid)) }
                            $sk.Dispose()
                        }
                    } catch { $null = $_ }
                }
                $enr.provider_ids = @($pids)
                $ek.Dispose()
            }
        } catch { $fehlerListe.Add("Enrollments: $(Get-FehlerText $_ 150)") }

        $e.daten.wurzeln = $wurzelInfo.ToArray()
        $e.daten.summe = [ordered]@{ schluessel = $sumSchluessel; werte = $sumWerte; leere_schluessel = $leereSchluessel.Count; zugriffsfehler = $fehlerListe.Count; abgebrochen_bei_max = $abgebrochen }
        $e.daten.leere_schluessel = @($leereSchluessel | Select-Object -First 500)
        $e.daten.werte = @($werteListe | Select-Object -First 200)
        $e.daten.werte_hinweis = 'Vollstaendige Liste in richtlinien.csv (Trennzeichen Semikolon, UTF-8 ohne BOM).'
        $e.daten.fehler = @($fehlerListe | Select-Object -First 200)
        $e.daten.part_of_domain = $teilDomaene
        $e.daten.enrollments = $enr
        $e.daten.csv = Protect-Text $csvPfad

        foreach ($wi in $wurzelInfo) {
            $e.ist_gemessen.Add("$($wi.wurzel): vorhanden=$($wi.vorhanden), Schluessel=$($wi.schluessel), Werte=$($wi.werte), leer=$($wi.leere_schluessel)")
        }
        $e.ist_gemessen.Add("PartOfDomain=$teilDomaene; Enrollments: Unterschluessel=$($enr.unterschluessel), davon GUID-Eintraege=$($enr.guid_unterschluessel), ProviderID=$(if ($enr.provider_ids.Count) { $enr.provider_ids -join ', ' } else { '-' })")
        $e.befunde.Add("Inventar: $sumSchluessel Schluessel, $sumWerte Werte, $($leereSchluessel.Count) leere Schluessel, $($fehlerListe.Count) Zugriffsfehler.")
        if ($abgebrochen) { $e.befunde.Add("Erhebung nach $maxSchluessel Schluesseln begrenzt; Inventar unvollstaendig.") }
        if ($enr.guid_unterschluessel -gt 0) { $e.befunde.Add('MDM-Hinweis: Enrollment-Eintraege vorhanden; Richtlinien koennen auch per MDM gesetzt werden.') }
        $e.befunde.Add('Hinweis: Ein Wert, der dem Windows-Standard entspricht, ist allein kein Beleg dafuer, dass der Eintrag wirkungslos ist. Keine Loeschung.')
        $e.status = 'AUDIT_DONE'
        Add-Test -Ergebnis $e -Name 'inventar_vollstaendig' -Wert $(if ($abgebrochen -or $fehlerListe.Count -gt 0) { 'FAIL' } else { 'PASS' }) -Detail "Zugriffsfehler=$($fehlerListe.Count), begrenzt=$abgebrochen"
        $e.naechster_schritt = 'Inventar mit den Angaben aus dem Auftrag abgleichen; je Eintrag Herkunft (lokale Gruppenrichtlinie, MDM, Software) klaeren. Aenderungen nur in eigenem Auftrag mit Sicherung und DryRun; keine Loeschung.'

        # Markdown-Details
        $e._md.Add('| Wurzel | vorhanden | Schluessel | Werte | leere Schluessel |')
        $e._md.Add('|---|---|---|---|---|')
        foreach ($wi in $wurzelInfo) { $e._md.Add("| $($wi.wurzel) | $($wi.vorhanden) | $($wi.schluessel) | $($wi.werte) | $($wi.leere_schluessel) |") }
        $e._md.Add('')
        $e._md.Add("Leere Schluessel ($($leereSchluessel.Count), hoechstens 100 im Bericht):")
        foreach ($p in ($leereSchluessel | Select-Object -First 100)) { $e._md.Add("- $(Format-MdZelle $p)") }
        $e._md.Add('')
        $e._md.Add("Werte ($sumWerte, hoechstens 200 im Bericht; vollstaendig in richtlinien.csv):")
        $e._md.Add('')
        $e._md.Add('| Schluessel | Name | Typ | Daten |')
        $e._md.Add('|---|---|---|---|')
        foreach ($v in ($werteListe | Select-Object -First 200)) {
            $e._md.Add("| $(Format-MdZelle $v.pfad) | $(Format-MdZelle $v.name) | $(Format-MdZelle $v.typ) | $(Format-MdZelle $v.daten) |")
        }
        if ($fehlerListe.Count) {
            $e._md.Add('')
            $e._md.Add("Zugriffsfehler ($($fehlerListe.Count), hoechstens 50):")
            foreach ($f in ($fehlerListe | Select-Object -First 50)) { $e._md.Add("- $(Format-MdZelle $f)") }
        }
    } catch {
        $e.status = 'FAIL'
        $e.fehler = Get-FehlerText $_
        $e.naechster_schritt = 'Fehler beheben und A3 erneut ausfuehren.'
    }
    return $e
}

# ===========================================================================
# A4: Sync-Konten und Sync-Pfade
# ===========================================================================

function Get-PfadBeziehung {
    <# Beziehung eines Pfads zum Projektstamm: IST_PROJEKTSTAMM, IM_PROJEKTSTAMM, ENTHAELT_PROJEKTSTAMM oder KEINE. #>
    param([string]$Pfad, [string]$Stamm)
    $vgl = [System.StringComparison]::OrdinalIgnoreCase
    $p = $Pfad.TrimEnd('\')
    $s = $Stamm.TrimEnd('\')
    if ([string]::Equals($p, $s, $vgl)) { return 'IST_PROJEKTSTAMM' }
    if ($p.StartsWith($s + '\', $vgl)) { return 'IM_PROJEKTSTAMM' }
    if ($s.StartsWith($p + '\', $vgl)) { return 'ENTHAELT_PROJEKTSTAMM' }
    return 'KEINE'
}

function Invoke-A4 {
    $e = New-Ergebnis -Id 'A4' -Titel 'Sync-Konten, Sync-Pfade und Konflikt mit dem Projektstamm' `
        -IstLautAuftrag 'Laut Auftrag drei Konten; der Sync-Pfad eines Kontos liegt im Lana-Projektstamm. Die Ursache der roten X ist unbekannt.'
    try {
        $stamm = [System.IO.Path]::GetFullPath($script:K.ProjektStamm).TrimEnd('\')
        $sid = [System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value
        $pfade = [ordered]@{}   # normalisierter Pfad (klein) -> Eintrag
        $merkePfad = {
            param([string]$Roh, [string]$Quelle)
            if ([string]::IsNullOrWhiteSpace($Roh)) { return }
            $norm = $Roh
            try { $norm = [System.IO.Path]::GetFullPath([System.Environment]::ExpandEnvironmentVariables($Roh)).TrimEnd('\') } catch { $null = $_ }
            $schluessel = $norm.ToLowerInvariant()
            if (-not $pfade.Contains($schluessel)) {
                $pfade[$schluessel] = [ordered]@{ pfad = $norm; quellen = [System.Collections.Generic.List[string]]::new() }
            }
            $pfade[$schluessel].quellen.Add($Quelle)
        }

        # Sync-Wurzeln (Cloud Files API)
        $wurzeln = [System.Collections.Generic.List[object]]::new()
        $srm = Open-RegLesend -Hive HKLM -Pfad 'SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\SyncRootManager'
        if ($null -ne $srm) {
            foreach ($n in @($srm.GetSubKeyNames())) {
                $teile = $n -split '!'
                $anbieter = $teile[0]
                $sidTeil = if ($teile.Count -ge 2) { $teile[1] } else { '' }
                $kontoTeil = if ($teile.Count -ge 3) { ($teile[2..($teile.Count - 1)] -join '!') } else { '' }
                $kontoArt = ($kontoTeil -split '\|')[0]
                $kontoMaske = if ($kontoArt -match '^(Personal|Business\d*)$') { "$kontoArt|***" } elseif ($kontoTeil) { '***' } else { '' }
                $eintrag = [ordered]@{
                    anbieter = Protect-Text -Text $anbieter -MaskiereGuid -MaxLaenge 80
                    konto = $kontoMaske
                    sid_ist_aktueller_benutzer = ($sidTeil -eq $sid)
                    displayname = $null
                    pfad = $null
                    usersyncroots_anzahl = 0
                }
                $sk = $null
                try {
                    $sk = $srm.OpenSubKey($n, $false)
                    if ($null -ne $sk) {
                        $dn = Get-RegWert -Schluessel $sk -Name 'DisplayNameResource'
                        if ($dn.vorhanden) { $eintrag.displayname = Protect-Text -Text ([string]$dn.roh) -MaxLaenge 150 -MaskiereGuid }
                        $usr = $sk.OpenSubKey('UserSyncRoots', $false)
                        if ($null -ne $usr) {
                            $eintrag.usersyncroots_anzahl = $usr.ValueCount
                            $pw = Get-RegWert -Schluessel $usr -Name $sid
                            if ($pw.vorhanden -and $pw.roh) {
                                $eintrag.pfad = [string]$pw.roh
                                & $merkePfad ([string]$pw.roh) "SyncRootManager $($eintrag.anbieter) $kontoMaske"
                            }
                            $usr.Dispose()
                        }
                    }
                } catch {
                    $e.befunde.Add("SyncRootManager-Eintrag nicht lesbar ($($eintrag.anbieter)): $(Get-FehlerText $_ 150)")
                } finally {
                    if ($null -ne $sk) { $sk.Dispose() }
                }
                $wurzeln.Add($eintrag)
            }
            $srm.Dispose()
        }

        # OneDrive-Konten des aktuellen Benutzers
        $konten = [System.Collections.Generic.List[object]]::new()
        $odBasis = Open-RegLesend -Hive HKCU -Pfad 'Software\Microsoft\OneDrive\Accounts'
        if ($null -ne $odBasis) {
            foreach ($kn in @($odBasis.GetSubKeyNames())) {
                $ak = $odBasis.OpenSubKey($kn, $false)
                if ($null -eq $ak) { continue }
                try {
                    $uf = Get-RegWert -Schluessel $ak -Name 'UserFolder'
                    $bus = Get-RegWert -Schluessel $ak -Name 'Business'
                    $mail = Get-RegWert -Schluessel $ak -Name 'UserEmail'
                    $mount = [System.Collections.Generic.List[string]]::new()
                    $scope = $ak.OpenSubKey('ScopeIdToMountPointPathCache', $false)
                    if ($null -ne $scope) {
                        foreach ($vn in @($scope.GetValueNames())) {
                            $v = $scope.GetValue($vn, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
                            if ($v) { $mount.Add([string]$v) }
                        }
                        $scope.Dispose()
                    }
                    $konto = [ordered]@{
                        konto      = Protect-Text -Text $kn -MaskiereGuid -MaxLaenge 60
                        konto_roh  = $kn
                        business   = if ($bus.vorhanden) { [string]$bus.roh } else { $null }
                        user_email = if ($mail.vorhanden -and $mail.roh) { Protect-Text -Text ([string]$mail.roh) } else { $null }
                        userfolder = if ($uf.vorhanden) { [string]$uf.roh } else { $null }
                        mountpfade = $mount.ToArray()
                    }
                    if ($konto.userfolder) { & $merkePfad $konto.userfolder "OneDrive $($konto.konto) UserFolder" }
                    foreach ($mp in $mount) { & $merkePfad $mp "OneDrive $($konto.konto) ScopeIdToMountPointPathCache" }
                    $konten.Add($konto)
                } finally {
                    $ak.Dispose()
                }
            }
            $odBasis.Dispose()
        }

        # Pfadbewertung gegen den Projektstamm
        $bewertung = [System.Collections.Generic.List[object]]::new()
        $konflikt = $false
        foreach ($schl in $pfade.Keys) {
            $p = $pfade[$schl]
            $existiert = Test-Path -LiteralPath $p.pfad
            $linkZiel = $null
            if ($existiert) {
                try {
                    $it = Get-Item -LiteralPath $p.pfad -Force
                    $lt = Get-Eigenschaft $it 'LinkTarget'
                    if (-not $lt) { $lt = Get-Eigenschaft $it 'Target' }
                    if ($lt) { $linkZiel = [string](@($lt)[0]) }
                } catch { $null = $_ }
            }
            $bez = Get-PfadBeziehung -Pfad $p.pfad -Stamm $stamm
            $bezLink = if ($linkZiel) { Get-PfadBeziehung -Pfad $linkZiel -Stamm $stamm } else { 'KEINE' }
            $istKonflikt = ($bez -ne 'KEINE' -or $bezLink -ne 'KEINE')
            if ($istKonflikt) { $konflikt = $true }
            $bewertung.Add([ordered]@{
                    pfad       = Protect-Text -Text $p.pfad -MaxLaenge 250 -MaskiereGuid
                    quellen    = @($p.quellen)
                    existiert  = $existiert
                    link_ziel  = if ($linkZiel) { Protect-Text -Text $linkZiel -MaxLaenge 250 -MaskiereGuid } else { $null }
                    beziehung  = $bez
                    beziehung_link_ziel = $bezLink
                    konflikt   = $istKonflikt
                })
        }

        # OneDrive-Prozess
        $eigeneSitzung = [System.Diagnostics.Process]::GetCurrentProcess().SessionId
        $odProz = @(Get-Process -Name 'OneDrive' -ErrorAction SilentlyContinue)
        $odEigene = @($odProz | Where-Object { $_.SessionId -eq $eigeneSitzung })

        # SyncDiagnostics.log je Konto
        $logs = [System.Collections.Generic.List[object]]::new()
        foreach ($k in $konten) {
            $logPfad = Join-Path $env:LOCALAPPDATA "Microsoft\OneDrive\logs\$($k.konto_roh)\SyncDiagnostics.log"
            $li = [ordered]@{ konto = $k.konto; vorhanden = $false; groesse_bytes = $null; letzte_aenderung = $null; trefferzeilen = @(); fehler = $null }
            if (Test-Path -LiteralPath $logPfad -PathType Leaf) {
                $li.vorhanden = $true
                try {
                    $fi = Get-Item -LiteralPath $logPfad -Force
                    $li.groesse_bytes = $fi.Length
                    $li.letzte_aenderung = $fi.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss')
                    $treffer = [System.Collections.Generic.List[string]]::new()
                    $fs = [System.IO.FileStream]::new($logPfad, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, ([System.IO.FileShare]::ReadWrite -bor [System.IO.FileShare]::Delete))
                    $sr = $null
                    try {
                        $max = 5MB
                        if ($fs.Length -gt $max) { $null = $fs.Seek(-$max, [System.IO.SeekOrigin]::End) }
                        $sr = [System.IO.StreamReader]::new($fs, [System.Text.Encoding]::UTF8, $true)
                        while ($null -ne ($z = $sr.ReadLine())) {
                            if ($z -match '(?i)error|fail|conflict') {
                                $treffer.Add($z)
                                if ($treffer.Count -gt 20) { $treffer.RemoveAt(0) }
                            }
                        }
                    } finally {
                        if ($null -ne $sr) { $sr.Dispose() } else { $fs.Dispose() }
                    }
                    $li.trefferzeilen = @($treffer | ForEach-Object { Protect-Text -Text $_ -MaxLaenge 300 -MaskiereGuid })
                } catch {
                    $li.fehler = Get-FehlerText $_ 200
                }
            }
            $logs.Add($li)
        }

        # Ergebnis
        $e.daten.projektstamm = $stamm
        $e.daten.sync_wurzeln = @($wurzeln | ForEach-Object {
                $x = [ordered]@{}
                foreach ($kk in $_.Keys) { $x[$kk] = $_[$kk] }
                if ($x.pfad) { $x.pfad = Protect-Text -Text $x.pfad -MaxLaenge 250 -MaskiereGuid }
                $x
            })
        $e.daten.onedrive_konten = @($konten | ForEach-Object {
                [ordered]@{
                    konto = $_.konto; business = $_.business; user_email = $_.user_email
                    userfolder = if ($_.userfolder) { Protect-Text -Text $_.userfolder -MaxLaenge 250 -MaskiereGuid } else { $null }
                    mountpfade = @($_.mountpfade | ForEach-Object { Protect-Text -Text $_ -MaxLaenge 250 -MaskiereGuid })
                }
            })
        $e.daten.pfadbewertung = $bewertung.ToArray()
        $e.daten.onedrive_prozess = [ordered]@{ gesamt = $odProz.Count; eigene_sitzung = $odEigene.Count }
        $e.daten.logs = $logs.ToArray()

        $e.ist_gemessen.Add("Sync-Wurzeln (SyncRootManager): $($wurzeln.Count), davon mit Pfad fuer den aktuellen Benutzer: $(@($wurzeln | Where-Object { $_.pfad }).Count)")
        $e.ist_gemessen.Add("OneDrive-Konten (HKCU): $($konten.Count) ($(@($konten | ForEach-Object { "$($_.konto) Business=$($_.business)" }) -join ', '))")
        $e.ist_gemessen.Add("OneDrive-Prozess: gesamt $($odProz.Count), in eigener Sitzung $($odEigene.Count)")
        foreach ($b in $bewertung) {
            if ($b.konflikt) { $e.befunde.Add("CONFLICT: $($b.pfad) -> $($b.beziehung)$(if ($b.link_ziel) { " (Linkziel $($b.link_ziel): $($b.beziehung_link_ziel))" }) [Quelle: $($b.quellen -join '; ')]") }
            if (-not $b.existiert) { $e.befunde.Add("Pfad existiert nicht: $($b.pfad) [Quelle: $($b.quellen -join '; ')]") }
        }
        $anzahlKonten = [Math]::Max($konten.Count, @($wurzeln | Where-Object { $_.sid_ist_aktueller_benutzer }).Count)
        if ($anzahlKonten -ne 3) { $e.befunde.Add("Abweichung zur Auftragsangabe (drei Konten): gemessen OneDrive-Konten=$($konten.Count), Sync-Wurzeln des Benutzers=$(@($wurzeln | Where-Object { $_.sid_ist_aktueller_benutzer }).Count).") }
        foreach ($l in $logs) {
            if (-not $l.vorhanden) { $e.befunde.Add("SyncDiagnostics.log fuer $($l.konto) nicht vorhanden.") }
            elseif ($l.fehler) { $e.befunde.Add("SyncDiagnostics.log fuer $($l.konto) nicht lesbar: $($l.fehler)") }
            else { $e.befunde.Add("SyncDiagnostics.log $($l.konto): $($l.groesse_bytes) Bytes, geaendert $($l.letzte_aenderung), $($l.trefferzeilen.Count) Trefferzeilen (error/fail/conflict, letzte 20).") }
        }
        if ($odProz.Count -eq 0) { $e.befunde.Add('OneDrive-Prozess laeuft nicht.') }
        Add-Test -Ergebnis $e -Name 'kein_pfadkonflikt' -Wert $(if ($konflikt) { 'FAIL' } else { 'PASS' }) -Detail "Pfade geprueft: $($bewertung.Count)"
        Add-Test -Ergebnis $e -Name 'onedrive_prozess_laeuft' -Wert $(if ($odEigene.Count -gt 0) { 'PASS' } else { 'FAIL' }) -Detail "eigene Sitzung: $($odEigene.Count)"
        $e.status = if ($konflikt) { 'CONFLICT' } else { 'AUDIT_DONE' }
        $e.naechster_schritt = if ($konflikt) {
            'Konflikt Sync-Pfad/Projektstruktur separat bewerten und entscheiden; nichts verschieben, kein Konto trennen. Fehlerzeilen je Konto (unten) zur Ursache der roten X auswerten.'
        } else {
            'Fehlerzeilen je Konto (unten) zur Ursache der roten X auswerten; nichts verschieben, kein Konto trennen.'
        }

        # Markdown-Details
        $e._md.Add('| Anbieter | Konto | SID aktueller Benutzer | Pfad |')
        $e._md.Add('|---|---|---|---|')
        foreach ($w in $e.daten.sync_wurzeln) { $e._md.Add("| $(Format-MdZelle $w.anbieter) | $(Format-MdZelle $w.konto) | $($w.sid_ist_aktueller_benutzer) | $(Format-MdZelle $w.pfad) |") }
        $e._md.Add('')
        $e._md.Add('| OneDrive-Konto | Business | UserEmail | UserFolder | Mount-Pfade |')
        $e._md.Add('|---|---|---|---|---|')
        foreach ($k in $e.daten.onedrive_konten) { $e._md.Add("| $(Format-MdZelle $k.konto) | $(Format-MdZelle $k.business) | $(Format-MdZelle $k.user_email) | $(Format-MdZelle $k.userfolder) | $(Format-MdZelle ($k.mountpfade -join '; ')) |") }
        $e._md.Add('')
        $e._md.Add('| Pfad | existiert | Beziehung zum Projektstamm | Linkziel | Konflikt |')
        $e._md.Add('|---|---|---|---|---|')
        foreach ($b in $bewertung) { $e._md.Add("| $(Format-MdZelle $b.pfad) | $($b.existiert) | $($b.beziehung) | $(Format-MdZelle $b.link_ziel) $(if ($b.link_ziel) { $b.beziehung_link_ziel }) | $($b.konflikt) |") }
        foreach ($l in $logs) {
            if ($l.trefferzeilen.Count) {
                $e._md.Add('')
                $e._md.Add("SyncDiagnostics.log $($l.konto) (letzte $($l.trefferzeilen.Count) Trefferzeilen):")
                $e._md.Add('```text')
                foreach ($z in $l.trefferzeilen) { $e._md.Add($z) }
                $e._md.Add('```')
            }
        }
    } catch {
        $e.status = 'FAIL'
        $e.fehler = Get-FehlerText $_
        $e.naechster_schritt = 'Fehler beheben und A4 erneut ausfuehren.'
    }
    return $e
}

# ===========================================================================
# A5: WMI-Klasse MSFT_NetAdapter und Provider NetAdapterCim
# ===========================================================================

function Get-DateiInfo {
    <# Existenz, Groesse, Version und optional Signaturstatus einer Datei. #>
    param([string]$Pfad, [switch]$MitSignatur)
    $r = [ordered]@{ pfad = Protect-Text $Pfad; vorhanden = $false; groesse_bytes = $null; version = $null; signatur = $null; fehler = $null }
    try {
        if (Test-Path -LiteralPath $Pfad -PathType Leaf) {
            $fi = Get-Item -LiteralPath $Pfad -Force
            $r.vorhanden = $true
            $r.groesse_bytes = $fi.Length
            $r.version = $fi.VersionInfo.FileVersion
            if ($MitSignatur) {
                try { $r.signatur = (Get-AuthenticodeSignature -LiteralPath $Pfad -ErrorAction Stop).Status.ToString() }
                catch { $r.signatur = "Fehler: $(Get-FehlerText $_ 120)" }
            }
        }
    } catch { $r.fehler = Get-FehlerText $_ 150 }
    return $r
}

function Invoke-A5 {
    $e = New-Ergebnis -Id 'A5' -Titel 'WMI-Klasse MSFT_NetAdapter und Provider NetAdapterCim' `
        -IstLautAuftrag 'Laut Anhang wurde MSFT_NetAdapter nicht gefunden und das WMI-Repository war konsistent. Laut Auftrag ist die MOF-Datei vorhanden.'
    try {
        $ns = 'root/StandardCimv2'
        $wbem = Join-Path $env:windir 'System32\wbem'

        # Namespace
        $nsInfo = [ordered]@{ vorhanden = $null; fehler = $null }
        try {
            $nsObj = Get-CimInstance -Namespace 'root' -ClassName '__NAMESPACE' -Filter "Name='StandardCimv2'" -ErrorAction Stop
            $nsInfo.vorhanden = ($null -ne $nsObj)
        } catch { $nsInfo.fehler = Get-FehlerText $_ 200 }

        # Klassendefinition
        $klasse = [ordered]@{ vorhanden = $false; eigenschaften = $null; methoden = $null; provider_qualifier = $null; fehler = $null; fehlercode = $null }
        try {
            $cc = Get-CimClass -Namespace $ns -ClassName 'MSFT_NetAdapter' -ErrorAction Stop
            $klasse.vorhanden = ($null -ne $cc)
            $klasse.eigenschaften = @($cc.CimClassProperties).Count
            $klasse.methoden = @($cc.CimClassMethods).Count
            $q = @($cc.CimClassQualifiers | Where-Object { $_.Name -ieq 'provider' })
            if ($q.Count) { $klasse.provider_qualifier = [string]$q[0].Value }
        } catch {
            $klasse.fehler = Get-FehlerText $_ 300
            $ex = $_.Exception
            while ($null -ne $ex.InnerException) { $ex = $ex.InnerException }
            $klasse.fehlercode = "NativeErrorCode=$(Get-Eigenschaft $ex 'NativeErrorCode'); StatusCode=$(Get-Eigenschaft $ex 'StatusCode'); HResult=0x$('{0:X8}' -f $ex.HResult)"
        }

        # Provider-Registrierung
        $provider = [System.Collections.Generic.List[object]]::new()
        $provFehler = $null
        try {
            foreach ($p in @(Get-CimInstance -Namespace $ns -ClassName '__Win32Provider' -ErrorAction Stop)) {
                $pn = [string](Get-Eigenschaft $p 'Name')
                if ($pn -match 'NetAdapter') {
                    $provider.Add([ordered]@{ name = $pn; clsid = [string](Get-Eigenschaft $p 'CLSID'); hostingmodel = [string](Get-Eigenschaft $p 'HostingModel'); com = $null })
                }
            }
        } catch { $provFehler = Get-FehlerText $_ 200 }

        $registrierungen = [ordered]@{}
        foreach ($kl in @('__InstanceProviderRegistration', '__MethodProviderRegistration')) {
            $liste = [System.Collections.Generic.List[string]]::new()
            $fehler = $null
            try {
                foreach ($r in @(Get-CimInstance -Namespace $ns -ClassName $kl -ErrorAction Stop)) {
                    $pr = Get-Eigenschaft $r 'Provider'
                    $prText = "$(Get-Eigenschaft $pr 'Name') $pr".Trim()
                    if ($prText -match 'NetAdapter') { $liste.Add((Protect-Text -Text $prText -MaxLaenge 150)) }
                }
            } catch { $fehler = Get-FehlerText $_ 200 }
            $registrierungen[$kl] = [ordered]@{ treffer = $liste.ToArray(); anzahl = $liste.Count; fehler = $fehler }
        }

        # COM-Registrierung je Provider-CLSID
        foreach ($p in $provider) {
            $com = [ordered]@{ inprocserver32_roh = $null; threadingmodel = $null; dll = $null }
            if ($p.clsid) {
                $ck = Open-RegLesend -Hive HKLM -Pfad "SOFTWARE\Classes\CLSID\$($p.clsid)\InprocServer32"
                if ($null -ne $ck) {
                    $std = Get-RegWert -Schluessel $ck -Name ''
                    $tm = Get-RegWert -Schluessel $ck -Name 'ThreadingModel'
                    $com.threadingmodel = if ($tm.vorhanden) { [string]$tm.roh } else { $null }
                    if ($std.vorhanden) {
                        $com.inprocserver32_roh = Protect-Text ([string]$std.roh)
                        $dllPfad = [System.Environment]::ExpandEnvironmentVariables([string]$std.roh).Trim('"')
                        $com.dll = Get-DateiInfo -Pfad $dllPfad -MitSignatur
                    }
                    $ck.Dispose()
                } else {
                    $com.inprocserver32_roh = '(Schluessel InprocServer32 fehlt)'
                }
            }
            $p.com = $com
        }

        # Dateien im wbem-Ordner
        $dateien = [ordered]@{
            dll = Get-DateiInfo -Pfad (Join-Path $wbem 'NetAdapterCim.dll') -MitSignatur
            mof = Get-DateiInfo -Pfad (Join-Path $wbem 'NetAdapterCim.mof')
        }
        $weitere = @(Get-ChildItem -LiteralPath $wbem -Filter 'NetAdapterCim*' -File -Recurse -Depth 1 -Force -ErrorAction SilentlyContinue |
                ForEach-Object { "$($_.FullName.Substring($wbem.Length).TrimStart('\')) ($($_.Length) Bytes)" })

        # Autorecover MOFs
        $auto = [ordered]@{ vorhanden = $false; typ = $null; eintraege = 0; netadaptercim = @() }
        $cimom = Open-RegLesend -Hive HKLM -Pfad 'SOFTWARE\Microsoft\Wbem\CIMOM'
        if ($null -ne $cimom) {
            $ar = Get-RegWert -Schluessel $cimom -Name 'Autorecover MOFs'
            if ($ar.vorhanden) {
                $auto.vorhanden = $true
                $auto.typ = $ar.typ
                $auto.eintraege = @($ar.roh).Count
                $auto.netadaptercim = @(@($ar.roh) | Where-Object { [string]$_ -match '(?i)NetAdapterCim' } | ForEach-Object { Protect-Text ([string]$_) })
            }
            $cimom.Dispose()
        }

        # winmgmt /verifyrepository (nur mit Administratorrechten, rein pruefend)
        $verify = [ordered]@{ ausgefuehrt = $false; status = 'NOT_RUN'; exitcode = $null; ausgabe = $null }
        if ($script:K.IstAdmin) {
            $vp = Invoke-Prozess -Datei (Join-Path $wbem 'winmgmt.exe') -Argumente @('/verifyrepository') -TimeoutSec 300 -Kodierung (Get-OemKodierung)
            $verify.ausgefuehrt = $true
            $verify.status = $vp.status
            $verify.exitcode = $vp.exitcode
            $verify.ausgabe = Protect-Text -Text (($vp.stdout + ' ' + $vp.stderr).Trim()) -MaxLaenge 300
        }

        # Get-NetAdapter
        $gna = [ordered]@{ ok = $false; anzahl = $null; fehler = $null }
        try {
            $na = @(Get-NetAdapter -ErrorAction Stop)
            $gna.ok = $true
            $gna.anzahl = $na.Count
        } catch { $gna.fehler = Get-FehlerText $_ 300 }

        # Getrennte Bewertung
        $provReg = ($provider.Count -gt 0 -and $registrierungen['__InstanceProviderRegistration'].anzahl -gt 0)
        $dllKandidaten = @($provider | ForEach-Object { $_.com.dll } | Where-Object { $_ }) + @($dateien.dll)
        $dllOk = (@($dllKandidaten | Where-Object { $_.vorhanden -and $_.signatur -eq 'Valid' }).Count -gt 0)
        $e.daten.namespace = $nsInfo
        $e.daten.klasse = $klasse
        $e.daten.provider = $provider.ToArray()
        $e.daten.provider_fehler = $provFehler
        $e.daten.registrierungen = $registrierungen
        $e.daten.dateien = $dateien
        $e.daten.weitere_dateien = $weitere
        $e.daten.autorecover_mofs = $auto
        $e.daten.verifyrepository = $verify
        $e.daten.get_netadapter = $gna
        $e.daten.bewertung = [ordered]@{
            klassendefinition = if ($klasse.vorhanden) { 'vorhanden' } else { 'fehlt' }
            provider          = if ($provReg) { 'registriert' } elseif ($provFehler) { 'nicht pruefbar' } else { 'nicht registriert' }
            dll               = if ($dllOk) { 'ok' } else { 'nicht ok' }
        }

        $e.ist_gemessen.Add("Namespace root/StandardCimv2: $(if ($null -eq $nsInfo.vorhanden) { "unbekannt ($($nsInfo.fehler))" } else { $nsInfo.vorhanden })")
        $e.ist_gemessen.Add("Klassendefinition MSFT_NetAdapter: $($e.daten.bewertung.klassendefinition)$(if ($klasse.fehler) { " - $($klasse.fehler) [$($klasse.fehlercode)]" })")
        $e.ist_gemessen.Add("Provider NetAdapter*: __Win32Provider=$($provider.Count), InstanceProviderRegistration=$($registrierungen['__InstanceProviderRegistration'].anzahl), MethodProviderRegistration=$($registrierungen['__MethodProviderRegistration'].anzahl) -> $($e.daten.bewertung.provider)")
        $e.ist_gemessen.Add("DLL: wbem\NetAdapterCim.dll vorhanden=$($dateien.dll.vorhanden), Version=$($dateien.dll.version), Signatur=$($dateien.dll.signatur) -> $($e.daten.bewertung.dll)")
        $e.ist_gemessen.Add("MOF: wbem\NetAdapterCim.mof vorhanden=$($dateien.mof.vorhanden), Groesse=$($dateien.mof.groesse_bytes); Autorecover MOFs enthaelt NetAdapterCim: $($auto.netadaptercim.Count -gt 0)")
        $e.ist_gemessen.Add("winmgmt /verifyrepository: $(if ($verify.ausgefuehrt) { "status=$($verify.status), exitcode=$($verify.exitcode), $($verify.ausgabe)" } else { 'NOT_RUN (keine Administratorrechte)' })")
        $e.ist_gemessen.Add("Get-NetAdapter: $(if ($gna.ok) { "ok, $($gna.anzahl) Adapter" } else { "Fehler: $($gna.fehler)" })")

        Add-Test -Ergebnis $e -Name 'klassendefinition' -Wert $(if ($klasse.vorhanden) { 'PASS' } else { 'FAIL' }) -Detail $(if ($klasse.fehler) { $klasse.fehlercode } else { "Eigenschaften=$($klasse.eigenschaften)" })
        Add-Test -Ergebnis $e -Name 'provider_registrierung' -Wert $(if ($provReg) { 'PASS' } elseif ($provFehler) { 'NOT_RUN' } else { 'FAIL' }) -Detail $e.daten.bewertung.provider
        Add-Test -Ergebnis $e -Name 'provider_dll' -Wert $(if ($dllOk) { 'PASS' } else { 'FAIL' }) -Detail "wbem-DLL vorhanden=$($dateien.dll.vorhanden), Signatur=$($dateien.dll.signatur)"
        Add-Test -Ergebnis $e -Name 'verifyrepository' -Wert $(if (-not $verify.ausgefuehrt) { 'NOT_RUN' } elseif ($verify.status -eq 'EXITED' -and $verify.exitcode -eq 0) { 'PASS' } else { 'FAIL' }) -Detail $(if ($verify.ausgefuehrt) { "exitcode=$($verify.exitcode)" } else { 'keine Administratorrechte' })
        Add-Test -Ergebnis $e -Name 'get_netadapter' -Wert $(if ($gna.ok) { 'PASS' } else { 'FAIL' }) -Detail $(if ($gna.ok) { "$($gna.anzahl) Adapter" } else { $gna.fehler })

        if (-not $klasse.vorhanden -and ($provReg -or $dateien.mof.vorhanden)) {
            $e.status = 'CONFLICT'
            $e.befunde.Add('CONFLICT: Klassendefinition fehlt, obwohl MOF-Datei und/oder Provider-Registrierung vorhanden sind.')
        } else {
            $e.status = 'AUDIT_DONE'
        }
        if ($klasse.vorhanden -and $gna.ok) { $e.befunde.Add('Klasse vorhanden und Get-NetAdapter funktioniert: Fehlerbild aus dem Anhang aktuell nicht reproduziert.') }
        if (-not $dateien.mof.vorhanden) { $e.befunde.Add('NetAdapterCim.mof im wbem-Ordner nicht gefunden; Auftragsangabe nicht bestaetigt.') }
        $e.naechster_schritt = 'Befunde (Klasse, Provider, DLL getrennt) bewerten. Ein Reparaturweg wird nur in eigenem Auftrag mit Sicherung festgelegt; in diesem Skript kein mofcomp und kein Repository-Reset.'

        # Markdown-Details
        $e._md.Add('| Pruefung | Ergebnis |')
        $e._md.Add('|---|---|')
        $e._md.Add("| Klassendefinition MSFT_NetAdapter | $($e.daten.bewertung.klassendefinition) $(Format-MdZelle $klasse.fehlercode) |")
        $e._md.Add("| Provider-Registrierung | $($e.daten.bewertung.provider) |")
        $e._md.Add("| Provider-DLL | $($e.daten.bewertung.dll) |")
        foreach ($p in $provider) {
            $d = $p.com.dll
            $e._md.Add("| Provider $(Format-MdZelle $p.name) | CLSID $($p.clsid), HostingModel $(Format-MdZelle $p.hostingmodel), InprocServer32 $(Format-MdZelle $p.com.inprocserver32_roh), ThreadingModel $(Format-MdZelle $p.com.threadingmodel)$(if ($d) { ", DLL vorhanden=$($d.vorhanden), Version=$($d.version), Signatur=$($d.signatur)" }) |")
        }
        foreach ($kl in $registrierungen.Keys) {
            $e._md.Add("| $kl | $($registrierungen[$kl].anzahl) Treffer $(Format-MdZelle ($registrierungen[$kl].treffer -join '; ')) $(Format-MdZelle $registrierungen[$kl].fehler) |")
        }
        $e._md.Add("| wbem\NetAdapterCim.dll | vorhanden=$($dateien.dll.vorhanden), $($dateien.dll.groesse_bytes) Bytes, Version $($dateien.dll.version), Signatur $($dateien.dll.signatur) |")
        $e._md.Add("| wbem\NetAdapterCim.mof | vorhanden=$($dateien.mof.vorhanden), $($dateien.mof.groesse_bytes) Bytes |")
        $e._md.Add("| Weitere Dateien NetAdapterCim* | $(Format-MdZelle ($weitere -join '; ')) |")
        $e._md.Add("| Autorecover MOFs | vorhanden=$($auto.vorhanden), Typ $($auto.typ), Eintraege $($auto.eintraege), NetAdapterCim: $(Format-MdZelle ($auto.netadaptercim -join '; ')) |")
        $e._md.Add("| winmgmt /verifyrepository | $(if ($verify.ausgefuehrt) { "exitcode=$($verify.exitcode): $(Format-MdZelle $verify.ausgabe)" } else { 'NOT_RUN (keine Administratorrechte)' }) |")
        $e._md.Add("| Get-NetAdapter | $(if ($gna.ok) { "ok, $($gna.anzahl) Adapter" } else { Format-MdZelle $gna.fehler }) |")
    } catch {
        $e.status = 'FAIL'
        $e.fehler = Get-FehlerText $_
        $e.naechster_schritt = 'Fehler beheben und A5 erneut ausfuehren.'
    }
    return $e
}

# ===========================================================================
# A6: Zusatzserver
# ===========================================================================

function Invoke-A6 {
    $e = New-Ergebnis -Id 'A6' -Titel 'Zusatzserver: Alias-Aufloesung, DNS, TCP-Port, SSH hostname' `
        -IstLautAuftrag 'Fuer carpuncle-cloud, carpuncle-server, carpuncle-vps und carpuncle-gpu2 liegen keine aktuellen Pruefergebnisse vom Desktop vor.'
    try {
        $cfg = $script:K.SshConfig
        $ssh = Get-SshInfo
        if (-not $ssh.pfad) {
            $e.status = 'BLOCKED'
            $e.befunde.Add('ssh.exe nicht gefunden; A6 nicht pruefbar.')
            $e.naechster_schritt = 'OpenSSH-Client bereitstellen und A6 erneut ausfuehren.'
            return $e
        }
        if (-not (Test-Path -LiteralPath $cfg -PathType Leaf)) {
            $e.status = 'BLOCKED'
            $e.befunde.Add("Projekt-SSH-Config fehlt: $(Protect-Text $cfg)")
            $e.naechster_schritt = 'Pfad der Projekt-SSH-Config klaeren (-SshConfig) und A6 erneut ausfuehren.'
            return $e
        }
        $liste = [System.Collections.Generic.List[object]]::new()
        foreach ($alias in $script:K.ZusatzAliase) {
            $r = [ordered]@{
                alias = $alias; in_r_naming = ($script:RNamingListe -contains $alias); definiert = 'NOT_RUN'; definitionsort = @()
                hostname = $null; user = $null; port = $null; proxyjump = $null; ziel_tcp = $null
                dns = $null; tcp = $null
                ssh = [ordered]@{ status = 'NOT_RUN'; exitcode = $null; stdout = $null; stderr = $null; dauer_ms = $null }
                hostname_entspricht_alias = $null
                hinweise = [System.Collections.Generic.List[string]]::new()
            }
            if (-not $r.in_r_naming) { $r.hinweise.Add("$alias steht nicht in der Namensliste R-NAMING (Stand 31.10.2026).") }
            $tcpWert = 'NOT_RUN'; $tcpDetail = ''
            $sshWert = 'NOT_RUN'; $sshDetail = ''
            try {
                $fund = Find-SshHostBlock -Config $cfg -Alias $alias
                foreach ($h in $fund.fehler) { $r.hinweise.Add("Parser: $h") }
                if ($fund.exakt.Count -eq 0) {
                    $r.definiert = 'NOT_DEFINED'
                    if ($fund.wildcard.Count) { $r.hinweise.Add("Nur Wildcard-Treffer: $(@($fund.wildcard | ForEach-Object { "$(Protect-Text $_.datei):$($_.host_zeile_nr)" }) -join '; ')") }
                    $tcpDetail = 'Alias nicht definiert'; $sshDetail = 'Alias nicht definiert'
                } else {
                    $r.definiert = 'DEFINED'
                    $r.definitionsort = @($fund.exakt | ForEach-Object { "$(Protect-Text $_.datei):$($_.host_zeile_nr)" })
                    if ($fund.exakt.Count -gt 1) { $r.hinweise.Add('Mehrere exakte Host-Bloecke; ssh verwendet je Option den ersten Wert.') }
                    $g = Get-SshEffektiv -SshExe $ssh.pfad -Alias $alias -Config $cfg
                    $r.hostname = $g.hostname; $r.user = $g.user; $r.port = $g.port; $r.proxyjump = $g.proxyjump
                    if (-not $g.ok) {
                        $r.hinweise.Add("ssh -G fehlgeschlagen: status=$($g.prozess_status), exitcode=$($g.exitcode), $($g.stderr)")
                        $tcpDetail = 'ssh -G fehlgeschlagen'; $sshDetail = 'ssh -G fehlgeschlagen'
                    } elseif ($g.proxycommand) {
                        $r.hinweise.Add('ProxyCommand gesetzt; TCP- und SSH-Pruefung nicht automatisch ausgefuehrt.')
                        $tcpDetail = 'ProxyCommand'; $sshDetail = 'ProxyCommand'
                    } else {
                        $zielHost = $g.hostname
                        $zielPort = 22
                        if ($g.port -as [int]) { $zielPort = [int]$g.port }
                        $ueberProxyJump = $false
                        if ($g.proxyjump) {
                            # Erster Sprung: [user@]host[:port], host kann selbst ein Alias sein.
                            # 'ssh -G' setzt numerische Hosts in eckige Klammern, auch ohne Port.
                            $ueberProxyJump = $true
                            $erster = (($g.proxyjump -split ',')[0].Trim()) -replace '^ssh://', ''
                            $hp = ($erster -split '@')[-1]
                            $jHost = $hp; $jPort = $null
                            if ($hp -match '^\[(.+)\]:(\d+)$') { $jHost = $Matches[1]; $jPort = [int]$Matches[2] }
                            elseif ($hp -match '^\[(.+)\]$') { $jHost = $Matches[1] }
                            elseif ($hp -match '^([^:\[\]]+):(\d+)$') { $jHost = $Matches[1]; $jPort = [int]$Matches[2] }
                            $gj = Get-SshEffektiv -SshExe $ssh.pfad -Alias $jHost -Config $cfg
                            if ($gj.ok -and $gj.hostname) {
                                $zielHost = $gj.hostname
                                $zielPort = if ($jPort) { $jPort } elseif ($gj.port -as [int]) { [int]$gj.port } else { 22 }
                            } else {
                                $zielHost = $jHost
                                $zielPort = if ($jPort) { $jPort } else { 22 }
                            }
                            $r.hinweise.Add('ProxyJump gesetzt: DNS- und TCP-Test gegen den ersten Sprung; BatchMode/StrictHostKeyChecking fuer den Sprung nicht erzwingbar, SSH wird nicht automatisch ausgefuehrt.')
                        }
                        # Eckige Klammern (IPv6 oder numerischer Host aus ssh -G) fuer DNS/TCP entfernen
                        $zielHost = "$zielHost" -replace '^\[|\]$', ''
                        $r.ziel_tcp = "${zielHost}:$zielPort"
                        if (Test-IstIpLiteral $zielHost) {
                            $r.dns = [ordered]@{ ergebnis = 'IP_LITERAL'; adressen = @($zielHost); detail = '' }
                        } else {
                            $dns = Resolve-DnsMitTimeout -Name $zielHost -TimeoutMs $script:K.TcpTimeoutMs
                            $r.dns = [ordered]@{ ergebnis = $dns.ergebnis; adressen = $dns.adressen; detail = $dns.detail }
                        }
                        if ($r.dns.ergebnis -notin @('OK', 'IP_LITERAL')) {
                            $tcpWert = 'FAIL'; $tcpDetail = "DNS $($r.dns.ergebnis) $($r.dns.detail)"
                            $sshDetail = 'DNS fehlgeschlagen'
                        } else {
                            $tcp = Test-TcpPort -Ziel $zielHost -Port $zielPort -TimeoutMs $script:K.TcpTimeoutMs
                            $r.tcp = $tcp
                            $tcpWert = if ($tcp.ergebnis -eq 'OFFEN') { 'PASS' } else { 'FAIL' }
                            $tcpDetail = "$($r.ziel_tcp) -> $($tcp.ergebnis) ($($tcp.dauer_ms) ms) $($tcp.detail)"
                            if ($tcp.ergebnis -ne 'OFFEN') {
                                $sshDetail = 'Port nicht offen'
                            } elseif ($ueberProxyJump) {
                                $sshDetail = 'ProxyJump: BatchMode/StrictHostKeyChecking fuer den Sprung nicht erzwingbar, SSH nicht automatisch ausgefuehrt'
                            } else {
                                # Kommandozeilen-Optionen haben Vorrang vor der Config: keine Rueckfragen, kein Schreiben
                                # in known_hosts (UpdateHostKeys, CheckHostIP), kein LocalCommand, keine Weiterleitungen.
                                $argListe = @(
                                    '-F', $cfg,
                                    '-o', 'BatchMode=yes',
                                    '-o', "ConnectTimeout=$($script:K.SshConnectTimeoutSec)",
                                    '-o', 'StrictHostKeyChecking=yes',
                                    '-o', 'UpdateHostKeys=no',
                                    '-o', 'CheckHostIP=no',
                                    '-o', 'PermitLocalCommand=no',
                                    '-o', 'ClearAllForwardings=yes',
                                    '-o', 'ForwardAgent=no',
                                    '-o', 'ForwardX11=no',
                                    $alias, 'hostname'
                                )
                                $sp = Invoke-Prozess -Datei $ssh.pfad -Argumente $argListe -TimeoutSec $script:K.SshProzessTimeoutSec
                                $aus = if ($sp.stdout) { $sp.stdout.Trim() } else { '' }
                                $r.ssh = [ordered]@{
                                    status   = $sp.status
                                    exitcode = $sp.exitcode
                                    stdout   = Protect-Text -Text $aus -MaxLaenge 100
                                    stderr   = Protect-SshAusgabe -Text ("$($sp.stderr)".Trim()) -MaxLaenge 300
                                    dauer_ms = $sp.dauer_ms
                                }
                                if ($sp.status -eq 'EXITED' -and $sp.exitcode -eq 0 -and $aus) {
                                    $sshWert = 'PASS'
                                    $r.hostname_entspricht_alias = ($aus -ieq $alias)
                                } else {
                                    $sshWert = 'FAIL'
                                }
                                $sshDetail = "status=$($sp.status), exitcode=$($sp.exitcode), hostname='$($r.ssh.stdout)'$(if ($r.ssh.stderr) { ", stderr: $($r.ssh.stderr)" })"
                            }
                        }
                    }
                }
            } catch {
                $r.hinweise.Add("Fehler: $(Get-FehlerText $_ 300)")
            }
            Add-Test -Ergebnis $e -Name "tcp_$alias" -Wert $tcpWert -Detail $tcpDetail
            Add-Test -Ergebnis $e -Name "ssh_hostname_$alias" -Wert $sshWert -Detail $sshDetail
            $r.tcp_test = $tcpWert
            $r.ssh_test = $sshWert
            $liste.Add($r)
            $e.ist_gemessen.Add("${alias}: definiert=$($r.definiert), hostname=$($r.hostname), port=$($r.port), user=$($r.user), DNS=$(if ($r.dns) { $r.dns.ergebnis } else { 'NOT_RUN' }), TCP=$tcpWert, SSH hostname=$sshWert$(if ($r.ssh.stdout) { " ('$($r.ssh.stdout)')" })")
            foreach ($h in $r.hinweise) { $e.befunde.Add("${alias}: $h") }
        }
        $e.daten.aliase = $liste.ToArray()
        $e.daten.ssh_exe = [ordered]@{ pfad = (Protect-Text $ssh.pfad); version = $ssh.version }
        $e.status = 'AUDIT_DONE'
        $nichtOk = @($liste | Where-Object { $_.ssh_test -ne 'PASS' } | ForEach-Object { $_.alias })
        $e.naechster_schritt = if ($nichtOk.Count) {
            "Nicht bestaetigt: $($nichtOk -join ', '). Ursache je Alias anhand DNS/TCP/SSH-Befund klaeren; ausgefallene Zusatzserver blockieren den Grundbetrieb nicht."
        } else {
            'Alle Aliase lieferten hostname per SSH; Ergebnis in den Projektstand uebernehmen.'
        }

        # Markdown-Details
        $e._md.Add('| Alias | R-NAMING | definiert | Definitionsort | hostname | port | user | ProxyJump | DNS | TCP | SSH hostname |')
        $e._md.Add('|---|---|---|---|---|---|---|---|---|---|---|')
        foreach ($r in $liste) {
            $e._md.Add("| $($r.alias) | $($r.in_r_naming) | $($r.definiert) | $(Format-MdZelle ($r.definitionsort -join '; ')) | $(Format-MdZelle $r.hostname) | $(Format-MdZelle $r.port) | $(Format-MdZelle $r.user) | $(Format-MdZelle $r.proxyjump) | $(if ($r.dns) { Format-MdZelle "$($r.dns.ergebnis) $($r.dns.adressen -join ',')" } else { 'NOT_RUN' }) | $($r.tcp_test) $(if ($r.tcp) { "($($r.tcp.ergebnis))" }) | $($r.ssh_test) $(Format-MdZelle $r.ssh.stdout) |")
        }
    } catch {
        $e.status = 'FAIL'
        $e.fehler = Get-FehlerText $_
        $e.naechster_schritt = 'Fehler beheben und A6 erneut ausfuehren.'
    }
    return $e
}

# ===========================================================================
# Ablaufsteuerung und Bericht
# ===========================================================================

function Invoke-Aufgabe {
    <# Fuehrt eine Aufgabe isoliert aus; ein Fehler blockiert die anderen Aufgaben nicht. #>
    param([string]$Id, [scriptblock]$Block)
    try {
        $rueck = & $Block
        $erg = @($rueck) | Where-Object { $_ -is [System.Collections.Specialized.OrderedDictionary] -and $_.Contains('aufgabe') } | Select-Object -Last 1
        if ($null -eq $erg) { throw "Aufgabe $Id lieferte kein Ergebnisobjekt." }
        return $erg
    } catch {
        $e = New-Ergebnis -Id $Id -Titel '' -IstLautAuftrag ''
        $e.status = 'FAIL'
        $e.fehler = Get-FehlerText $_
        $e.naechster_schritt = "Fehler beheben und $Id erneut ausfuehren."
        return $e
    }
}

function Get-GesamtStatus {
    param($Ergebnisse)
    $alle = @($Ergebnisse.Values | ForEach-Object { $_.status })
    foreach ($s in @('FAIL', 'CONFLICT', 'BLOCKED', 'CHANGED')) {
        if ($alle -contains $s) { return $s }
    }
    if (@($alle | Where-Object { $_ -ne 'AUDIT_DONE' }).Count -eq 0) { return 'AUDIT_DONE' }
    return 'NOT_RUN'
}

function Write-Bericht {
    <# Schreibt bericht.md und bericht.json (UTF-8 ohne BOM) in den Auditordner. #>
    param($Kopf, $Ergebnisse, [string]$Schlusszeile)
    $utf8 = [System.Text.UTF8Encoding]::new($false)

    # JSON (gleiche Struktur wie der Markdown-Bericht, ohne interne Markdown-Zeilen)
    $aufgaben = [ordered]@{}
    foreach ($id in $Ergebnisse.Keys) {
        $kopie = [ordered]@{}
        foreach ($k in $Ergebnisse[$id].Keys) { if ($k -ne '_md') { $kopie[$k] = $Ergebnisse[$id][$k] } }
        $aufgaben[$id] = $kopie
    }
    $jsonObjekt = [ordered]@{ kopf = $Kopf; aufgaben = $aufgaben; schlusszeile = $Schlusszeile }
    $jsonPfad = Join-Path $script:K.AuditOrdner 'bericht.json'
    [System.IO.File]::WriteAllText($jsonPfad, ($jsonObjekt | ConvertTo-Json -Depth 20), $utf8)
    $script:K.Dateien.Add($jsonPfad)

    # Markdown
    $md = [System.Collections.Generic.List[string]]::new()
    $md.Add("# Pruefbericht A1-A6 ($($Kopf.auftrags_id))")
    $md.Add('')
    $md.Add('| Feld | Wert |')
    $md.Add('|---|---|')
    foreach ($k in $Kopf.Keys) { $md.Add("| $k | $(Format-MdZelle $Kopf[$k]) |") }
    $md.Add('')
    $md.Add('## Uebersicht')
    $md.Add('')
    $md.Add('| Aufgabe | Status | Tests (PASS/FAIL/NOT_RUN) | Naechster Schritt |')
    $md.Add('|---|---|---|---|')
    foreach ($id in $Ergebnisse.Keys) {
        $t = @($Ergebnisse[$id].tests.Values | ForEach-Object { $_.ergebnis })
        $zaehl = "$(@($t | Where-Object { $_ -eq 'PASS' }).Count)/$(@($t | Where-Object { $_ -eq 'FAIL' }).Count)/$(@($t | Where-Object { $_ -eq 'NOT_RUN' }).Count)"
        $md.Add("| $id | $($Ergebnisse[$id].status) | $zaehl | $(Format-MdZelle $Ergebnisse[$id].naechster_schritt) |")
    }
    foreach ($id in $Ergebnisse.Keys) {
        $e = $Ergebnisse[$id]
        $md.Add('')
        $md.Add("## $id - $($e.titel)")
        $md.Add('')
        $md.Add("**IST laut Auftrag:** $($e.ist_laut_auftrag)")
        $md.Add('')
        $md.Add('**IST gemessen:**')
        $md.Add('')
        if ($e.ist_gemessen.Count) { foreach ($z in $e.ist_gemessen) { $md.Add("- $z") } } else { $md.Add('- (keine Messwerte)') }
        $md.Add('')
        $md.Add('**Befund:**')
        $md.Add('')
        if ($e.befunde.Count) { foreach ($z in $e.befunde) { $md.Add("- $z") } } else { $md.Add('- (keine Befunde)') }
        if ($e.tests.Count) {
            $md.Add('')
            $md.Add('| Test | Ergebnis | Detail |')
            $md.Add('|---|---|---|')
            foreach ($tn in $e.tests.Keys) { $md.Add("| $tn | $($e.tests[$tn].ergebnis) | $(Format-MdZelle $e.tests[$tn].detail) |") }
        }
        if ($e.fehler) {
            $md.Add('')
            $md.Add("**Fehler:** $($e.fehler)")
        }
        $md.Add('')
        $md.Add("**Status:** $($e.status)")
        $md.Add('')
        $md.Add("**Naechster Schritt:** $($e.naechster_schritt)")
        if ($e._md.Count) {
            $md.Add('')
            $md.Add("### $id Details")
            $md.Add('')
            foreach ($z in $e._md) { $md.Add($z) }
        }
    }
    $md.Add('')
    $md.Add('---')
    $md.Add('')
    $md.Add('Hinweise: Exitcode 0 oder HTTP 200 sind kein Funktionsnachweis. PASS/FAIL/NOT_RUN sind Testergebnisse, getrennt vom Aufgabenstatus. In diesem Lauf wurden keine Dienste neu gestartet, keine Registry-Werte geschrieben, kein mofcomp und kein Repository-Reset ausgefuehrt und nichts geloescht oder verschoben.')
    $md.Add('')
    $md.Add('```text')
    $md.Add($Schlusszeile)
    $md.Add('```')
    $mdPfad = Join-Path $script:K.AuditOrdner 'bericht.md'
    [System.IO.File]::WriteAllText($mdPfad, (($md -join "`r`n") + "`r`n"), $utf8)
    $script:K.Dateien.Add($mdPfad)
    return $mdPfad
}

# ===========================================================================
# Hauptteil
# ===========================================================================

try {
    if (-not $IsWindows) { throw 'Dieses Skript ist nur fuer Windows vorgesehen.' }
    if ([string]::IsNullOrWhiteSpace($ProjektStamm) -or -not (Test-Path -LiteralPath $ProjektStamm -PathType Container)) {
        throw "Projektstamm fehlt: $ProjektStamm"
    }
    $stammVoll = [System.IO.Path]::GetFullPath($ProjektStamm).TrimEnd('\')
    $auditBasis = Join-Path $stammVoll 'audit'
    if (-not (Test-Path -LiteralPath $auditBasis -PathType Container)) {
        throw "Ordner audit fehlt im Projektstamm ($auditBasis); es wird kein Hauptordner angelegt."
    }
    $startZeit = Get-Date
    $zeitstempel = $startZeit.ToString('yyyyMMdd-HHmmss')
    $auditOrdner = Join-Path $auditBasis "a1-a6-$zeitstempel"
    if (Test-Path -LiteralPath $auditOrdner) { throw "Ausgabeordner existiert bereits: $auditOrdner" }
    $null = [System.IO.Directory]::CreateDirectory($auditOrdner)

    $script:K.ProjektStamm = $stammVoll
    $script:K.SshConfig = if ([string]::IsNullOrWhiteSpace($SshConfig)) { Join-Path $stammVoll '.ssh\config' } else { [System.IO.Path]::GetFullPath($SshConfig) }
    $script:K.LaptopAlias = $LaptopAlias
    $script:K.LaptopNeuerHostName = $LaptopNeuerHostName
    # Bei 'pwsh -File' kommt eine Kommaliste als ein einziges Argument an: an Kommas trennen
    $script:K.ZusatzAliase = @($ZusatzAliase | ForEach-Object { "$_" -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    $script:K.TcpTimeoutMs = $TcpTimeoutMs
    $script:K.SshConnectTimeoutSec = $SshConnectTimeoutSec
    $script:K.SshProzessTimeoutSec = $SshProzessTimeoutSec
    $script:K.ApplyA2 = [bool]$ApplyA2
    $script:K.IstAdmin = Test-IstAdmin
    $script:K.Zeitstempel = $zeitstempel
    $script:K.AuditOrdner = $auditOrdner
    $script:K.Dateien = [System.Collections.Generic.List[string]]::new()
    $script:K.AenderungAngewendet = $false
    $script:K.ssh_info = $null
} catch {
    [Console]::Error.WriteLine("FATAL ($($script:AuftragsId)): $(Get-FehlerText $_)")
    exit 1
}

try {
    $ergebnisse = [ordered]@{}
    $ergebnisse['A1'] = Invoke-Aufgabe -Id 'A1' -Block { Invoke-A1 }
    $ergebnisse['A2'] = Invoke-Aufgabe -Id 'A2' -Block { Invoke-A2 }
    $ergebnisse['A3'] = Invoke-Aufgabe -Id 'A3' -Block { Invoke-A3 }
    $ergebnisse['A4'] = Invoke-Aufgabe -Id 'A4' -Block { Invoke-A4 }
    $ergebnisse['A5'] = Invoke-Aufgabe -Id 'A5' -Block { Invoke-A5 }
    $ergebnisse['A6'] = Invoke-Aufgabe -Id 'A6' -Block { Invoke-A6 }

    $gesamt = Get-GesamtStatus -Ergebnisse $ergebnisse
    $readback = [string](Get-Eigenschaft $ergebnisse['A2'].daten 'readback')
    if (-not $readback) { $readback = 'NOT_RUN' }
    $schlusszeile = "status=$gesamt | changes_applied=$(([bool]$script:K.AenderungAngewendet).ToString().ToLowerInvariant()) | dry_run=$((-not $script:K.ApplyA2).ToString().ToLowerInvariant()) | readback=$readback | secrets_printed=false"

    $skriptHash = $null
    try { if ($PSCommandPath) { $skriptHash = Get-Sha256Hex ([System.IO.File]::ReadAllBytes($PSCommandPath)) } } catch { $skriptHash = $null }
    $kopf = [ordered]@{
        auftrags_id          = $script:AuftragsId
        zeitpunkt            = $startZeit.ToString('yyyy-MM-dd HH:mm:ss zzz')
        computername         = $env:COMPUTERNAME
        administratorrechte  = if ($script:K.IstAdmin) { 'ja' } else { 'nein' }
        modus                = if ($script:K.ApplyA2) { 'apply (nur A2)' } else { 'dry_run' }
        powershell           = $PSVersionTable.PSVersion.ToString()
        skript               = if ($PSCommandPath) { Protect-Text $PSCommandPath } else { $null }
        skript_sha256        = $skriptHash
        projektstamm         = $script:K.ProjektStamm
        ssh_config           = Protect-Text $script:K.SshConfig
        auditordner          = $script:K.AuditOrdner
    }
    $mdPfad = Write-Bericht -Kopf $kopf -Ergebnisse $ergebnisse -Schlusszeile $schlusszeile

    # Konsole: nur Zusammenfassung
    $tabelle = foreach ($id in $ergebnisse.Keys) {
        $t = @($ergebnisse[$id].tests.Values | ForEach-Object { $_.ergebnis })
        [pscustomobject]@{
            Aufgabe = $id
            Status  = $ergebnisse[$id].status
            PASS    = @($t | Where-Object { $_ -eq 'PASS' }).Count
            FAIL    = @($t | Where-Object { $_ -eq 'FAIL' }).Count
            NOT_RUN = @($t | Where-Object { $_ -eq 'NOT_RUN' }).Count
        }
    }
    Write-Host "Auftrag $($script:AuftragsId) - Modus: $($kopf.modus) - Administratorrechte: $($kopf.administratorrechte)"
    Write-Host (($tabelle | Format-Table -AutoSize | Out-String).TrimEnd())
    Write-Host "Bericht: $mdPfad"
    Write-Host "Weitere Dateien: $(@($script:K.Dateien | Where-Object { $_ -ne $mdPfad } | ForEach-Object { Split-Path $_ -Leaf }) -join ', ')"
    Write-Host $schlusszeile
} catch {
    [Console]::Error.WriteLine("FATAL ($($script:AuftragsId)): $(Get-FehlerText $_)")
    exit 1
}
exit 0
