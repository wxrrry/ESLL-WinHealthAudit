# WinHealthAudit window - local launcher.
# Runs the engine in a PowerShell job, keeps progress, result and settings in
# memory and serves the page over a loopback-only HTTP server. The window is
# an Edge --app window, so it behaves like a desktop application.
#
# Started by WinHealthAudit.exe (which passes -Engine and -Launcher)
# or directly for development:
#
#   .\app.ps1              start, open the window
#   .\app.ps1 -NoBrowser   server only (for testing)
#   ctrl+c                 stop

param(
    [int]$Days = 14,
    [int]$Port = 8777,
    [string]$Engine = '',
    [string]$Launcher = '',
    [switch]$NoBrowser
)

$ErrorActionPreference = 'Stop'

$guiDir  = Split-Path -Parent $MyInvocation.MyCommand.Path
$rootDir = Split-Path -Parent $guiDir
if (-not $Engine) {
    $Engine = Join-Path $rootDir 'bin\WinHealthAudit.Core.exe'
    if (-not (Test-Path $Engine)) {
        $side = Join-Path $rootDir 'WinHealthAudit.Core.exe'
        if (Test-Path $side) { $Engine = $side }
    }
}
$reports = Join-Path $rootDir 'reports'
$page    = Join-Path $guiDir 'index.html'
$html    = [System.IO.File]::ReadAllBytes($page)

$settingsDir  = Join-Path $env:LOCALAPPDATA 'WinHealthAudit'
$settingsPath = Join-Path $settingsDir 'settings.json'
$lastPath     = Join-Path $settingsDir 'last-result.json'
$historyDir   = Join-Path $settingsDir 'history'
$historyPath  = Join-Path $settingsDir 'history.json'

$script:appVersion    = '2.2.1'
$script:githubRepo    = 'wxrrry/ESLL-WinHealthAudit'
$script:updateCache   = $null
$script:updateCacheAt = [datetime]::MinValue

function Compare-SemVer([string]$a, [string]$b) {
    $pa = @($a.TrimStart('v', 'V').Split('-')[0].Split('.') | ForEach-Object { $n = 0; [void][int]::TryParse($_, [ref]$n); $n })
    $pb = @($b.TrimStart('v', 'V').Split('-')[0].Split('.') | ForEach-Object { $n = 0; [void][int]::TryParse($_, [ref]$n); $n })
    $len = [Math]::Max($pa.Count, $pb.Count)
    for ($i = 0; $i -lt $len; $i++) {
        $va = if ($i -lt $pa.Count) { $pa[$i] } else { 0 }
        $vb = if ($i -lt $pb.Count) { $pb[$i] } else { 0 }
        if ($va -gt $vb) { return 1 }
        if ($va -lt $vb) { return -1 }
    }
    return 0
}

function Get-ReleaseHistory {
    $notesDirs = @(
        (Join-Path $guiDir 'notes'),
        (Join-Path $PSScriptRoot 'notes'),
        (Join-Path $rootDir 'docs\release-notes'),
        (Join-Path $env:LOCALAPPDATA 'WinHealthAudit\gui\notes'),
        (Join-Path $env:LOCALAPPDATA 'WinHealthAudit\notes')
    )
    $dir = $notesDirs | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
    if (-not $dir) { return [pscustomobject]@{ ok = $true; current = $script:appVersion; items = @() } }

    $files = Get-ChildItem -LiteralPath $dir -Filter "v*.md" -ErrorAction SilentlyContinue
    $items = @()
    foreach ($f in $files) {
        $tag = [string]$f.BaseName
        $ver = [string]$tag.TrimStart('v', 'V')
        $raw = Get-Content -LiteralPath $f.FullName -Raw -Encoding UTF8 -ErrorAction SilentlyContinue
        $content = if ($null -ne $raw) { [string]$raw } else { '' }
        $items += [pscustomobject]@{
            tag     = $tag
            version = $ver
            notes   = $content
        }
    }
    $sorted = @($items | Sort-Object {
        $parts = $_.version.Split('.')
        $maj = 0; $min = 0; $patch = 0
        if ($parts.Length -ge 1) { [void][int]::TryParse($parts[0], [ref]$maj) }
        if ($parts.Length -ge 2) { [void][int]::TryParse($parts[1], [ref]$min) }
        if ($parts.Length -ge 3) { [void][int]::TryParse($parts[2], [ref]$patch) }
        ($maj * 1000000) + ($min * 1000) + $patch
    } -Descending)
    return [pscustomobject]@{ ok = $true; current = $script:appVersion; items = $sorted }
}

function Get-UpdateInfo([bool]$force = $false) {
    $now = Get-Date
    if (-not $force -and $script:updateCache -and ($now - $script:updateCacheAt).TotalMinutes -lt 10) {
        return $script:updateCache
    }
    try {
        try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 -bor [Net.SecurityProtocolType]::Tls13 } catch {
            try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch { }
        }
        $uri = "https://api.github.com/repos/$($script:githubRepo)/releases/latest"
        $headers = @{ 'User-Agent' = "WinHealthAudit/$($script:appVersion)"; 'Accept' = 'application/vnd.github+json' }
        $rel = Invoke-RestMethod -Uri $uri -Headers $headers -TimeoutSec 5 -UseBasicParsing -ErrorAction Stop
        $latestTag = [string]$rel.tag_name
        $latestVer = $latestTag.TrimStart('v', 'V')
        $hasUpdate = (Compare-SemVer $latestVer $script:appVersion) -gt 0

        $setupUrl = ''
        $sha256Url = ''
        if ($rel.assets) {
            $exeAsset = $rel.assets | Where-Object { $_.name -match 'Setup.*\.exe$' -or $_.name -match '\.exe$' } | Select-Object -First 1
            if ($exeAsset -and $exeAsset.browser_download_url) {
                $setupUrl = [string]$exeAsset.browser_download_url
            }
            $sumAsset = $rel.assets | Where-Object { $_.name -match 'SHA256SUMS' } | Select-Object -First 1
            if ($sumAsset -and $sumAsset.browser_download_url) {
                $sha256Url = [string]$sumAsset.browser_download_url
            }
        }
        $pageUrl = if ($rel.html_url) { [string]$rel.html_url } else { "https://github.com/$($script:githubRepo)/releases/latest" }
        if (-not $setupUrl) { $setupUrl = $pageUrl }

        $res = [pscustomobject]@{
            ok          = $true
            current     = $script:appVersion
            latest      = $latestVer
            tag         = $latestTag
            hasUpdate   = $hasUpdate
            name        = [string]$rel.name
            body        = [string]$rel.body
            url         = $pageUrl
            downloadUrl = $setupUrl
            sha256Url   = $sha256Url
            publishedAt = [string]$rel.published_at
        }
        $script:updateCache = $res
        $script:updateCacheAt = $now
        return $res
    } catch {
        return [pscustomobject]@{
            ok        = $false
            current   = $script:appVersion
            hasUpdate = $false
            error     = $_.Exception.Message
        }
    }
}

