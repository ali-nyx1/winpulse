# WinPulse

Windows için tamamen yerel sistem monitörü: canlı CPU/RAM/GPU/disk/ağ paneli, işlem listesi ve kaynak ölçer. Görev Yöneticisi'ne benzer ama daha detaylı, koyu kırmızı-gri temalı bir WinForms masaüstü uygulaması + konsol sürümü.

**İnternet, CDN, harici API veya ek paket gerektirmez** - her şey bilgisayarında, yerel olarak çalışır.

## Ekranlar (WinPulseApp)

| Ekran | İçerik |
|---|---|
| **Genel Durum** | CPU (tam model adı, çekirdek/thread/GHz), RAM (GB + MB), GPU (tam ad, VRAM, °C, W), disk kartları; CPU/RAM/ağ geçmiş grafikleri; en çok RAM ve CPU harcayan 5 program |
| **Performans** | Metrik kartları (CPU sıcaklık denemesi, disk okuma/yazma hızı dahil) + CPU/RAM/GPU/Ağ grafikleri ve oturum istatistikleri (min / ort / maks) |
| **İşlemler** | Tüm süreçler: PID, CPU %, RAM MB, özel MB, thread, başlangıç; filtreleme, sonlandırma (onaylı) ve ölçüme gönderme |
| **İşlem İzleyici** | İşlem adı/PID ile canlı CPU-RAM ölçümü; aralık/süre; CSV kaydı (`logs\`) |

## Özellikler

- Arayüz hiç donmaz: ağır veri toplama (snapshot, işlem listesi) kalıcı arka plan runspace'lerinde çalışır
- CPU % tüm çekirdeklere göre normalize edilir (bir çekirdek tam kullanım = ~100/N %)
- GPU VRAM, Windows'un 4 GB sınırı nedeniyle registry'den (`HardwareInformation.qwMemorySize`) okunur
- GPU sıcaklık/güç: yerel `nvidia-smi`; CPU sıcaklığı: ACPI termal bölge (izin gerekirse "okunamıyor" gösterilir)
- Eşik uyarıları (CPU/RAM > %85 kırmızı vurgu), kendi bellek göstergesi + "Belleği Temizle"
- Türkçe arayüz; konsolda `chcp 65001` + UTF-8, `.ps1` dosyaları UTF-8 (BOM'lu)

## Gereksinimler

- Windows 10/11
- Windows PowerShell 5.1 (Windows ile gelir) - başka hiçbir şey gerekmez

## Çalıştırma

Masaüstü uygulaması (çift tıkla):

```bat
WinPulseApp.bat
```

Konsol sürümü:

```powershell
powershell -File WinPulse.ps1            # menü
powershell -File WinPulse.ps1 -Status    # canlı genel durum
powershell -File WinPulse.ps1 -Process explorer -DurationSec 10
```

## Dosya düzeni

```
kontrolpc\
├── WinPulseApp.bat         # Masaüstü uygulamasını başlat
├── WinPulseApp.ps1         # WinForms uygulaması (4 ekran)
├── WinPulse.ps1            # Konsol sürümü (menü + parametreler)
├── modules\
│   ├── Common.ps1          # Ortak yardımcılar (bar, UTF-8, log yolu, renkler)
│   ├── SystemStatus.ps1    # Get-SystemSnapshot (CPU/RAM/GPU/disk/ağ/sıcaklık)
│   └── ProcessMeter.ps1    # İşlem örnekleme çekirdeği + konsol ölçer
├── logs\                   # CSV kayıtları (otomatik oluşturulur)
└── README.md
```

## Lisans

MIT Lisansı - ayrıntılar için `LICENSE` dosyasına bakın.
