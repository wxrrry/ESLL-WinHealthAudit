function Invoke-programsAction([string]$action, $argsObj) {
    switch ($action) {
        'installed' { return Get-InstalledPrograms }
        'uninstall' { return Invoke-UninstallProgram $argsObj }
        'leftovers' { return Find-Leftovers ([string]$argsObj.name) ([string]$argsObj.publisher) }
        'quarantine_move' { return Move-ToQuarantine $argsObj.paths ([string]$argsObj.appName) }
        'quarantine_list' { return Get-QuarantineList }
        'quarantine_restore' { return Restore-QuarantineItem ([string]$argsObj.id) }
        'quarantine_delete' { return Remove-QuarantineItem ([string]$argsObj.id) }
        'winget_updates' { return Get-WingetUpdates }
        'winget_upgrade' { return Invoke-WingetUpgrade ([string]$argsObj.id) }
        'hangar_catalog' { return Get-HangarCatalog }
        'hangar_search' { return Search-Winget ([string]$argsObj.query) }
        'hangar_install' { return Install-HangarApps $argsObj.ids }
        default { return [pscustomobject]@{ ok = $false; error = "Unknown action: $action" } }
    }
}

function Get-InstalledPrograms {
    $paths = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
    )
    $seen = @{}
    $list = @()

    function Resolve-AppDrive([string]$loc, [string]$uninst) {
        if ($loc -match '^([a-zA-Z]):\\') { return $Matches[1].ToUpper() + ':' }
        if ($uninst -match '([a-zA-Z]):\\') { return $Matches[1].ToUpper() + ':' }
        return 'C:'
    }

    # 1. Standard Registry Installed Programs
    foreach ($p in $paths) {
        Get-ItemProperty $p -ErrorAction SilentlyContinue | ForEach-Object {
            if (-not $_.DisplayName) { return }
            if ($_.SystemComponent -eq 1) { return }
            $key = ($_.DisplayName + '|' + $_.DisplayVersion).ToLowerInvariant()
            if ($seen.ContainsKey($key)) { return }
            $seen[$key] = $true
            $sizeMB = if ($_.EstimatedSize) { [math]::Round($_.EstimatedSize / 1024.0, 1) } else { 0 }
            $iconPath = [string]$_.DisplayIcon
            $instLoc = [string]$_.InstallLocation
            $uninstStr = [string]$_.UninstallString

            if (-not $iconPath -and $instLoc -and (Test-Path -LiteralPath $instLoc)) {
                $exe = Get-ChildItem -Path $instLoc -Filter '*.exe' -ErrorAction SilentlyContinue | Select-Object -First 1
                if ($exe) { $iconPath = $exe.FullName }
            }
            if (-not $iconPath -and $uninstStr) {
                if ($uninstStr -match '^"([^"]+\.exe)"' -or $uninstStr -match '^([a-zA-Z]:\\[^\s"]+\.exe)') {
                    if ($Matches[1] -notmatch 'msiexec\.exe') { $iconPath = $Matches[1] }
                }
            }

            $drive = Resolve-AppDrive $instLoc $uninstStr
            $list += [pscustomobject]@{
                name = $_.DisplayName
                version = [string]$_.DisplayVersion
                publisher = [string]$_.Publisher
                installDate = [string]$_.InstallDate
                sizeMB = $sizeMB
                uninstall = $uninstStr
                quietUninstall = [string]$_.QuietUninstallString
                installLocation = $instLoc
                icon = $iconPath
                drive = $drive
                type = 'Win32'
            }
        }
    }

    $allDrives = @(Get-PSDrive -PSProvider FileSystem | Select-Object -ExpandProperty Root)

    # 2. Steam Games on ALL drives (C:, D:, F:, G:, J:...)
    foreach ($d in $allDrives) {
        $cands = @(
            (Join-Path $d "SteamLibrary\steamapps"),
            (Join-Path $d "Program Files (x86)\Steam\steamapps"),
            (Join-Path $d "Program Files\Steam\steamapps"),
            (Join-Path $d "Games\SteamLibrary\steamapps")
        )
        foreach ($c in $cands) {
            if (Test-Path -LiteralPath $c) {
                Get-ChildItem -LiteralPath $c -Filter "appmanifest_*.acf" -ErrorAction SilentlyContinue | ForEach-Object {
                    $raw = Get-Content -LiteralPath $_.FullName -Raw -ErrorAction SilentlyContinue
                    if ($raw -match '"appid"\s+"(\d+)"' -and $raw -match '"name"\s+"([^"]+)"') {
                        $appId = $Matches[1]
                        $appName = $Matches[2]
                        $sKey = ($appName + '|steam').ToLowerInvariant()
                        if ($seen.ContainsKey($sKey)) { return }
                        $seen[$sKey] = $true

                        $sz = 0
                        if ($raw -match '"SizeOnDisk"\s+"(\d+)"') { $sz = [int64]$Matches[1] }
                        $gameDir = ''
                        if ($raw -match '"installdir"\s+"([^"]+)"') {
                            $gameDir = Join-Path (Join-Path $c "common") $Matches[1]
                        }

                        $icon = ''
                        if ($gameDir -and (Test-Path -LiteralPath $gameDir)) {
                            $firstExe = Get-ChildItem -LiteralPath $gameDir -Filter "*.exe" -File -ErrorAction SilentlyContinue |
                                        Where-Object { $_.Name -notmatch 'crash|unity|report|unins' } | Select-Object -First 1
                            if ($firstExe) { $icon = $firstExe.FullName }
                        }

                        $drvLetter = ($d.Substring(0,2)).ToUpper()
                        $list += [pscustomobject]@{
                            name = $appName
                            version = ''
                            publisher = 'Steam'
                            installDate = ''
                            sizeMB = [math]::Round($sz / 1MB, 1)
                            uninstall = "steam://uninstall/$appId"
                            quietUninstall = "steam://uninstall/$appId"
                            installLocation = $gameDir
                            icon = $icon
                            drive = $drvLetter
                            type = 'Steam Game'
                        }
                    }
                }
            }
        }
    }

    # 3. Epic Games Store apps on all drives
    $epicPath = "$env:ProgramData\Epic\EpicGamesLauncher\Data\Manifests"
    if (Test-Path -LiteralPath $epicPath) {
        Get-ChildItem -LiteralPath $epicPath -Filter "*.item" -ErrorAction SilentlyContinue | ForEach-Object {
            try {
                $jObj = Get-Content -LiteralPath $_.FullName -Raw -ErrorAction SilentlyContinue | ConvertFrom-Json
                if ($jObj -and $jObj.DisplayName) {
                    $eKey = ($jObj.DisplayName + '|epic').ToLowerInvariant()
                    if (-not $seen.ContainsKey($eKey)) {
                        $seen[$eKey] = $true
                        $loc = [string]$jObj.InstallLocation
                        $drvLetter = if ($loc -match '^([a-zA-Z]):\\') { $Matches[1].ToUpper() + ':' } else { 'C:' }
                        $exeIcon = ''
                        if ($loc -and (Test-Path -LiteralPath $loc)) {
                            $ex = Get-ChildItem -LiteralPath $loc -Filter "*.exe" -File -ErrorAction SilentlyContinue | Select-Object -First 1
                            if ($ex) { $exeIcon = $ex.FullName }
                        }
                        $list += [pscustomobject]@{
                            name = $jObj.DisplayName
                            version = [string]$jObj.AppVersionString
                            publisher = 'Epic Games'
                            installDate = ''
                            sizeMB = if ($jObj.TotalInstallSize) { [math]::Round($jObj.TotalInstallSize / 1MB, 1) } else { 0 }
                            uninstall = if ($jObj.UninstallActionPath) { [string]$jObj.UninstallActionPath } else { '' }
                            quietUninstall = ''
                            installLocation = $loc
                            icon = $exeIcon
                            drive = $drvLetter
                            type = 'Epic Game'
                        }
                    }
                }
            } catch { }
        }
    }

    # 4. Standalone Applications & Games on secondary drives (D:, F:, G:, J:...)
    $nonCDrives = @(Get-PSDrive -PSProvider FileSystem | Where-Object { $_.Name -notin @('B', 'C') } | Select-Object -ExpandProperty Root)
    foreach ($d in $nonCDrives) {
        $searchRoots = @(
            $d,
            (Join-Path $d "Games"),
            (Join-Path $d "gamez")
        )
        foreach ($sr in $searchRoots) {
            if (-not (Test-Path -LiteralPath $sr)) { continue }
            Get-ChildItem -LiteralPath $sr -Directory -ErrorAction SilentlyContinue | ForEach-Object {
                $folderName = $_.Name
                $skipFolders = @('$RECYCLE.BIN', 'System Volume Information', 'Recovery', 'Windows', 'Users', 'ProgramData', 'DumpStack.log', 'SteamLibrary', 'inetpub', 'otchet', 'video tt', 'mnt', '123', '423', 'ico', 'PSAutoRecover', 'REVIT WORK', 'from int', 'AITU', 'GTK1', 'EN.LPROJ', 'JAVASCRIPTCORE.RESOURCES1')
                if ($folderName -in $skipFolders) { return }

                $cKey = ($folderName + '|custom').ToLowerInvariant()
                if ($seen.ContainsKey($cKey)) { return }

                $exes = @(Get-ChildItem -LiteralPath $_.FullName -Filter "*.exe" -File -ErrorAction SilentlyContinue | Select-Object -First 3)
                if ($exes.Count -gt 0) {
                    $seen[$cKey] = $true
                    $mainExe = $exes | Where-Object { $_.Name -notmatch 'uninstall|unins000|update|crash|setup' } | Select-Object -First 1
                    if (-not $mainExe) { $mainExe = $exes[0] }

                    $drvLetter = ($d.Substring(0,2)).ToUpper()
                    $list += [pscustomobject]@{
                        name = $folderName
                        version = ''
                        publisher = 'Standalone'
                        installDate = ''
                        sizeMB = 0
                        uninstall = ''
                        quietUninstall = ''
                        installLocation = $_.FullName
                        icon = $mainExe.FullName
                        drive = $drvLetter
                        type = 'Standalone / Game'
                    }
                }
            }
        }
    }

    $list = @($list | Sort-Object name)
    return [pscustomobject]@{ ok = $true; count = $list.Count; items = $list }
}

