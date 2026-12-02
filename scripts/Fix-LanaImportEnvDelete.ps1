#Requires -Version 7
# Auftrags-ID: A-20261201-ENV-FIX (P1, Reparatur mit Sicherung)
# Ersetzt in scripts\Import-LanaApiEnv.ps1 genau die Anweisung  Remove-Item $file.FullName -Force
# durch eine Meldung "Quelle bleibt erhalten". Aendert nur, wenn die Datei exakt dem geprueften Stand
# (SHA-256 vom 01.12.2026) entspricht und die Anweisung genau einmal vorkommt. Vorher Sicherung nach audit\,
# danach Syntaxpruefung und Readback; bei Fehler wird das Original zurueckgeschrieben.
param(
    [string]$Root   = 'C:\Carpuncle Cloud\Lana KI',
    [string]$Erwart = 'AB8D01E911638C1C61C23964C8D773C26062FADA3D014F07716A0B0FD3C50638'
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$Ziel  = Join-Path $Root 'scripts' 'Import-LanaApiEnv.ps1'
$Audit = Join-Path $Root 'audit'
$Alt   = 'Remove-Item $file.FullName -Force'
$Neu   = 'Write-Host ("Quelle bleibt erhalten (A-20261201-ENV-FIX): {0}" -f $file.Name)'

function Get-Syntaxfehler([string]$Text) {
    $t = $null; $f = $null
    $null = [Management.Automation.Language.Parser]::ParseInput($Text, [ref]$t, [ref]$f)
    return @($f).Count
}

foreach ($p in @($Ziel, $Audit)) {
    if (-not (Test-Path -LiteralPath $p)) { Write-Host "BLOCKED: nicht gefunden: $p"; return }
}

$bytes = [IO.File]::ReadAllBytes($Ziel)
$hash  = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes))
$bom   = $bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF
$start = if ($bom) { 3 } else { 0 }
$text  = [Text.UTF8Encoding]::new($false, $true).GetString($bytes, $start, $bytes.Length - $start)

if ($hash -ne $Erwart) {
    if (-not $text.Contains($Alt) -and $text.Contains($Neu)) {
        Write-Host "status=NO_CHANGE | Loeschanweisung bereits ersetzt | SHA-256: $hash"
    } else {
        Write-Host "BLOCKED: Datei weicht vom geprueften Stand ab (SHA-256 $hash). Nichts geaendert."
    }
    return
}
$anzahl = ([regex]::Matches($text, [regex]::Escape($Alt))).Count
if ($anzahl -ne 1) { Write-Host "BLOCKED: $anzahl Fundstellen statt 1. Nichts geaendert."; return }
$neuText = $text.Replace($Alt, $Neu)
if ((Get-Syntaxfehler $neuText) -gt 0) { Write-Host 'BLOCKED: Ersetzung ergaebe Syntaxfehler. Nichts geaendert.'; return }

$sicherDir = Join-Path $Audit ('import-env-fix-{0}' -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
$null = New-Item -ItemType Directory -Path $sicherDir
$sicherung = Join-Path $sicherDir 'Import-LanaApiEnv.ps1'
[IO.File]::WriteAllBytes($sicherung, $bytes)
if ((Get-FileHash -LiteralPath $sicherung -Algorithm SHA256).Hash -ne $Erwart) {
    Write-Host 'BLOCKED: Sicherung weicht ab. Nichts geaendert.'; return
}

[IO.File]::WriteAllText($Ziel, $neuText, [Text.UTF8Encoding]::new($bom))

$rb = [IO.File]::ReadAllText($Ziel)
if ((Get-Syntaxfehler $rb) -ne 0 -or $rb.Contains($Alt) -or -not $rb.Contains($Neu)) {
    [IO.File]::WriteAllBytes($Ziel, $bytes)
    Write-Host "FAIL: Readback nicht bestanden, Original wiederhergestellt. Sicherung: $sicherung"
    return
}
Write-Host "Sicherung  : $sicherung"
Write-Host "SHA-256 neu: $((Get-FileHash -LiteralPath $Ziel -Algorithm SHA256).Hash)"
Write-Host 'status=APPLIED | changes_applied=true | readback=PASS (Syntax 0 Fehler, Loeschanweisung ersetzt) | secrets_printed=false'
Write-Host 'Ruecknahme: Sicherung nach scripts\Import-LanaApiEnv.ps1 zurueckkopieren.'