# --- settings ------------------------------------------------------------

function Merge-Settings($loaded) {
    $s = [pscustomobject]@{
        days             = 14
        autoRun          = $false
        lang             = 'en'
        out              = ''
        startWithWindows = $false
        notify           = $true
        rerun            = 0
        hidden           = @()
    }

    if ($loaded) {
        foreach ($name in @($s.PSObject.Properties.Name)) {
            if ($loaded.PSObject.Properties[$name]) { $s.$name = $loaded.$name }
        }
    }

    $s.days = [Math]::Min(365, [Math]::Max(1, [int]$s.days))
    if ($s.lang -ne 'ru') { $s.lang = 'en' }
    if (@(0, 1, 4, 12) -notcontains [int]$s.rerun) { $s.rerun = 0 }
    return $s
}

$loaded = $null
if (Test-Path $settingsPath) {
    try { $loaded = Get-Content $settingsPath -Raw | ConvertFrom-Json } catch { }
}
$script:settings = Merge-Settings $loaded

function Save-Settings {
    New-Item -ItemType Directory -Path $settingsDir -Force | Out-Null
    $script:settings | ConvertTo-Json -Depth 6 | Set-Content $settingsPath -Encoding UTF8
}

function Apply-Startup($enabled) {
    $runKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'

    if ($enabled) {
        $command = if ($Launcher) {
            '"' + $Launcher + '"'
        } else {
            'powershell.exe -NoProfile -ExecutionPolicy Bypass -File "' + $PSCommandPath + '"'
        }
        Set-ItemProperty -Path $runKey -Name 'WinHealthAudit' -Value $command
    } else {
        Remove-ItemProperty -Path $runKey -Name 'WinHealthAudit' -ErrorAction SilentlyContinue
    }
}

function Write-Settings($query) {
    foreach ($pair in ($query -split '&')) {
        if (-not $pair) { continue }
        $kv = $pair -split '=', 2
        $name  = [Uri]::UnescapeDataString($kv[0])
        $value = if ($kv.Count -gt 1) { [Uri]::UnescapeDataString($kv[1]) } else { '' }

        switch ($name) {
            'days' {
                $script:settings.days = [Math]::Min(365, [Math]::Max(1, [int]$value))
                $script:days = $script:settings.days
            }
            'autoRun'          { $script:settings.autoRun = ($value -eq '1' -or $value -eq 'true') }
            'lang'             { $script:settings.lang = if ($value -eq 'ru') { 'ru' } else { 'en' } }
            'out'              { $script:settings.out = $value }
            'notify'           { $script:settings.notify = ($value -eq '1' -or $value -eq 'true') }
            'rerun' {
                $hours = [int]$value
                if (@(0, 1, 4, 12) -notcontains $hours) { $hours = 0 }
                $script:settings.rerun = $hours
            }
            'startWithWindows' {
                $script:settings.startWithWindows = ($value -eq '1' -or $value -eq 'true')
                Apply-Startup $script:settings.startWithWindows
            }
        }
    }

    Save-Settings
}

function Reports-Dir {
    if ($script:settings.out) {
        return [Environment]::ExpandEnvironmentVariables([string]$script:settings.out)
    }
    return $reports
}

# --- engine run ----------------------------------------------------------

$script:job        = $null
$script:phase      = 'idle'
$script:days       = $script:settings.days
$script:result     = $null
$script:prevResult = $null
$script:errorText  = ''
$script:log        = @()
$script:history    = @()

function Get-PrevResult {
    try {
        if (Test-Path $lastPath) {
            $raw = Get-Content $lastPath -Raw
            if ($raw) { return ($raw | ConvertFrom-Json) }
        }
    } catch { }
    return $null
}

function Save-LastResult($res) {
    try {
        New-Item -ItemType Directory -Path $settingsDir -Force | Out-Null
        $res | ConvertTo-Json -Depth 12 | Set-Content $lastPath -Encoding UTF8
    } catch { }
}

function Read-History {
    try {
        if (Test-Path $historyPath) {
            $raw = Get-Content $historyPath -Raw
            if ($raw) {
                # assign first: piping into @() would wrap the whole array as one element
                $parsed = $raw | ConvertFrom-Json
                return @($parsed)
            }
        }
    } catch { }
    return @()
}

# One row in history.json (newest first) plus a full snapshot of the run,
# so an old run can be reopened read-only from the History tab.
function Add-History($res) {
    try {
        $id = [DateTimeOffset]::Now.ToUnixTimeMilliseconds()
        New-Item -ItemType Directory -Path $historyDir -Force | Out-Null
        $res | ConvertTo-Json -Depth 12 | Set-Content (Join-Path $historyDir ("run-$id.json")) -Encoding UTF8

        $sum = [pscustomobject]@{
            id       = $id
            ts       = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
            days     = $script:days
            health   = if ($null -ne $res.health) { [int]$res.health } else { $null }
            critical = [int]$res.counts.critical
            warning  = [int]$res.counts.warning
            info     = [int]$res.counts.info
            findings = @($res.findings).Count
            seconds  = $res.seconds
            signals  = if ($res.signals) { $res.signals } else { $null }
        }

        $list = @($sum) + @($script:history)
        if ($list.Count -gt 50) { $list = @($list[0..49]) }
        $script:history = $list
        ConvertTo-Json -InputObject $script:history -Depth 6 | Set-Content $historyPath -Encoding UTF8

        $files = @(Get-ChildItem -Path $historyDir -Filter 'run-*.json' -ErrorAction SilentlyContinue |
                   Sort-Object Name -Descending)
        if ($files.Count -gt 10) {
            foreach ($old in $files[10..($files.Count - 1)]) {
                Remove-Item -LiteralPath $old.FullName -Force -ErrorAction SilentlyContinue
            }
        }
    } catch { }
}