function Invoke-UninstallProgram($argsObj) {
    $cmd = if ($argsObj.silent -and $argsObj.quietUninstall) { [string]$argsObj.quietUninstall } else { [string]$argsObj.uninstall }
    if (-not $cmd) { return [pscustomobject]@{ ok = $false; error = 'No uninstall command available' } }
    if ($cmd.StartsWith('steam://')) {
        Start-Process $cmd
        return [pscustomobject]@{ ok = $true }
    }
    if ($cmd -match '^msiexec(\.exe)?\s+(.*)$') {
        $rest = $Matches[2]
        if ($argsObj.silent -and $rest -notmatch '/q') { $rest = ($rest -replace '/I', '/X') + ' /qn /norestart' }
        Start-Process 'msiexec.exe' -ArgumentList $rest -Wait
        return [pscustomobject]@{ ok = $true }
    }
    if ($cmd.StartsWith('"')) {
        $idx = $cmd.IndexOf('"', 1)
        if ($idx -gt 1) {
            $exe = $cmd.Substring(1, $idx - 1)
            $arg = $cmd.Substring($idx + 1).Trim()
            if (Test-Path -LiteralPath $exe) {
                if ($arg) { Start-Process -FilePath $exe -ArgumentList $arg -Wait } else { Start-Process -FilePath $exe -Wait }
                return [pscustomobject]@{ ok = $true }
            }
        }
    }
    Start-Process 'cmd.exe' -ArgumentList ('/c ' + $cmd) -Wait
    return [pscustomobject]@{ ok = $true }
}

