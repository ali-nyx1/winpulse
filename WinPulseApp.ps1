# WinPulseApp.ps1 - WinPulse masaüstü uygulaması (WinForms, tamamen yerel).
# Başlatmak için: WinPulseApp.bat (veya: powershell -STA -File WinPulseApp.ps1)
#
# Görünümler: Genel Durum · İşlem İzleyici
# Ağır veri toplama arka plan runspace'inde çalışır; arayüz donmaz.

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

# Kendi çalışma setimizi ölçmek/temizlemek için yerel Windows API (internet gerekmez)
Add-Type -Namespace WinPulse -Name Mem -MemberDefinition @'
[System.Runtime.InteropServices.DllImport("psapi.dll")] public static extern bool EmptyWorkingSet(System.IntPtr hProcess);
'@

$ErrorActionPreference = 'Stop'

$script:Root = $PSScriptRoot
. (Join-Path $Root 'modules\Common.ps1')
. (Join-Path $Root 'modules\SystemStatus.ps1')
. (Join-Path $Root 'modules\ProcessMeter.ps1')
$script:WinPulseRoot = $Root

# ------------------------------------------------------------------ renkler
$script:ClrBg       = [System.Drawing.Color]::FromArgb(12, 12, 14)
$script:ClrSurface  = [System.Drawing.Color]::FromArgb(20, 20, 22)
$script:ClrSurface2 = [System.Drawing.Color]::FromArgb(26, 26, 29)
$script:ClrBorder   = [System.Drawing.Color]::FromArgb(42, 42, 47)
$script:ClrText     = [System.Drawing.Color]::FromArgb(236, 236, 238)
$script:ClrMuted    = [System.Drawing.Color]::FromArgb(155, 155, 163)
$script:ClrRed      = [System.Drawing.Color]::FromArgb(239, 68, 68)
$script:ClrRedDark  = [System.Drawing.Color]::FromArgb(220, 38, 38)

$script:Ui = @{}
$script:Meter = @{ Proc = $null; LastCpu = 0; LastTime = $null; CsvPath = ''; StartTime = $null; DurationSec = 0 }
$script:MeterStats = @{ Count = 0; SumCpu = 0.0; MaxCpu = 0.0; SumRam = 0.0; MaxRam = 0.0 }
$script:DashPs = $null
$script:DashHandle = $null
$script:ProcPs = $null
$script:ProcHandle = $null
$script:ProcPrev = @{ Time = $null; Values = @{} }
$script:PerfStats = @{}
$script:CpuThreshold = 85
$script:RamThreshold = 85
$script:CpuPrev = @{ Time = $null; Values = @{} }

# ------------------------------------------------------------------ UI yardımcıları
function New-UiLabel {
    param(
        [string]$Text, [int]$X, [int]$Y, [int]$W = 200, [int]$H = 20,
        [int]$Size = 9, $Color, [switch]$Bold, [switch]$Mono
    )
    if (-not $Color) { $Color = $script:ClrText }
    $l = New-Object System.Windows.Forms.Label
    $l.AutoSize = $false   # boyutlar sabit kalır; metin kutuyu aşıp üst üste binmez
    $l.Text = $Text
    $l.Location = New-Object System.Drawing.Point -ArgumentList $X, $Y
    $l.Size = New-Object System.Drawing.Size -ArgumentList $W, $H
    $l.ForeColor = $Color
    $l.BackColor = [System.Drawing.Color]::Transparent
    $fontName = if ($Mono) { 'Consolas' } else { 'Segoe UI' }
    $style = if ($Bold) { [System.Drawing.FontStyle]::Bold } else { [System.Drawing.FontStyle]::Regular }
    $l.Font = New-Object System.Drawing.Font -ArgumentList $fontName, $Size, $style
    return $l
}

function New-UiButton {
    param([string]$Text, [int]$X, [int]$Y, [int]$W = 100, [int]$H = 30, [switch]$Primary)
    $b = New-Object System.Windows.Forms.Button
    $b.Text = $Text
    $b.Location = New-Object System.Drawing.Point -ArgumentList $X, $Y
    $b.Size = New-Object System.Drawing.Size -ArgumentList $W, $H
    $b.FlatStyle = 'Flat'
    $b.FlatAppearance.BorderSize = 0
    $b.Font = New-Object System.Drawing.Font -ArgumentList 'Segoe UI', 9, ([System.Drawing.FontStyle]::Bold)
    $b.Cursor = [System.Windows.Forms.Cursors]::Hand
    if ($Primary) {
        $b.BackColor = $script:ClrRedDark
        $b.ForeColor = [System.Drawing.Color]::White
        $b.FlatAppearance.MouseOverBackColor = $script:ClrRed
    }
    else {
        $b.BackColor = $script:ClrSurface2
        $b.ForeColor = $script:ClrText
        $b.FlatAppearance.MouseOverBackColor = [System.Drawing.Color]::FromArgb(38, 38, 43)
    }
    return $b
}

function New-UiTextBox {
    param([int]$X, [int]$Y, [int]$W = 260)
    $t = New-Object System.Windows.Forms.TextBox
    $t.Location = New-Object System.Drawing.Point -ArgumentList $X, $Y
    $t.Size = New-Object System.Drawing.Size -ArgumentList $W, 26
    $t.BackColor = $script:ClrSurface2
    $t.ForeColor = $script:ClrText
    $t.BorderStyle = 'FixedSingle'
    $t.Font = New-Object System.Drawing.Font -ArgumentList 'Segoe UI', 10
    return $t
}

function New-UiNumeric {
    param([int]$X, [int]$Y, [int]$W = 90, [int]$Min = 0, [int]$Max = 100000, [int]$Value = 0, [int]$Step = 1)
    $n = New-Object System.Windows.Forms.NumericUpDown
    $n.Location = New-Object System.Drawing.Point -ArgumentList $X, $Y
    $n.Size = New-Object System.Drawing.Size -ArgumentList $W, 26
    $n.Minimum = $Min
    $n.Maximum = $Max
    $n.Value = $Value
    $n.Increment = $Step
    $n.BackColor = $script:ClrSurface2
    $n.ForeColor = $script:ClrText
    $n.BorderStyle = 'FixedSingle'
    return $n
}

function New-DarkListView {
    param([int]$X, [int]$Y, [int]$W, [int]$H, [string[]]$Columns, [int[]]$Widths, [int[]]$RightAlign = @())
    $lv = New-Object System.Windows.Forms.ListView
    $lv.Location = New-Object System.Drawing.Point -ArgumentList $X, $Y
    $lv.Size = New-Object System.Drawing.Size -ArgumentList $W, $H
    $lv.View = 'Details'
    $lv.FullRowSelect = $true
    $lv.HideSelection = $false
    $lv.GridLines = $false
    $lv.BorderStyle = 'None'
    $lv.BackColor = [System.Drawing.Color]::FromArgb(15, 15, 17)
    $lv.ForeColor = $script:ClrText
    $lv.Font = New-Object System.Drawing.Font -ArgumentList 'Consolas', 9
    for ($i = 0; $i -lt $Columns.Count; $i++) {
        [void]$lv.Columns.Add($Columns[$i], $Widths[$i])
        if ($RightAlign -contains $i) {
            $lv.Columns[$i].TextAlign = [System.Windows.Forms.HorizontalAlignment]::Right
        }
    }
    return $lv
}

function New-Card {
    param([int]$X, [int]$Y, [int]$W, [int]$H)
    $p = New-Object System.Windows.Forms.Panel
    $p.Location = New-Object System.Drawing.Point -ArgumentList $X, $Y
    $p.Size = New-Object System.Drawing.Size -ArgumentList $W, $H
    $p.BackColor = $script:ClrSurface
    $p.add_Paint({
        param($sender, $e)
        $pen = New-Object System.Drawing.Pen -ArgumentList $script:ClrBorder, 1
        $e.Graphics.DrawRectangle($pen, 0, 0, $sender.Width - 1, $sender.Height - 1)
        $pen.Dispose()
    })
    return $p
}

function New-BarControl {
    param([int]$X, [int]$Y, [int]$W)
    $track = New-Object System.Windows.Forms.Panel
    $track.Location = New-Object System.Drawing.Point -ArgumentList $X, $Y
    $track.Size = New-Object System.Drawing.Size -ArgumentList $W, 7
    $track.BackColor = [System.Drawing.Color]::FromArgb(32, 32, 36)
    $fill = New-Object System.Windows.Forms.Panel
    $fill.Location = New-Object System.Drawing.Point -ArgumentList 0, 0
    $fill.Size = New-Object System.Drawing.Size -ArgumentList 0, 7
    $fill.BackColor = $script:ClrRed
    $track.Controls.Add($fill)
    return @{ Track = $track; Fill = $fill }
}

