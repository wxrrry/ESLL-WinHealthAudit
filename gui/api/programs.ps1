function Invoke-programsAction([string]$action, $argsObj) {
    switch ($action) {
        'installed' { return Get-InstalledPrograms }
        'quarantine_list' { return Get-QuarantineList }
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

    $allDrives = @([IO.DriveInfo]::GetDrives() | Where-Object { $_.DriveType -eq 'Fixed' } | Select-Object -ExpandProperty Name)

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
                    if ($raw -notmatch '"appid"\s+"(\d+)"') { return }
                    $appId = $Matches[1]
                    if ($raw -match '"name"\s+"([^"]+)"') {
                        $appName = $Matches[1]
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
    $nonCDrives = @($allDrives | Where-Object { $_ -notmatch '^[BC]:' })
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
