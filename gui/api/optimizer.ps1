function Invoke-optimizerAction([string]$action, $argsObj) {
    switch ($action) {
        'clean_scan' { return Scan-CleanTargets }
        'startup_list' { return Get-StartupItems }
        'services_list' { return Get-ServicesList }
        'perf_read' { return Get-PerfSettings }
        'debloat_list' { return Get-DebloatList }
        default { return [pscustomobject]@{ ok = $false; error = "Unknown action: $action" } }
    }
}

function Get-FolderSizeSafe([string]$p) {
    if (-not $p -or -not (Test-Path -LiteralPath $p)) { return [int64]0 }
    try {
        $sum = (Get-ChildItem -LiteralPath $p -File -Recurse -Force -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum).Sum
        return [int64]$sum
    } catch { return [int64]0 }
}

function Scan-CleanTargets {
    $targets = @(
        @{ id='user_temp'; name='User Temp Files'; path=$env:TEMP; desc='Temporary files created by user applications' },
        @{ id='win_temp'; name='Windows Temp'; path="$env:SystemRoot\Temp"; desc='System-wide temporary files' },
        @{ id='prefetch'; name='Windows Prefetch'; path="$env:SystemRoot\Prefetch"; desc='Cached application launch traces' },
        @{ id='wu_cache'; name='Windows Update Cache'; path="$env:SystemRoot\SoftwareDistribution\Download"; desc='Downloaded Windows Update installers' },
        @{ id='crash_dumps'; name='Crash Dumps'; path="$env:LOCALAPPDATA\CrashDumps"; desc='Application crash minidumps' },
        @{ id='d3d_cache'; name='DirectX Shader Cache'; path="$env:LOCALAPPDATA\D3DSCache"; desc='Compiled GPU shader cache' },
        @{ id='thumb_cache'; name='Thumbnail Cache'; path="$env:LOCALAPPDATA\Microsoft\Windows\Explorer"; desc='Explorer icon & thumbnail cache files' }
    )
    $items = @()
    foreach ($t in $targets) {
        $bytes = Get-FolderSizeSafe $t.path
        $items += [pscustomobject]@{
            id = $t.id
            name = $t.name
            path = $t.path
            desc = $t.desc
            bytes = $bytes
            mb = [math]::Round($bytes / 1MB, 1)
        }
    }
    return [pscustomobject]@{ ok = $true; items = $items }
}

function Get-StartupItems {
    $items = @()
    $regRoots = @(
        @{ path='HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'; scope='HKCU' },
        @{ path='HKLM:\Software\Microsoft\Windows\CurrentVersion\Run'; scope='HKLM' }
    )
    foreach ($rr in $regRoots) {
        if (-not (Test-Path $rr.path)) { continue }
        $props = Get-ItemProperty $rr.path -ErrorAction SilentlyContinue
        $disPath = $rr.path -replace '\\Run$', '\Explorer\StartupApproved\Run'
        $disProps = if (Test-Path $disPath) { Get-ItemProperty $disPath -ErrorAction SilentlyContinue } else { $null }
        foreach ($p in $props.PSObject.Properties) {
            if ($p.Name -in @('PSPath','PSParentPath','PSChildName','PSDrive','PSProvider')) { continue }
            $enabled = $true
            if ($disProps -and $disProps.PSObject.Properties[$p.Name]) {
                $bytes = $disProps.($p.Name)
                if ($bytes -is [byte[]] -and $bytes.Length -ge 1 -and $bytes[0] -eq 3) { $enabled = $false }
            }
            $items += [pscustomobject]@{
                name = $p.Name
                command = [string]$p.Value
                scope = $rr.scope
                regPath = $rr.path
                enabled = $enabled
            }
        }
    }
    return [pscustomobject]@{ ok = $true; items = $items }
}

function Get-ServicesList {
    $svcs = @(Get-Service -ErrorAction SilentlyContinue | Sort-Object DisplayName | ForEach-Object {
        [pscustomobject]@{
            name = $_.Name
            display = $_.DisplayName
            status = [string]$_.Status
            startType = [string]$_.StartType
        }
    })
    return [pscustomobject]@{ ok = $true; items = $svcs }
}

function Get-PerfSettings {
    $plan = ''
    try {
        $out = & powercfg.exe /getactivescheme 2>$null | Out-String
        if ($out -match '\(([^)]+)\)') { $plan = $Matches[1] }
    } catch { }

    $gameMode = $true
    try {
        $gm = Get-ItemProperty 'HKCU:\Software\Microsoft\GameBar' -ErrorAction SilentlyContinue
        if ($null -ne $gm.AllowAutoGameMode) { $gameMode = ($gm.AllowAutoGameMode -eq 1) }
    } catch { }

    $hags = $false
    try {
        $g = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' -ErrorAction SilentlyContinue
        if ($g.HwSchMode -eq 2) { $hags = $true }
    } catch { }

    return [pscustomobject]@{
        ok = $true
        powerPlan = $plan
        gameMode = $gameMode
        hags = $hags
    }
}

function Get-DebloatList {
    $tweaks = @(
        @{ id='bing_search'; name='Disable Bing in Start Search'; desc='Stops Start menu from sending local searches to Bing'; reg='HKCU:\Software\Policies\Microsoft\Windows\Explorer'; prop='DisableSearchBoxSuggestions'; onVal=1; offVal=0 },
        @{ id='copilot'; name='Disable Windows Copilot Button'; desc='Hides Copilot button and policy on taskbar'; reg='HKCU:\Software\Policies\Microsoft\Windows\WindowsCopilot'; prop='TurnOffWindowsCopilot'; onVal=1; offVal=0 },
        @{ id='widgets'; name='Disable Widgets / News'; desc='Turns off Taskbar Widgets board'; reg='HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; prop='TaskbarDa'; onVal=0; offVal=1 },
        @{ id='start_ads'; name='Disable Start Suggestions'; desc='Turns off suggested apps & tips in Start'; reg='HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'; prop='SubscribedContent-338388Enabled'; onVal=0; offVal=1 },
        @{ id='lock_ads'; name='Disable Lock Screen Tips'; desc='Turns off Windows Spotlight fun facts and tips'; reg='HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'; prop='RotatingLockScreenOverlayEnabled'; onVal=0; offVal=1 },
        @{ id='fast_startup'; name='Show File Extensions'; desc='Always display known file extensions in Explorer'; reg='HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; prop='HideFileExt'; onVal=0; offVal=1 }
    )
    $out = @()
    foreach ($t in $tweaks) {
        $active = $false
        try {
            if (Test-Path $t.reg) {
                $v = (Get-ItemProperty -Path $t.reg -Name $t.prop -ErrorAction SilentlyContinue).($t.prop)
                if ($null -ne $v -and [int]$v -eq $t.onVal) { $active = $true }
            }
        } catch { }
        $out += [pscustomobject]@{ id = $t.id; name = $t.name; desc = $t.desc; active = $active }
    }
    return [pscustomobject]@{ ok = $true; items = $out }
}
