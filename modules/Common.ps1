# Common.ps1 - WinPulse ortak yardımcıları:
# ASCII ilerleme çubuğu, UTF-8 konsol, logs\ yolu, renkli mesajlar, Q ile çıkış tuşu.

function Set-Utf8Console {
    # Türkçe karakterlerin konsolda bozulmaması için (bat dosyasındaki chcp 65001 ile birlikte)
    try {
        [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
        $global:OutputEncoding = [System.Text.Encoding]::UTF8
    } catch { }
}

function Get-Bar {
    param([double]$Percent, [int]$Width = 30)
    if ($Percent -lt 0) { $Percent = 0 }
    if ($Percent -gt 100) { $Percent = 100 }
    $fill = [int][math]::Round($Percent / 100 * $Width)
    return ('[' + ('#' * $fill) + ('-' * ($Width - $fill)) + ']')
}

function Get-ProjectRoot {
    if ($script:WinPulseRoot) { return $script:WinPulseRoot }
    return (Split-Path -Parent $PSScriptRoot)
}

function Get-LogsDirectory {
    $logsDir = Join-Path (Get-ProjectRoot) 'logs'
    if (-not (Test-Path $logsDir)) { New-Item -ItemType Directory -Path $logsDir | Out-Null }
    return $logsDir
}

function New-DefaultLogPath {
    # logs\uygulamaAdi_tarih.csv  (örn: chrome_2026-12-14_153000.csv)
    param([string]$AppName)
    $safe = ($AppName -replace '[^A-Za-z0-9._-]', '_')
    $stamp = Get-Date -Format 'yyyy-MM-dd_HHmmss'
    return (Join-Path (Get-LogsDirectory) ("{0}_{1}.csv" -f $safe, $stamp))
}

function Test-QuitKey {
    # Kullanıcı Q'ya bastıysa $true döner (canlı ekranlardan temiz çıkış için)
    try {
        if ([Console]::KeyAvailable) {
            $key = [Console]::ReadKey($true)
            if ($key.Key -eq 'Q') { return $true }
        }
    } catch { }
    return $false
}

function Write-InfoLine { param([string]$Text) Write-Host $Text -ForegroundColor Cyan }
function Write-WarnLine { param([string]$Text) Write-Host $Text -ForegroundColor Yellow }
function Write-ErrLine  { param([string]$Text) Write-Host $Text -ForegroundColor Red }
