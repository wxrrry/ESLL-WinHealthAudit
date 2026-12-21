param([switch]$Verify)
$ErrorActionPreference = 'Stop'
$root = Join-Path $PSScriptRoot '..\bin'
$names = 'WinHealthAudit-Setup.exe','WinHealthAudit.Core.exe','WinHealthAudit.exe'
$sha = [Security.Cryptography.SHA256]::Create()
function Get-PackageDigest($file) {
    $source = [IO.File]::OpenRead((Join-Path $root $file))
    try { return [BitConverter]::ToString($sha.ComputeHash($source)).Replace('-','') }
    finally { $source.Dispose() }
}
function Assert-Embedded($exe, $resource, $file) {
    $assembly = [Reflection.Assembly]::ReflectionOnlyLoadFrom((Resolve-Path (Join-Path $root $exe)).Path)
    $stream = $assembly.GetManifestResourceStream($resource)
    if (-not $stream) { throw "Missing $resource" }
    try {
        $hash = [BitConverter]::ToString($sha.ComputeHash($stream)).Replace('-','')
        if ($hash -ne (Get-PackageDigest $file)) { throw "Embedded file differs: $resource" }
    } finally { $stream.Dispose() }
}
try {
    Assert-Embedded $names[0] $names[1] $names[1]
    Assert-Embedded $names[0] $names[2] $names[2]
    Assert-Embedded $names[2] $names[1] $names[1]
    if (-not $Verify) { Assert-Embedded $names[2] 'gui.zip' 'gui.zip' }
    $lines = foreach ($name in $names) {
        $hash = (Get-PackageDigest $name).ToLowerInvariant()
        "$hash  $name"
    }
    $path = Join-Path $root 'SHA256SUMS.txt'
    if (-not $Verify) { Set-Content -LiteralPath $path -Value $lines -Encoding ascii }
    if ((Get-Content -LiteralPath $path -Raw).Trim() -cne ($lines -join [Environment]::NewLine)) {
        throw 'Incorrect SHA256SUMS.txt'
    }
    Write-Output 'PASS embedded binaries and SHA256SUMS.txt'
} finally { $sha.Dispose() }