function Get-FindingKey($f) {
    $stable = [regex]::Replace([string]$f.message, '[0-9]+', '')
    return "$($f.rule)|$($f.source)|$stable"
}

# The markdown report gains a "Since the previous run" section - the same
# comparison the window shows, for people who only ever read the file.
function Append-ReportDelta($res, $prev) {
    if (-not $prev -or -not $prev.findings -or -not $res.report) { return }
    try {
        $path = $res.report
        if (-not [System.IO.Path]::IsPathRooted($path)) { $path = Join-Path $rootDir $path }
        if (-not (Test-Path $path)) { return }

        $prevKeys = @{}
        foreach ($f in $prev.findings) { $prevKeys[(Get-FindingKey $f)] = $true }
        $curKeys = @{}
        foreach ($f in $res.findings) { $curKeys[(Get-FindingKey $f)] = $true }

        $new  = @($res.findings | Where-Object { -not $prevKeys.ContainsKey((Get-FindingKey $_)) })
        $gone = @($prev.findings | Where-Object { -not $curKeys.ContainsKey((Get-FindingKey $_)) })

        $lines = @('', '## Since the previous run', '')
        if (-not $new.Count -and -not $gone.Count) {
            $lines += '_No changes since the previous run._'
        } else {
            $lines += ('- New: {0} &middot; resolved: {1}' -f $new.Count, $gone.Count)
            if ($new.Count) {
                $lines += @('', '### New findings')
                foreach ($f in $new) {
                    $lines += ('- **{0}** {1} &mdash; {2}' -f $f.severity.ToUpperInvariant(), $f.source, $f.message)
                }
            }
            if ($gone.Count) {
                $lines += @('', '### Resolved since the last run')
                foreach ($f in $gone) { $lines += ('- {0} &mdash; {1}' -f $f.source, $f.message) }
            }
        }
        $lines += ''
        Start-Sleep -Milliseconds 150
        Add-Content -Path $path -Value ($lines -join "`r`n") -Encoding UTF8
    } catch { }
}

function Show-Finish-Balloon($prev) {
    try {
        if (-not $script:trayIcon -or -not $script:settings.notify) { return }
        if (-not $script:result) { return }
        $c = $script:result.counts
        $ru = ($script:settings.lang -eq 'ru')
        $health = [int]$script:result.health

        # A health drop or a new critical finding deserves a warning balloon,
        # not the usual "finished" one.
        $drop = $false
        $delta = $null
        if ($prev -and $null -ne $prev.health -and $null -ne $prev.counts) {
            $delta = $health - [int]$prev.health
            if ($delta -le -3 -or [int]$c.critical -gt [int]$prev.counts.critical) { $drop = $true }
        }

        if ($drop) {
            $deltaText = if ($delta -ne $null -and $delta -ne 0) {
                if ($delta -gt 0) { " (+$delta)" } else { " ($delta)" }
            } else { '' }
            $text = if ($ru) {
                "Здоровье $health/100$deltaText — критично: $($c.critical), внимание: $($c.warning)"
            } else {
                "Health $health/100$deltaText — critical: $($c.critical), warning: $($c.warning)"
            }
            $title = if ($ru) { 'WinHealthAudit — здоровье снизилось' } else { 'WinHealthAudit — health dropped' }
            $script:trayIcon.ShowBalloonTip(4000, $title, $text, [System.Windows.Forms.ToolTipIcon]::Warning)
            return
        }

        $text = if ($ru) {
            "Здоровье $health/100 — критично: $($c.critical), внимание: $($c.warning)"
        } else {
            "Health $health/100 — critical: $($c.critical), warning: $($c.warning)"
        }
        $title = if ($ru) { 'WinHealthAudit — проверка завершена' } else { 'WinHealthAudit — audit finished' }
        $script:trayIcon.ShowBalloonTip(4000, $title, $text, [System.Windows.Forms.ToolTipIcon]::Info)
    } catch { }
}

$script:history = @(Read-History)

function Update-Run {
    if ($script:phase -ne 'running' -or -not $script:job) { return }

    # Everything the engine printed so far: banner, progress lines, then the JSON.
    $all = @(Receive-Job -Job $script:job -Keep -ErrorAction SilentlyContinue |
             ForEach-Object { "$_" })
    $jsonLine = $all | Where-Object { $_.Trim().StartsWith('{') } | Select-Object -Last 1

    # The JSON belongs to the result, not to the log view.
    $script:log = @($all | Where-Object { -not $_.Trim().StartsWith('{') })

    if ($script:job.State -ne 'Completed' -and $script:job.State -ne 'Failed') { return }

    if ($jsonLine) {
        try {
            $script:result    = $jsonLine | ConvertFrom-Json
            $script:prevResult = Get-PrevResult
            Save-LastResult $script:result
            Append-ReportDelta $script:result $script:prevResult
            Add-History $script:result
            $script:phase     = 'done'
            $script:errorText = ''
        } catch {
            $script:phase     = 'failed'
            $script:errorText = 'the engine returned unreadable JSON: ' + $_.Exception.Message
        }
    } else {
        $script:phase     = 'failed'
        $script:errorText = 'the engine produced no result'
    }

    Remove-Job -Job $script:job -Force -ErrorAction SilentlyContinue
    $script:job = $null
    if ($script:phase -eq 'done') { Show-Finish-Balloon $script:prevResult }
}

function Start-Run([int]$days) {
    Update-Run
    if ($script:phase -eq 'running') { return }

    if (-not (Test-Path $Engine)) {
        $script:phase     = 'failed'
        $script:errorText = "missing engine: $Engine"
        return
    }

    $script:days      = $days
    $script:result    = $null
    $script:errorText = ''
    $script:log       = @()

    $output = Reports-Dir
    New-Item -ItemType Directory -Path $output -Force | Out-Null

    $script:job = Start-Job -Name 'WinHealthAudit' -ScriptBlock {
        param($engine, $days, $outDir)
        # stderr lines arrive wrapped in ErrorRecord - unwrap them, otherwise
        # PowerShell prints the exception type name instead of the line.
        & $engine --json --days $days --out $outDir 2>&1 | ForEach-Object {
            if ($_ -is [System.Management.Automation.ErrorRecord]) { $_.Exception.Message }
            else { "$_" }
        }
    } -ArgumentList $Engine, $days, $output
    $script:phase = 'running'
}

