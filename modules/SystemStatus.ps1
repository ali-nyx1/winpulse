# SystemStatus.ps1 - Canlı genel sistem durumu:
# CPU, RAM, GPU (VRAM + 3D kullanım), diskler ve en çok RAM harcayan 5 program.
#
# Get-SystemSnapshot : verileri toplar (konsol ekranı ve web paneli ortak kullanır)
# Start-SystemStatus : canlı konsol ekranı

function Get-SystemSnapshot {
    param(
        [switch]$IncludeGpuSensors,  # nvidia-smi ile GPU sıcaklık/güç (yalnız yerel)
        [hashtable]$Cache           # isteğe bağlı kalıcı önbellek: pahalı/statik sorguları tekrarlamaz
    )

    # CPU toplam kullanım
    $cpuPct = [double](Get-CimInstance Win32_PerfFormattedData_PerfOS_Processor -Filter "Name='_Total'" -ErrorAction SilentlyContinue).PercentProcessorTime

    # RAM
    $os = Get-CimInstance Win32_OperatingSystem
    $totalRamGb = [math]::Round($os.TotalVisibleMemorySize / 1MB, 2)
    $freeRamGb = [math]::Round($os.FreePhysicalMemory / 1MB, 2)
    $usedRamGb = [math]::Round($totalRamGb - $freeRamGb, 2)
    $ramPct = 0
    if ($totalRamGb -gt 0) { $ramPct = $usedRamGb / $totalRamGb * 100 }

    # CPU donanım bilgisi: tam model adı, çekirdek/thread, maksimum saat hızı
    # (statik bilgi: önbellek varsa yalnız bir kez sorgulanır)
    if ($Cache -and $Cache.CpuHw) {
        $cpuInfo = $Cache.CpuHw
    }
    else {
        $cpuHw = Get-CimInstance Win32_Processor -ErrorAction SilentlyContinue | Select-Object -First 1
        $cpuInfo = [pscustomobject]@{
            name    = if ($cpuHw -and $cpuHw.Name) { $cpuHw.Name.Trim() } else { 'Bilinmiyor' }
            cores   = if ($cpuHw) { $cpuHw.NumberOfCores } else { $null }
            threads = if ($cpuHw) { $cpuHw.NumberOfLogicalProcessors } else { $null }
            maxMhz  = if ($cpuHw) { $cpuHw.MaxClockSpeed } else { $null }
        }
        if ($Cache) { $Cache.CpuHw = $cpuInfo }
    }

    # GPU VRAM: Win32_VideoController.AdapterRAM 4 GB'ta takıldığı için
    # gerçek VRAM registry'deki HardwareInformation.qwMemorySize değerinden okunur.
    if ($Cache -and $null -ne $Cache.Vram) {
        $vramValues = $Cache.Vram
    }
    else {
        $vramValues = @()
        Get-ChildItem "HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}" -ErrorAction SilentlyContinue | ForEach-Object {
            $v = Get-ItemProperty $_.PSPath -Name "HardwareInformation.qwMemorySize" -ErrorAction SilentlyContinue
            if ($v) { $vramValues += [double]$v.'HardwareInformation.qwMemorySize' }
        }
        if ($Cache) { $Cache.Vram = $vramValues }
    }
    $gpuList = @()
    $gi = 0
    foreach ($gpu in (Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue)) {
        $vramGb = $null
        if ($gi -lt $vramValues.Count) { $vramGb = [math]::Round($vramValues[$gi] / 1GB, 2) }
        $gpuList += [pscustomobject]@{ name = $gpu.Name; vramGb = $vramGb; driver = $gpu.DriverVersion }
        $gi++
    }

    # GPU 3D kullanımı (önbellek varsa en fazla 2 saniyede bir sorgulanır)
    if ($Cache -and $null -ne $Cache.Gpu3d -and ((Get-Date) - $Cache.Gpu3dTime).TotalSeconds -lt 2) {
        $gpu3d = $Cache.Gpu3d
    }
    else {
        $gpu3d = (Get-CimInstance Win32_PerfFormattedData_GPUPerformanceCounters_GPUEngine -ErrorAction SilentlyContinue | Where-Object { $_.Name -like '*engtype_3D*' } | Measure-Object UtilizationPercentage -Sum).Sum
        if ($Cache) { $Cache.Gpu3d = $gpu3d; $Cache.Gpu3dTime = Get-Date }
    }
    if ($null -eq $gpu3d) { $gpu3d = 0 }
    if ($gpu3d -gt 100) { $gpu3d = 100 }

    # Diskler
    $disks = @()
    foreach ($d in (Get-CimInstance Win32_LogicalDisk -Filter "DriveType=3")) {
        $sizeGb = 0; $freeGb = 0; $dPct = 0
        if ($d.Size) {
            $sizeGb = [math]::Round($d.Size / 1GB, 1)
            $freeGb = [math]::Round($d.FreeSpace / 1GB, 1)
            $dPct = [math]::Round((1 - $d.FreeSpace / $d.Size) * 100, 1)
        }
        $disks += [pscustomobject]@{ id = $d.DeviceID; sizeGb = $sizeGb; freeGb = $freeGb; pct = $dPct }
    }

    # En çok RAM harcayan programlar
    $topRam = @()
    foreach ($p in (Get-Process | Sort-Object WorkingSet64 -Descending | Select-Object -First 5)) {
        $topRam += [pscustomobject]@{ name = $p.ProcessName; ramMb = [math]::Round($p.WorkingSet64 / 1MB, 1) }
    }

    # Ağ hızları (yerel performans sayaçları, bayt/sn)
    $netDown = [double]0
    $netUp = [double]0
    Get-CimInstance Win32_PerfFormattedData_Tcpip_NetworkInterface -ErrorAction SilentlyContinue | ForEach-Object {
        $netDown += [double]$_.BytesReceivedPersec
        $netUp += [double]$_.BytesSentPersec
    }

    # GPU sıcaklık/güç (isteğe bağlı; nvidia-smi yalnız yerel çalışır)
    # Önbellek varsa en fazla 5 saniyede bir yenilenir.
    $gpuTemp = $null
    $gpuPower = $null
    if ($IncludeGpuSensors) {
        if ($Cache -and $null -ne $Cache.GpuSensors -and ((Get-Date) - $Cache.GpuSensorsTime).TotalSeconds -lt 5) {
            $gpuTemp = $Cache.GpuSensors.Temp
            $gpuPower = $Cache.GpuSensors.Power
        }
        else {
            $smiPath = $null
            $smiCmd = Get-Command nvidia-smi -ErrorAction SilentlyContinue
            if ($smiCmd) { $smiPath = $smiCmd.Source }
            elseif (Test-Path "$env:SystemRoot\System32\nvidia-smi.exe") { $smiPath = "$env:SystemRoot\System32\nvidia-smi.exe" }
            if ($smiPath) {
                try {
                    $smiOut = & $smiPath --query-gpu=temperature.gpu,power.draw --format=csv,noheader,nounits 2>$null | Select-Object -First 1
                    if ($smiOut) {
                        $parts = ([string]$smiOut) -split ','
                        if ($parts.Count -ge 2) {
                            $gpuTemp = [math]::Round([double]$parts[0].Trim(), 0)
                            $gpuPower = [math]::Round([double]$parts[1].Trim(), 0)
                        }
                    }
                } catch { }
            }
            if ($Cache) { $Cache.GpuSensors = @{ Temp = $gpuTemp; Power = $gpuPower }; $Cache.GpuSensorsTime = Get-Date }
        }
    }

    # Disk G/Ç (toplam)
    $diskReadBps = [double]0
    $diskWriteBps = [double]0
    $diskBusyPct = [double]0
    $diskTotal = Get-CimInstance Win32_PerfFormattedData_PerfDisk_LogicalDisk -Filter "Name='_Total'" -ErrorAction SilentlyContinue
    if ($diskTotal) {
        $diskReadBps = [double]$diskTotal.DiskReadBytesPersec
        $diskWriteBps = [double]$diskTotal.DiskWriteBytesPersec
        $diskBusyPct = [double]$diskTotal.PercentDiskTime
        if ($diskBusyPct -gt 100) { $diskBusyPct = 100 }
    }

    # CPU sıcaklığı (çoğu sistemde yönetici izni gerekir; okunamazsa $null)
    # Önbellek varsa en fazla 10 saniyede bir denenir.
    $cpuTemp = $null
    if ($Cache -and $Cache.CpuTemp -and ((Get-Date) - $Cache.CpuTempTime).TotalSeconds -lt 10) {
        $cpuTemp = $Cache.CpuTemp.Value
    }
    else {
        try {
            $zone = Get-CimInstance -Namespace 'root/WMI' -ClassName MSAcpi_ThermalZoneTemperature -ErrorAction Stop | Select-Object -First 1
            if ($zone) { $cpuTemp = [math]::Round(($zone.CurrentTemperature - 2732) / 10, 0) }
        } catch { }
        if ($Cache) { $Cache.CpuTemp = @{ Value = $cpuTemp }; $Cache.CpuTempTime = Get-Date }
    }

    return [pscustomobject]@{
        timestamp = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
        cpuPct    = [math]::Round($cpuPct, 1)
        cores     = [Environment]::ProcessorCount
        cpu       = $cpuInfo
        ram       = [pscustomobject]@{ totalGb = $totalRamGb; freeGb = $freeRamGb; usedGb = $usedRamGb; pct = [math]::Round($ramPct, 1) }
        gpus      = $gpuList
        gpu3dPct  = [math]::Round($gpu3d, 1)
        disks     = $disks
        topRam    = $topRam
        network   = [pscustomobject]@{ downBps = [math]::Round($netDown, 0); upBps = [math]::Round($netUp, 0) }
        diskIo    = [pscustomobject]@{ readBps = [math]::Round($diskReadBps, 0); writeBps = [math]::Round($diskWriteBps, 0); busyPct = [math]::Round($diskBusyPct, 1) }
        gpuTempC  = $gpuTemp
        gpuPowerW = $gpuPower
        cpuTempC  = $cpuTemp
    }
}

