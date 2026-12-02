#Requires -Version 7
# Auftrags-ID: A-20261124-STEUERUNG
# Startet scripts\lana_steuerung.py mit dem Projekt-Python auf carpuncle-pc.
#
#   -Modus Audit    R0: Revision, Soll-/Ist-Hashes, Schreiber, Claims, Transaktionen, beide
#                   Schreibwege (statisch), Projektstamm. Schreibt nur einen Pruefbericht nach audit\.
#                   -MitSyncRead fuehrt zusaetzlich 'lana_master_sync.py read' aus.
#   -Modus Merken   R2: Arbeitsregeln vom 24.11.2026 ueber lana_master_sync.py in den Master-State.
#                   Laeuft nur ohne offene Konflikte: DryRun, Diff, Freigabe (Abfrage 'JA' oder
#                   -Freigabe), Sicherung nach audit\, Apply, Readback, Verify.
#                   -SchreibwegEntschieden nur setzen, wenn Thomas lana_master_sync.py als einzigen
#                   Schreibweg festgelegt hat.
[CmdletBinding()]
param(
    [ValidateSet('Audit', 'Merken')]
    [string]$Modus = 'Audit',
    [switch]$Freigabe,
    [switch]$SchreibwegEntschieden,
    [switch]$MitSyncRead
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$Root   = 'C:\Carpuncle Cloud\Lana KI'
$Python = 'C:\Carpuncle Cloud\Tools\Python312\python.exe'
$Core   = Join-Path $Root 'scripts\lana_steuerung.py'

foreach ($Pfad in @($Root, $Python, $Core)) {
    if (-not (Test-Path -LiteralPath $Pfad)) {
        Write-Host "BLOCKED: nicht gefunden: $Pfad"
        exit 2
    }
}

$Argumente = @('-B', $Core, $Modus.ToLowerInvariant(), '--root', $Root, '--python', $Python)
if ($Freigabe) { $Argumente += '--freigabe' }
if ($SchreibwegEntschieden) { $Argumente += '--schreibweg-entschieden' }
if ($MitSyncRead) { $Argumente += '--mit-sync-read' }

& $Python @Argumente
exit $LASTEXITCODE