function Test-Elevated {
    $identity  = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

# Periodic re-run: when the setting is on, a fresh audit starts as soon as the
# last result is older than the chosen interval (the window must be open).
$script:lastTick = Get-Date

function Test-Rerun {
    try {
        $hours = [int]$script:settings.rerun
        if ($hours -le 0) { return }
        if ($script:phase -eq 'running') { return }
        if (-not (Test-Path $lastPath)) { return }

        $age = (Get-Date) - (Get-Item $lastPath).LastWriteTime
        if ($age.TotalHours -lt $hours) { return }

        Start-Run $script:days
    } catch { }
}

function Get-State {
    Update-Run

    $elevated = Test-Elevated

    $done = 0; $total = 0; $current = ''
    foreach ($line in $script:log) {
        if ($line -match '^\[(\d+)/(\d+)\]\s+(.*)$') {
            $done    = [int]$Matches[1]
            $total   = [int]$Matches[2]
            $current = $Matches[3]
        }
    }

    [pscustomobject]@{
        phase    = $script:phase
        days     = $script:days
        done     = $done
        total    = $total
        current  = $current
        log      = @($script:log)
        result   = $script:result
        prev     = $script:prevResult
        error    = $script:errorText
        machine  = $env:COMPUTERNAME
        elevated = $elevated
        version  = $script:appVersion
        settings = $script:settings
        history  = @($script:history)
    }
}

function Resolve-ReportPath {
    if (-not $script:result) { return $null }

    $path = $script:result.report
    if (-not $path) { return $null }
    if (-not [System.IO.Path]::IsPathRooted($path)) { $path = Join-Path $rootDir $path }
    if (Test-Path $path) { return $path }
    return $null
}

# --- tiny loopback HTTP server -------------------------------------------

function Send-Response($stream, [string]$status, [string]$contentType, [byte[]]$body) {
    $header = "HTTP/1.1 $status`r`n" +
              "Content-Type: $contentType`r`n" +
              "Content-Length: $($body.Length)`r`n" +
              "Cache-Control: no-store`r`n" +
              "Connection: close`r`n`r`n"
    $headerBytes = [System.Text.Encoding]::ASCII.GetBytes($header)
    $stream.Write($headerBytes, 0, $headerBytes.Length)
    if ($body -and $body.Length -gt 0) { $stream.Write($body, 0, $body.Length) }
    $stream.Flush()
}

function Send-Json($stream, $object) {
    $json = $object | ConvertTo-Json -Depth 8 -Compress
    Send-Response $stream '200 OK' 'application/json; charset=utf-8' ([System.Text.Encoding]::UTF8.GetBytes($json))
}

function Send-Text($stream, [string]$status, [string]$text) {
    Send-Response $stream $status 'text/plain; charset=utf-8' ([System.Text.Encoding]::UTF8.GetBytes($text))
}

function Open-Browser {
    if ($NoBrowser) { return }
    $edge = 'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe'
    if (-not (Test-Path $edge)) { $edge = 'C:\Program Files\Microsoft\Edge\Application\msedge.exe' }
    if (Test-Path $edge) {
        Start-Process -FilePath $edge -ArgumentList "--app=$url"
    } else {
        Start-Process $url
    }
}

# --- tray + window icon ----------------------------------------------------

$script:trayIcon        = $null
$script:trayTimer       = $null
$script:windowIconTries = 0
$script:windowIconSet   = $false
$script:windowIconError = ''
$script:quitting        = $false

function Ensure-User32 {
    if ('Wha.Native' -as [type]) { return }
    Add-Type -Namespace Wha -Name Native -MemberDefinition @'
[DllImport("user32.dll", CharSet = CharSet.Unicode)]
public static extern IntPtr LoadImage(IntPtr hInst, string path, uint type, int cx, int cy, uint flags);
[DllImport("user32.dll")]
public static extern IntPtr SendMessage(IntPtr hWnd, uint msg, IntPtr wParam, IntPtr lParam);
[DllImport("user32.dll", SetLastError = true)]
public static extern IntPtr SetClassLongPtr(IntPtr hWnd, int nIndex, IntPtr dwNewLong);
[DllImport("user32.dll")]
public static extern bool SetForegroundWindow(IntPtr hWnd);
[DllImport("user32.dll")]
public static extern bool ShowWindow(IntPtr hWnd, int cmd);
'@
}

function Resolve-IconPath {
    $local = Join-Path $guiDir 'logo.ico'
    if (Test-Path $local) { return $local }
    $parent = Join-Path $rootDir 'logo.ico'
    if (Test-Path $parent) { return $parent }
    return $null
}

function Find-AppWindow {
    foreach ($proc in @(Get-Process msedge -ErrorAction SilentlyContinue)) {
        if ($proc.MainWindowHandle -eq [IntPtr]::Zero) { continue }
        if ($proc.MainWindowTitle -like '*WinHealthAudit*') { return $proc.MainWindowHandle }
    }
    return [IntPtr]::Zero
}

function Show-AppWindow {
    # Called from tray handlers: never goes through the HTTP server, because
    # the server thread is the one pumping these messages.
    try {
        $hwnd = Find-AppWindow
        if ($hwnd -ne [IntPtr]::Zero) {
            Ensure-User32
            [Wha.Native]::ShowWindow($hwnd, 9) | Out-Null
            [Wha.Native]::SetForegroundWindow($hwnd) | Out-Null
        } else {
            Open-Browser
        }
    } catch { Open-Browser }
}

function Set-WindowIcon {
    # Best effort: if the window or the icon cannot be found, the app simply
    # keeps the default Edge icon.
    if ($script:windowIconSet) { return $true }
    $script:windowIconTries++
    if ($script:windowIconTries -gt 60) { return $true }

    $iconPath = Resolve-IconPath
    if (-not $iconPath) { return $true }

    try {
        $target = Find-AppWindow
        if ($target -eq [IntPtr]::Zero) { return $false }

        Ensure-User32
        $handle = [Wha.Native]::LoadImage([IntPtr]::Zero, $iconPath, 1, 0, 0, 0x50)
        if ($handle -eq [IntPtr]::Zero) { throw 'LoadImage returned null' }

        [Wha.Native]::SendMessage($target, 0x80, [IntPtr]::Zero, $handle) | Out-Null
        [Wha.Native]::SendMessage($target, 0x80, [IntPtr]1, $handle) | Out-Null
        [Wha.Native]::SetClassLongPtr($target, -14, $handle) | Out-Null
        [Wha.Native]::SetClassLongPtr($target, -34, $handle) | Out-Null
        $script:windowIconSet = $true
        return $true
    } catch {
        $script:windowIconError = $_.Exception.ToString()
        return $true
    }
}

function Start-Tray {
    # Runs even with -NoBrowser: the launcher opens the window itself and the
    # server stays responsible for the tray icon.
    try {
        Add-Type -AssemblyName System.Windows.Forms
        Add-Type -AssemblyName System.Drawing

        $iconPath = Resolve-IconPath
        if (-not $iconPath) { return }

        $ru  = ($script:settings.lang -eq 'ru')
        $say = { param($ruText, $enText) if ($ru) { $ruText } else { $enText } }

        $menu = New-Object System.Windows.Forms.ContextMenuStrip
        $openItem = New-Object System.Windows.Forms.ToolStripMenuItem((& $say 'Открыть' 'Open'))
        $runItem  = New-Object System.Windows.Forms.ToolStripMenuItem((& $say 'Запустить проверку' 'Run audit'))
        $quitItem = New-Object System.Windows.Forms.ToolStripMenuItem((& $say 'Выход' 'Quit'))
        [void]$menu.Items.AddRange(@($openItem, $runItem, (New-Object System.Windows.Forms.ToolStripSeparator), $quitItem))

        $openItem.Add_Click({ Show-AppWindow })
        $runItem.Add_Click({ Start-Run $script:days })
        $quitItem.Add_Click({
            $script:quitting = $true
            try { if ($listener) { $listener.Stop() } } catch { }
            try {
                foreach ($proc in @(Get-Process msedge -ErrorAction SilentlyContinue)) {
                    if ($proc.MainWindowHandle -ne [IntPtr]::Zero -and $proc.MainWindowTitle -like '*WinHealthAudit*') {
                        $proc.CloseMainWindow() | Out-Null
                    }
                }
            } catch { }
        })

        $icon = New-Object System.Drawing.Icon($iconPath)
        $notify = New-Object System.Windows.Forms.NotifyIcon
        $notify.Icon = $icon
        $notify.Text = 'WinHealthAudit'
        $notify.ContextMenuStrip = $menu
        $notify.Visible = $true
        $notify.Add_MouseDoubleClick({ Show-AppWindow })

        $script:trayIcon  = $notify
        $script:trayTimer = New-Object System.Windows.Forms.Timer
        $script:trayTimer.Interval = 250
        $script:trayTimer.Add_Tick({ Set-WindowIcon | Out-Null })
        $script:trayTimer.Start()
    } catch {
        try { Add-Content -Path (Join-Path $settingsDir 'tray.log') -Value $_.Exception.ToString() } catch { }
    }
}

$script:bgJobs = @{}
$script:bgJobSeq = 0

function Start-BgJob([string]$mod, [string]$action, $payload) {
    $script:bgJobSeq++
    $id = 'job-' + $script:bgJobSeq
    $modFile = Join-Path (Join-Path $guiDir 'api') ($mod + '.ps1')
    if (-not (Test-Path -LiteralPath $modFile)) {
        throw "Unknown module: $mod"
    }

    $payloadJson = if ($payload) { $payload | ConvertTo-Json -Depth 8 -Compress } else { '{}' }
    $logFile = Join-Path $env:TEMP ("wha-" + $id + ".log")
    $resFile = Join-Path $env:TEMP ("wha-" + $id + ".json")

    $job = Start-Job -ScriptBlock {
        param($modFile, $action, $payloadJson, $logFile, $resFile, $settingsDir)
        $ErrorActionPreference = 'Stop'
        $script:WhaLogFile = $logFile
        $script:WhaSettingsDir = $settingsDir
        function Write-JobLog([string]$msg) {
            $line = '[' + (Get-Date -Format 'HH:mm:ss') + '] ' + $msg
            Add-Content -Path $script:WhaLogFile -Value $line -Encoding UTF8
        }
        . $modFile
        $argsObj = if ($payloadJson) { $payloadJson | ConvertFrom-Json } else { [pscustomobject]@{} }
        $fnName = 'Invoke-' + ($modFile | Split-Path -Leaf).Replace('.ps1', '') + 'Action'
        $out = & $fnName $action $argsObj
        $out | ConvertTo-Json -Depth 8 -Compress | Set-Content -Path $resFile -Encoding UTF8
    } -ArgumentList $modFile, $action, $payloadJson, $logFile, $resFile, $settingsDir

    $script:bgJobs[$id] = [pscustomobject]@{
        id      = $id
        mod     = $mod
        action  = $action
        job     = $job
        logFile = $logFile
        resFile = $resFile
        started = (Get-Date).ToString('o')
    }
    return $id
}

function Get-BgJobStatus([string]$id) {
    if (-not $script:bgJobs.ContainsKey($id)) { return $null }
    $entry = $script:bgJobs[$id]
    $j = $entry.job
    $logs = @()
    if (Test-Path -LiteralPath $entry.logFile) {
        try { $logs = @(Get-Content -Path $entry.logFile -Encoding UTF8 -Tail 120) } catch { }
    }
    $state = [string]$j.State
    $done = ($state -in @('Completed', 'Failed', 'Stopped'))
    $result = $null
    $err = $null
    if ($done) {
        if ($state -eq 'Failed') {
            $err = ($j.ChildJobs[0].JobStateInfo.Reason.Message)
            if (-not $err) { $err = 'Job failed' }
        } elseif (Test-Path -LiteralPath $entry.resFile) {
            try { $result = Get-Content -Path $entry.resFile -Raw -Encoding UTF8 | ConvertFrom-Json } catch { }
        }
    }
    return [pscustomobject]@{
        id      = $id
        mod     = $entry.mod
        action  = $entry.action
        state   = $state
        done    = $done
        logs    = $logs
        result  = $result
        error   = $err
    }
}

function Stop-BgJob([string]$id) {
    if (-not $script:bgJobs.ContainsKey($id)) { return $false }
    $entry = $script:bgJobs[$id]
    try { Stop-Job -Job $entry.job -ErrorAction SilentlyContinue } catch { }
    return $true
}

function Invoke-ModuleEndpoint([string]$mod, [string]$action, [string]$query, [string]$bodyText) {
    $safeMod = ($mod -replace '[^a-zA-Z0-9_-]', '')
    $modFile = Join-Path (Join-Path $guiDir 'api') ($safeMod + '.ps1')
    if (-not (Test-Path -LiteralPath $modFile)) {
        return [pscustomobject]@{ ok = $false; error = "Module not found: $safeMod" }
    }
    . $modFile
    $argsObj = [pscustomobject]@{}
    if ($bodyText) {
        try { $argsObj = $bodyText | ConvertFrom-Json } catch { }
    } elseif ($query) {
        $ht = @{}
        foreach ($pair in ($query -split '&')) {
            if (-not $pair) { continue }
            $kv = $pair -split '=', 2
            $k = [Uri]::UnescapeDataString($kv[0])
            $v = if ($kv.Count -gt 1) { [Uri]::UnescapeDataString($kv[1]) } else { '' }
            $ht[$k] = $v
        }
        $argsObj = [pscustomobject]$ht
    }
    $script:WhaSettingsDir = $settingsDir
    $fnName = 'Invoke-' + $safeMod + 'Action'
    return (& $fnName $action $argsObj)
}

function Get-MimeType([string]$filePath) {
    switch ([System.IO.Path]::GetExtension($filePath).ToLowerInvariant()) {
        '.html' { return 'text/html; charset=utf-8' }
        '.css'  { return 'text/css; charset=utf-8' }
        '.js'   { return 'application/javascript; charset=utf-8' }
        '.json' { return 'application/json; charset=utf-8' }
        '.png'  { return 'image/png' }
        '.ico'  { return 'image/x-icon' }
        '.svg'  { return 'image/svg+xml' }
        '.ogg'  { return 'audio/ogg' }
        '.woff2' { return 'font/woff2' }
        default { return 'application/octet-stream' }
    }
}

function Handle-Request($stream, [string]$method, [string]$target, [string]$bodyText = '') {
    $path = $target
    $query = ''
    $question = $target.IndexOf('?')
    if ($question -ge 0) {
        $path  = $target.Substring(0, $question)
        $query = $target.Substring($question + 1)
    }

    if ($path -match '^/api/mod/([a-zA-Z0-9_-]+)/([a-zA-Z0-9_-]+)$') {
        $mod = $Matches[1]; $act = $Matches[2]
        try {
            $res = Invoke-ModuleEndpoint $mod $act $query $bodyText
            Send-Json $stream $res
        } catch {
            Send-Json $stream ([pscustomobject]@{ ok = $false; error = $_.Exception.Message })
        }
        return
    }

    if ($path -eq '/api/job/start') {
        try {
            $body = if ($bodyText) { $bodyText | ConvertFrom-Json } else { [pscustomobject]@{} }
            $jid = Start-BgJob $body.mod $body.action $body.args
            Send-Json $stream ([pscustomobject]@{ ok = $true; id = $jid })
        } catch {
            Send-Json $stream ([pscustomobject]@{ ok = $false; error = $_.Exception.Message })
        }
        return
    }

    if ($path -eq '/api/job/status') {
        $jid = ''
        if ($query -match 'id=([^&]+)') { $jid = [Uri]::UnescapeDataString($Matches[1]) }
        $st = Get-BgJobStatus $jid
        if ($st) { Send-Json $stream $st } else { Send-Text $stream '404 Not Found' 'job not found' }
        return
    }

    if ($path -eq '/api/job/cancel') {
        $jid = ''
        if ($query -match 'id=([^&]+)') { $jid = [Uri]::UnescapeDataString($Matches[1]) }
        $ok = Stop-BgJob $jid
        Send-Json $stream ([pscustomobject]@{ ok = $ok })
        return
    }

    switch ($path) {
        '/' {
            $htmlNow = [System.IO.File]::ReadAllBytes($page)
            Send-Response $stream '200 OK' 'text/html; charset=utf-8' $htmlNow
        }

        '/logo.png' {
            $logo = Join-Path $guiDir 'logo.png'
            if (Test-Path $logo) {
                Send-Response $stream '200 OK' 'image/png' ([System.IO.File]::ReadAllBytes($logo))
            } else {
                Send-Text $stream '404 Not Found' 'no logo'
            }
        }

        '/logo.ico' {
            $ico = Join-Path $guiDir 'logo.ico'
            if (Test-Path $ico) {
                Send-Response $stream '200 OK' 'image/x-icon' ([System.IO.File]::ReadAllBytes($ico))
            } else {
                Send-Text $stream '404 Not Found' 'no icon'
            }
        }

        '/api/app-icon' {
            $rawPath = ''
            if ($query -match 'p=([^&]+)') { $rawPath = [Uri]::UnescapeDataString($Matches[1]) }
            $expanded = [Environment]::ExpandEnvironmentVariables($rawPath)
            $cleanPath = ($expanded -replace ',\s*-?\d+\s*$', '').Trim().Trim('"')
            if ($cleanPath -match '^([a-zA-Z]:\\[^"]+\.(exe|ico|dll))') { $cleanPath = $Matches[1] }
            if ($cleanPath -and (Test-Path -LiteralPath $cleanPath -PathType Leaf)) {
                try {
                    Add-Type -AssemblyName System.Drawing -ErrorAction SilentlyContinue
                    $iconDir = Join-Path $settingsDir 'icons'
                    New-Item -ItemType Directory -Path $iconDir -Force | Out-Null
                    $hash = [BitConverter]::ToString(([System.Security.Cryptography.MD5]::Create()).ComputeHash([System.Text.Encoding]::UTF8.GetBytes($cleanPath.ToLowerInvariant()))).Replace('-', '')
                    $pngPath = Join-Path $iconDir ($hash + '.png')
                    if (-not (Test-Path -LiteralPath $pngPath)) {
                        $ico = [System.Drawing.Icon]::ExtractAssociatedIcon($cleanPath)
                        if ($ico) {
                            $bmp = $ico.ToBitmap()
                            $bmp.Save($pngPath, [System.Drawing.Imaging.ImageFormat]::Png)
                            $bmp.Dispose()
                            $ico.Dispose()
                        }
                    }
                    if (Test-Path -LiteralPath $pngPath) {
                        Send-Response $stream '200 OK' 'image/png' ([System.IO.File]::ReadAllBytes($pngPath))
                        return
                    }
                } catch { }
            }
            Send-Text $stream '404 Not Found' 'no icon'
        }

        '/api/state' { Send-Json $stream (Get-State) }

        '/api/update-check' {
            $forceUpd = ($query -match '(^|&)force=1')
            Send-Json $stream (Get-UpdateInfo $forceUpd)
        }

        '/api/update-download' {
            try {
                $bObj = $null
                if ($bodyText) { $bObj = $bodyText | ConvertFrom-Json }
                $dlUrl = if ($bObj -and $bObj.downloadUrl) { [string]$bObj.downloadUrl } else { '' }
                $sumUrl = if ($bObj -and $bObj.sha256Url) { [string]$bObj.sha256Url } else { '' }
                $verStr = if ($bObj -and $bObj.version) { ([string]$bObj.version -replace '[^0-9A-Za-z._-]', '') } else { 'latest' }
                $allowed = '^https://(github\.com/wxrrry/ESLL-WinHealthAudit|objects\.githubusercontent\.com|release-assets\.githubusercontent\.com)/'
                if (-not ($dlUrl -match $allowed) -or ($dlUrl -notmatch '\.exe(\?|$)')) {
                    Send-Json $stream ([pscustomobject]@{ ok = $false; error = 'Invalid installer URL' })
                    return
                }
                try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 -bor [Net.SecurityProtocolType]::Tls13 } catch {
                    try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch { }
                }
                $dest = Join-Path $env:TEMP "WinHealthAudit-Setup-$verStr.exe"
                Invoke-WebRequest -Uri $dlUrl -OutFile $dest -UseBasicParsing -TimeoutSec 120 -ErrorAction Stop
                $actualHash = (Get-FileHash -LiteralPath $dest -Algorithm SHA256).Hash.ToLower()
                $verified = $false
                if ($sumUrl -and ($sumUrl -match $allowed)) {
                    $sumText = (Invoke-WebRequest -Uri $sumUrl -UseBasicParsing -TimeoutSec 20 -ErrorAction Stop).Content
                    $expectedHash = ''
                    foreach ($line in ($sumText -split "`r?`n")) {
                        if ($line -match '^\s*([a-fA-F0-9]{64})\s+\*?WinHealthAudit-Setup\.exe\s*$') {
                            $expectedHash = $Matches[1].ToLower()
                            break
                        }
                    }
                    if ($expectedHash) {
                        if ($actualHash -ne $expectedHash) {
                            Remove-Item -LiteralPath $dest -Force -ErrorAction SilentlyContinue
                            Send-Json $stream ([pscustomobject]@{ ok = $false; error = "SHA-256 mismatch (expected $expectedHash, got $actualHash)" })
                            return
                        }
                        $verified = $true
                    }
                }
                Start-Process -FilePath $dest
                Send-Json $stream ([pscustomobject]@{ ok = $true; verified = $verified; sha256 = $actualHash; path = $dest })
            } catch {
                Send-Json $stream ([pscustomobject]@{ ok = $false; error = $_.Exception.Message })
            }
        }

        '/api/release-history' {
            Send-Json $stream (Get-ReleaseHistory)
        }

        '/api/open-url' {
            $targetUrl = ''
            if ($bodyText) {
                try {
                    $bObj = $bodyText | ConvertFrom-Json
                    if ($bObj -and $bObj.url) { $targetUrl = [string]$bObj.url }
                } catch { }
            }
            if (-not $targetUrl -and $query -match 'u=([^&]+)') {
                $targetUrl = [Uri]::UnescapeDataString($Matches[1])
            }
            if ($targetUrl -match '^https://(github\.com/wxrrry/ESLL-WinHealthAudit|objects\.githubusercontent\.com|release-assets\.githubusercontent\.com)/') {
                try {
                    Start-Process -FilePath $targetUrl
                    Send-Json $stream ([pscustomobject]@{ ok = $true })
                } catch {
                    Send-Json $stream ([pscustomobject]@{ ok = $false; error = $_.Exception.Message })
                }
            } else {
                Send-Json $stream ([pscustomobject]@{ ok = $false; error = 'Disallowed URL' })
            }
        }

        '/api/tray' {
            Send-Json $stream ([pscustomobject]@{
                tray        = [bool]$script:trayIcon
                trayText    = if ($script:trayIcon) { $script:trayIcon.Text } else { '' }
                windowIcon  = [bool]$script:windowIconSet
                iconError   = [string]$script:windowIconError
                iconTries   = [int]$script:windowIconTries
            })
        }

        '/api/settings' {
            if ($query) { Write-Settings $query }
            Send-Json $stream $script:settings
        }

        '/api/hide' {
            $key = ''
            if ($query -match '(^|&)all=1') {
                $script:settings.hidden = @()
                Save-Settings
            } elseif ($query -match 'r=([^&]*)') {
                $rule = [Uri]::UnescapeDataString($Matches[1])
                if ($rule) {
                    $key = 'rule:' + $rule
                }
            } elseif ($query -match 'k=(.*)$') {
                $key = [Uri]::UnescapeDataString($Matches[1])
            }
            if ($key) {
                $list = @()
                if ($script:settings.hidden) { $list = @($script:settings.hidden | Where-Object { $_ }) }
                if ($list -contains $key) {
                    $list = @($list | Where-Object { $_ -ne $key })
                } else {
                    $list += $key
                }
                $script:settings.hidden = $list
                Save-Settings
            }
            Send-Json $stream $script:settings
        }

        '/api/history/run' {
            $id = ''
            if ($query -match 'i=(\d+)') { $id = $Matches[1] }
            $file = Join-Path $historyDir ("run-$id.json")
            if ($id -and (Test-Path -LiteralPath $file)) {
                try {
                    Send-Json $stream ([System.IO.File]::ReadAllText($file) | ConvertFrom-Json)
                } catch {
                    Send-Text $stream '500 Internal Server Error' 'unreadable snapshot'
                }
            } else {
                Send-Text $stream '404 Not Found' 'no such run'
            }
        }

        '/api/run' {
            $days = $script:days
            if ($query -match 'days=(\d+)') { $days = [Math]::Min(365, [Math]::Max(1, [int]$Matches[1])) }
            Start-Run $days
            Send-Json $stream ([pscustomobject]@{ ok = $true })
        }

        '/api/open' {
            $report = Resolve-ReportPath
            if ($report) {
                Start-Process -FilePath $report
                Send-Json $stream ([pscustomobject]@{ ok = $true })
            } else {
                Send-Json $stream ([pscustomobject]@{ ok = $false })
            }
        }

        '/api/open-folder' {
            $folder = Reports-Dir
            New-Item -ItemType Directory -Path $folder -Force | Out-Null
            Start-Process -FilePath $folder
            Send-Json $stream ([pscustomobject]@{ ok = $true })
        }

        '/api/report' {
            $report = Resolve-ReportPath
            if ($report) {
                Send-Response $stream '200 OK' 'text/markdown; charset=utf-8' ([System.IO.File]::ReadAllBytes($report))
            } else {
                Send-Text $stream '404 Not Found' 'no report yet - run an audit first'
            }
        }

        '/api/restart-admin' {
            try {
                if ($Launcher -and (Test-Path -LiteralPath $Launcher)) {
                    Start-Process -FilePath $Launcher -Verb RunAs
                } else {
                    $psArgs = '-NoProfile -ExecutionPolicy Bypass -File "' + $PSCommandPath + '" -NoBrowser -Port ' + $Port
                    Start-Process -FilePath 'powershell.exe' -ArgumentList $psArgs -Verb RunAs
                }
                Send-Json $stream ([pscustomobject]@{ ok = $true })
            } catch {
                Send-Json $stream ([pscustomobject]@{ ok = $false; error = $_.Exception.Message })
            }
        }

        default {
            $rel = $path.TrimStart('/').Replace('/', '\')
            $staticPath = [System.IO.Path]::GetFullPath((Join-Path $guiDir $rel))
            $guiRoot = [System.IO.Path]::GetFullPath($guiDir)
            if ($rel -and $staticPath.StartsWith($guiRoot, [System.StringComparison]::OrdinalIgnoreCase) -and (Test-Path -LiteralPath $staticPath -PathType Leaf)) {
                Send-Response $stream '200 OK' (Get-MimeType $staticPath) ([System.IO.File]::ReadAllBytes($staticPath))
            } else {
                Send-Text $stream '404 Not Found' 'not found'
            }
        }
    }
}

# --- main -----------------------------------------------------------------

$url = "http://127.0.0.1:$Port/"
function New-Listener($port) {
    $l = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, $port)
    $l.Start()
    return $l
}

