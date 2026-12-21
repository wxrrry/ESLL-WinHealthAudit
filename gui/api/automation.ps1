function Invoke-automationAction([string]$action, $argsObj) {
    switch ($action) {
        'tasks_list' { return Get-MaintenanceTasks }
        'backups_list' { return Get-AllBackups }
        default { return [pscustomobject]@{ ok = $false; error = "Unknown action: $action" } }
    }
}

function Get-MaintenanceTasks {
    $tasks = @()
    try {
        Get-ScheduledTask -TaskPath '\WinHealthAudit\' -ErrorAction SilentlyContinue | ForEach-Object {
            $info = $_ | Get-ScheduledTaskInfo -ErrorAction SilentlyContinue
            $tasks += [pscustomobject]@{
                name = $_.TaskName
                state = [string]$_.State
                lastRun = if ($info -and $info.LastRunTime -and $info.LastRunTime.Year -gt 1999) { $info.LastRunTime.ToString('yyyy-MM-dd HH:mm') } else { 'Never' }
                nextRun = if ($info -and $info.NextRunTime -and $info.NextRunTime.Year -gt 1999) { $info.NextRunTime.ToString('yyyy-MM-dd HH:mm') } else { '-' }
            }
        }
    } catch { }
    return [pscustomobject]@{ ok = $true; items = $tasks }
}

function Get-AllBackups {
    $restorePoints = @()
    try {
        Get-ComputerRestorePoint -ErrorAction SilentlyContinue | Sort-Object SequenceNumber -Descending | Select-Object -First 20 | ForEach-Object {
            $dt = ''
            try { $dt = [Management.ManagementDateTimeConverter]::ToDateTime($_.CreationTime).ToString('yyyy-MM-dd HH:mm') } catch { }
            $restorePoints += [pscustomobject]@{
                seq = $_.SequenceNumber
                desc = $_.Description
                date = $dt
            }
        }
    } catch { }

    $driverBackups = @()
    $dbDir = Join-Path $script:WhaSettingsDir 'driver-backups'
    if (Test-Path -LiteralPath $dbDir) {
        Get-ChildItem -Path $dbDir -Directory -ErrorAction SilentlyContinue | ForEach-Object {
            $driverBackups += [pscustomobject]@{ name = $_.Name; path = $_.FullName; date = $_.LastWriteTime.ToString('yyyy-MM-dd HH:mm') }
        }
    }

    $quarantine = @()
    $qDir = Join-Path $script:WhaSettingsDir 'quarantine'
    if (Test-Path -LiteralPath $qDir) {
        Get-ChildItem -Path $qDir -Directory -ErrorAction SilentlyContinue | ForEach-Object {
            $quarantine += [pscustomobject]@{ id = $_.Name; path = $_.FullName; date = $_.LastWriteTime.ToString('yyyy-MM-dd HH:mm') }
        }
    }

    return [pscustomobject]@{
        ok = $true
        restorePoints = $restorePoints
        driverBackups = $driverBackups
        quarantine = $quarantine
    }
}