function Set-BarValue {
    param($Bar, [double]$Pct)
    $pct = [math]::Max(0, [math]::Min(100, $Pct))
    $Bar.Fill.Width = [int]($Bar.Track.Width * $pct / 100)
}

function New-ChartControl {
    param([int]$X, [int]$Y, [int]$W, [int]$H, [double]$Max = 100, [string]$EmptyText = 'Veri bekleniyor...', [string]$Unit = '')
    $p = New-Object System.Windows.Forms.Panel
    $p.Location = New-Object System.Drawing.Point -ArgumentList $X, $Y
    $p.Size = New-Object System.Drawing.Size -ArgumentList $W, $H
    $p.BackColor = $script:ClrSurface
    $p.Tag = @{ Data = (New-Object System.Collections.ArrayList); Max = $Max; EmptyText = $EmptyText; Unit = $Unit }
    $p.add_Paint({
        param($sender, $e)
        $g = $e.Graphics
        $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
        $t = $sender.Tag
        $w = $sender.Width
        $h = $sender.Height

        # yatay referans çizgileri
        $gridPen = New-Object System.Drawing.Pen -ArgumentList ([System.Drawing.Color]::FromArgb(22, 255, 255, 255)), 1
        for ($i = 1; $i -lt 4; $i++) {
            $gy = [int]($h / 4 * $i)
            $g.DrawLine($gridPen, 0, $gy, $w, $gy)
        }
        $gridPen.Dispose()

        $data = @($t.Data)
        if ($data.Count -lt 2) {
            $brush = New-Object System.Drawing.SolidBrush -ArgumentList ([System.Drawing.Color]::FromArgb(90, $script:ClrMuted))
            $font = New-Object System.Drawing.Font -ArgumentList 'Segoe UI', 8
            $g.DrawString($t.EmptyText, $font, $brush, [float]10, [float]($h / 2 - 8))
            $font.Dispose()
            $brush.Dispose()
            return
        }

        $max = $t.Max
        if (-not $max) {
            $max = (($data | Measure-Object -Maximum).Maximum) * 1.15
            if ($max -le 0) { $max = 1 }
        }

        # Ölçek (maks) ve anlık değer etiketleri: sayı + birim
        $font = New-Object System.Drawing.Font -ArgumentList 'Consolas', 8
        $mutedBrush = New-Object System.Drawing.SolidBrush -ArgumentList ([System.Drawing.Color]::FromArgb(130, $script:ClrMuted))
        $redBrush = New-Object System.Drawing.SolidBrush -ArgumentList $script:ClrRed
        $g.DrawString(('{0:N0}{1}' -f $max, $t.Unit), $font, $mutedBrush, [float]2, [float]2)
        $lastText = ('{0:N0}{1}' -f $data[$data.Count - 1], $t.Unit)
        $tw = $g.MeasureString($lastText, $font)
        $g.DrawString($lastText, $font, $redBrush, [float]($w - $tw.Width - 2), [float]2)
        $font.Dispose()
        $mutedBrush.Dispose()
        $redBrush.Dispose()

        $step = $w / 59
        $pts = New-Object System.Collections.Generic.List[System.Drawing.PointF]
        for ($i = 0; $i -lt $data.Count; $i++) {
            $px = $w - ($data.Count - 1 - $i) * $step
            $py = $h - 3 - ($data[$i] / $max) * ($h - 6)
            $pts.Add((New-Object System.Drawing.PointF -ArgumentList ([float]$px), ([float]$py)))
        }

        $pen = New-Object System.Drawing.Pen -ArgumentList $script:ClrRed, 2
        if ($pts.Count -ge 2) { $g.DrawLines($pen, $pts.ToArray()) }
        $pen.Dispose()
    })
    return $p
}

function Add-ChartPoint {
    param($Chart, [double]$Value, [int]$Capacity = 60)
    if (-not $Chart) { return }
    $list = $Chart.Tag.Data
    [void]$list.Add($Value)
    while ($list.Count -gt $Capacity) { $list.RemoveAt(0) }
    $Chart.Invalidate()
}

function Format-Rate {
    param([double]$Bps)
    if ($Bps -ge 1MB) { return ('{0:N2} MB/s' -f ($Bps / 1MB)) }
    if ($Bps -ge 1KB) { return ('{0:N1} KB/s' -f ($Bps / 1KB)) }
    return ('{0:N0} B/s' -f $Bps)
}