$listener = $null
try {
    $listener = New-Listener $Port
} catch {
    # Another instance may already serve this port - reuse it, unless we are
    # elevated and the old one is not: then take the port over.
    $reuse     = $false
    $takeOver  = $false

    try {
        $probe = Invoke-WebRequest "http://127.0.0.1:$Port/api/state" -UseBasicParsing -TimeoutSec 2
        if ($probe.StatusCode -eq 200) {
            $their = $null
            try { $their = $probe.Content | ConvertFrom-Json } catch { }
            if ((Test-Elevated) -and $their -and -not $their.elevated) {
                $takeOver = $true
            } else {
                $reuse = $true
            }
        }
    } catch { }

    if ($takeOver) {
        try {
            $conn = Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue |
                    Select-Object -First 1
            if ($conn) { Stop-Process -Id $conn.OwningProcess -Force -ErrorAction SilentlyContinue }
        } catch { }
        Start-Sleep -Milliseconds 700
        try { $listener = New-Listener $Port } catch { }
    } elseif ($reuse) {
        Write-Host "WinHealthAudit is already running on port $Port"
        Open-Browser
        exit 0
    }
}

if (-not $listener) {
    Write-Host "port $Port is busy - stop the other window or run: app.ps1 -Port 8899"
    exit 1
}

