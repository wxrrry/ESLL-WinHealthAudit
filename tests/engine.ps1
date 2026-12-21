$ErrorActionPreference = 'Stop'
$compiler = Join-Path $env:SystemRoot 'Microsoft.NET\Framework\v4.0.30319\csc.exe'
$target = (New-Item -ItemType Directory -Path (Join-Path $env:TEMP ([guid]::NewGuid().ToString()))).FullName
Copy-Item -LiteralPath "$PSScriptRoot\..\bin\WinHealthAudit.Core.exe" -Destination $target
& $compiler /nologo "/r:$target\WinHealthAudit.Core.exe" "/out:$target\EngineTests.exe" "$PSScriptRoot\EngineTests.cs"
if ($LASTEXITCODE) { throw 'Test compilation failed' }
& "$target\EngineTests.exe" "$target\test-reports"
if ($LASTEXITCODE) { throw 'Engine test failed' }