function Find-Leftovers([string]$name, [string]$publisher) {
    $tokens = @()
    foreach ($raw in @($name, $publisher)) {
        if (-not $raw) { continue }
        $clean = ($raw -replace '\b(Inc|Corp|Corporation|Ltd|LLC|GmbH|Co|Software|Technologies)\b', '' -replace '[^a-zA-Z0-9 ]', ' ').Trim()
        if ($clean.Length -ge 4) { $tokens += $clean }
        $first = ($clean -split '\s+')[0]
        if ($first -and $first.Length -ge 4) { $tokens += $first }
    }
    $tokens = @($tokens | Select-Object -Unique)
    if ($tokens.Count -eq 0) { return [pscustomobject]@{ ok = $true; items = @() } }

    $roots = @($env:LOCALAPPDATA, $env:APPDATA, $env:ProgramData)
    $found = @()
    foreach ($r in $roots) {
        if (-not $r -or -not (Test-Path -LiteralPath $r)) { continue }
        Get-ChildItem -Path $r -Directory -ErrorAction SilentlyContinue | ForEach-Object {
            $dn = $_.Name
            foreach ($tk in $tokens) {
                if ($dn -like "*$tk*") {
                    $sz = 0
                    try {
                        $sz = (Get-ChildItem -Path $_.FullName -File -Recurse -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum).Sum
                    } catch { }
                    $found += [pscustomobject]@{
                        path = $_.FullName
                        kind = 'Folder'
                        reason = "Matches '$tk'"
                        sizeMB = [math]::Round($sz / 1MB, 2)
                    }
                    break
                }
            }
        }
    }
    return [pscustomobject]@{ ok = $true; items = $found }
}