Write-Host "WinHealthAudit \\ ESLL - window server on $url  (ctrl+c to stop)"
Open-Browser
Start-Tray

try {
    while ($true) {
        # Poll instead of a blocking accept: the gap is where the tray menu,
        # the icon timer and the quit flag get their turn on the same thread.
        while ($true) {
            if ($script:quitting) { break }
            $pending = $false
            try { $pending = $listener.Pending() } catch { break }
            if ($pending) { break }
            if ($script:trayTimer) { [System.Windows.Forms.Application]::DoEvents() }

            $now = Get-Date
            if (($now - $script:lastTick).TotalSeconds -ge 2) {
                $script:lastTick = $now
                Test-Rerun
            }

            Start-Sleep -Milliseconds 12
        }
        if ($script:quitting) { break }

        $client = $listener.AcceptTcpClient()
        $reader = $null
        try {
            $stream = $client.GetStream()
            $reader = New-Object System.IO.StreamReader($stream, [System.Text.Encoding]::UTF8, $false, 4096, $true)
            $requestLine = $reader.ReadLine()

            if ($requestLine) {
                $parts = $requestLine.Split(' ')
                $contentLength = 0
                while (($line = $reader.ReadLine()) -ne $null -and $line -ne '') {
                    if ($line -match '^Content-Length:\s*(\d+)') {
                        $contentLength = [int]$Matches[1]
                    }
                }
                $bodyText = ''
                if ($contentLength -gt 0 -and $contentLength -lt 4194304) {
                    $buf = New-Object char[] $contentLength
                    $read = 0
                    while ($read -lt $contentLength) {
                        $n = $reader.Read($buf, $read, $contentLength - $read)
                        if ($n -le 0) { break }
                        $read += $n
                    }
                    $bodyText = -join $buf[0..($read - 1)]
                }
                if ($parts.Length -ge 2) { Handle-Request $stream $parts[0] $parts[1] $bodyText }
            }
        } catch {
            try { Send-Text $stream '500 Internal Server Error' $_.Exception.Message } catch { }
        } finally {
            if ($reader) { $reader.Close() }
            $client.Close()
        }
    }
} catch {
    if (-not $script:quitting) { Write-Host "server stopped: $($_.Exception.Message)" }
} finally {
    if ($script:trayTimer) {
        try { $script:trayTimer.Stop() } catch { }
    }
    if ($script:trayIcon) {
        try { $script:trayIcon.Visible = $false; $script:trayIcon.Dispose() } catch { }
    }
    if ($script:job) {
        Stop-Job -Job $script:job -ErrorAction SilentlyContinue
        Remove-Job -Job $script:job -Force -ErrorAction SilentlyContinue
    }
    Get-Job -Name 'WinHealthAudit' -ErrorAction SilentlyContinue | Remove-Job -Force -ErrorAction SilentlyContinue
    $listener.Stop()
}
