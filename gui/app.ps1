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
    [switch]$NoTray,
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

$script:appVersion    = '3.0.0'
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
            'out' { $script:settings.out = if ($value) { Resolve-LocalDirectory $value } else { '' } }
            'notify'           { $script:settings.notify = ($value -eq '1' -or $value -eq 'true') }
            'rerun' {
                $hours = [int]$value
                if (@(0, 1, 4, 12) -notcontains $hours) { $hours = 0 }
                $script:settings.rerun = $hours
            }
        }
    }

    Save-Settings
}

function Reports-Dir {
    if ($script:settings.out) {
        return Resolve-LocalDirectory $script:settings.out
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
        [Console]::OutputEncoding = New-Object Text.UTF8Encoding($false)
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
    if ($path -like '*.md' -and (Test-Path -LiteralPath $path -PathType Leaf)) { return $path }
    return $null
}

# --- tiny loopback HTTP server -------------------------------------------

function Send-Response($stream, [string]$status, [string]$contentType, [byte[]]$body) {
    $header = "HTTP/1.1 $status`r`n" +
              "Content-Type: $contentType`r`n" +
              "Content-Length: $($body.Length)`r`n" +
              "X-Content-Type-Options: nosniff`r`n" +
              "Content-Security-Policy: default-src 'self'; script-src 'self' 'unsafe-inline'; style-src 'self' 'unsafe-inline'; img-src 'self' data:; media-src 'self' blob:; frame-ancestors 'none'; base-uri 'none'`r`n" +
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

# Both dispatch paths deny unknown operations before loading any module.
$readActions = @{
    system = 'overview','overview_counts','telemetry','peripherals','processes'
    drivers = 'list','problems','backups'
    programs = 'installed','quarantine_list'
    storage = 'drives'
    optimizer = 'clean_scan','startup_list','services_list','perf_read','debloat_list'
    privacy = 'overview','ports','permissions','tracking_list','persistence'
    automation = 'tasks_list','backups_list'
    benchmark = 'cpu','memory','history'
}

function Resolve-LocalDirectory([string]$path) {
    $full = [Environment]::ExpandEnvironmentVariables($path)
    if ($full -match '^\.[\\/]') { $full = [IO.Path]::GetFullPath($full) }
    if ($full -notmatch '^[A-Za-z]:\\' -or $full.Substring(2).Contains(':')) { throw 'Local absolute path required' }
    $full = [IO.Path]::GetFullPath($full)
    $drive = [IO.DriveInfo]::new($full.Substring(0,3))
    if ($drive.DriveType -notin 'Fixed','Removable') { throw 'Local drive required' }
    return $full
}

function Start-BgJob([string]$mod, [string]$action, $payload) {
    if ($mod -cne 'storage' -or $action -cnotin 'scan','duplicates') { throw 'Read-only mode' }
    $payload = @{ path = Resolve-LocalDirectory $payload.path }
    if ($script:bgJobs.Count -ge 4) { throw 'Job limit reached' }
    $id = [guid]::NewGuid().ToString('N')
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
        try { $logs = @(Get-Content -Path $entry.logFile -Encoding UTF8 -Tail 120 | ForEach-Object { "$_" }) } catch { }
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

function Remove-ScanJob($id) {
    $entry = $script:bgJobs[$id]
    Remove-Job -Job $entry.job -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $entry.logFile,$entry.resFile -Force -ErrorAction SilentlyContinue
    $script:bgJobs.Remove($id)
}

function Stop-BgJob([string]$id) {
    if (-not $script:bgJobs.ContainsKey($id)) { return $false }
    $entry = $script:bgJobs[$id]
    try { Stop-Job -Job $entry.job -ErrorAction SilentlyContinue } catch { }
    return $true
}

function Invoke-ModuleEndpoint([string]$mod, [string]$action, [string]$query, [string]$bodyText) {
    if ($readActions[$mod] -cnotcontains $action) { throw 'Read-only mode' }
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

    if ($path -like '/api/*' -and $path -notin '/api/state','/api/job/status','/api/report','/api/release-history','/api/history/run' -and $method -cne 'POST') {
        Send-Text $stream '405 Method Not Allowed' 'POST required'
        return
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
        if ($st) { Send-Json $stream $st; if ($st.done) { Remove-ScanJob $jid } } else { Send-Text $stream '404 Not Found' 'job not found' }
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

        '/api/state' { Send-Json $stream (Get-State) }

        '/api/release-history' {
            Send-Json $stream (Get-ReleaseHistory)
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
            Start-Process -FilePath explorer.exe -ArgumentList ('"' + $folder + '"')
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

        default {
            $rel = $path.TrimStart('/').Replace('/', '\')
            $staticPath = [System.IO.Path]::GetFullPath((Join-Path $guiDir $rel))
            $guiRoot = [System.IO.Path]::GetFullPath($guiDir)
            if ($rel -and $rel -match '^(js|css|sounds)\\[a-zA-Z0-9_\\.-]+\.(js|css|ogg|png)$' -and $staticPath.StartsWith(($guiRoot + '\'), [System.StringComparison]::OrdinalIgnoreCase) -and (Test-Path -LiteralPath $staticPath -PathType Leaf)) {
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
    $listener = $null
}

if (-not $listener) {
    Write-Host "port $Port is busy - stop the other window or run: app.ps1 -Port 8899"
    exit 1
}

Write-Host "WinHealthAudit \\ ESLL - window server on $url  (ctrl+c to stop)"
Open-Browser
if (-not $NoTray) { Start-Tray }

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
                foreach ($id in @($script:bgJobs.Keys)) {
                    $jobEnd = $script:bgJobs[$id].job.PSEndTime
                    if ($jobEnd -and $jobEnd -lt $now.AddMinutes(-5)) { Remove-ScanJob $id }
                }
                Test-Rerun
            }

            Start-Sleep -Milliseconds 12
        }
        if ($script:quitting) { break }

        $client = $listener.AcceptTcpClient()
        $reader = $null
        try {
            $stream = $client.GetStream()
            $stream.ReadTimeout = 3000
            $stream.WriteTimeout = 5000
            $reader = New-Object System.IO.StreamReader($stream, [System.Text.Encoding]::GetEncoding(28591), $false, 4096, $true)
            $requestLine = $reader.ReadLine()

            if ($requestLine) {
                $parts = $requestLine.Split(' ')
                $hostOk = $false
                $allowed = $true
                $contentLength = 0
                while (($line = $reader.ReadLine()) -ne $null -and $line -ne '') {
                    if ($line -match '^Host:\s*(.*)$') { $hostOk = $Matches[1] -eq "127.0.0.1:$Port" }
                    if ($line -match '^Origin:\s*(.*)$' -and $Matches[1] -ne $url.TrimEnd('/')) { $allowed = $false }
                    if ($line -match '^Sec-Fetch-Site:\s*(cross-site|same-site)') { $allowed = $false }
                    if ($line -match '^Content-Length:\s*(\d+)') {
                        $contentLength = [int]$Matches[1]
                    }
                }
                if (-not $allowed -or -not $hostOk -or $contentLength -ge 4194304) {
                    Send-Text $stream '403 Forbidden' 'Invalid request'
                    continue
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
                    if ($read -ne $contentLength) { throw 'Incomplete body' }
                    $bodyText = [Text.Encoding]::UTF8.GetString([Text.Encoding]::GetEncoding(28591).GetBytes($buf))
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
    foreach ($id in @($script:bgJobs.Keys)) { Remove-ScanJob $id }
    $listener.Stop()
}
