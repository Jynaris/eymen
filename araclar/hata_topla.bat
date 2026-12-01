@echo off
chcp 65001 >nul
setlocal
REM ============================================================
REM  Telefonun kendi tuttugu hata kayitlarini toplar.
REM  Telefon USB ile bagli, USB hata ayiklama acik,
REM  Otomatik Engelleyici gecici olarak kapali olmali.
REM  Cikti: C:\PilAnaliz\Hatalar_<tarih_saat>\  ve ayni adla .zip
REM ============================================================

set ADB=C:\platform-tools\adb.exe
if not exist "%ADB%" (
  echo HATA: %ADB% bulunamadi.
  pause
  exit /b 1
)

for /f %%i in ('powershell -NoProfile -Command "Get-Date -Format yyyy-MM-dd_HH-mm"') do set TS=%%i
set NAME=Hatalar_%TS%
set OUT=C:\PilAnaliz\%NAME%
mkdir "%OUT%" 2>nul

"%ADB%" get-state < NUL >nul 2>&1
if errorlevel 1 (
  echo HATA: Telefon bulunamadi. Kablo, USB hata ayiklama ve Otomatik Engelleyici'yi kontrol edin.
  pause
  exit /b 1
)

echo Hata kayitlari toplaniyor...
call :al cihaz            getprop
call :al cokme_kutusu     dumpsys dropbox --print
call :al uygulama_cikislari dumpsys activity exit-info
call :al logcat_cokme     logcat -b crash -d -v threadtime
call :al logcat_sistem    logcat -b system -d -v threadtime
call :al logcat_ana       logcat -b main -d -v threadtime
call :al logcat_olay      logcat -b events -d -v threadtime
call :al cekirdek         logcat -b kernel -d -v threadtime
call :al tombstone_liste  ls -la /data/tombstones
call :al anr_liste        ls -la /data/anr
call :al bluetooth        dumpsys bluetooth_manager
call :al pil_istatistik   dumpsys batterystats --charged

echo.
set /p TAM=Tam sistem raporu (bugreport) da alinsin mi? 3-5 dk surer, 50-150 MB. (E/H): 
if /i "%TAM%"=="E" (
  echo Bugreport aliniyor, telefonu cikarmayin...
  "%ADB%" bugreport "%OUT%\bugreport.zip" < NUL
)

echo.
echo Zip olusturuluyor...
tar -a -c -f "C:\PilAnaliz\%NAME%.zip" -C "C:\PilAnaliz" "%NAME%"

echo.
echo ============================================================
echo  Bitti.
echo  Klasor : %OUT%
echo  Zip    : C:\PilAnaliz\%NAME%.zip
echo ============================================================
dir "%OUT%"
explorer "C:\PilAnaliz"
pause
exit /b 0

:al
set N=%1
shift
set CMD=
:topla
if "%~1"=="" goto calistir
set CMD=%CMD% %1
shift
goto topla
:calistir
echo   - %N%
"%ADB%" shell %CMD% < NUL > "%OUT%\%N%.txt" 2>&1
exit /b 0
