@echo off
chcp 65001 >nul
setlocal
REM ============================================================
REM  Pil analizi icin telefondan veri toplar.
REM  Telefon USB ile bagli ve USB hata ayiklama acik olmali.
REM  Cikti: C:\PilAnaliz\<tarih_saat>\  ve ayni adla .zip
REM ============================================================

set ADB=C:\platform-tools\adb.exe
if not exist "%ADB%" (
  echo HATA: %ADB% bulunamadi. platform-tools C:\platform-tools icinde olmali.
  pause
  exit /b 1
)

for /f %%i in ('powershell -NoProfile -Command "Get-Date -Format yyyy-MM-dd_HH-mm"') do set TS=%%i
set OUT=C:\PilAnaliz\%TS%
mkdir "%OUT%" 2>nul

echo Telefon kontrol ediliyor...
"%ADB%" get-state < NUL >nul 2>&1
if errorlevel 1 (
  echo HATA: Telefon bulunamadi. USB kablosunu ve USB hata ayiklama iznini kontrol edin.
  pause
  exit /b 1
)

echo Veri toplaniyor, 1-3 dakika surebilir. Telefonu cikarmayin...
call :al cihaz          getprop
call :al pil_ozet       dumpsys battery
call :al pil_istatistik dumpsys batterystats --charged
call :al pil_gecmis     dumpsys batterystats --history
call :al pil_csv        dumpsys batterystats -c --charged
call :al guc            dumpsys power
call :al alarm          dumpsys alarm
call :al isler          dumpsys jobscheduler
call :al doze           dumpsys deviceidle
call :al cpu_anlik      top -b -n 1 -m 40
call :al cpu_bilgi      dumpsys cpuinfo
call :al surec_istat    dumpsys procstats --hours 24
call :al ag_baglanti    dumpsys connectivity
call :al ag_kullanim    dumpsys netstats
call :al wifi           dumpsys wifi
call :al bluetooth      dumpsys bluetooth_manager
call :al konum          dumpsys location
call :al sensor         dumpsys sensorservice
call :al isil           dumpsys thermalservice
call :al bildirim       dumpsys notification --noredact
call :al uygulama_bekleme dumpsys usagestats appstandby
call :al pil_kisit      dumpsys appops
call :al paketler       pm list packages -f -U

echo.
echo Zip olusturuluyor...
tar -a -c -f "C:\PilAnaliz\PilAnaliz_%TS%.zip" -C "C:\PilAnaliz" "%TS%"

echo.
echo ============================================================
echo  Bitti.
echo  Klasor : %OUT%
echo  Zip    : C:\PilAnaliz\PilAnaliz_%TS%.zip
echo  Zip dosyasini (ya da klasordeki .txt dosyalarini) sohbete gonderin.
echo ============================================================
dir "%OUT%"
explorer "C:\PilAnaliz"
pause
exit /b 0

:al
set NAME=%1
shift
set CMD=
:topla
if "%~1"=="" goto calistir
set CMD=%CMD% %1
shift
goto topla
:calistir
echo   - %NAME%
"%ADB%" shell %CMD% < NUL > "%OUT%\%NAME%.txt" 2>&1
exit /b 0
