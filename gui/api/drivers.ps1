function Invoke-driversAction([string]$action, $argsObj) {
    switch ($action) {
        'list' { return Get-DriverInventory }
        'problems' { return Get-ProblemDevices }
        'backups' { return Get-DriverBackups }
        default { return [pscustomobject]@{ ok = $false; error = "Unknown action: $action" } }
    }
}

function Get-DriverInventory {
    $items = @(Get-CimInstance Win32_PnPSignedDriver -ErrorAction SilentlyContinue |
        Where-Object { $_.DeviceName } |
        Sort-Object DeviceClass, DeviceName |
        ForEach-Object {
            $dt = ''
            if ($_.DriverDate) {
                try { $dt = ([DateTime]$_.DriverDate).ToString('yyyy-MM-dd') } catch { }
            }
            [pscustomobject]@{
                name = $_.DeviceName
                class = $_.DeviceClass
                provider = $_.DriverProviderName
                version = $_.DriverVersion
                date = $dt
                signed = [bool]$_.IsSigned
                deviceId = $_.DeviceID
            }
        })
    return [pscustomobject]@{ ok = $true; count = $items.Count; items = $items }
}

function Get-ProblemDevices {
    $problems = @(Get-CimInstance Win32_PnPEntity -ErrorAction SilentlyContinue |
        Where-Object { $_.ConfigManagerErrorCode -ne 0 } |
        ForEach-Object {
            [pscustomobject]@{
                name = $_.Name
                class = $_.PNPClass
                status = $_.Status
                errorCode = [int]$_.ConfigManagerErrorCode
                deviceId = $_.PNPDeviceID
            }
        })
    return [pscustomobject]@{ ok = $true; count = $problems.Count; items = $problems }
}

function Get-DriverBackups {
    $base = Join-Path $script:WhaSettingsDir 'driver-backups'
    if (-not (Test-Path -LiteralPath $base)) {
        return [pscustomobject]@{ ok = $true; items = @() }
    }
    $dirs = @(Get-ChildItem -Path $base -Directory -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | ForEach-Object {
        $files = @(Get-ChildItem -Path $_.FullName -Filter '*.inf' -Recurse -ErrorAction SilentlyContinue).Count
        [pscustomobject]@{
            name = $_.Name
            path = $_.FullName
            date = $_.LastWriteTime.ToString('yyyy-MM-dd HH:mm')
            infCount = $files
        }
    })
    return [pscustomobject]@{ ok = $true; items = $dirs }
}
