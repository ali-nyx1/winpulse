# WinPulse.ps1 - Windows konsol sistem monitörü, tek giriş noktası.
#
# Menülü kullanım :  WinPulse.bat
# Parametreli     :  WinPulse.bat -Process chrome -DurationSec 10
#                    WinPulse.bat -Status
#                    WinPulse.bat -Process 1234 -IntervalMs 500 -Log
#                    WinPulse.bat -Process notepad -LogCsv C:\yol\ozel.csv
#
# Parametreler:
#   -Process <ad|PID> : ölçülecek işlem (ad veya PID). Verilirse menü atlanır.
#   -Status           : canlı genel sistem durumunu doğrudan başlatır.
#   -DurationSec <n>  : ölçüm süresi (sn). 0 = Ctrl+C / Q ile bitir.
#   -IntervalMs <n>   : örnekleme aralığı (ms). Varsayılan 1000.
#   -Log              : CSV kaydını logs\ klasörüne otomatik aç.
#   -LogCsv <yol>     : CSV kaydını belirtilen dosyaya yaz.

param(
    [string]$Process,
    [switch]$Status,
    [int]$DurationSec = 0,
    [int]$IntervalMs = 1000,
    [switch]$Log,
    [string]$LogCsv
)

$ErrorActionPreference = 'Continue'

# Proje kökü (bu dosyanın bulunduğu klasör)
$script:WinPulseRoot = $PSScriptRoot

# Modülleri yükle
. (Join-Path $PSScriptRoot 'modules\Common.ps1')
. (Join-Path $PSScriptRoot 'modules\SystemStatus.ps1')
. (Join-Path $PSScriptRoot 'modules\ProcessMeter.ps1')

Set-Utf8Console

function Show-Menu {
    try { Clear-Host } catch { }
    Write-Host "==============================================" -ForegroundColor Cyan
    Write-Host "                  WinPulse" -ForegroundColor Cyan
    Write-Host "           Sistem Monitörü - Menü" -ForegroundColor Cyan
    Write-Host "==============================================" -ForegroundColor Cyan
    Write-Host "[1] Canlı Genel Sistem Durumu (CPU, RAM, GPU, Disk)"
    Write-Host "[2] Tekil Program/İşlem Kaynak Ölçer"
    Write-Host "[3] Çıkış"
    Write-Host ""
}

function Invoke-ProcessMeterPrompt {
    $ad = Read-Host "İşlem adı veya PID (örn: chrome, notepad.exe, 1234)"
    if ([string]::IsNullOrWhiteSpace($ad)) {
        Write-WarnLine "Boş giriş yapıldı, menüye dönülüyor."
        return
    }

    $sureStr = Read-Host "Süre saniye (boş = Ctrl+C/Q ile bitir)"
    $sure = 0
    if (-not [string]::IsNullOrWhiteSpace($sureStr)) {
        if ($sureStr -match '^\d+$') { $sure = [int]$sureStr }
        else { Write-WarnLine "Geçersiz süre girildi, süresiz ölçülecek." }
    }

    $csvStr = Read-Host "CSV'ye kaydedilsin mi? (e/h) [h]"
    $logPath = ''
    if ($csvStr -match '^[eE]') {
        $logPath = New-DefaultLogPath -AppName $ad
        Write-InfoLine ("CSV kaydedilecek: " + $logPath)
    }

    $ok = Start-ProcessMeter -Process $ad -IntervalMs $IntervalMs -DurationSec $sure -LogCsv $logPath
    if (-not $ok) { Write-WarnLine "Geçerli bir işlem adı veya PID ile tekrar deneyin." }
}

function Invoke-MenuAction {
    param([string]$Selection)

    switch ($Selection) {
        '1' { Start-SystemStatus -IntervalMs $IntervalMs; return 'continue' }
        '2' { Invoke-ProcessMeterPrompt; return 'continue' }
        '3' { Write-InfoLine "Görüşürüz."; return 'exit' }
        default {
            Write-WarnLine ("Geçersiz seçim: '{0}'. Lütfen 1, 2 veya 3 girin." -f $Selection)
            return 'continue'
        }
    }
}

# ---------------- Komut satırı modu ----------------
if ($Process -or $Status) {
    $exitCode = 0
    try {
        if ($Status) {
            Start-SystemStatus -IntervalMs $IntervalMs -DurationSec $DurationSec
        }
        else {
            $logPath = $LogCsv
            if (-not $logPath -and $Log) { $logPath = New-DefaultLogPath -AppName $Process }
            $ok = Start-ProcessMeter -Process $Process -IntervalMs $IntervalMs -DurationSec $DurationSec -LogCsv $logPath
            if (-not $ok) { $exitCode = 1 }
        }
    }
    catch {
        Write-ErrLine ("Hata: " + $_.Exception.Message)
        $exitCode = 1
    }
    exit $exitCode
}

# ---------------- Menü modu ----------------
while ($true) {
    Show-Menu
    $secim = Read-Host "Seçim (1/2/3)"
    # Girdi yönlendirilmişse (örn. dosyadan) ve boş döndüyse sonsuz döngüye girmeyi engelle
    if ([string]::IsNullOrEmpty($secim) -and [Console]::IsInputRedirected) {
        Write-WarnLine "Girdi akışı kapandı, menüden çıkılıyor."
        break
    }
    try {
        $action = Invoke-MenuAction -Selection $secim
        if ($action -eq 'exit') { break }
    }
    catch {
        Write-ErrLine ("Beklenmeyen hata: " + $_.Exception.Message)
    }
}