# ------------------------------------------------------------------ arka plan snapshot
# Kalıcı bir PowerShell runspace'i kullanılır: modüller bir kez yüklenir, pahalı/statik
# sorgular orada önbelleklenir ve arayüz hiç donmaz.
function Start-DashSnapshot {
    if (-not $script:DashPs) {
        $script:DashPs = [powershell]::Create()
    }
    $script:DashPs.Commands.Clear()
    [void]$script:DashPs.AddScript(@'
param($r)
if (-not $global:WPCache) { $global:WPCache = @{} }
. (Join-Path $r "modules\SystemStatus.ps1")
Get-SystemSnapshot -IncludeGpuSensors -Cache $global:WPCache
'@)
    [void]$script:DashPs.AddArgument($script:Root)
    $script:DashHandle = $script:DashPs.BeginInvoke()
}

function Poll-DashSnapshot {
    if (-not $script:DashHandle -or -not $script:DashHandle.IsCompleted) { return }
    try {
        $result = $script:DashPs.EndInvoke($script:DashHandle)
        if ($script:DashPs.Streams.Error.Count -gt 0) {
            $msg = $script:DashPs.Streams.Error[0].ToString()
            $script:DashPs.Streams.Error.Clear()
            throw $msg
        }
        $last = $null
        foreach ($o in $result) { $last = $o }
        if ($last) {
            Render-Dashboard $last
            Render-Performance $last
        }
    }
    catch {
        $script:Ui.DashTime.Text = 'Hata: ' + $_.Exception.Message
    }
    finally {
        $script:DashHandle = $null
    }
}

# ------------------------------------------------------------------ genel durum
function Render-Dashboard {
    param($s)
    try {
        $script:Ui.DashTime.Text = $s.timestamp

        # ---- CPU: tam model adı + çekirdek/thread/GHz + anlık kullanım
        $script:Ui.CpuVal.Text = ('{0:N1}' -f $s.cpuPct).Replace('.', ',') + '%'
        Set-BarValue -Bar $script:Ui.CpuBar -Pct $s.cpuPct
        Add-ChartPoint -Chart $script:Ui.CpuChart -Value $s.cpuPct

        $cpuHw = $s.cpu
        if ($cpuHw -and $cpuHw.name) { $script:Ui.CpuName.Text = [string]$cpuHw.name }
        else { $script:Ui.CpuName.Text = 'İşlemci modeli okunamadı' }
        $cpuParts = @()
        if ($cpuHw) {
            if ($cpuHw.cores) { $cpuParts += ('{0} çekirdek' -f $cpuHw.cores) }
            if ($cpuHw.threads) { $cpuParts += ('{0} iş parçacığı' -f $cpuHw.threads) }
            if ($cpuHw.maxMhz) { $cpuParts += ('{0:N2} GHz' -f ($cpuHw.maxMhz / 1000)) }
        }
        $script:Ui.CpuSub.Text = $cpuParts -join ' · '

        # ---- RAM
        $ram = $s.ram
        $script:Ui.RamVal.Text = ('{0:N1}' -f $ram.pct).Replace('.', ',') + '%'
        $script:Ui.RamName.Text = 'Fiziksel bellek'
        $script:Ui.RamSub.Text = ('{0:N2} GB dolu / {1:N2} GB · {2:N2} GB boş  ({3:N0} MB kullanımda)' -f $ram.usedGb, $ram.totalGb, $ram.freeGb, ($ram.usedGb * 1024))
        Set-BarValue -Bar $script:Ui.RamBar -Pct $ram.pct
        Add-ChartPoint -Chart $script:Ui.RamChart -Value $ram.pct

        # ---- Ağ hızı
        $net = $s.network
        if ($net) {
            $script:Ui.NetLabel.Text = ('Ağ  ↓ {0}   ↑ {1}' -f (Format-Rate $net.downBps), (Format-Rate $net.upBps))
            Add-ChartPoint -Chart $script:Ui.NetChart -Value ($net.downBps / 1MB)
        }

        # ---- Eşik uyarıları (CPU/RAM yüksekse kırmızı vurgu)
        $cpuOver = ($s.cpuPct -gt $script:CpuThreshold)
        $ramOver = ($ram.pct -gt $script:RamThreshold)
        $script:Ui.CpuVal.ForeColor = if ($cpuOver) { $script:ClrRed } else { $script:ClrText }
        $script:Ui.RamVal.ForeColor = if ($ramOver) { $script:ClrRed } else { $script:ClrText }
        $warn = @()
        if ($cpuOver) { $warn += ('CPU {0:N1}%' -f $s.cpuPct) }
        if ($ramOver) { $warn += ('RAM {0:N1}%' -f $ram.pct) }
        if ($warn.Count -gt 0) { $script:Ui.DashWarn.Text = ('UYARI: ' + ($warn -join ' · ')) }
        else { $script:Ui.DashWarn.Text = '' }

        # ---- GPU: tam model adı + VRAM/sürücü + anlık 3D kullanım
        $gpu = @($s.gpus) | Select-Object -First 1
        $script:Ui.GpuVal.Text = ('{0:N1}' -f $s.gpu3dPct).Replace('.', ',') + '%'
        Set-BarValue -Bar $script:Ui.GpuBar -Pct $s.gpu3dPct
        if ($gpu) {
            $script:Ui.GpuName.Text = [string]$gpu.name
            $vram = if ($gpu.vramGb) { '{0:N1} GB VRAM' -f $gpu.vramGb } else { 'VRAM bilinmiyor' }
            $extra = ''
            if ($null -ne $s.gpuTempC) { $extra += (' · {0:N0}°C' -f $s.gpuTempC) }
            if ($null -ne $s.gpuPowerW) { $extra += (' · {0:N0} W' -f $s.gpuPowerW) }
            $script:Ui.GpuSub.Text = ('{0} · Sürücü {1}{2}' -f $vram, $gpu.driver, $extra)
        }
        else {
            $script:Ui.GpuName.Text = 'GPU bulunamadı'
            $script:Ui.GpuSub.Text = '–'
        }

        # ---- Disk (C: öncelikli)
        $disk = @($s.disks) | Where-Object { $_.id -eq 'C:' } | Select-Object -First 1
        if (-not $disk) { $disk = @($s.disks) | Select-Object -First 1 }
        if ($disk) {
            $script:Ui.DiskVal.Text = ('{0:N1}' -f $disk.pct).Replace('.', ',') + '%'
            $script:Ui.DiskName.Text = ('{0} sürücüsü' -f $disk.id)
            $script:Ui.DiskSub.Text = ('{0:N1} GB boş / {1:N1} GB toplam' -f $disk.freeGb, $disk.sizeGb)
            Set-BarValue -Bar $script:Ui.DiskBar -Pct $disk.pct
        }

        $script:Ui.TopRam.Items.Clear()
        foreach ($tp in @($s.topRam)) {
            $it = New-Object System.Windows.Forms.ListViewItem -ArgumentList ([string]$tp.name)
            [void]$it.SubItems.Add(('{0:N0} MB' -f $tp.ramMb))
            [void]$script:Ui.TopRam.Items.Add($it)
        }
    }
    catch {
        $script:Ui.DashTime.Text = 'Görüntüleme hatası: ' + $_.Exception.Message
    }
}

function Update-Dashboard {
    # Önce biten snapshot'ı işle, sonra yenisini başlat (arayüz hiç donmaz).
    Poll-DashSnapshot
    if (-not $script:DashHandle -and $script:Ui.DashPanel.Visible) {
        Start-DashSnapshot
    }
}

function Update-TopCpu {
    # İki örnek arasındaki CPU süresi farkından anlık yüzde hesaplar (yerel, hızlı).
    try {
        $now = Get-Date
        if ($script:CpuPrev.Time -and ($now - $script:CpuPrev.Time).TotalSeconds -lt 0.8) { return }
        $cores = [Environment]::ProcessorCount
        $procs = Get-Process | Where-Object { $null -ne $_.CPU }

        $rows = @()
        if ($script:CpuPrev.Time) {
            $elapsed = ($now - $script:CpuPrev.Time).TotalSeconds
            if ($elapsed -gt 0) {
                foreach ($p in $procs) {
                    $prev = $script:CpuPrev.Values[$p.Id]
                    if ($null -eq $prev) { continue }
                    $delta = $p.CPU - $prev
                    if ($delta -lt 0) { $delta = 0 }
                    $rows += [pscustomobject]@{ Name = $p.ProcessName; Pct = ($delta / $elapsed / $cores) * 100 }
                }
            }
        }

        $vals = @{}
        foreach ($p in $procs) { $vals[$p.Id] = $p.CPU }
        $script:CpuPrev = @{ Time = $now; Values = $vals }

        $top = $rows | Sort-Object Pct -Descending | Select-Object -First 5
        $script:Ui.TopCpu.Items.Clear()
        foreach ($t in $top) {
            $it = New-Object System.Windows.Forms.ListViewItem -ArgumentList ([string]$t.Name)
            [void]$it.SubItems.Add(('{0:N0}%' -f $t.Pct))
            [void]$script:Ui.TopCpu.Items.Add($it)
        }
    }
    catch { }
}

function Update-SelfMemory {
    try { $script:Ui.SelfMem.Text = ('Uygulama RAM: {0:N1} MB' -f ((Get-Process -Id $PID).WorkingSet64 / 1MB)) } catch { }
}

function Clear-AppMemory {
    # Uygulamanın kendi belleğini temizler: grafik geçmişleri, çöp toplama ve çalışma seti.
    # (Diğer programların belleğine dokunulmaz - bu, sistem genelinde zararlı olabilir.)
    try {
        $before = [math]::Round((Get-Process -Id $PID).WorkingSet64 / 1MB, 1)

        foreach ($k in @('CpuChart', 'RamChart', 'NetChart', 'MeterCpuChart', 'MeterRamChart', 'PerfCpuChart', 'PerfRamChart', 'PerfGpuChart', 'PerfNetChart')) {
            $chart = $script:Ui[$k]
            if ($chart) { $chart.Tag.Data.Clear(); $chart.Invalidate() }
        }
        Reset-PerfStats
        $script:Ui.MeterSamples.Items.Clear()

        [GC]::Collect()
        [GC]::WaitForPendingFinalizers()
        [GC]::Collect()
        [void][WinPulse.Mem]::EmptyWorkingSet((Get-Process -Id $PID).Handle)
        Start-Sleep -Milliseconds 300

        $after = [math]::Round((Get-Process -Id $PID).WorkingSet64 / 1MB, 1)
        $script:Ui.SelfMem.Text = ('Uygulama RAM: {0:N1} MB' -f $after)
        $script:Ui.CleanMsg.Text = ('Temizlendi: {0:N1} MB → {1:N1} MB' -f $before, $after)
    }
    catch {
        $script:Ui.CleanMsg.Text = 'Temizleme hatası: ' + $_.Exception.Message
    }
}

# ------------------------------------------------------------------ işlem izleyici
function Update-Meter {
    $m = $script:Meter
    if (-not $m.Proc) { $script:MeterTimer.Stop(); return }

    $p = Get-Process -Id $m.Proc.Id -ErrorAction SilentlyContinue
    if (-not $p) { Stop-Meter -Message 'İşlem kapandı.'; return }

    # Süre doldu mu?
    if ($m.DurationSec -gt 0 -and $m.StartTime -and ((Get-Date) - $m.StartTime).TotalSeconds -ge $m.DurationSec) {
        Stop-Meter -Message 'Süre doldu, ölçüm durduruldu.'
        return
    }

    $sample = Get-ProcessUsageSample -Target $p -LastCpuSeconds $m.LastCpu -LastTime $m.LastTime
    $m.LastCpu = $sample.cpuSeconds
    $m.LastTime = $sample.time

    # Özet istatistikler
    $st = $script:MeterStats
    $st.Count++
    $st.SumCpu += $sample.cpu
    $st.SumRam += $sample.ramMb
    if ($sample.cpu -gt $st.MaxCpu) { $st.MaxCpu = $sample.cpu }
    if ($sample.ramMb -gt $st.MaxRam) { $st.MaxRam = $sample.ramMb }
    $script:Ui.MeterAvgCpu.Text = ('{0:N1}%' -f ($st.SumCpu / $st.Count))
    $script:Ui.MeterMaxCpu.Text = ('{0:N1}%' -f $st.MaxCpu)
    $script:Ui.MeterAvgRam.Text = ('{0:N1} MB' -f ($st.SumRam / $st.Count))
    $script:Ui.MeterMaxRam.Text = ('{0:N1} MB' -f $st.MaxRam)

    Add-ChartPoint -Chart $script:Ui.MeterCpuChart -Value $sample.cpu
    Add-ChartPoint -Chart $script:Ui.MeterRamChart -Value $sample.ramMb

    $it = New-Object System.Windows.Forms.ListViewItem -ArgumentList ($sample.time.ToString('HH:mm:ss'))
    [void]$it.SubItems.Add(('{0:N0}' -f $sample.cpu))
    [void]$it.SubItems.Add(('{0:N0}' -f $sample.ramMb))
    [void]$it.SubItems.Add(('{0:N0}' -f $sample.privateMb))
    [void]$it.SubItems.Add([string]$sample.threads)
    $script:Ui.MeterSamples.Items.Insert(0, $it)
    while ($script:Ui.MeterSamples.Items.Count -gt 12) {
        $script:Ui.MeterSamples.Items.RemoveAt(12)
    }

    if ($m.CsvPath) {
        $row = "{0};{1:N2};{2:N2};{3:N2};{4}" -f $sample.time.ToString('yyyy-MM-dd HH:mm:ss.fff'), $sample.cpu, $sample.ramMb, $sample.privateMb, $sample.threads
        Add-Content -Path $m.CsvPath -Value $row -Encoding UTF8
    }
}

function Stop-Meter {
    param([string]$Message = 'Ölçüm durduruldu.')
    $script:MeterTimer.Stop()
    $st = $script:MeterStats
    if ($st -and $st.Count -gt 0) {
        $Message += ('  ·  ort CPU {0:N1}% / maks {1:N1}%  ·  ort RAM {2:N1} MB / maks {3:N1} MB' -f ($st.SumCpu / $st.Count), $st.MaxCpu, ($st.SumRam / $st.Count), $st.MaxRam)
    }
    $script:Ui.MeterStatus.Text = $Message
    $script:Ui.MeterStart.Enabled = $true
    $script:Ui.MeterStop.Enabled = $false
    if ($script:Meter.CsvPath) { $script:Ui.MeterCsvBtn.Enabled = $true }
    $script:Meter.Proc = $null
}

# ------------------------------------------------------------------ görünüm geçişi
function Show-View {
    param([string]$Name)
    $map = @{
        Dash  = $script:Ui.DashPanel
        Perf  = $script:Ui.PerfPanel
        Procs = $script:Ui.ProcPanel
        Meter = $script:Ui.MeterPanel
    }
    foreach ($k in $map.Keys) { $map[$k].Visible = ($k -eq $Name) }

    foreach ($k in $script:Ui.NavButtons.Keys) {
        $btn = $script:Ui.NavButtons[$k]
        if ($k -eq $Name) {
            $btn.BackColor = [System.Drawing.Color]::FromArgb(42, 21, 23)
            $btn.ForeColor = $script:ClrRed
        }
        else {
            $btn.BackColor = $script:ClrSurface
            $btn.ForeColor = $script:ClrMuted
        }
    }
    $activeBtn = $script:Ui.NavButtons[$Name]
    if ($activeBtn -and $script:Ui.NavIndicator) {
        $script:Ui.NavIndicator.Location = New-Object System.Drawing.Point -ArgumentList 12, ($activeBtn.Location.Y + 6)
        $script:Ui.NavIndicator.BringToFront()
    }
    if ($Name -eq 'Dash') { Update-Dashboard }
}

# ------------------------------------------------------------------ işlem listesi
function Start-ProcList {
    if (-not $script:ProcPs) { $script:ProcPs = [powershell]::Create() }
    $script:ProcPs.Commands.Clear()
    [void]$script:ProcPs.AddScript(@'
Get-Process | ForEach-Object {
    $st = ''
    $pp = ''
    try { $st = $_.StartTime.ToString('HH:mm:ss') } catch { }
    try { $pp = $_.Path } catch { }
    [pscustomobject]@{
        Id = $_.Id; Name = $_.ProcessName; Cpu = $_.CPU
        Ws = $_.WorkingSet64; Priv = $_.PrivateMemorySize64
        Thr = $_.Threads.Count; Start = $st; Path = $pp
    }
}
'@)
    $script:ProcHandle = $script:ProcPs.BeginInvoke()
}

function Poll-ProcList {
    if (-not $script:ProcHandle -or -not $script:ProcHandle.IsCompleted) { return }
    try {
        $result = $script:ProcPs.EndInvoke($script:ProcHandle)
        if ($script:ProcPs.Streams.Error.Count -gt 0) {
            $msg = $script:ProcPs.Streams.Error[0].ToString()
            $script:ProcPs.Streams.Error.Clear()
            throw $msg
        }
        Render-ProcList @($result)
    }
    catch {
        $script:Ui.ProcStatus.Text = 'İşlem listesi hatası: ' + $_.Exception.Message
    }
    finally {
        $script:ProcHandle = $null
    }
}

function Render-ProcList {
    param($procs)
    try {
        $now = Get-Date
        $cores = [Environment]::ProcessorCount
        $elapsed = 0
        if ($script:ProcPrev.Time) { $elapsed = ($now - $script:ProcPrev.Time).TotalSeconds }
        $prev = $script:ProcPrev.Values
        $filter = $script:Ui.ProcFilter.Text.Trim()

        $selectedId = $null
        if ($script:Ui.ProcList.SelectedItems.Count -gt 0) { $selectedId = $script:Ui.ProcList.SelectedItems[0].Tag }

        $rows = @()
        $vals = @{}
        foreach ($p in $procs) {
            if ($null -ne $p.Cpu) { $vals[$p.Id] = $p.Cpu }
            if ($filter -and $p.Name -notlike "*$filter*") { continue }
            $pct = 0
            if ($elapsed -gt 0 -and $null -ne $prev[$p.Id] -and $null -ne $p.Cpu) {
                $delta = $p.Cpu - $prev[$p.Id]
                if ($delta -lt 0) { $delta = 0 }
                $pct = ($delta / $elapsed / $cores) * 100
            }
            $rows += [pscustomobject]@{ Id = $p.Id; Name = $p.Name; Pct = $pct; WsMb = ($p.Ws / 1MB); PrivMb = ($p.Priv / 1MB); Thr = $p.Thr; Start = $p.Start }
        }
        $script:ProcPrev = @{ Time = $now; Values = $vals }

        $script:Ui.ProcList.BeginUpdate()
        $script:Ui.ProcList.Items.Clear()
        $keep = $null
        foreach ($r in ($rows | Sort-Object WsMb -Descending)) {
            $it = New-Object System.Windows.Forms.ListViewItem -ArgumentList ([string]$r.Name)
            [void]$it.SubItems.Add([string]$r.Id)
            [void]$it.SubItems.Add(('{0:N0}%' -f $r.Pct))
            [void]$it.SubItems.Add(('{0:N0}' -f $r.WsMb))
            [void]$it.SubItems.Add(('{0:N0}' -f $r.PrivMb))
            [void]$it.SubItems.Add([string]$r.Thr)
            [void]$it.SubItems.Add([string]$r.Start)
            $it.Tag = $r.Id
            [void]$script:Ui.ProcList.Items.Add($it)
            if ($r.Id -eq $selectedId) { $keep = $it }
        }
        $script:Ui.ProcList.EndUpdate()
        if ($keep) { $keep.Selected = $true; $keep.Focused = $true }
        $script:Ui.ProcStatus.Text = ('{0} işlem · otomatik yenileme' -f $script:Ui.ProcList.Items.Count)
    }
    catch {
        $script:Ui.ProcStatus.Text = 'Liste çizim hatası: ' + $_.Exception.Message
    }
}

# ------------------------------------------------------------------ performans
function Reset-PerfStats {
    $script:PerfStats = @{}
    foreach ($k in @('Cpu', 'Ram', 'Gpu', 'Net')) {
        $script:PerfStats[$k] = @{ Min = $null; Max = 0.0; Sum = 0.0; Count = 0 }
    }
}

function Update-PerfStats {
    param([string]$Key, [double]$Value)
    $st = $script:PerfStats[$Key]
    if (-not $st) { return }
    if ($null -eq $st.Min -or $Value -lt $st.Min) { $st.Min = $Value }
    if ($Value -gt $st.Max) { $st.Max = $Value }
    $st.Sum += $Value
    $st.Count++
}

function Format-PerfStats {
    param([string]$Key, [string]$Unit)
    $st = $script:PerfStats[$Key]
    if (-not $st -or $st.Count -eq 0) { return 'min - · ort - · maks -' }
    return ('min {0:N0}{1} · ort {2:N0}{1} · maks {3:N0}{1}' -f $st.Min, $Unit, ($st.Sum / $st.Count), $st.Max)
}

function Render-Performance {
    param($s)
    try {
        # --- Kartlar
        $script:Ui.PerfCpuVal.Text = ('{0:N1}%' -f $s.cpuPct)
        Set-BarValue -Bar $script:Ui.PerfCpuBar -Pct $s.cpuPct
        $cpu = $s.cpu
        $script:Ui.PerfCpuName.Text = if ($cpu -and $cpu.name) { [string]$cpu.name } else { 'CPU bilgisi yok' }
        $tempText = if ($null -ne $s.cpuTempC) { ('{0}°C' -f $s.cpuTempC) } else { 'sıcaklık okunamıyor (izin gerekli)' }
        $ghzText = if ($cpu -and $cpu.maxMhz) { '{0:N2} GHz' -f ($cpu.maxMhz / 1000) } else { '-' }
        $script:Ui.PerfCpuSub.Text = ('{0} çekirdek · {1} thread · {2} · {3}' -f $(if ($cpu) { $cpu.cores } else { '-' }), $(if ($cpu) { $cpu.threads } else { '-' }), $ghzText, $tempText)

        $ram = $s.ram
        $script:Ui.PerfRamVal.Text = ('{0:N1}%' -f $ram.pct)
        Set-BarValue -Bar $script:Ui.PerfRamBar -Pct $ram.pct
        $script:Ui.PerfRamName.Text = 'Fiziksel bellek'
        $script:Ui.PerfRamSub.Text = ('{0:N2} GB / {1:N2} GB  ({2:N0} MB kullanımda)' -f $ram.usedGb, $ram.totalGb, ($ram.usedGb * 1024))

        $gpu = @($s.gpus) | Select-Object -First 1
        $script:Ui.PerfGpuVal.Text = ('{0:N1}%' -f $s.gpu3dPct)
        Set-BarValue -Bar $script:Ui.PerfGpuBar -Pct $s.gpu3dPct
        if ($gpu) {
            $script:Ui.PerfGpuName.Text = [string]$gpu.name
            $vramText = if ($gpu.vramGb) { '{0:N1} GB' -f $gpu.vramGb } else { 'bilinmiyor' }
            $gt = if ($null -ne $s.gpuTempC) { ('{0}°C' -f $s.gpuTempC) } else { '-' }
            $gp = if ($null -ne $s.gpuPowerW) { ('{0} W' -f $s.gpuPowerW) } else { '-' }
            $script:Ui.PerfGpuSub.Text = ('VRAM {0} · {1} · {2}' -f $vramText, $gt, $gp)
        }
        else {
            $script:Ui.PerfGpuName.Text = 'GPU bulunamadı'
            $script:Ui.PerfGpuSub.Text = '–'
        }

        $dio = $s.diskIo
        if ($dio) {
            $script:Ui.PerfDiskVal.Text = ('{0:N1}%' -f $dio.busyPct)
            Set-BarValue -Bar $script:Ui.PerfDiskBar -Pct $dio.busyPct
            $cDisk = @($s.disks) | Where-Object { $_.id -eq 'C:' } | Select-Object -First 1
            $script:Ui.PerfDiskName.Text = if ($cDisk) { ('C: sürücüsü · {0:N1} GB boş' -f $cDisk.freeGb) } else { 'Disk' }
            $script:Ui.PerfDiskSub.Text = ('Okuma {0} · Yazma {1}' -f (Format-Rate $dio.readBps), (Format-Rate $dio.writeBps))
        }

        # --- Grafikler + oturum istatistikleri
        Add-ChartPoint -Chart $script:Ui.PerfCpuChart -Value $s.cpuPct
        Update-PerfStats -Key 'Cpu' -Value $s.cpuPct
        $script:Ui.PerfCpuStats.Text = Format-PerfStats -Key 'Cpu' -Unit '%'

        Add-ChartPoint -Chart $script:Ui.PerfRamChart -Value $ram.pct
        Update-PerfStats -Key 'Ram' -Value $ram.pct
        $script:Ui.PerfRamStats.Text = Format-PerfStats -Key 'Ram' -Unit '%'

        Add-ChartPoint -Chart $script:Ui.PerfGpuChart -Value $s.gpu3dPct
        Update-PerfStats -Key 'Gpu' -Value $s.gpu3dPct
        $script:Ui.PerfGpuStats.Text = Format-PerfStats -Key 'Gpu' -Unit '%'

        $netMb = 0
        if ($s.network) { $netMb = $s.network.downBps / 1MB }
        Add-ChartPoint -Chart $script:Ui.PerfNetChart -Value $netMb
        Update-PerfStats -Key 'Net' -Value $netMb
        $script:Ui.PerfNetStats.Text = Format-PerfStats -Key 'Net' -Unit ' MB/s'
    }
    catch { }
}

# ------------------------------------------------------------------ form
$form = New-Object System.Windows.Forms.Form
$form.Text = 'WinPulse - Yerel Sistem Monitörü'
$form.Size = New-Object System.Drawing.Size -ArgumentList 1180, 760
$form.MinimumSize = New-Object System.Drawing.Size -ArgumentList 1000, 640
$form.BackColor = $script:ClrBg
$form.ForeColor = $script:ClrText
$form.StartPosition = 'CenterScreen'
$form.Font = New-Object System.Drawing.Font -ArgumentList 'Segoe UI', 9

# --- üst başlık
$header = New-Object System.Windows.Forms.Panel
$header.BackColor = $script:ClrSurface
$markPanel = New-Object System.Windows.Forms.Panel
$markPanel.Location = New-Object System.Drawing.Point -ArgumentList 16, 22
$markPanel.Size = New-Object System.Drawing.Size -ArgumentList 11, 11
$markPanel.BackColor = $script:ClrRed
$header.Controls.Add($markPanel)
$headerTitle = New-UiLabel -Text 'WinPulse' -X 36 -Y 10 -W 200 -H 24 -Size 14 -Bold
$headerSub = New-UiLabel -Text 'Yerel Sistem Monitörü · 127.0.0.1 değil, doğrudan bu bilgisayarda' -X 36 -Y 32 -W 500 -H 18 -Size 8.5 -Color $script:ClrMuted
$header.Controls.Add($headerTitle)
$header.Controls.Add($headerSub)

# --- sol menü
$sidebar = New-Object System.Windows.Forms.Panel
$sidebar.BackColor = $script:ClrSurface
$sideMark = New-Object System.Windows.Forms.Panel
$sideMark.Location = New-Object System.Drawing.Point -ArgumentList 16, 20
$sideMark.Size = New-Object System.Drawing.Size -ArgumentList 10, 10
$sideMark.BackColor = $script:ClrRed
$sidebar.Controls.Add($sideMark)
$sideTitle = New-UiLabel -Text 'WinPulse' -X 34 -Y 12 -W 150 -H 24 -Size 13 -Bold
$sideSub = New-UiLabel -Text 'Yerel analiz paneli' -X 34 -Y 32 -W 150 -H 16 -Size 8 -Color $script:ClrMuted
$sidebar.Controls.Add($sideTitle)
$sidebar.Controls.Add($sideSub)

$script:Ui.NavButtons = @{}
$navDefs = @(
    @{ Key = 'Dash';  Text = 'Genel Durum' },
    @{ Key = 'Perf';  Text = 'Performans' },
    @{ Key = 'Procs'; Text = 'İşlemler' },
    @{ Key = 'Meter'; Text = 'İşlem İzleyici' }
)
$navY = 66
foreach ($def in $navDefs) {
    $nb = New-UiButton -Text $def.Text -X 12 -Y $navY -W 166 -H 36
    $nb.TextAlign = 'MiddleLeft'
    $nb.Padding = New-Object System.Windows.Forms.Padding -ArgumentList 12, 0, 0, 0
    $nb.Font = New-Object System.Drawing.Font -ArgumentList 'Segoe UI', 9.5
    $nb.FlatAppearance.MouseOverBackColor = [System.Drawing.Color]::FromArgb(30, 30, 34)
    $nb.Tag = $def.Key
    # Not: döngü değişkeni doğrudan yakalanırsa tüm butonlar son değeri görür;
    # bu yüzden anahtar $sender.Tag üzerinden okunur.
    $nb.add_Click({ param($sender, $e) Show-View ([string]$sender.Tag) })
    $script:Ui.NavButtons[$def.Key] = $nb
    $sidebar.Controls.Add($nb)
    $navY += 44
}

# Aktif menü öğesinin solunda kırmızı işaret çubuğu
$script:Ui.NavIndicator = New-Object System.Windows.Forms.Panel
$script:Ui.NavIndicator.Size = New-Object System.Drawing.Size -ArgumentList 3, 24
$script:Ui.NavIndicator.BackColor = $script:ClrRed
$script:Ui.NavIndicator.Enabled = $false   # tıklamaları engellemesin (altındaki butona geçsin)
$sidebar.Controls.Add($script:Ui.NavIndicator)
$script:Ui.NavIndicator.BringToFront()

$sideFoot = New-UiLabel -Text 'Tamamen yerel · dış bağlantı yok' -X 16 -Y 300 -W 160 -H 18 -Size 8 -Color $script:ClrMuted
$sidebar.Controls.Add($sideFoot)

# Kendi bellek kullanımı + temizleme
$script:Ui.SelfMem = New-UiLabel -Text 'Uygulama RAM: – MB' -X 16 -Y 330 -W 160 -H 16 -Size 8 -Color $script:ClrMuted -Mono
$sidebar.Controls.Add($script:Ui.SelfMem)
$script:Ui.CleanBtn = New-UiButton -Text 'Belleği Temizle' -X 16 -Y 350 -W 158 -H 28
$sidebar.Controls.Add($script:Ui.CleanBtn)
$script:Ui.CleanMsg = New-UiLabel -Text '' -X 16 -Y 384 -W 158 -H 34 -Size 7.5 -Color $script:ClrMuted
$sidebar.Controls.Add($script:Ui.CleanMsg)

# --- içerik
$content = New-Object System.Windows.Forms.Panel
$content.BackColor = $script:ClrBg

$form.Controls.Add($content)
$form.Controls.Add($sidebar)
$form.Controls.Add($header)

$script:Ui.Header = $header
$script:Ui.Sidebar = $sidebar
$script:Ui.Content = $content

# ============================================================== GENEL DURUM
$dash = New-Object System.Windows.Forms.Panel
$dash.Dock = 'Fill'
$dash.AutoScroll = $true
$dash.BackColor = $script:ClrBg
$content.Controls.Add($dash)
$script:Ui.DashPanel = $dash

$dash.Controls.Add((New-UiLabel -Text 'Genel Durum' -X 20 -Y 14 -W 300 -H 30 -Size 15 -Bold))
$script:Ui.DashTime = New-UiLabel -Text '--:--:--' -X 700 -Y 20 -W 220 -H 18 -Size 8.5 -Color $script:ClrMuted -Mono
$dash.Controls.Add($script:Ui.DashTime)
$script:Ui.NetLabel = New-UiLabel -Text 'Ağ  ↓ -   ↑ -' -X 330 -Y 20 -W 175 -H 18 -Size 8.5 -Color $script:ClrMuted -Mono
$dash.Controls.Add($script:Ui.NetLabel)
$script:Ui.DashWarn = New-UiLabel -Text '' -X 510 -Y 20 -W 185 -H 18 -Size 8.5 -Bold -Color $script:ClrRed
$dash.Controls.Add($script:Ui.DashWarn)

$cardDefs = @(
    @{ Title = 'İŞLEMCİ (CPU)';        Val = 'CpuVal';  Main = 'CpuName';  Sub = 'CpuSub';  Bar = 'CpuBar';  X = 20;  Y = 52 },
    @{ Title = 'BELLEK (RAM)';         Val = 'RamVal';  Main = 'RamName';  Sub = 'RamSub';  Bar = 'RamBar';  X = 474; Y = 52 },
    @{ Title = 'EKRAN KARTI (GPU 3D)'; Val = 'GpuVal';  Main = 'GpuName';  Sub = 'GpuSub';  Bar = 'GpuBar';  X = 20;  Y = 192 },
    @{ Title = 'DİSK';                Val = 'DiskVal'; Main = 'DiskName'; Sub = 'DiskSub'; Bar = 'DiskBar'; X = 474; Y = 192 }
)
foreach ($cd in $cardDefs) {
    $card = New-Card -X $cd.X -Y $cd.Y -W 440 -H 130
    $card.Controls.Add((New-UiLabel -Text $cd.Title -X 12 -Y 10 -W 416 -H 14 -Size 7.5 -Color $script:ClrMuted))
    $valLabel = New-UiLabel -Text '0' -X 12 -Y 24 -W 200 -H 34 -Size 20 -Bold -Mono
    $card.Controls.Add($valLabel)
    $script:Ui[$cd.Val] = $valLabel
    $bar = New-BarControl -X 12 -Y 60 -W 416
    $card.Controls.Add($bar.Track)
    $script:Ui[$cd.Bar] = $bar
    $mainLabel = New-UiLabel -Text '–' -X 12 -Y 74 -W 416 -H 30 -Size 8.5
    $card.Controls.Add($mainLabel)
    $script:Ui[$cd.Main] = $mainLabel
    $subLabel = New-UiLabel -Text '–' -X 12 -Y 104 -W 416 -H 18 -Size 8 -Color $script:ClrMuted -Mono
    $card.Controls.Add($subLabel)
    $script:Ui[$cd.Sub] = $subLabel
    $dash.Controls.Add($card)
}

# CPU / RAM / Ağ geçmiş grafikleri
$dash.Controls.Add((New-UiLabel -Text 'CPU GEÇMİŞİ' -X 20 -Y 338 -W 200 -H 16 -Size 8 -Color $script:ClrMuted))
$script:Ui.CpuChart = New-ChartControl -X 20 -Y 358 -W 285 -H 110 -Max 100 -Unit '%'
$dash.Controls.Add($script:Ui.CpuChart)
$dash.Controls.Add((New-UiLabel -Text 'RAM GEÇMİŞİ' -X 317 -Y 338 -W 200 -H 16 -Size 8 -Color $script:ClrMuted))
$script:Ui.RamChart = New-ChartControl -X 317 -Y 358 -W 285 -H 110 -Max 100 -Unit '%'
$dash.Controls.Add($script:Ui.RamChart)
$dash.Controls.Add((New-UiLabel -Text 'AĞ HIZI (MB/s indirme)' -X 614 -Y 338 -W 285 -H 16 -Size 8 -Color $script:ClrMuted))
$script:Ui.NetChart = New-ChartControl -X 614 -Y 358 -W 285 -H 110 -Max 0 -EmptyText 'Ağ verisi bekleniyor...' -Unit ' MB/s'
$dash.Controls.Add($script:Ui.NetChart)

$dash.Controls.Add((New-UiLabel -Text 'EN ÇOK RAM HARCAYAN 5 PROGRAM' -X 20 -Y 482 -W 300 -H 16 -Size 8 -Color $script:ClrMuted))
$script:Ui.TopRam = New-DarkListView -X 20 -Y 502 -W 437 -H 180 -Columns @('Program', 'RAM') -Widths @(300, 130) -RightAlign @(1)
$dash.Controls.Add($script:Ui.TopRam)
$dash.Controls.Add((New-UiLabel -Text 'EN ÇOK CPU HARCAYAN 5 PROGRAM' -X 477 -Y 482 -W 300 -H 16 -Size 8 -Color $script:ClrMuted))
$script:Ui.TopCpu = New-DarkListView -X 477 -Y 502 -W 437 -H 180 -Columns @('Program', 'CPU') -Widths @(300, 130) -RightAlign @(1)
$dash.Controls.Add($script:Ui.TopCpu)

# ============================================================== İŞLEM İZLEYİCİ
$meter = New-Object System.Windows.Forms.Panel
$meter.Dock = 'Fill'
$meter.AutoScroll = $true
$meter.BackColor = $script:ClrBg
$meter.Visible = $false
$content.Controls.Add($meter)
$script:Ui.MeterPanel = $meter

$meter.Controls.Add((New-UiLabel -Text 'İşlem İzleyici' -X 20 -Y 14 -W 300 -H 30 -Size 15 -Bold))

$meter.Controls.Add((New-UiLabel -Text 'İşlem adı / PID' -X 20 -Y 56 -W 200 -H 16 -Size 8 -Color $script:ClrMuted))
$script:Ui.MeterInput = New-UiTextBox -X 20 -Y 74 -W 260
$meter.Controls.Add($script:Ui.MeterInput)

$meter.Controls.Add((New-UiLabel -Text 'Aralık (ms)' -X 300 -Y 56 -W 100 -H 16 -Size 8 -Color $script:ClrMuted))
$script:Ui.MeterInterval = New-UiNumeric -X 300 -Y 74 -W 90 -Min 200 -Max 10000 -Value 1000 -Step 100
$meter.Controls.Add($script:Ui.MeterInterval)

$meter.Controls.Add((New-UiLabel -Text 'Süre (sn, 0=sınırsız)' -X 410 -Y 56 -W 160 -H 16 -Size 8 -Color $script:ClrMuted))
$script:Ui.MeterDuration = New-UiNumeric -X 410 -Y 74 -W 90 -Min 0 -Max 86400 -Value 0
$meter.Controls.Add($script:Ui.MeterDuration)

$script:Ui.MeterCsv = New-Object System.Windows.Forms.CheckBox
$script:Ui.MeterCsv.Text = 'CSV kaydet'
$script:Ui.MeterCsv.Location = New-Object System.Drawing.Point -ArgumentList 520, 76
$script:Ui.MeterCsv.Size = New-Object System.Drawing.Size -ArgumentList 110, 24
$script:Ui.MeterCsv.ForeColor = $script:ClrText
$script:Ui.MeterCsv.BackColor = [System.Drawing.Color]::Transparent
$meter.Controls.Add($script:Ui.MeterCsv)

$script:Ui.MeterStart = New-UiButton -Text 'Başlat' -X 640 -Y 72 -W 90 -H 30 -Primary
$script:Ui.MeterStop = New-UiButton -Text 'Durdur' -X 740 -Y 72 -W 90 -H 30
$script:Ui.MeterStop.Enabled = $false
$script:Ui.MeterCsvBtn = New-UiButton -Text 'CSV İndir / Aç' -X 840 -Y 72 -W 120 -H 30
$script:Ui.MeterCsvBtn.Font = New-Object System.Drawing.Font -ArgumentList 'Segoe UI', 8.5, ([System.Drawing.FontStyle]::Bold)
$script:Ui.MeterCsvBtn.Enabled = $false
$meter.Controls.Add($script:Ui.MeterStart)
$meter.Controls.Add($script:Ui.MeterStop)
$meter.Controls.Add($script:Ui.MeterCsvBtn)

$script:Ui.MeterStatus = New-UiLabel -Text "Ölçüm için bir işlem adı veya PID girip Başlat'a basın." -X 20 -Y 110 -W 894 -H 18 -Size 8.5 -Color $script:ClrMuted
$meter.Controls.Add($script:Ui.MeterStatus)

$script:Ui.MeterProcInfo = New-UiLabel -Text '' -X 20 -Y 132 -W 894 -H 18 -Size 8 -Color $script:ClrMuted -Mono
$meter.Controls.Add($script:Ui.MeterProcInfo)

# Özet istatistikler (canlı ortalama / maksimum)
$statDefs = @(
    @{ Title = 'ORTALAMA CPU'; Key = 'MeterAvgCpu'; X = 20 },
    @{ Title = 'MAKSİMUM CPU'; Key = 'MeterMaxCpu'; X = 244 },
    @{ Title = 'ORTALAMA RAM'; Key = 'MeterAvgRam'; X = 468 },
    @{ Title = 'MAKSİMUM RAM'; Key = 'MeterMaxRam'; X = 692 }
)
foreach ($sd in $statDefs) {
    $meter.Controls.Add((New-UiLabel -Text $sd.Title -X $sd.X -Y 160 -W 210 -H 14 -Size 7.5 -Color $script:ClrMuted))
    $v = New-UiLabel -Text '–' -X $sd.X -Y 176 -W 210 -H 24 -Size 11 -Bold -Mono
    $meter.Controls.Add($v)
    $script:Ui[$sd.Key] = $v
}

$meter.Controls.Add((New-UiLabel -Text 'CPU (%)' -X 20 -Y 210 -W 200 -H 16 -Size 8 -Color $script:ClrMuted))
$script:Ui.MeterCpuChart = New-ChartControl -X 20 -Y 228 -W 440 -H 110 -Max 100 -Unit '%'
$meter.Controls.Add($script:Ui.MeterCpuChart)
$meter.Controls.Add((New-UiLabel -Text 'RAM (MB)' -X 474 -Y 210 -W 200 -H 16 -Size 8 -Color $script:ClrMuted))
$script:Ui.MeterRamChart = New-ChartControl -X 474 -Y 228 -W 440 -H 110 -Max 0 -Unit ' MB'
$meter.Controls.Add($script:Ui.MeterRamChart)

$meter.Controls.Add((New-UiLabel -Text 'SON ÖRNEKLER' -X 20 -Y 350 -W 200 -H 16 -Size 8 -Color $script:ClrMuted))
$script:Ui.MeterSamples = New-DarkListView -X 20 -Y 370 -W 894 -H 220 -Columns @('Zaman', 'CPU %', 'RAM MB', 'Özel RAM MB', 'Thread') -Widths @(180, 150, 170, 190, 140) -RightAlign @(1, 2, 3, 4)
$meter.Controls.Add($script:Ui.MeterSamples)

# ============================================================== PERFORMANS
$perf = New-Object System.Windows.Forms.Panel
$perf.Dock = 'Fill'
$perf.AutoScroll = $true
$perf.BackColor = $script:ClrBg
$perf.Visible = $false
$content.Controls.Add($perf)
$script:Ui.PerfPanel = $perf

$perf.Controls.Add((New-UiLabel -Text 'Performans' -X 20 -Y 14 -W 300 -H 30 -Size 15 -Bold))
$perf.Controls.Add((New-UiLabel -Text 'Canlı ölçümler · oturum istatistikleri (min / ort / maks)' -X 330 -Y 20 -W 420 -H 16 -Size 8 -Color $script:ClrMuted))

$perfCardDefs = @(
    @{ Title = 'İŞLEMCİ (CPU)';    Val = 'PerfCpuVal';  Main = 'PerfCpuName';  Sub = 'PerfCpuSub';  Bar = 'PerfCpuBar';  X = 20;  Y = 52 },
    @{ Title = 'BELLEK (RAM)';     Val = 'PerfRamVal';  Main = 'PerfRamName';  Sub = 'PerfRamSub';  Bar = 'PerfRamBar';  X = 474; Y = 52 },
    @{ Title = 'EKRAN KARTI (GPU)'; Val = 'PerfGpuVal'; Main = 'PerfGpuName';  Sub = 'PerfGpuSub';  Bar = 'PerfGpuBar';  X = 20;  Y = 192 },
    @{ Title = 'DİSK G/Ç';        Val = 'PerfDiskVal'; Main = 'PerfDiskName'; Sub = 'PerfDiskSub'; Bar = 'PerfDiskBar'; X = 474; Y = 192 }
)
foreach ($cd in $perfCardDefs) {
    $card = New-Card -X $cd.X -Y $cd.Y -W 440 -H 130
    $card.Controls.Add((New-UiLabel -Text $cd.Title -X 12 -Y 10 -W 416 -H 14 -Size 7.5 -Color $script:ClrMuted))
    $valLabel = New-UiLabel -Text '0' -X 12 -Y 24 -W 200 -H 34 -Size 20 -Bold -Mono
    $card.Controls.Add($valLabel)
    $script:Ui[$cd.Val] = $valLabel
    $bar = New-BarControl -X 12 -Y 60 -W 416
    $card.Controls.Add($bar.Track)
    $script:Ui[$cd.Bar] = $bar
    $mainLabel = New-UiLabel -Text '–' -X 12 -Y 74 -W 416 -H 30 -Size 8.5
    $card.Controls.Add($mainLabel)
    $script:Ui[$cd.Main] = $mainLabel
    $subLabel = New-UiLabel -Text '–' -X 12 -Y 104 -W 416 -H 18 -Size 8 -Color $script:ClrMuted -Mono
    $card.Controls.Add($subLabel)
    $script:Ui[$cd.Sub] = $subLabel
    $perf.Controls.Add($card)
}

$perfChartDefs = @(
    @{ Title = 'CPU KULLANIMI (%)';   Chart = 'PerfCpuChart'; Stats = 'PerfCpuStats'; X = 20;  Y = 344; Unit = '%'; Max = 100 },
    @{ Title = 'RAM KULLANIMI (%)';   Chart = 'PerfRamChart'; Stats = 'PerfRamStats'; X = 474; Y = 344; Unit = '%'; Max = 100 },
    @{ Title = 'GPU 3D KULLANIM (%)'; Chart = 'PerfGpuChart'; Stats = 'PerfGpuStats'; X = 20;  Y = 500; Unit = '%'; Max = 100 },
    @{ Title = 'AĞ (MB/s indirme)';   Chart = 'PerfNetChart'; Stats = 'PerfNetStats'; X = 474; Y = 500; Unit = ' MB/s'; Max = 0 }
)
foreach ($pc in $perfChartDefs) {
    $perf.Controls.Add((New-UiLabel -Text $pc.Title -X $pc.X -Y $pc.Y -W 300 -H 14 -Size 7.5 -Color $script:ClrMuted))
    $chart = New-ChartControl -X $pc.X -Y ($pc.Y + 16) -W 440 -H 96 -Max $pc.Max -Unit $pc.Unit
    $perf.Controls.Add($chart)
    $script:Ui[$pc.Chart] = $chart
    $statsLabel = New-UiLabel -Text 'min - · ort - · maks -' -X $pc.X -Y ($pc.Y + 116) -W 440 -H 16 -Size 8 -Color $script:ClrMuted -Mono
    $perf.Controls.Add($statsLabel)
    $script:Ui[$pc.Stats] = $statsLabel
}

# ============================================================== İŞLEMLER
$procs = New-Object System.Windows.Forms.Panel
$procs.Dock = 'Fill'
$procs.AutoScroll = $true
$procs.BackColor = $script:ClrBg
$procs.Visible = $false
$content.Controls.Add($procs)
$script:Ui.ProcPanel = $procs

$procs.Controls.Add((New-UiLabel -Text 'İşlemler' -X 20 -Y 14 -W 300 -H 30 -Size 15 -Bold))
$procs.Controls.Add((New-UiLabel -Text 'FİLTRE (program adı)' -X 20 -Y 50 -W 200 -H 14 -Size 7.5 -Color $script:ClrMuted))
$script:Ui.ProcFilter = New-UiTextBox -X 20 -Y 68 -W 240
$procs.Controls.Add($script:Ui.ProcFilter)
$script:Ui.ProcKill = New-UiButton -Text 'Sonlandır' -X 640 -Y 66 -W 120 -H 30
$script:Ui.ProcToMeter = New-UiButton -Text 'Ölçüme Gönder' -X 770 -Y 66 -W 144 -H 30 -Primary
$procs.Controls.Add($script:Ui.ProcKill)
$procs.Controls.Add($script:Ui.ProcToMeter)
$script:Ui.ProcStatus = New-UiLabel -Text '' -X 272 -Y 75 -W 356 -H 16 -Size 8 -Color $script:ClrMuted
$procs.Controls.Add($script:Ui.ProcStatus)
$script:Ui.ProcList = New-DarkListView -X 20 -Y 108 -W 894 -H 470 -Columns @('Program', 'PID', 'CPU %', 'RAM MB', 'Özel MB', 'Thread', 'Başlangıç') -Widths @(230, 70, 80, 90, 90, 70, 150) -RightAlign @(1, 2, 3, 4, 5)
$procs.Controls.Add($script:Ui.ProcList)

# ------------------------------------------------------------------ zamanlayıcılar
$script:DashTimer = New-Object System.Windows.Forms.Timer
$script:DashTimer.Interval = 250
$script:DashTimer.add_Tick({ if ($script:Ui.DashPanel.Visible) { Update-Dashboard; Update-TopCpu } })

$script:MeterTimer = New-Object System.Windows.Forms.Timer
$script:MeterTimer.Interval = 1000
$script:MeterTimer.add_Tick({ Update-Meter })

$script:MemTimer = New-Object System.Windows.Forms.Timer
$script:MemTimer.Interval = 2000
$script:MemTimer.add_Tick({ Update-SelfMemory })

$script:ProcTimer = New-Object System.Windows.Forms.Timer
$script:ProcTimer.Interval = 250
$script:ProcTimer.add_Tick({
    if (-not $script:Ui.ProcPanel.Visible) { return }
    Poll-ProcList
    if (-not $script:ProcHandle) { Start-ProcList }
})

# ------------------------------------------------------------------ olaylar
$script:Ui.MeterStart.add_Click({
    try {
        $ad = $script:Ui.MeterInput.Text.Trim()
        if (-not $ad) { $script:Ui.MeterStatus.Text = 'Bir işlem adı veya PID girin.'; return }
        $proc = Resolve-TargetProcess $ad
        if (-not $proc) { $script:Ui.MeterStatus.Text = "İşlem bulunamadı: $ad"; return }

        $csvPath = ''
        if ($script:Ui.MeterCsv.Checked) {
            $csvPath = New-DefaultLogPath -AppName $ad
            'Zaman;CPU_Yuzde;RAM_MB;Ozel_RAM_MB;Is_Parcacigi' | Out-File -FilePath $csvPath -Encoding UTF8
        }

        $script:Meter = @{
            Proc        = $proc
            LastCpu     = $proc.TotalProcessorTime.TotalSeconds
            LastTime    = Get-Date
            CsvPath     = $csvPath
            StartTime   = Get-Date
            DurationSec = [int]$script:Ui.MeterDuration.Value
        }
        $script:MeterStats = @{ Count = 0; SumCpu = 0.0; MaxCpu = 0.0; SumRam = 0.0; MaxRam = 0.0 }

        # Süreç kimliği: PID + çalıştırılabilir yol
        $exePath = ''
        try { $exePath = $proc.Path } catch { }
        if ($exePath) { $script:Ui.MeterProcInfo.Text = ('PID {0} · {1}' -f $proc.Id, $exePath) }
        else { $script:Ui.MeterProcInfo.Text = ('PID {0} · çalıştırılabilir yol okunamadı (korunan süreç olabilir)' -f $proc.Id) }

        $script:Ui.MeterAvgCpu.Text = '–'
        $script:Ui.MeterMaxCpu.Text = '–'
        $script:Ui.MeterAvgRam.Text = '–'
        $script:Ui.MeterMaxRam.Text = '–'
        $script:Ui.MeterCpuChart.Tag.Data.Clear()
        $script:Ui.MeterRamChart.Tag.Data.Clear()
        $script:Ui.MeterSamples.Items.Clear()
        $script:Ui.MeterCsvBtn.Enabled = $false
        $script:Ui.MeterStatus.Text = ("Ölçülüyor: {0} (PID {1}){2}" -f $proc.ProcessName, $proc.Id, $(if ($csvPath) { " · CSV: " + (Split-Path -Leaf $csvPath) } else { '' }))
        $script:Ui.MeterStart.Enabled = $false
        $script:Ui.MeterStop.Enabled = $true
        $script:MeterTimer.Interval = [int]$script:Ui.MeterInterval.Value
        $script:MeterTimer.Start()
    }
    catch {
        $script:Ui.MeterStatus.Text = 'Hata: ' + $_.Exception.Message
        [void][System.Windows.Forms.MessageBox]::Show(("Ölçüm başlatılamadı:`n" + $_.Exception.Message), 'WinPulse - Hata', 'OK', 'Error')
    }
})

$script:Ui.MeterStop.add_Click({ Stop-Meter })

$script:Ui.MeterCsvBtn.add_Click({
    try {
        if ($script:Meter.CsvPath -and (Test-Path $script:Meter.CsvPath)) { Invoke-Item $script:Meter.CsvPath }
        else { $script:Ui.MeterStatus.Text = 'Açılacak CSV dosyası yok.' }
    }
    catch { $script:Ui.MeterStatus.Text = 'CSV açılamadı: ' + $_.Exception.Message }
})

$script:Ui.CleanBtn.add_Click({ Clear-AppMemory })

# --- İşlemler görünümü
$script:Ui.ProcKill.add_Click({
    try {
        if ($script:Ui.ProcList.SelectedItems.Count -eq 0) { $script:Ui.ProcStatus.Text = 'Önce listeden bir işlem seçin.'; return }
        $it = $script:Ui.ProcList.SelectedItems[0]
        $procId = [int]$it.Tag
        $answer = [System.Windows.Forms.MessageBox]::Show(("'{0}' (PID {1}) sonlandırılsın mı?" -f $it.Text, $procId), 'WinPulse - Onay', 'YesNo', 'Warning')
        if ($answer -ne [System.Windows.Forms.DialogResult]::Yes) { return }
        Stop-Process -Id $procId -Force
        $script:Ui.ProcStatus.Text = ('PID {0} sonlandırıldı.' -f $procId)
    }
    catch { $script:Ui.ProcStatus.Text = 'Sonlandırma hatası: ' + $_.Exception.Message }
})

$script:Ui.ProcToMeter.add_Click({
    if ($script:Ui.ProcList.SelectedItems.Count -eq 0) { $script:Ui.ProcStatus.Text = 'Önce listeden bir işlem seçin.'; return }
    $it = $script:Ui.ProcList.SelectedItems[0]
    $script:Ui.MeterInput.Text = [string]$it.Tag
    Show-View 'Meter'
    $script:Ui.MeterStatus.Text = ("İşlemler'den aktarıldı: {0} (PID {1}) → Başlat'a basın." -f $it.Text, $it.Tag)
})

$script:Ui.ProcList.add_DoubleClick({ $script:Ui.ProcToMeter.PerformClick() })

$script:Ui.ProcFilter.add_KeyDown({
    param($sender, $e)
    if ($e.KeyCode -eq [System.Windows.Forms.Keys]::Enter -and -not $script:ProcHandle) { Start-ProcList }
})

# --- pencere yerleşimi (yeniden boyutlandırmada)
$form.add_Resize({
    $w = $form.ClientSize.Width
    $h = $form.ClientSize.Height
    $script:Ui.Header.SetBounds(0, 0, $w, 56)
    $script:Ui.Sidebar.SetBounds(0, 56, 190, $h - 56)
    $script:Ui.Content.SetBounds(190, 56, $w - 190, $h - 56)
})
$form.add_Shown({
    $form.PerformLayout()
    $script:DashTimer.Start()
    $script:MemTimer.Start()
    $script:ProcTimer.Start()
    Update-SelfMemory
    Update-Dashboard
})
$form.add_FormClosed({
    $script:DashTimer.Stop()
    $script:MeterTimer.Stop()
    $script:MemTimer.Stop()
    $script:ProcTimer.Stop()
    try {
        if ($script:DashPs) {
            if ($script:DashHandle) { $script:DashPs.Stop() }
            $script:DashPs.Dispose()
        }
        if ($script:ProcPs) {
            if ($script:ProcHandle) { $script:ProcPs.Stop() }
            $script:ProcPs.Dispose()
        }
    } catch { }
})

# ilk yerleşim
$form.PerformLayout()
$header.SetBounds(0, 0, $form.ClientSize.Width, 56)
$sidebar.SetBounds(0, 56, 190, $form.ClientSize.Height - 56)
$content.SetBounds(190, 56, $form.ClientSize.Width - 190, $form.ClientSize.Height - 56)
Reset-PerfStats
Show-View 'Dash'

try {
    [void][System.Windows.Forms.Application]::Run($form)
}
catch {
    [void][System.Windows.Forms.MessageBox]::Show(("WinPulse başlatılamadı:`n" + $_.Exception.Message), 'WinPulse Hata')
}