function Start-SystemStatus {
    param(
        [int]$IntervalMs = 1000,
        [int]$DurationSec = 0
    )

    $startTime = Get-Date

    try {
        while ($true) {
            $s = Get-SystemSnapshot

            try { Clear-Host } catch { }

            Write-Host ("WinPulse  -  {0}   (bitirmek için Ctrl+C veya Q)" -f $s.timestamp) -ForegroundColor Cyan
            Write-Host ""
            Write-Host ("CPU  {0} {1,5:N1}%" -f (Get-Bar $s.cpuPct), $s.cpuPct) -ForegroundColor Green
            Write-Host ("RAM  {0} {1,5:N1}%   {2:N2} GB / {3:N2} GB dolu   ({4:N2} GB boş)" -f (Get-Bar $s.ram.pct), $s.ram.pct, $s.ram.usedGb, $s.ram.totalGb, $s.ram.freeGb) -ForegroundColor Yellow
            Write-Host ""
            Write-Host "Ekran kartı (GPU):" -ForegroundColor Cyan
            foreach ($gpu in $s.gpus) {
                $vram = "bilinmiyor"
                if ($gpu.vramGb) { $vram = "{0:N1} GB" -f $gpu.vramGb }
                Write-Host ("  {0}   VRAM: {1}   Sürücü: {2}" -f $gpu.name, $vram, $gpu.driver)
            }
            Write-Host ("  GPU 3D kullanım: {0} {1,5:N1}%" -f (Get-Bar $s.gpu3dPct 20), $s.gpu3dPct)
            Write-Host ""
            Write-Host "Disk:" -ForegroundColor Cyan
            foreach ($d in $s.disks) {
                Write-Host ("  {0} {1} {2,5:N1}%   {3:N1} GB boş / {4:N1} GB" -f $d.id, (Get-Bar $d.pct 20), $d.pct, $d.freeGb, $d.sizeGb)
            }
            Write-Host ""
            Write-Host "En çok RAM harcayan 5 program:" -ForegroundColor Cyan
            foreach ($p in $s.topRam) {
                Write-Host ("  {0,-25} {1,9:N1} MB" -f $p.name, $p.ramMb)
            }
            Write-Host ""

            if (Test-QuitKey) { break }
            if ($DurationSec -gt 0 -and ((Get-Date) - $startTime).TotalSeconds -ge $DurationSec) { break }
            Start-Sleep -Milliseconds $IntervalMs
        }
    }
    finally {
        Write-Host ""
        Write-Host "Genel durum kapatıldı." -ForegroundColor Yellow
    }
}
