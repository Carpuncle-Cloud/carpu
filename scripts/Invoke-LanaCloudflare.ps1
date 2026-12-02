#Requires -Version 7
# Auftrags-ID: A-20261125-CLOUDFLARE (LANA-012.01)
# Cloudflare-Inventur (R0, nur GET) und Setup-Plan (DryRun) mit dem Token aus dem ENV-Ordner.
#   -Modus Inventur   Bestand lesen, Bericht nach audit\cloudflare-inventur-<zeit>.json
#   -Modus SetupPlan  zusaetzlich Ist und naechster Schritt je LANA-012-Teilaufgabe
# Durchsucht den ENV-Ordner (alle *.env ausser combined.env/misc.env) nach *API_TOKEN*-Variablen, prueft jedes
# Token und nutzt nur aktive; nie Global API Key, Admin-, God-Mode- oder Tunnel-Tokens. Gibt keine Werte aus.
[CmdletBinding()]
param(
    [ValidateSet('Inventur', 'SetupPlan')]
    [string]$Modus = 'Inventur',
    [string]$KontoName,
    [string]$EnvPfad = 'C:\Carpuncle Cloud\Lana KI\env'
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$Root    = 'C:\Carpuncle Cloud\Lana KI'
$Python  = 'C:\Carpuncle Cloud\Tools\Python312\python.exe'
$Core    = Join-Path $Root 'scripts\lana_cloudflare.py'
$EnvFile = $EnvPfad.TrimEnd('\')
$EnvRoot = Join-Path $Root 'env'
if (-not ($EnvFile -ieq $EnvRoot -or $EnvFile.StartsWith($EnvRoot + '\', [StringComparison]::OrdinalIgnoreCase))) {
    Write-Host "BLOCKED: ENV-Pfad muss $EnvRoot sein oder darunter liegen: $EnvFile"
    exit 2
}

foreach ($Pfad in @($Root, $Python, $Core, $EnvFile)) {
    if (-not (Test-Path -LiteralPath $Pfad)) {
        Write-Host "BLOCKED: nicht gefunden: $Pfad"
        exit 2
    }
}

$Argumente = @('-B', $Core, ($Modus -eq 'SetupPlan' ? 'setup-plan' : 'inventur'), '--root', $Root, '--env', $EnvFile)
if ($KontoName) { $Argumente += @('--konto-name', $KontoName) }

& $Python @Argumente
exit $LASTEXITCODE