function Move-ToQuarantine($paths, [string]$appName) {
    $qRoot = Join-Path $script:WhaSettingsDir 'quarantine'
    $id = (Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + ([guid]::NewGuid().ToString('N').Substring(0,6))
    $qDir = Join-Path $qRoot $id
    New-Item -ItemType Directory -Path $qDir -Force | Out-Null
    $manifest = @()
    foreach ($p in @($paths)) {
        if (-not $p -or -not (Test-Path -LiteralPath $p)) { continue }
        $leaf = Split-Path -Leaf $p
        $dest = Join-Path $qDir $leaf
        Move-Item -LiteralPath $p -Destination $dest -Force -ErrorAction SilentlyContinue
        $manifest += [pscustomobject]@{ original = $p; stored = $dest }
    }
    $meta = [pscustomobject]@{ id = $id; app = $appName; date = (Get-Date).ToString('yyyy-MM-dd HH:mm'); items = $manifest }
    $meta | ConvertTo-Json -Depth 5 | Set-Content (Join-Path $qDir 'manifest.json') -Encoding UTF8
    return [pscustomobject]@{ ok = $true; id = $id; count = $manifest.Count }
}

function Get-QuarantineList {
    $qRoot = Join-Path $script:WhaSettingsDir 'quarantine'
    if (-not (Test-Path -LiteralPath $qRoot)) { return [pscustomobject]@{ ok = $true; items = @() } }
    $items = @()
    Get-ChildItem -Path $qRoot -Directory -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | ForEach-Object {
        $mf = Join-Path $_.FullName 'manifest.json'
        if (Test-Path -LiteralPath $mf) {
            try { $items += (Get-Content $mf -Raw -Encoding UTF8 | ConvertFrom-Json) } catch { }
        }
    }
    return [pscustomobject]@{ ok = $true; items = $items }
}

function Restore-QuarantineItem([string]$id) {
    $qDir = Join-Path (Join-Path $script:WhaSettingsDir 'quarantine') $id
    $mf = Join-Path $qDir 'manifest.json'
    if (-not (Test-Path -LiteralPath $mf)) { return [pscustomobject]@{ ok = $false; error = 'Not found' } }
    $meta = Get-Content $mf -Raw -Encoding UTF8 | ConvertFrom-Json
    foreach ($it in @($meta.items)) {
        if (Test-Path -LiteralPath $it.stored) {
            $parent = Split-Path -Parent $it.original
            New-Item -ItemType Directory -Path $parent -Force | Out-Null
            Move-Item -LiteralPath $it.stored -Destination $it.original -Force -ErrorAction SilentlyContinue
        }
    }
    Remove-Item -LiteralPath $qDir -Recurse -Force -ErrorAction SilentlyContinue
    return [pscustomobject]@{ ok = $true }
}

function Remove-QuarantineItem([string]$id) {
    $qDir = Join-Path (Join-Path $script:WhaSettingsDir 'quarantine') $id
    if (Test-Path -LiteralPath $qDir) {
        Remove-Item -LiteralPath $qDir -Recurse -Force -ErrorAction SilentlyContinue
    }
    return [pscustomobject]@{ ok = $true }
}

function Get-WingetUpdates {
    $wg = Get-Command 'winget.exe' -ErrorAction SilentlyContinue
    if (-not $wg) { return [pscustomobject]@{ ok = $false; error = 'winget is not installed'; items = @() } }
    if (Get-Command Write-JobLog -ErrorAction SilentlyContinue) { Write-JobLog 'Running winget upgrade scan...' }
    $raw = & $wg.Source upgrade --accept-source-agreements 2>&1 | Out-String
    $lines = $raw -split "`r?`n"
    $items = @()
    $sepIdx = -1
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -match '^-{5,}') { $sepIdx = $i; break }
    }
    if ($sepIdx -ge 1) {
        for ($i = $sepIdx + 1; $i -lt $lines.Count; $i++) {
            $ln = $lines[$i].TrimEnd()
            if (-not $ln -or $ln -match 'upgrades available' -or $ln -match '^\d+\s+package') { continue }
            $cols = $ln -split '\s{2,}'
            if ($cols.Count -ge 4) {
                $items += [pscustomobject]@{
                    name = $cols[0].Trim()
                    id = $cols[1].Trim()
                    version = $cols[2].Trim()
                    available = $cols[3].Trim()
                    source = if ($cols.Count -ge 5) { $cols[4].Trim() } else { 'winget' }
                }
            }
        }
    }
    return [pscustomobject]@{ ok = $true; count = $items.Count; items = $items }
}

