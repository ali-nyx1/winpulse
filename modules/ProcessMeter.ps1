# ProcessMeter.ps1 - Tekil program/işlem kaynak ölçer:
# CPU (çekirdek sayısına göre normalize), RAM, özel bellek, iş parçacığı; isteğe bağlı CSV.
#
# Get-ProcessUsageSample : tek örnek üretir (konsol ve masaüstü uygulaması ortak kullanır)
# Resolve-TargetProcess  : işlem adı veya PID -> Process nesnesi
# Start-ProcessMeter     : konsol ölçüm döngüsü

function Resolve-TargetProcess {
    param([string]$NameOrId)
    if ($NameOrId -match '^\d+$') {
        return Get-Process -Id ([int]$NameOrId) -ErrorAction SilentlyContinue
    }
    $cleanName = $NameOrId -replace '\.exe$', ''
    return Get-Process -Name $cleanName -ErrorAction SilentlyContinue | Select-Object -First 1
}

function Get-ProcessUsageSample {
    # Tek örnek: CPU % (tüm çekirdeklere göre normalize), RAM, özel RAM, thread.
    # Önceki örneğin CPU süresi ve zamanı verilerek delta hesaplanır.
    param(
        [Parameter(Mandatory = $true)][System.Diagnostics.Process]$Target,
        [double]$LastCpuSeconds,
        [datetime]$LastTime
    )

    $now = Get-Date
    $cpuSeconds = $Target.TotalProcessorTime.TotalSeconds
    $elapsed = ($now - $LastTime).TotalSeconds
    if ($elapsed -le 0) { $elapsed = 0.001 }
    $cores = [Environment]::ProcessorCount

    $cpuPct = (($cpuSeconds - $LastCpuSeconds) / $elapsed / $cores) * 100
    if ($cpuPct -lt 0) { $cpuPct = 0 }

    return [pscustomobject]@{
        time       = $now
        cpu        = [math]::Round($cpuPct, 2)
        ramMb      = [math]::Round($Target.WorkingSet64 / 1MB, 1)
        privateMb  = [math]::Round($Target.PrivateMemorySize64 / 1MB, 1)
        threads    = $Target.Threads.Count
        cpuSeconds = $cpuSeconds
    }
}

function Start-ProcessMeter {
    param(
        [Parameter(Mandatory = $true)][string]$Process,
        [int]$IntervalMs = 1000,
        [int]$DurationSec = 0,
        [string]$LogCsv
    )

    $target = Resolve-TargetProcess $Process
    if (-not $target) {
        Write-ErrLine "İşlem bulunamadı: $Process"
        return $false
    }

    $cpuCores = [Environment]::ProcessorCount
    $startTime = Get-Date
    $lastTime = $startTime
    $lastCpuSeconds = $target.TotalProcessorTime.TotalSeconds

    $maxCpu = [double]0
    $maxRamMb = [double]0
    $sumCpu = [double]0
    $sumRamMb = [double]0
    $sampleCount = 0

    Write-Host ""
    Write-Host ("Hedef : {0} (PID {1})" -f $target.ProcessName, $target.Id)
    Write-Host ("Çekirdek sayısı : {0}   Ölçüm aralığı : {1} ms" -f $cpuCores, $IntervalMs)
    if ($DurationSec -gt 0) { Write-Host ("Süre : {0} sn" -f $DurationSec) } else { Write-Host "Süre : bitirmek için Ctrl+C veya Q" }
    Write-Host ""

    if ($LogCsv) {
        $logDir = Split-Path -Parent $LogCsv
        if ($logDir -and -not (Test-Path $logDir)) { New-Item -ItemType Directory -Path $logDir | Out-Null }
        'Zaman;CPU_Yuzde;RAM_MB;Ozel_RAM_MB;Is_Parcacigi' | Out-File -FilePath $LogCsv -Encoding UTF8
        Write-InfoLine ("CSV kaydı: {0}" -f $LogCsv)
    }

    try {
        while ($true) {
            Start-Sleep -Milliseconds $IntervalMs

            $p = Get-Process -Id $target.Id -ErrorAction SilentlyContinue
            if (-not $p) {
                Write-WarnLine "İşlem kapandı."
                break
            }

            $sample = Get-ProcessUsageSample -Target $p -LastCpuSeconds $lastCpuSeconds -LastTime $lastTime

            $maxCpu = [math]::Max($maxCpu, $sample.cpu)
            $maxRamMb = [math]::Max($maxRamMb, $sample.ramMb)
            $sumCpu += $sample.cpu
            $sumRamMb += $sample.ramMb
            $sampleCount++

            Write-Host ("[{0}] CPU: {1,5:N1}%   RAM: {2,9:N1} MB ({3:N2} GB)   Özel: {4,9:N1} MB   İş parçacığı: {5}" -f `
                $sample.time.ToString('HH:mm:ss'), $sample.cpu, $sample.ramMb, ($sample.ramMb / 1024), $sample.privateMb, $sample.threads)

            if ($LogCsv) {
                $row = "{0};{1:N2};{2:N2};{3:N2};{4}" -f $sample.time.ToString('yyyy-MM-dd HH:mm:ss.fff'), $sample.cpu, $sample.ramMb, $sample.privateMb, $sample.threads
                Add-Content -Path $LogCsv -Value $row -Encoding UTF8
            }

            $lastTime = $sample.time
            $lastCpuSeconds = $sample.cpuSeconds

            if (Test-QuitKey) { Write-WarnLine "Q ile bitirildi."; break }
            if ($DurationSec -gt 0 -and ($sample.time - $startTime).TotalSeconds -ge $DurationSec) { break }
        }
    }
    finally {
        Write-Host ""
        Write-Host "---- Özet ----" -ForegroundColor Cyan
        if ($sampleCount -gt 0) {
            Write-Host ("Ortalama CPU : {0:N1}%    Maksimum CPU : {1:N1}%" -f ($sumCpu / $sampleCount), $maxCpu)
            Write-Host ("Ortalama RAM : {0:N1} MB  Maksimum RAM : {1:N1} MB ({2:N2} GB)" -f ($sumRamMb / $sampleCount), $maxRamMb, ($maxRamMb / 1024))
        }
        if ($LogCsv) { Write-Host ("CSV kaydedildi: {0}" -f $LogCsv) }
    }

    return $true
}
