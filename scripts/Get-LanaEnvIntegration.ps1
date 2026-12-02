# Auftrags-ID: A-20261201-ENV-INTEGRATION (R0, nur lesen)
# Zeigt, welche Variablen aus C:\Carpuncle Cloud\Lana KI\env als gleichnamige Secrets/Variablen in den
# Cloudflare-Workern stehen, welche nur im ENV-Ordner liegen und welche nur in Cloudflare.
# Gibt nur Namen aus, nie Werte. Cloudflare liefert Secret-Werte nicht zurueck: "Name gleich" heisst nicht "Wert gleich".
# Ergebnis zusaetzlich als JSON unter audit\env-integration-<zeit>.json (neue Datei, nichts wird ueberschrieben).
# Standard: nur der aktive ENV-Bestand. Unterordner, die mit . oder _ beginnen (.trash, _eingang, _quarantaene-*),
# werden nur gezaehlt; mit -MitArchiv werden sie wie bisher vollstaendig aufgelistet.
[CmdletBinding()]
param([switch]$MitArchiv)
& {
    Set-StrictMode -Version Latest
    $ErrorActionPreference = 'Stop'
    if ($PSVersionTable.PSVersion.Major -lt 7) { Write-Host 'BLOCKED: PowerShell 7 erforderlich'; return }

    $Root   = 'C:\Carpuncle Cloud\Lana KI'
    $EnvDir = Join-Path $Root 'env'
    $Audit  = Join-Path $Root 'audit'
    $CfEnv  = Join-Path $EnvDir 'cloudflare.env'
    foreach ($p in @($Root, $EnvDir, $Audit, $CfEnv)) {
        if (-not (Test-Path -LiteralPath $p)) { Write-Host "BLOCKED: nicht gefunden: $p"; return }
    }

    # 1. Variablennamen aus allen ENV-Dateien (Werte werden nicht gespeichert)
    $envNamen = @{}
    $unlesbar = 0
    $alle = @(Get-ChildItem -LiteralPath $EnvDir -File -Recurse | Where-Object { $_.Name -match '(?i)\.env($|\.)|^\.env' })
    $istArchiv = { param($f) ([IO.Path]::GetRelativePath($EnvDir, $f.FullName) -split '[\\/]')[0] -match '^[._]' -and ([IO.Path]::GetRelativePath($EnvDir, $f.FullName) -split '[\\/]').Count -gt 1 }
    $archiv  = @($alle | Where-Object { & $istArchiv $_ })
    $dateien = if ($MitArchiv) { $alle } else { @($alle | Where-Object { -not (& $istArchiv $_) }) }
    foreach ($f in $dateien) {
        $rel = [IO.Path]::GetRelativePath($EnvDir, $f.FullName)
        try {
            foreach ($zeile in [IO.File]::ReadLines($f.FullName)) {
                if ($zeile -match '^\s*(?:export\s+)?([A-Za-z_][A-Za-z0-9_]*)\s*=') {
                    $n = $Matches[1].ToUpperInvariant()
                    if (-not $envNamen.ContainsKey($n)) { $envNamen[$n] = [Collections.Generic.List[string]]::new() }
                    if (-not $envNamen[$n].Contains($rel)) { $envNamen[$n].Add($rel) }
                }
            }
        } catch { $unlesbar++ }
    }

    # 2. Cloudflare-Token aus cloudflare.env (nur im Speicher, nie ausgegeben)
    $kandidaten = [Collections.Generic.List[object]]::new()
    foreach ($zeile in [IO.File]::ReadLines($CfEnv)) {
        if ($zeile -match '^\s*(?:export\s+)?(CLOUDFLARE_API_TOKEN|CLOUDFLARE_ACCOUNT_API_TOKEN)\s*=\s*(.*)$') {
            $name = $Matches[1]; $wert = $Matches[2].Trim()
            if ($wert -match '^"(.*)"$' -or $wert -match "^'(.*)'$") { $wert = $Matches[1] } else { $wert = ($wert -split '\s+#')[0].Trim() }
            if ($wert) { $kandidaten.Add([pscustomobject]@{ Name = $name; Wert = $wert }) }
        }
    }
    if ($kandidaten.Count -eq 0) { Write-Host 'BLOCKED: kein CLOUDFLARE_API_TOKEN / CLOUDFLARE_ACCOUNT_API_TOKEN in cloudflare.env'; return }

    function Invoke-Cf([string]$Pfad, [string]$Token) {
        Invoke-RestMethod -Method Get -Uri ('https://api.cloudflare.com/client/v4' + $Pfad) -Headers @{ Authorization = "Bearer $Token" } -TimeoutSec 30
    }

    $cf = $null
    foreach ($k in $kandidaten) {
        try { $konten = @((Invoke-Cf '/accounts' $k.Wert).result) } catch { continue }
        foreach ($a in $konten) {
            try {
                $ws = @((Invoke-Cf "/accounts/$($a.id)/workers/scripts" $k.Wert).result | Where-Object { $_ })
                if ($ws.Count -gt 0) { $cf = [pscustomobject]@{ Token = $k.Wert; TokenName = $k.Name; Konto = $a.id; KontoName = $a.name; Worker = $ws }; break }
            } catch { }
        }
        if ($cf) { break }
    }
    if (-not $cf) { Write-Host 'BLOCKED: kein Token aus cloudflare.env kann Worker lesen'; return }

    # 3. Bindungsnamen je Worker
    $typen = @('secret_text', 'secret_key', 'plain_text')
    $inCf = @{}
    $workerBericht = [ordered]@{}
    foreach ($w in ($cf.Worker | Sort-Object id)) {
        try {
            $b = @((Invoke-Cf "/accounts/$($cf.Konto)/workers/scripts/$($w.id)/settings" $cf.Token).result.bindings | Where-Object { $_ })
            $namen = @($b | Where-Object { $_.type -in $typen } | ForEach-Object { $_.name })
            $workerBericht[$w.id] = $namen
            foreach ($n in $namen) {
                $u = $n.ToUpperInvariant()
                if (-not $inCf.ContainsKey($u)) { $inCf[$u] = [Collections.Generic.List[string]]::new() }
                $inCf[$u].Add($w.id)
            }
        } catch { $workerBericht[$w.id] = 'NICHT_LESBAR' }
    }

    # 4. Abgleich
    $integriert = @($envNamen.Keys | Where-Object { $inCf.ContainsKey($_) } | Sort-Object)
    $nurCf      = @($inCf.Keys | Where-Object { -not $envNamen.ContainsKey($_) } | Sort-Object)
    $messenger  = @(@($envNamen.Keys) + @($inCf.Keys) | Where-Object { $_ -match 'TELEGRAM|DISCORD' } | Sort-Object -Unique)

    Write-Host ''
    Write-Host "ENV-Ordner: $($dateien.Count) Dateien ausgewertet, $($envNamen.Count) Variablennamen, unlesbar: $unlesbar"
    Write-Host "Archiv-/Quarantaene-Unterordner (., _): $($archiv.Count) Dateien $(if ($MitArchiv) { 'mit ausgewertet' } else { 'nur gezaehlt (-MitArchiv fuer Details)' })"
    Write-Host "Cloudflare: Konto '$($cf.KontoName)', Token $($cf.TokenName) (Wert nicht ausgegeben), $($workerBericht.Count) Worker gelesen"
    Write-Host ''
    Write-Host "In Workern integriert (Name gleich, Wert NICHT vergleichbar): $($integriert.Count)"
    $integriert | ForEach-Object { [pscustomobject]@{ Variable = $_; Worker = ($inCf[$_] -join ', '); 'ENV-Datei' = ($envNamen[$_] -join ', ') } } | Format-Table -AutoSize -Wrap
    Write-Host "Worker-Secrets ohne gleichnamigen ENV-Eintrag: $($nurCf.Count)"
    $nurCf | ForEach-Object { [pscustomobject]@{ Variable = $_; Worker = ($inCf[$_] -join ', ') } } | Format-Table -AutoSize -Wrap
    Write-Host 'Telegram / Discord:'
    if ($messenger.Count -eq 0) {
        Write-Host '  keine TELEGRAM- oder DISCORD-Variable im ENV-Ordner und in keinem Worker'
    } else {
        $messenger | ForEach-Object {
            [pscustomobject]@{
                Variable    = $_
                'ENV-Datei' = if ($envNamen.ContainsKey($_)) { $envNamen[$_] -join ', ' } else { '-' }
                Worker      = if ($inCf.ContainsKey($_)) { $inCf[$_] -join ', ' } else { 'nicht integriert' }
            }
        } | Format-Table -AutoSize -Wrap
    }

    # 5. Bericht (nur Namen) und Readback
    $out = Join-Path $Audit ('env-integration-{0}.json' -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
    if (Test-Path -LiteralPath $out) { Write-Host "BLOCKED: Bericht existiert bereits: $out"; return }
    [ordered]@{
        auftrag          = 'A-20261201-ENV-INTEGRATION'
        erstellt         = (Get-Date).ToString('o')
        env_dateien      = $dateien.Count
        archiv_dateien   = $archiv.Count
        mit_archiv       = [bool]$MitArchiv
        env_unlesbar     = $unlesbar
        cloudflare_konto = $cf.KontoName
        worker           = $workerBericht
        integriert       = @($integriert | ForEach-Object { [ordered]@{ name = $_; worker = @($inCf[$_]); dateien = @($envNamen[$_]) } })
        nur_cloudflare   = $nurCf
        nur_env_anzahl   = @($envNamen.Keys | Where-Object { -not $inCf.ContainsKey($_) }).Count
        messenger        = $messenger
        hinweis          = 'Nur Namen. Werte weder ausgegeben noch gespeichert noch verglichen.'
    } | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $out -Encoding utf8NoBOM
    $null = Get-Content -LiteralPath $out -Raw | ConvertFrom-Json
    Write-Host ''
    Write-Host "status=R0_OK | changes_applied=false | secrets_printed=false | bericht=$out"
}