function Invoke-WingetUpgrade([string]$id) {
    $wg = Get-Command 'winget.exe' -ErrorAction SilentlyContinue
    if (-not $wg) { return [pscustomobject]@{ ok = $false; error = 'winget not found' } }
    if (Get-Command Write-JobLog -ErrorAction SilentlyContinue) { Write-JobLog "Updating $id..." }
    $argList = if ($id -eq '__ALL__') {
        @('upgrade', '--all', '--silent', '--accept-package-agreements', '--accept-source-agreements')
    } else {
        @('upgrade', '--id', $id, '-e', '--silent', '--accept-package-agreements', '--accept-source-agreements')
    }
    $out = & $wg.Source @argList 2>&1
    if (Get-Command Write-JobLog -ErrorAction SilentlyContinue) {
        foreach ($l in $out) { if ($l) { Write-JobLog ([string]$l) } }
    }
    return [pscustomobject]@{ ok = ($LASTEXITCODE -eq 0); exitCode = $LASTEXITCODE }
}

function Get-HangarCatalog {
    $catalog = @(
        @{ id='7zip.7zip'; name='7-Zip'; cat='Utilities'; kit='Essentials'; desc='High-compression file archiver' },
        @{ id='Mozilla.Firefox'; name='Firefox'; cat='Browser'; kit='Essentials'; desc='Privacy-focused web browser' },
        @{ id='VideoLAN.VLC'; name='VLC Media Player'; cat='Media'; kit='Essentials'; desc='Universal media player' },
        @{ id='Notepad++.Notepad++'; name='Notepad++'; cat='Utilities'; kit='Essentials'; desc='Fast lightweight text & code editor' },
        @{ id='voidtools.Everything'; name='Everything'; cat='Utilities'; kit='Essentials'; desc='Instant NTFS file search' },
        @{ id='ShareX.ShareX'; name='ShareX'; cat='Utilities'; kit='Essentials'; desc='Screenshot & screen recording tool' },
        @{ id='Bitwarden.Bitwarden'; name='Bitwarden'; cat='Security'; kit='Essentials'; desc='Open-source password manager' },
        @{ id='Microsoft.PowerToys'; name='PowerToys'; cat='Utilities'; kit='Essentials'; desc='Windows power user utilities' },
        @{ id='Git.Git'; name='Git'; cat='Developer'; kit='Developer'; desc='Distributed version control' },
        @{ id='Microsoft.VisualStudioCode'; name='Visual Studio Code'; cat='Developer'; kit='Developer'; desc='Extensible code editor' },
        @{ id='Python.Python.3.12'; name='Python 3.12'; cat='Developer'; kit='Developer'; desc='Python runtime and pip' },
        @{ id='OpenJS.NodeJS.LTS'; name='Node.js LTS'; cat='Developer'; kit='Developer'; desc='JavaScript runtime' },
        @{ id='Microsoft.WindowsTerminal'; name='Windows Terminal'; cat='Developer'; kit='Developer'; desc='Modern tabbed terminal' },
        @{ id='Docker.DockerDesktop'; name='Docker Desktop'; cat='Developer'; kit='Developer'; desc='Container development environment' },
        @{ id='Valve.Steam'; name='Steam'; cat='Gaming'; kit='Gamer'; desc='PC gaming platform' },
        @{ id='Discord.Discord'; name='Discord'; cat='Communication'; kit='Gamer'; desc='Voice, video and text chat' },
        @{ id='OBSProject.OBSStudio'; name='OBS Studio'; cat='Media'; kit='Creator'; desc='Streaming and screen recording' },
        @{ id='Guru3D.Afterburner'; name='MSI Afterburner'; cat='Hardware'; kit='Gamer'; desc='GPU monitoring & overclocking' },
        @{ id='CPUID.CPU-Z'; name='CPU-Z'; cat='Hardware'; kit='Utilities'; desc='Detailed CPU & memory diagnostics' },
        @{ id='TechPowerUp.GPU-Z'; name='GPU-Z'; cat='Hardware'; kit='Utilities'; desc='Detailed graphics card telemetry' },
        @{ id='CrystalDewWorld.CrystalDiskInfo'; name='CrystalDiskInfo'; cat='Hardware'; kit='Utilities'; desc='SMART disk health monitor' },
        @{ id='GIMP.GIMP'; name='GIMP'; cat='Media'; kit='Creator'; desc='Image editor' },
        @{ id='BlenderFoundation.Blender'; name='Blender'; cat='Media'; kit='Creator'; desc='3D creation suite' },
        @{ id='HandBrake.HandBrake'; name='HandBrake'; cat='Media'; kit='Creator'; desc='Open-source video transcoder' },
        @{ id='SumatraPDF.SumatraPDF'; name='SumatraPDF'; cat='Utilities'; kit='Essentials'; desc='Fast minimal PDF & eBook reader' },
        @{ id='Rufus.Rufus'; name='Rufus'; cat='Utilities'; kit='Utilities'; desc='Bootable USB drive creator' },
        @{ id='WireGuard.WireGuard'; name='WireGuard'; cat='Security'; kit='Utilities'; desc='Fast modern VPN client' },
        @{ id='LocalSend.LocalSend'; name='LocalSend'; cat='Utilities'; kit='Essentials'; desc='Share files over local network' }
    )
    return [pscustomobject]@{ ok = $true; items = $catalog }
}

