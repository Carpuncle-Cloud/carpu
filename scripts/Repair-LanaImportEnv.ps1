#Requires -Version 7
# Auftrags-ID: A-20261201-ENV-FIX (R2)
# Entfernt die Loeschung der Quelldateien aus scripts\Import-LanaApiEnv.ps1.
# Ersetzt genau die Anweisung  Remove-Item $file.FullName -Force  durch eine Meldung "Quelle bleibt erhalten".
# Standard: DryRun (zeigt Fundstellen und Ersetzung). -Apply: Sicherung nach audit\, Ersetzung, Syntaxpruefung,
# Readback; bei Syntaxfehlern automatische Wiederherstellung aus der Sicherung. Andere Zeilen bleiben unveraendert.
[CmdletBinding()]
param([switch]$Apply)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$Root  = 'C:\Carpuncle Cloud\Lana KI'
$Ziel  = Join-Path $Root 'scripts\Import-LanaApiEnv.ps1'
$Audit = Join-Path $Root 'audit'
$Alt   = 'Remove-Item $file.FullName -Force'
$Neu   = 'Write-Host ("Quelle bleibt erhalten (A-20261201-ENV-FIX): {0}" -f $file.Name)'

foreach ($p in @($Ziel, $Audit)) { if (-not (Test-Path -LiteralPath $p)) { Write-Host "BLOCKED: nicht gefunden: $p"; exit 2 } }

function Test-Syntax([string]$Text) {
    $tokens = $null; $fehler = $null
    $null = [System.Management.Automation.Language.Parser]::ParseInput($Text, [ref]$tokens, [ref]$fehler)
    return @($fehler).Count
}

$bytes  = [IO.File]::ReadAllBytes($Ziel)
$mitBom = $bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF
if ($bytes.Length -ge 2 -and (($bytes[0] -eq 0xFF -and $bytes[1] -eq 0xFE) -or ($bytes[0] -eq 0xFE -and $bytes[1] -eq 0xFF))) {
    Write-Host 'BLOCKED: Datei ist UTF-16 kodiert; automatische Ersetzung wuerde die Kodierung aendern'; exit 2
}
$text   = [IO.File]::ReadAllText($Ziel)
if ($text.Contains([char]0xFFFD)) { Write-Host 'BLOCKED: Datei ist nicht sauber UTF-8 lesbar; nichts geaendert'; exit 2 }
$hashVor = (Get-FileHash -LiteralPath $Ziel -Algorithm SHA256).Hash
$anzahl = ([regex]::Matches($text, [regex]::Escape($Alt))).Count

Write-Host "Datei     : $Ziel"
Write-Host "SHA-256   : $hashVor"
Write-Host "Syntax    : $(Test-Syntax $text) Fehler"
Write-Host "Fundstellen der Loeschanweisung: $anzahl"
$nr = 0
foreach ($zeile in ($text -split "`r?`n")) {
    $nr++
    if ($zeile -match 'Remove-Item') {
        $kurz = $zeile.Trim(); if ($kurz.Length -gt 160) { $kurz = $kurz.Substring(0, 160) + ' ...' }
        $mark = if ($zeile.Contains($Alt)) { 'ERSETZEN' } else { 'bleibt  ' }
        Write-Host ("  {0}  Zeile {1,4}: {2}" -f $mark, $nr, $kurz)
    }
}
if ($anzahl -eq 0) { Write-Host 'status=NO_CHANGE | changes_applied=false (Loeschanweisung nicht vorhanden)'; exit 0 }
Write-Host ''
Write-Host "Alt: $Alt"
Write-Host "Neu: $Neu"

$neuText = $text.Replace($Alt, $Neu)
$syntaxNeu = Test-Syntax $neuText
if ($syntaxNeu -gt 0) { Write-Host "BLOCKED: Ersetzung ergaebe $syntaxNeu Syntaxfehler; nichts geaendert"; exit 2 }

if (-not $Apply) {
    Write-Host "status=DRYRUN | changes_applied=false | Syntax nach Ersetzung: 0 Fehler | zum Ausfuehren: -Apply"
    exit 3
}
if ((Read-Host 'Loeschanweisung ersetzen? Zum Ausfuehren JA eingeben') -cne 'JA') { Write-Host 'Abgebrochen, nichts geaendert.'; exit 1 }

$sicherDir = Join-Path $Audit ('import-env-fix-{0}' -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
$null = New-Item -ItemType Directory -Path $sicherDir
$sicherung = Join-Path $sicherDir 'Import-LanaApiEnv.ps1'
[IO.File]::WriteAllBytes($sicherung, $bytes)
if ((Get-FileHash -LiteralPath $sicherung -Algorithm SHA256).Hash -ne $hashVor) { Write-Host 'BLOCKED: Sicherung weicht ab; nichts geaendert'; exit 2 }

[IO.File]::WriteAllText($Ziel, $neuText, [Text.UTF8Encoding]::new($mitBom))

$rbText = [IO.File]::ReadAllText($Ziel)
$ok = ((Test-Syntax $rbText) -eq 0) -and (-not $rbText.Contains($Alt)) -and ($rbText.Contains($Neu))
if (-not $ok) {
    [IO.File]::WriteAllBytes($Ziel, $bytes)
    Write-Host "FAIL: Readback nicht bestanden, Originaldatei wiederhergestellt aus $sicherung"
    exit 1
}
$hashNach = (Get-FileHash -LiteralPath $Ziel -Algorithm SHA256).Hash
Write-Host "Sicherung : $sicherung"
Write-Host "SHA-256 neu: $hashNach"
Write-Host "status=APPLIED | changes_applied=true | readback=PASS (Syntax 0 Fehler, Loeschanweisung entfernt) | ruecknahme=Sicherung zurueckkopieren"
exit 0
