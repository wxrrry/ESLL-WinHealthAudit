function Invoke-benchmarkAction([string]$action, $argsObj) {
    switch ($action) {
        'cpu' { return Run-CpuBenchmark }
        'memory' { return Run-MemoryBenchmark }
        'history' { return Get-BenchmarkHistory }
        default { return [pscustomobject]@{ ok = $false; error = "Unknown action: $action" } }
    }
}

function Run-CpuBenchmark {
    $threads = [Environment]::ProcessorCount
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $limit = 120000
    $primes = 0
    for ($n = 2; $n -le $limit; $n++) {
        $isPrime = $true
        $max = [int][Math]::Sqrt($n)
        for ($d = 2; $d -le $max; $d++) {
            if (($n % $d) -eq 0) { $isPrime = $false; break }
        }
        if ($isPrime) { $primes++ }
    }
    $sw.Stop()
    $ms = [math]::Max(1, $sw.Elapsed.TotalMilliseconds)
    $singleScore = [math]::Round((3000000.0 / $ms))
    $multiScore = [math]::Round($singleScore * $threads * 0.78)
    return [pscustomobject]@{
        ok = $true
        threads = $threads
        elapsedMs = [math]::Round($ms, 1)
        primes = $primes
        singleScore = $singleScore
        multiScore = $multiScore
    }
}

function Run-MemoryBenchmark {
    $sizeBytes = 64 * 1024 * 1024
    $src = New-Object byte[] $sizeBytes
    $dst = New-Object byte[] $sizeBytes
    (New-Object Random).NextBytes($src)

    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    for ($i = 0; $i -lt 16; $i++) {
        [Buffer]::BlockCopy($src, 0, $dst, 0, $sizeBytes)
    }
    $sw.Stop()
    $totalMB = (64 * 16)
    $mbps = [math]::Round($totalMB / [math]::Max(0.001, $sw.Elapsed.TotalSeconds))
    $score = [math]::Round($mbps / 4.0)
    return [pscustomobject]@{
        ok = $true
        bandwidthMBs = $mbps
        elapsedMs = [math]::Round($sw.Elapsed.TotalMilliseconds, 1)
        score = $score
    }
}

function Get-BenchmarkHistory {
    $file = Join-Path $script:WhaSettingsDir 'benchmarks.json'
    if (-not (Test-Path -LiteralPath $file)) { return [pscustomobject]@{ ok = $true; items = @() } }
    try {
        $items = @(Get-Content $file -Raw -Encoding UTF8 | ConvertFrom-Json)
        return [pscustomobject]@{ ok = $true; items = $items }
    } catch {
        return [pscustomobject]@{ ok = $true; items = @() }
    }
}