function Search-Winget([string]$q) {
    $wg = Get-Command 'winget.exe' -ErrorAction SilentlyContinue
    if (-not $wg -or -not $q) { return [pscustomobject]@{ ok = $false; items = @() } }
    $raw = & $wg.Source search $q --accept-source-agreements 2>&1 | Out-String
    $lines = $raw -split "`r?`n"
    $items = @()
    $sepIdx = -1
    for ($i = 0; $i -lt $lines.Count; $i++) { if ($lines[$i] -match '^-{5,}') { $sepIdx = $i; break } }
    if ($sepIdx -ge 1) {
        for ($i = $sepIdx + 1; $i -lt $lines.Count; $i++) {
            $cols = $lines[$i].TrimEnd() -split '\s{2,}'
            if ($cols.Count -ge 3) {
                $items += [pscustomobject]@{
                    name = $cols[0].Trim()
                    id = $cols[1].Trim()
                    version = $cols[2].Trim()
                }
            }
            if ($items.Count -ge 25) { break }
        }
    }
    return [pscustomobject]@{ ok = $true; items = $items }
}

function Install-HangarApps($ids) {
    $wg = Get-Command 'winget.exe' -ErrorAction SilentlyContinue
    if (-not $wg) { return [pscustomobject]@{ ok = $false; error = 'winget not found' } }
    $done = 0
    foreach ($id in @($ids)) {
        if (-not $id) { continue }
        if (Get-Command Write-JobLog -ErrorAction SilentlyContinue) { Write-JobLog "Installing $id..." }
        $out = & $wg.Source install --id $id -e --silent --accept-package-agreements --accept-source-agreements 2>&1
        if (Get-Command Write-JobLog -ErrorAction SilentlyContinue) {
            foreach ($l in $out) { if ($l) { Write-JobLog ([string]$l) } }
        }
        $done++
    }
    return [pscustomobject]@{ ok = $true; installed = $done }
}
