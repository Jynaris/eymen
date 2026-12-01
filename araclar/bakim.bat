@echo off
chcp 65001 >nul
setlocal
set LOG=bakim_sonuc.txt
echo Telefon bakim araci (root gerekmez, veri silmez) > %LOG%
echo Tarih: %date% %time% >> %LOG%
echo.
echo Telefonu USB ile bagla, USB hata ayiklama acik olsun, ekrandaki izni onayla.
adb wait-for-device
echo.

echo [1/6] Sistem butunlugu kontrolu (sfc karsiligi)...
echo ===== 1) SISTEM BUTUNLUGU ===== >> %LOG%
echo verifiedbootstate (green = sistem bozulmamis, imzali): >> %LOG%
adb shell getprop ro.boot.verifiedbootstate >> %LOG%
echo bootloader kilitli mi (1 = kilitli): >> %LOG%
adb shell getprop ro.boot.flash.locked >> %LOG%
echo Knox garanti biti (0x0 = saglam): >> %LOG%
adb shell getprop ro.boot.warranty_bit >> %LOG%
echo dm-verity: >> %LOG%
adb shell getprop ro.boot.veritymode >> %LOG%

echo [2/6] Bos alan (once)...
echo ===== 2) BOS ALAN - ONCE ===== >> %LOG%
adb shell df -h /data >> %LOG%

echo [3/6] Tum uygulama onbellekleri temizleniyor (veriler silinmez)...
echo ===== 3) ONBELLEK TEMIZLIGI ===== >> %LOG%
adb shell pm trim-caches 999G >> %LOG% 2>&1

echo [4/6] Depolama bakimi: TRIM + bosta bakim (chkdsk / defrag karsiligi)...
echo ===== 4) DEPOLAMA BAKIMI ===== >> %LOG%
adb shell sm idle-maint run >> %LOG% 2>&1
echo idle-maint baslatildi; arka planda birkac dakika surer. >> %LOG%

echo [5/6] Uygulama optimizasyonu (dexopt) - 5-20 dk surebilir, telefon isinabilir...
echo ===== 5) UYGULAMA OPTIMIZASYONU ===== >> %LOG%
adb shell pm bg-dexopt-job >> %LOG% 2>&1

echo [6/6] Bos alan (sonra)...
echo ===== 6) BOS ALAN - SONRA ===== >> %LOG%
adb shell df -h /data >> %LOG%

echo.
echo Bitti. Sonuclar: %CD%\%LOG%
echo Bu dosyayi Claude'a gonder.
pause
