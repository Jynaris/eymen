# Android Teşhis Aracı (root gerektirmez, telefonda HİÇBİR ŞEYİ DEĞİŞTİRMEZ)
# Bölümler: A (sağlamlık) + B (teşhis) + F (trafik ışığı özeti + HTML rapor)
# Windows PowerShell 5.1 ve PowerShell 7 ile uyumludur.

$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch { }
$Inv = [Globalization.CultureInfo]::InvariantCulture
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path

# ------------------------------------------------------------ yardımcılar
function Say([string]$t, [string]$c = 'Gray') { Write-Host $t -ForegroundColor $c }

function Quote-Arg([string]$a) {
    if ($a -match '[\s"]') { return '"' + ($a -replace '"', '\"') + '"' }
    return $a
}

$script:Adb = $null
$script:SerialArgs = @()

function Invoke-Adb([string[]]$ArgList, [int]$TimeoutSec = 60) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $script:Adb
    $psi.Arguments = ((@($script:SerialArgs) + $ArgList) | ForEach-Object { Quote-Arg $_ }) -join ' '
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    $psi.StandardOutputEncoding = [Text.Encoding]::UTF8
    $psi.StandardErrorEncoding = [Text.Encoding]::UTF8
    $p = [System.Diagnostics.Process]::Start($psi)
    $outTask = $p.StandardOutput.ReadToEndAsync()
    $errTask = $p.StandardError.ReadToEndAsync()
    $timedOut = -not $p.WaitForExit($TimeoutSec * 1000)
    if ($timedOut) { try { $p.Kill() } catch { } }
    $out = ''; $err = ''
    try { $out = $outTask.Result } catch { }
    try { $err = $errTask.Result } catch { }
    $code = -1
    if (-not $timedOut) { $code = $p.ExitCode }
    [pscustomobject]@{ Out = $out; Err = $err; Code = $code; TimedOut = $timedOut }
}

$script:RawDir = $null
function Sh([string]$Cmd, [int]$TimeoutSec = 60, [string]$RawName = $null) {
    $r = Invoke-Adb @('shell', $Cmd) $TimeoutSec
    if ($RawName -and $script:RawDir) {
        $txt = "# komut: $Cmd`r`n# çıkış kodu: $($r.Code)  zaman aşımı: $($r.TimedOut)`r`n`r`n" + $r.Out
        if ($r.Err) { $txt += "`r`n# stderr:`r`n" + $r.Err }
        [IO.File]::WriteAllText((Join-Path $script:RawDir "$RawName.txt"), $txt, (New-Object Text.UTF8Encoding $true))
    }
    if ($r.TimedOut) { throw "zaman aşımı ($TimeoutSec sn): $Cmd" }
    return ($r.Out -replace "`r", '')
}

function Prop([string]$name) { (Sh "getprop $name").Trim() }

function Lines([string]$t) { if (-not $t) { return @() } ; return $t -split "`n" }

function Fmt-Bytes([double]$b) {
    if ($b -ge 1GB) { return ('{0:N1} GB' -f ($b / 1GB)) }
    if ($b -ge 1MB) { return ('{0:N0} MB' -f ($b / 1MB)) }
    return ('{0:N0} KB' -f ($b / 1KB))
}

function Parse-Dur([string]$s) {
    # "1h 4m 52s 310ms" -> saniye
    $t = 0.0
    foreach ($m in [regex]::Matches($s, '(\d+)(ms|d|h|m|s)')) {
        $v = [double]$m.Groups[1].Value
        switch ($m.Groups[2].Value) { 'd' { $t += $v * 86400 } 'h' { $t += $v * 3600 } 'm' { $t += $v * 60 } 's' { $t += $v } 'ms' { $t += $v / 1000 } }
    }
    return $t
}

function Fmt-Dur([double]$sec) {
    $ts = [TimeSpan]::FromSeconds($sec)
    if ($ts.TotalHours -ge 1) { return ('{0} sa {1} dk' -f [int][math]::Floor($ts.TotalHours), $ts.Minutes) }
    if ($ts.TotalMinutes -ge 1) { return ('{0} dk {1} sn' -f $ts.Minutes, $ts.Seconds) }
    return ('{0} sn' -f [int]$ts.TotalSeconds)
}

# ------------------------------------------------------------ bulgular / tablolar / adımlar
$script:Findings = New-Object System.Collections.ArrayList
$script:Tables = New-Object System.Collections.ArrayList
$script:Steps = New-Object System.Collections.ArrayList

function Add-Finding([string]$Section, [string]$Level, [string]$Title, [string]$Detail = '') {
    # Level: R (sorun) Y (dikkat) G (sağlam) I (bilgi)
    [void]$script:Findings.Add([pscustomobject]@{ Section = $Section; Level = $Level; Title = $Title; Detail = $Detail })
}

# PowerShell tek satırlık tabloları düzleştirir; satır listesini her zaman "dizi dizisi" yap
function Norm-Rows($x) {
    if ($null -eq $x) { return , @() }
    $a = @($x)
    if ($a.Count -gt 0 -and -not ($a[0] -is [array])) { return , (, $a) }
    return , $a
}

function Add-Table([string]$Section, [string]$Title, [string[]]$Headers, $Rows) {
    $r = Norm-Rows $Rows
    if ($r.Count -eq 0) { return }
    [void]$script:Tables.Add([pscustomobject]@{ Section = $Section; Title = $Title; Headers = $Headers; Rows = $r })
}

$script:Quick = $false
function Invoke-Step([string]$Id, [string]$Name, [scriptblock]$Body, [switch]$FullOnly) {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    if ($FullOnly -and $script:Quick) {
        [void]$script:Steps.Add([pscustomobject]@{ Id = $Id; Name = $Name; Status = 'ATLANDI'; Note = 'hızlı modda çalışmaz'; Sec = 0 })
        Say ("  [{0}] {1} ... atlandı (hızlı mod)" -f $Id, $Name) 'DarkGray'
        return
    }
    Write-Host ("  [{0}] {1} ... " -f $Id, $Name) -NoNewline
    try {
        & $Body
        $sw.Stop()
        [void]$script:Steps.Add([pscustomobject]@{ Id = $Id; Name = $Name; Status = 'TAMAM'; Note = ''; Sec = [math]::Round($sw.Elapsed.TotalSeconds, 1) })
        Say ('tamam ({0:N1} sn)' -f $sw.Elapsed.TotalSeconds) 'Green'
    } catch {
        $sw.Stop()
        $msg = $_.Exception.Message
        [void]$script:Steps.Add([pscustomobject]@{ Id = $Id; Name = $Name; Status = 'HATA'; Note = $msg; Sec = [math]::Round($sw.Elapsed.TotalSeconds, 1) })
        Say "HATA: $msg" 'Red'
    }
}

# ------------------------------------------------------------ A1: ön kontroller
Say ''
Say '=== Android Teşhis Aracı ===' 'Cyan'
Say 'Bu araç telefonda hiçbir ayarı değiştirmez, hiçbir şey silmez; yalnızca okur.' 'DarkGray'
Say ''

$candidates = @((Join-Path $ScriptDir 'adb.exe'), (Join-Path $ScriptDir 'platform-tools\adb.exe'), 'C:\platform-tools\adb.exe', (Join-Path $env:LOCALAPPDATA 'Android\Sdk\platform-tools\adb.exe'))
foreach ($c in $candidates) { if (Test-Path $c) { $script:Adb = $c; break } }
if (-not $script:Adb) {
    $cmd = Get-Command adb -ErrorAction SilentlyContinue
    if ($cmd) { $script:Adb = $cmd.Source }
}
if (-not $script:Adb) {
    Say 'adb bulunamadı.' 'Red'
    Say 'Bu dosyayı adb.exe ile aynı klasöre (platform-tools) koyun ya da adb''yi PATH''e ekleyin.' 'Yellow'
    exit 1
}
Say "adb: $($script:Adb)" 'DarkGray'

$devs = @()
for ($try = 1; $try -le 3; $try++) {
    $r = Invoke-Adb @('devices') 20
    $devs = @()
    foreach ($l in (Lines ($r.Out -replace "`r", ''))) {
        if ($l -match '^(\S+)\s+(device|unauthorized|offline|recovery|sideload|bootloader)\s*$') {
            $devs += [pscustomobject]@{ Serial = $Matches[1]; State = $Matches[2] }
        }
    }
    if ($devs.Count -gt 0 -and -not ($devs | Where-Object { $_.State -eq 'unauthorized' })) { break }
    if ($devs.Count -eq 0) {
        Say 'Telefon görünmüyor. USB kablosunu takın, USB hata ayıklamanın açık olduğundan emin olun.' 'Yellow'
        Say 'Otomatik Engelleyici açıksa adb''yi engeller; geçici olarak kapatın.' 'Yellow'
    } else {
        Say 'Telefon yetki bekliyor: telefon ekranındaki "USB hata ayıklamaya izin ver" sorusunu onaylayın.' 'Yellow'
    }
    Read-Host 'Hazır olunca Enter''a basın' | Out-Null
}
$ready = @($devs | Where-Object { $_.State -eq 'device' })
if ($ready.Count -eq 0) {
    Say 'Kullanılabilir cihaz yok. Durum:' 'Red'
    $devs | ForEach-Object { Say ("  {0}  {1}" -f $_.Serial, $_.State) 'Red' }
    exit 1
}
if ($ready.Count -gt 1) {
    Say 'Birden fazla cihaz bağlı:' 'Yellow'
    for ($i = 0; $i -lt $ready.Count; $i++) { Say ("  {0}) {1}" -f ($i + 1), $ready[$i].Serial) }
    $sel = 0
    while ($sel -lt 1 -or $sel -gt $ready.Count) { [int]::TryParse((Read-Host 'Numara seçin'), [ref]$sel) | Out-Null }
    $serial = $ready[$sel - 1].Serial
} else { $serial = $ready[0].Serial }
$script:SerialArgs = @('-s', $serial)

$probe = (Sh 'echo ok').Trim()
if ($probe -ne 'ok') { Say "Telefonla iletişim kurulamadı: $probe" 'Red'; exit 1 }

# ------------------------------------------------------------ A8: menü
Say ''
Say 'Mod seçin:' 'Cyan'
Say '  1) Hızlı teşhis  (~1 dk)  - bütünlük, depolama, pil, bellek, izinler, uygulama kaynakları'
Say '  2) Tam teşhis    (~3-5 dk) - yukarıdakiler + çökmeler, arka plan tüketicileri, optimizasyon durumu'
Say '  3) Çıkış'
$choice = ''
while ($choice -notin @('1', '2', '3')) { $choice = (Read-Host 'Seçim').Trim() }
if ($choice -eq '3') { exit 0 }
$script:Quick = ($choice -eq '1')
$modeName = 'Tam teşhis'
if ($script:Quick) { $modeName = 'Hızlı teşhis' }

# ------------------------------------------------------------ A6: zaman damgalı rapor klasörü
$stamp = Get-Date -Format 'yyyy-MM-dd_HHmm'
$OutDir = Join-Path $ScriptDir "teshis_$stamp"
$script:RawDir = Join-Path $OutDir 'ham'
New-Item -ItemType Directory -Force -Path $script:RawDir | Out-Null

# Telefon saati (zaman pencereleri telefona göre hesaplanır)
$phoneNowRaw = (Sh 'date +%Y-%m-%d_%H:%M:%S').Trim()
$PhoneNow = Get-Date
try { $PhoneNow = [datetime]::ParseExact($phoneNowRaw, 'yyyy-MM-dd_HH:mm:ss', $Inv) } catch { }

function Read-Battery {
    $b = Sh 'dumpsys battery'
    $o = [ordered]@{}
    foreach ($k in @('level', 'temperature', 'voltage', 'health', 'status', 'AC powered', 'USB powered', 'Wireless powered')) {
        $m = [regex]::Match($b, "(?m)^\s*$([regex]::Escape($k)):\s*(\S+)")
        if ($m.Success) { $o[$k] = $m.Groups[1].Value }
    }
    return $o
}

# A2/A3: başlangıç pil ve sıcaklık
$BatStart = Read-Battery
$tStart = 0.0; if ($BatStart['temperature']) { $tStart = [double]$BatStart['temperature'] / 10 }
$lvlStart = [int]$BatStart['level']
$plugged = ($BatStart['AC powered'] -eq 'true' -or $BatStart['USB powered'] -eq 'true' -or $BatStart['Wireless powered'] -eq 'true')
Say ''
Say ("Pil: %{0}  Sıcaklık: {1:N1}°C  Şarjda: {2}" -f $lvlStart, $tStart, $(if ($plugged) { 'evet' } else { 'hayır' })) 'DarkGray'
if ($tStart -ge 42) { Say 'Uyarı: telefon sıcak. Teşhis yalnızca okur ama yine de soğumasını beklemeniz önerilir.' 'Yellow' }
if ($lvlStart -lt 15 -and -not $plugged) { Say 'Uyarı: pil düşük. Teşhis sırasında kapanmaması için şarja takın.' 'Yellow' }
Say ''
Say "$modeName başlıyor..." 'Cyan'

# Paket listeleri (birçok adım kullanır)
$script:SysPkgs = @{}
$script:UserPkgs = @{}
foreach ($l in (Lines (Sh 'pm list packages -s' 60 'paketler_sistem'))) { if ($l -match '^package:(\S+)') { $script:SysPkgs[$Matches[1]] = $true } }
foreach ($l in (Lines (Sh 'pm list packages -3' 60 'paketler_kullanici'))) { if ($l -match '^package:(\S+)') { $script:UserPkgs[$Matches[1]] = $true } }

$Device = [ordered]@{}

# ------------------------------------------------------------ B9: sistem bütünlüğü
Invoke-Step 'B9' 'Sistem bütünlüğü' {
    $sec = 'Sistem bütünlüğü'
    $Device['Model'] = Prop 'ro.product.model'
    $Device['Android'] = Prop 'ro.build.version.release'
    $Device['Derleme'] = Prop 'ro.build.display.id'
    $Device['Güvenlik yaması'] = Prop 'ro.build.version.security_patch'
    $vbs = Prop 'ro.boot.verifiedbootstate'
    $locked = Prop 'ro.boot.flash.locked'
    $wb = Prop 'ro.boot.warranty_bit'
    $verity = Prop 'ro.boot.veritymode'
    Add-Table $sec 'Değerler' @('Özellik', 'Değer', 'Anlamı') @(
        , @('Verified Boot', $vbs, 'green = sistem imzalı ve bozulmamış')
        , @('Bootloader kilidi', $locked, '1 = kilitli')
        , @('Knox garanti biti', $wb, '0 / 0x0 = hiç bozulmamış')
        , @('dm-verity', $verity, 'enforcing = sistem bölümü her okumada doğrulanıyor')
        , @('Güvenlik yaması', $Device['Güvenlik yaması'], '')
    )
    if ($vbs -eq 'green') { Add-Finding $sec 'G' 'Sistem bölümü doğrulanmış ve bozulmamış (Verified Boot: green)' }
    elseif ($vbs) { Add-Finding $sec 'R' "Verified Boot durumu: $vbs" 'green dışındaki durum sistemin değiştirildiğini ya da doğrulanamadığını gösterir.' }
    else { Add-Finding $sec 'I' 'Verified Boot durumu okunamadı' }
    if ($locked -eq '0') { Add-Finding $sec 'R' 'Bootloader kilidi açık' 'Güvenlik ve Knox açısından risklidir.' }
    if ($wb -and $wb -notin @('0', '0x0')) { Add-Finding $sec 'Y' "Knox garanti biti tetiklenmiş ($wb)" 'Samsung Pay / Güvenli Klasör çalışmayabilir; geri alınamaz.' }
    $patch = $Device['Güvenlik yaması']
    try {
        $pd = [datetime]::ParseExact($patch, 'yyyy-MM-dd', $Inv)
        $age = ($PhoneNow - $pd).TotalDays
        if ($age -gt 365) { Add-Finding $sec 'R' ("Güvenlik yaması çok eski ({0}, {1:N0} gün)" -f $patch, $age) }
        elseif ($age -gt 120) { Add-Finding $sec 'Y' ("Güvenlik yaması {0:N0} günlük ({1})" -f $age, $patch) 'Ayarlar → Yazılım güncelleme''yi kontrol edin.' }
        else { Add-Finding $sec 'G' "Güvenlik yaması güncel ($patch)" }
    } catch { }
}

# ------------------------------------------------------------ B10: depolama
Invoke-Step 'B10' 'Depolama' {
    $sec = 'Depolama'
    $d = Sh 'dumpsys diskstats' 60 'diskstats'
    $m = [regex]::Match($d, 'Data-Free:\s*(\d+)K\s*/\s*(\d+)K')
    if ($m.Success) {
        $free = [double]$m.Groups[1].Value * 1KB; $tot = [double]$m.Groups[2].Value * 1KB
        $pct = 100 * $free / $tot
        $txt = ('{0} boş / {1} ( %{2:N0} )' -f (Fmt-Bytes $free), (Fmt-Bytes $tot), $pct)
        if ($pct -lt 10) { Add-Finding $sec 'R' "Depolama neredeyse dolu: $txt" 'En az %15-20 boş alan önerilir; altında uygulamalar yavaşlar, optimizasyon atlanır.' }
        elseif ($pct -lt 15) { Add-Finding $sec 'Y' "Depolama az: $txt" }
        else { Add-Finding $sec 'G' "Depolama yeterli: $txt" }
    }
    $cats = @()
    foreach ($k in @('App Size', 'App Cache Size', 'Photos Size', 'Videos Size', 'Audio Size', 'Downloads Size', 'System Size', 'Other Size')) {
        $mm = [regex]::Match($d, "(?m)^$([regex]::Escape($k)):\s*(\d+)")
        if ($mm.Success) { $cats += , @($k, (Fmt-Bytes ([double]$mm.Groups[1].Value))) }
    }
    if ($cats.Count) { Add-Table $sec 'Kategoriler (sistemin son ölçümü)' @('Kategori', 'Boyut') $cats }
    try {
        $names = (([regex]::Match($d, '(?m)^Package Names: (.*)$')).Groups[1].Value | ConvertFrom-Json)
        $asz = (([regex]::Match($d, '(?m)^App Sizes: (.*)$')).Groups[1].Value | ConvertFrom-Json)
        $dsz = (([regex]::Match($d, '(?m)^App Data Sizes: (.*)$')).Groups[1].Value | ConvertFrom-Json)
        $csz = (([regex]::Match($d, '(?m)^Cache Sizes: (.*)$')).Groups[1].Value | ConvertFrom-Json)
        $list = for ($i = 0; $i -lt $names.Count; $i++) {
            [pscustomobject]@{ P = $names[$i]; A = [double]$asz[$i]; D = [double]$dsz[$i]; C = [double]$csz[$i]; T = [double]$asz[$i] + [double]$dsz[$i] }
        }
        $top = $list | Sort-Object T -Descending | Select-Object -First 25
        $rows = foreach ($x in $top) { , @($x.P, (Fmt-Bytes $x.A), (Fmt-Bytes $x.D), (Fmt-Bytes $x.C), (Fmt-Bytes $x.T)) }
        Add-Table $sec 'En çok yer kaplayan 25 uygulama' @('Uygulama', 'Uygulama', 'Veri', 'Önbellek', 'Toplam') $rows
        $cacheSum = ($list | Measure-Object C -Sum).Sum
        if ($cacheSum -gt 3GB) { Add-Finding $sec 'Y' ('Uygulama önbellekleri toplamı {0}' -f (Fmt-Bytes $cacheSum)) 'Önbellek temizliği güvenle yer açar.' }
    } catch { Add-Finding $sec 'I' 'Uygulama boyut listesi okunamadı' }
    $df = Sh 'df -h /data' 30 'df'
    Add-Table $sec 'df /data' @('Çıktı') (Lines $df | Where-Object { $_.Trim() } | ForEach-Object { , @($_) })
}

# ------------------------------------------------------------ B11: pil
Invoke-Step 'B11' 'Pil sağlığı' {
    $sec = 'Pil'
    $b = Sh 'dumpsys battery' 30 'battery'
    $healthMap = @{ '1' = 'bilinmiyor'; '2' = 'İyi'; '3' = 'Aşırı ısınmış'; '4' = 'Ölü'; '5' = 'Aşırı voltaj'; '6' = 'Arıza'; '7' = 'Soğuk' }
    $bat = Read-Battery
    $h = $bat['health']; $hTxt = $healthMap[$h]; if (-not $hTxt) { $hTxt = $h }
    $temp = 0.0; if ($bat['temperature']) { $temp = [double]$bat['temperature'] / 10 }
    $cycle = ''
    foreach ($path in @('/sys/class/power_supply/battery/battery_cycle', '/sys/class/power_supply/battery/cycle_count')) {
        $c = (Sh "cat $path 2>/dev/null").Trim()
        if ($c -match '^\d+$') { $cycle = $c; break }
    }
    $prot = ([regex]::Match($b, 'mProtectionThreshold:\s*(\d+)')).Groups[1].Value
    $rows = @(
        , @('Seviye', "%$($bat['level'])")
        , @('Sağlık', $hTxt)
        , @('Sıcaklık', ('{0:N1} °C' -f $temp))
        , @('Voltaj', "$($bat['voltage']) mV")
        , @('Şarj döngüsü', $(if ($cycle) { $cycle } else { 'rootsuz okunamadı' }))
        , @('Koruma eşiği', $(if ($prot) { "%$prot" } else { '-' }))
    )
    Add-Table $sec 'Pil' @('Özellik', 'Değer') $rows
    if ($h -eq '2') { Add-Finding $sec 'G' 'Pil sağlığı: İyi' } elseif ($h) { Add-Finding $sec 'R' "Pil sağlığı: $hTxt" }
    if ($temp -ge 45) { Add-Finding $sec 'R' ('Pil çok sıcak: {0:N1} °C' -f $temp) } elseif ($temp -ge 40) { Add-Finding $sec 'Y' ('Pil sıcak: {0:N1} °C' -f $temp) }
    if ($cycle) {
        $cn = [int]$cycle
        if ($cn -ge 1000) { Add-Finding $sec 'R' "Şarj döngüsü yüksek: $cn" 'Kapasite ve yük altında voltaj belirgin düşmüş olabilir; pil değişimi düşünülebilir.' }
        elseif ($cn -ge 500) { Add-Finding $sec 'Y' "Pil yaşlanıyor: $cn döngü" 'Derin deşarjdan (%0) kaçının, gece şarjda %80 koruma iyi.' }
        else { Add-Finding $sec 'G' "Şarj döngüsü: $cn" }
    }
}

# ------------------------------------------------------------ B12: bellek
Invoke-Step 'B12a' 'Bellek (RAM / takas)' {
    $sec = 'Bellek'
    $mi = Sh 'cat /proc/meminfo' 30 'meminfo_proc'
    $g = { param($k) $m = [regex]::Match($mi, "(?m)^$k\:\s*(\d+)\s*kB"); if ($m.Success) { [double]$m.Groups[1].Value * 1KB } else { 0 } }
    $tot = & $g 'MemTotal'; $avail = & $g 'MemAvailable'; $st = & $g 'SwapTotal'; $sf = & $g 'SwapFree'
    $rows = @(, @('Toplam RAM', (Fmt-Bytes $tot)), @('Kullanılabilir', (Fmt-Bytes $avail)), @('Takas toplam', (Fmt-Bytes $st)), @('Takas kullanılan', (Fmt-Bytes ($st - $sf))))
    Add-Table $sec 'RAM' @('Özellik', 'Değer') $rows
    if ($tot -gt 0) {
        $ap = 100 * $avail / $tot
        if ($ap -lt 8) { Add-Finding $sec 'R' ('Kullanılabilir RAM çok az: %{0:N0}' -f $ap) }
        elseif ($ap -lt 15) { Add-Finding $sec 'Y' ('Kullanılabilir RAM az: %{0:N0}' -f $ap) }
        else { Add-Finding $sec 'G' ('Kullanılabilir RAM: {0} (%{1:N0})' -f (Fmt-Bytes $avail), $ap) }
    }
    if ($st -gt 0) {
        $sp = 100 * ($st - $sf) / $st
        if ($sp -gt 60) { Add-Finding $sec 'Y' ('Takas alanının %{0:N0}''i dolu' -f $sp) 'Bellek baskısı yüksek; arka plan uygulamaları sık kapatılıyor olabilir.' }
    }
}

Invoke-Step 'B12b' 'En çok RAM kullanan süreçler' -FullOnly {
    $sec = 'Bellek'
    $out = Sh 'dumpsys meminfo' 120 'meminfo'
    $rows = @(); $in = $false
    foreach ($l in (Lines $out)) {
        if ($l -match '^Total (PSS|RSS) by process:') { $in = $true; continue }
        if ($in) {
            if ($l -match '^\s*([\d,]+)K:\s+(\S+)') { $rows += , @($Matches[2], ('{0:N0} MB' -f ([double]($Matches[1] -replace ',', '') / 1024))) ; if ($rows.Count -ge 15) { break } }
            elseif ($l.Trim() -eq '') { break }
        }
    }
    if ($rows.Count) { Add-Table $sec 'En çok RAM kullanan 15 süreç' @('Süreç', 'Bellek') $rows }
}

# Çıkış kayıtları: B12c ve B13 ortak kullanır
$script:Exits = $null
function Get-Exits {
    if ($null -ne $script:Exits) { return $script:Exits }
    $out = Sh 'dumpsys activity exit-info' 180 'exit_info'
    $list = New-Object System.Collections.ArrayList
    $ts = $null; $proc = $null; $reason = $null
    foreach ($l in (Lines $out)) {
        if ($l -match '^\s*timestamp=(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d)') {
            $ts = $null; try { $ts = [datetime]::ParseExact($Matches[1], 'yyyy-MM-dd HH:mm:ss', $Inv) } catch { }
            $proc = $null; $reason = $null
        } elseif ($l -match '^\s*process=(\S+) reason=(\d+)') {
            $proc = $Matches[1]; $reason = [int]$Matches[2]
        } elseif ($l -match '^\s*importance=(\d+)' -and $ts -and $proc) {
            [void]$list.Add([pscustomobject]@{ Ts = $ts; Proc = $proc; Reason = $reason; Imp = [int]$Matches[1] })
            $ts = $null; $proc = $null
        }
    }
    $script:Exits = $list
    return $list
}

Invoke-Step 'B12c' 'Bellek yüzünden kapatılan uygulamalar (24 sa)' -FullOnly {
    $sec = 'Bellek'
    $since = $PhoneNow.AddHours(-24)
    $lm = @(Get-Exits | Where-Object { $_.Reason -eq 3 -and $_.Ts -ge $since })
    $important = @($lm | Where-Object { $_.Imp -lt 400 })
    $rows = $important | Group-Object Proc | Sort-Object Count -Descending | Select-Object -First 15 | ForEach-Object { , @($_.Name, $_.Count) }
    if ($rows) { Add-Table $sec 'Arka planda çalışırken bellek yüzünden kapatılanlar (24 sa, önbellekteki boş süreçler hariç)' @('Süreç', 'Kez') $rows }
    $txt = "son 24 saatte {0} kapatma, {1} tanesi çalışan servis/görünür uygulama" -f $lm.Count, $important.Count
    if ($important.Count -gt 150) { Add-Finding $sec 'R' "Ağır bellek baskısı: $txt" 'Saat/kulaklık bağlantı servisleri de bu yüzden kapanabilir.' }
    elseif ($important.Count -gt 40) { Add-Finding $sec 'Y' "Bellek baskısı: $txt" }
    else { Add-Finding $sec 'G' "Bellek baskısı düşük: $txt" }
    $watch = @($important | Where-Object { $_.Proc -match 'watchmanager|wearable|watchunite|budsunitemgr|accessory' })
    if ($watch.Count) { Add-Finding $sec 'Y' ("Saat/kulaklık servisleri bellek yüzünden {0} kez kapatıldı (24 sa)" -f $watch.Count) 'Galaxy Wearable ve eklentisini Pil → Kısıtlanmamış yapın.' }
}

# ------------------------------------------------------------ B13: kararlılık
Invoke-Step 'B13' 'Çökmeler, ANR ve yeniden başlatmalar (7 gün)' -FullOnly {
    $sec = 'Kararlılık'
    $since = $PhoneNow.AddDays(-7)
    $ex = @(Get-Exits | Where-Object { $_.Ts -ge $since -and $_.Reason -in @(4, 5, 6) })
    $rows = foreach ($g in ($ex | Group-Object Proc | Sort-Object Count -Descending | Select-Object -First 20)) {
        $c = @($g.Group | Where-Object { $_.Reason -eq 4 }).Count
        $n = @($g.Group | Where-Object { $_.Reason -eq 5 }).Count
        $a = @($g.Group | Where-Object { $_.Reason -eq 6 }).Count
        , @($g.Name, $c, $n, $a, $g.Count)
    }
    if ($rows) { Add-Table $sec 'Uygulama bazında (7 gün)' @('Süreç', 'Çökme', 'Yerel çökme', 'ANR', 'Toplam') $rows }
    $bad = @($ex | Group-Object Proc | Where-Object { $_.Count -ge 5 })
    foreach ($g in $bad) { Add-Finding $sec 'Y' ("{0}: 7 günde {1} çökme/ANR" -f $g.Name, $g.Count) 'Uygulamayı güncelleyin; sürerse önbellek/veri temizliği ya da yeniden kurulum.' }
    if (-not $bad -and $ex.Count -le 10) { Add-Finding $sec 'G' ("7 günde {0} uygulama çökmesi/ANR - normal" -f $ex.Count) }

    $db = Sh 'dumpsys dropbox' 60 'dropbox_liste'
    $tags = @{}
    foreach ($l in (Lines $db)) {
        if ($l -match '^(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d) (\S+) \(') {
            $t = $null; try { $t = [datetime]::ParseExact($Matches[1], 'yyyy-MM-dd HH:mm:ss', $Inv) } catch { }
            if ($t -and $t -ge $since) { $tags[$Matches[2]] = 1 + [int]$tags[$Matches[2]] }
        }
    }
    $rows = $tags.GetEnumerator() | Sort-Object Value -Descending | ForEach-Object { , @($_.Key, $_.Value) }
    if ($rows) { Add-Table $sec 'Sistem hata kutusu (dropbox, 7 gün)' @('Etiket', 'Kez') $rows }
    $ss = 0; foreach ($k in @('system_server_crash', 'system_server_watchdog', 'system_server_anr', 'system_server_native_crash')) { $ss += [int]$tags[$k] }
    if ($ss -gt 0) { Add-Finding $sec 'R' "Sistem sunucusu çökmesi/donması: $ss (7 gün)" 'Sıfırlama ya da servis değerlendirmesi gerektirebilir.' }
    $tomb = [int]$tags['SYSTEM_TOMBSTONE'] + [int]$tags['system_app_native_crash'] + [int]$tags['data_app_native_crash']
    if ($tomb -gt 5) { Add-Finding $sec 'Y' "Yerel (native) çökme kaydı: $tomb (7 gün)" }
    $rs = [int]$tags['SYSTEM_RESTART']
    if ($rs -gt 0) { Add-Finding $sec 'I' "Sistem yeniden başlatması: $rs (7 gün)" 'Samsung otomatik yeniden başlatma (gece ~03:30) bunlara dahildir; normal.' }
    if ($ss -eq 0) { Add-Finding $sec 'G' 'Sistem sunucusu çökmesi/donması yok' }
    $br = Prop 'sys.boot.reason.last'
    if ($br) { Add-Finding $sec 'I' "Son açılış sebebi: $br" }
}

# ------------------------------------------------------------ B14: arka plan tüketicileri
Invoke-Step 'B14' 'Arka plan tüketicileri (alarm / uyandırma kilidi)' -FullOnly {
    $sec = 'Arka plan'
    $al = Sh "dumpsys alarm | grep -A 40 'Top Alarms:'" 60 'alarm_top'
    $rows = @(); $prev = $null
    foreach ($l in (Lines $al)) {
        if ($l -match '^\s*\+(\S+) running, (\d+) wakeups, (\d+) alarms: ([^:]+):(\S+)') {
            $prev = @($Matches[5], [int]$Matches[2], [int]$Matches[3], $Matches[1], '')
            $rows += , $prev
        } elseif ($prev -and $l -match '^\s+\*(w?alarm)\*:(.+)$') { $prev[4] = $Matches[2].Trim(); $prev = $null }
    }
    if ($rows.Count) {
        $rows = Norm-Rows ($rows | Sort-Object { $_[1] } -Descending | Select-Object -First 10)
        Add-Table $sec 'En çok alarm kuran 10 uygulama' @('Uygulama', 'Uyandırma', 'Alarm', 'Çalışma', 'Etiket') $rows
        foreach ($r in $rows) { if ($r[1] -ge 100) { Add-Finding $sec 'Y' ("{0} telefonu {1} kez uyandırmış" -f $r[0], $r[1]) $(if ($r[0] -match 'ims') { 'IMS = VoLTE / Wi-Fi arama. Wi-Fi aramayı kapatmak azaltabilir.' } else { 'Uygulamayı Pil → Kısıtlı yapmayı düşünün.' }) } }
    }
    $wl = Sh "dumpsys batterystats | grep -m1 -A 12 'All partial wake locks:'" 240 'wakelock_top'
    $rows = @()
    foreach ($l in (Lines $wl)) {
        if ($l -match 'Wake lock (\S+) (.+?): ((?:\d+[dhms]+ ?)+(?:\d+ms)?) \((\d+) times\)') {
            $rows += , @($Matches[1], $Matches[2], (Fmt-Dur (Parse-Dur $Matches[3])), [int]$Matches[4])
            if ((Parse-Dur $Matches[3]) -ge 1800) { Add-Finding $sec 'Y' ("Uzun uyandırma kilidi: {0} ({1}) - {2}" -f $Matches[2], $Matches[1], (Fmt-Dur (Parse-Dur $Matches[3]))) }
        }
    }
    if ($rows.Count) { Add-Table $sec 'En uzun uyandırma kilitleri (son tam şarjdan beri)' @('UID', 'Kilit', 'Süre', 'Kez') ($rows | Select-Object -First 10) }
    if (-not ($script:Findings | Where-Object { $_.Section -eq $sec -and $_.Level -in @('Y', 'R') })) { Add-Finding $sec 'G' 'Aşırı alarm ya da uyandırma kilidi tutan uygulama yok' }
}

# ------------------------------------------------------------ B15: izin denetimi
$RemoteRx = 'anydesk|teamviewer|rustdesk|airdroid|splashtop|remotedesktop|quicksupport|ammyy|supremo|remotepc|zoho\.assist|getscreen|vnc|mobizen|apowermirror|scrcpy'
function Pkg-Of([string]$comp) { ($comp -split '/')[0].Trim() }
function Is-Sys([string]$p) { return $script:SysPkgs.ContainsKey($p) }

Invoke-Step 'B15' 'İzin denetimi (hassas izinler)' {
    $sec = 'İzinler'
    $rows = @()
    $acc = (Sh 'settings get secure enabled_accessibility_services' 30 'erisilebilirlik').Trim()
    if ($acc -and $acc -ne 'null') { foreach ($c in ($acc -split ':')) { if ($c.Trim()) { $p = Pkg-Of $c; $rows += , @('Erişilebilirlik (ekranı okur, dokunur)', $p, $(if (Is-Sys $p) { 'sistem' } else { 'KULLANICI' })) } } }
    $nl = (Sh 'settings get secure enabled_notification_listeners' 30 'bildirim_erisimi').Trim()
    if ($nl -and $nl -ne 'null') { foreach ($c in ($nl -split ':')) { if ($c.Trim()) { $p = Pkg-Of $c; $rows += , @('Bildirim erişimi (tüm bildirimleri okur)', $p, $(if (Is-Sys $p) { 'sistem' } else { 'KULLANICI' })) } } }
    $dp = Sh 'dumpsys device_policy' 60 'cihaz_yoneticisi'
    $inBlock = $false
    foreach ($l in (Lines $dp)) {
        if ($l -match '^\s*Enabled Device Admins \(User 0') { $inBlock = $true; continue }
        if ($inBlock) {
            if ($l -match '^    ([A-Za-z][\w\.]+)/[\w\.\$]+:\s*$') { $p = $Matches[1]; $rows += , @('Cihaz yöneticisi (silme/kilitleme yetkisi)', $p, $(if (Is-Sys $p) { 'sistem' } else { 'KULLANICI' })) }
            elseif ($l -match '^\s{0,2}\S') { $inBlock = $false }
        }
    }
    foreach ($op in @(@('SYSTEM_ALERT_WINDOW', 'Diğer uygulamaların üstünde göster'), @('GET_USAGE_STATS', 'Kullanım erişimi'), @('REQUEST_INSTALL_PACKAGES', 'Bilinmeyen uygulama yükleme'))) {
        $o = Sh "cmd appops query-op --user 0 $($op[0]) allow" 30 ("appops_" + $op[0])
        foreach ($l in (Lines $o)) {
            $p = $l.Trim()
            if ($p -match '^[A-Za-z][\w]*(\.[\w]+)+$' -and -not (Is-Sys $p)) { $rows += , @($op[1], $p, 'KULLANICI') }
        }
    }
    if ($rows.Count) { Add-Table $sec 'Hassas izni olan uygulamalar (sistem uygulamaları erişilebilirlik/bildirim/yönetici için gösterilir)' @('İzin', 'Uygulama', 'Tür') $rows }
    $user = Norm-Rows ($rows | Where-Object { $_[2] -eq 'KULLANICI' })
    $remote = @($script:UserPkgs.Keys | Where-Object { $_ -match $RemoteRx })
    foreach ($p in $remote) {
        $perms = @($user | Where-Object { $_[1] -eq $p } | ForEach-Object { $_[0] })
        if ($perms.Count) { Add-Finding $sec 'Y' "Uzaktan kontrol uygulaması güçlü izinlere sahip: $p" ("İzinler: " + ($perms -join ', ') + '. Kullanmıyorsanız kaldırın; ID''nizi kimseyle paylaşmayın.') }
        else { Add-Finding $sec 'I' "Uzaktan kontrol uygulaması kurulu: $p" }
    }
    $accUser = Norm-Rows ($user | Where-Object { $_[0] -like 'Erişilebilirlik*' -and $_[1] -notmatch $RemoteRx })
    foreach ($r in $accUser) { Add-Finding $sec 'Y' "Erişilebilirlik izni olan üçüncü parti uygulama: $($r[1])" 'Bu izin ekranı okuyup dokunabilir; tanımıyorsanız kapatın.' }
    $adm = Norm-Rows ($user | Where-Object { $_[0] -like 'Cihaz yöneticisi*' })
    foreach ($r in $adm) { Add-Finding $sec 'Y' "Cihaz yöneticisi olan üçüncü parti uygulama: $($r[1])" }
    if (-not ($script:Findings | Where-Object { $_.Section -eq $sec -and $_.Level -in @('Y', 'R') })) { Add-Finding $sec 'G' 'Şüpheli hassas izin yok' }
}

# ------------------------------------------------------------ B16: bilinmeyen kaynaklar
Invoke-Step 'B16' 'Uygulama kaynakları (mağaza dışı kurulumlar)' {
    $sec = 'Uygulama kaynakları'
    $o = Sh 'pm list packages -3 -i' 60 'kurulum_kaynaklari'
    $trusted = @('com.android.vending', 'com.sec.android.app.samsungapps', 'com.google.android.feedback', 'com.samsung.android.app.galaxyfinder', 'com.sec.android.preloadinstaller', 'com.samsung.android.scloud')
    $rows = @()
    foreach ($l in (Lines $o)) {
        if ($l -match '^package:(\S+)\s+installer=(\S+)') {
            $p = $Matches[1]; $inst = $Matches[2]
            if ($inst -notin $trusted) {
                $why = switch -regex ($inst) { '^null$' { 'adb / bilinmiyor' } 'packageinstaller' { 'APK dosyasından' } default { $inst } }
                $rows += , @($p, $why)
            }
        }
    }
    if ($rows.Count) {
        Add-Table $sec 'Play Store / Galaxy Store dışından kurulanlar' @('Uygulama', 'Kaynak') $rows
        Add-Finding $sec 'I' ("Mağaza dışından kurulan {0} uygulama var" -f $rows.Count) 'Tanıdıklarınız (ör. Pil Log) normaldir; tanımadığınız varsa kaldırın.'
    } else { Add-Finding $sec 'G' 'Tüm kullanıcı uygulamaları mağazadan kurulmuş' }
    $rows = Norm-Rows $rows
    $sus = Norm-Rows ($rows | Where-Object { $_[0] -match $RemoteRx -or $_[0] -match 'autoclick|clicker|hack|mod|crack|cheat' })
    foreach ($r in $sus) { Add-Finding $sec 'Y' "Mağaza dışı ve dikkat gerektiren uygulama: $($r[0])" }
}

# ------------------------------------------------------------ B17: optimizasyon durumu
Invoke-Step 'B17' 'Uygulama optimizasyon durumu (dexopt)' -FullOnly {
    $sec = 'Optimizasyon'
    $o = Sh 'dumpsys package dexopt' 180 'dexopt'
    $cur = $null; $res = @{}
    foreach ($l in (Lines $o)) {
        if ($l -match '^\s*\[([A-Za-z][\w\.]+)\]\s*$') { $cur = $Matches[1]; continue }
        if ($cur -and -not $res.ContainsKey($cur) -and $l -match '\[status=([^\]]+)\]') { $res[$cur] = $Matches[1] }
    }
    if ($res.Count -eq 0) { throw 'dexopt çıktısı ayrıştırılamadı' }
    $poor = @($res.GetEnumerator() | Where-Object { $script:UserPkgs.ContainsKey($_.Key) -and $_.Value -match '^(verify|quicken|run-from-apk|extract|error|unknown)' })
    $rows = $poor | Sort-Object Key | ForEach-Object { , @($_.Key, $_.Value) }
    if ($rows) { Add-Table $sec 'Derlenmemiş kullanıcı uygulamaları (ilk açılışlar daha yavaş)' @('Uygulama', 'Durum') $rows }
    $sum = $res.GetEnumerator() | Where-Object { $script:UserPkgs.ContainsKey($_.Key) } | Group-Object Value | Sort-Object Count -Descending | ForEach-Object { , @($_.Name, $_.Count) }
    if ($sum) { Add-Table $sec 'Kullanıcı uygulamaları derleme durumu özeti' @('Durum', 'Uygulama sayısı') $sum }
    if ($poor.Count -gt 15) { Add-Finding $sec 'Y' ("{0} kullanıcı uygulaması derlenmemiş" -f $poor.Count) 'Depolama dolu olunca Android gece optimizasyonunu atlar; yer açınca kendiliğinden düzelir.' }
    else { Add-Finding $sec 'G' ("Derlenmemiş kullanıcı uygulaması: {0}" -f $poor.Count) 'speed-profile = normal, iyi durum.' }
}

# ------------------------------------------------------------ B18: devre dışı / kaldırılmış paketler
Invoke-Step 'B18' 'Devre dışı ve kullanıcı için kaldırılmış paketler' {
    $sec = 'Paket durumu'
    $dis = @(); foreach ($l in (Lines (Sh 'pm list packages -d' 60 'paketler_devredisi'))) { if ($l -match '^package:(\S+)') { $dis += $Matches[1] } }
    $all = @{}; foreach ($l in (Lines (Sh 'pm list packages' 60 'paketler_kurulu'))) { if ($l -match '^package:(\S+)') { $all[$Matches[1]] = $true } }
    $rem = @(); foreach ($l in (Lines (Sh 'pm list packages -u' 60 'paketler_tum'))) { if ($l -match '^package:(\S+)' -and -not $all.ContainsKey($Matches[1])) { $rem += $Matches[1] } }
    $rows = @(); foreach ($p in $dis) { $rows += , @($p, 'devre dışı') }; foreach ($p in $rem) { $rows += , @($p, 'bu kullanıcı için kaldırılmış (verisi duruyor olabilir)') }
    if ($rows.Count) { Add-Table $sec 'Paketler' @('Paket', 'Durum') $rows }
    $crit = @($dis + $rem | Where-Object { $_ -match '^(com\.android\.(phone|systemui|settings|providers\.(media|telephony|contacts))|com\.google\.android\.gms|com\.samsung\.android\.(bluetooth|wearable)|com\.android\.bluetooth)$' })
    foreach ($p in $crit) { Add-Finding $sec 'R' "Kritik sistem paketi devre dışı/kaldırılmış: $p" }
    Add-Finding $sec 'I' ("Devre dışı: {0}, kullanıcı için kaldırılmış: {1}" -f $dis.Count, $rem.Count)
}

# ------------------------------------------------------------ A3: bitiş pil / sıcaklık
$BatEnd = Read-Battery
$tEnd = 0.0; if ($BatEnd['temperature']) { $tEnd = [double]$BatEnd['temperature'] / 10 }
$lvlEnd = [int]$BatEnd['level']

# ------------------------------------------------------------ F31/F32: rapor üretimi
$lvlName = @{ 'R' = 'SORUN'; 'Y' = 'DİKKAT'; 'G' = 'SAĞLAM'; 'I' = 'BİLGİ' }
$lvlIcon = @{ 'R' = '🔴'; 'Y' = '🟡'; 'G' = '🟢'; 'I' = 'ℹ️' }
$lvlRank = @{ 'R' = 0; 'Y' = 1; 'I' = 2; 'G' = 3 }
$sectionOrder = @('Sistem bütünlüğü', 'Depolama', 'Pil', 'Bellek', 'Kararlılık', 'Arka plan', 'İzinler', 'Uygulama kaynakları', 'Optimizasyon', 'Paket durumu')
$sections = @($sectionOrder | Where-Object { $s = $_; ($script:Findings | Where-Object { $_.Section -eq $s }) -or ($script:Tables | Where-Object { $_.Section -eq $s }) })

function Worst([string]$s) {
    $f = @($script:Findings | Where-Object { $_.Section -eq $s -and $_.Level -ne 'I' })
    if (-not $f) { return 'I' }
    return ($f | Sort-Object { $lvlRank[$_.Level] } | Select-Object -First 1).Level
}

$devLine = "{0} | Android {1} | {2} | yama {3}" -f $Device['Model'], $Device['Android'], $Device['Derleme'], $Device['Güvenlik yaması']
$cntR = @($script:Findings | Where-Object Level -eq 'R').Count
$cntY = @($script:Findings | Where-Object Level -eq 'Y').Count
$cntG = @($script:Findings | Where-Object Level -eq 'G').Count

# --- TXT
$sb = New-Object Text.StringBuilder
[void]$sb.AppendLine('ANDROID TEŞHİS RAPORU')
[void]$sb.AppendLine(('Tarih: {0}   Mod: {1}   Cihaz: {2}' -f $PhoneNow.ToString('yyyy-MM-dd HH:mm'), $modeName, $serial))
[void]$sb.AppendLine($devLine)
[void]$sb.AppendLine(('Pil başlangıç %{0} {1:N1}°C  ->  bitiş %{2} {3:N1}°C' -f $lvlStart, $tStart, $lvlEnd, $tEnd))
[void]$sb.AppendLine('Bu araç telefonda hiçbir şeyi değiştirmedi.')
[void]$sb.AppendLine('')
[void]$sb.AppendLine(('===== ÖZET: {0} sorun, {1} dikkat, {2} sağlam =====' -f $cntR, $cntY, $cntG))
foreach ($s in $sections) { [void]$sb.AppendLine(('{0} {1,-22} {2}' -f $lvlIcon[(Worst $s)], $s, $lvlName[(Worst $s)])) }
[void]$sb.AppendLine('')
[void]$sb.AppendLine('===== BULGULAR =====')
foreach ($f in ($script:Findings | Sort-Object { $lvlRank[$_.Level] }, Section)) {
    [void]$sb.AppendLine(('{0} [{1}] {2}' -f $lvlIcon[$f.Level], $f.Section, $f.Title))
    if ($f.Detail) { [void]$sb.AppendLine('     → ' + $f.Detail) }
}
[void]$sb.AppendLine('')
[void]$sb.AppendLine('===== ADIMLAR =====')
foreach ($st in $script:Steps) { [void]$sb.AppendLine(('{0,-5} {1,-50} {2,-8} {3,5} sn  {4}' -f $st.Id, $st.Name, $st.Status, $st.Sec, $st.Note)) }
foreach ($s in $sections) {
    foreach ($t in ($script:Tables | Where-Object Section -eq $s)) {
        [void]$sb.AppendLine('')
        [void]$sb.AppendLine("----- $s : $($t.Title) -----")
        [void]$sb.AppendLine(($t.Headers -join ' | '))
        foreach ($r in $t.Rows) { [void]$sb.AppendLine((@($r) -join ' | ')) }
    }
}
[void]$sb.AppendLine('')
[void]$sb.AppendLine('Ham çıktılar: ham\ klasöründe.')
$txtPath = Join-Path $OutDir 'rapor.txt'
[IO.File]::WriteAllText($txtPath, $sb.ToString(), (New-Object Text.UTF8Encoding $true))

# --- HTML
function H([string]$s) { [System.Net.WebUtility]::HtmlEncode($s) }
$cls = @{ 'R' = 'r'; 'Y' = 'y'; 'G' = 'g'; 'I' = 'i' }
$h = New-Object Text.StringBuilder
[void]$h.Append(@'
<!doctype html><html lang="tr"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Teşhis Raporu</title><style>
:root{--bg:#f6f7f9;--card:#fff;--fg:#1c1f24;--mut:#5d6570;--line:#e2e5ea;--r:#d93025;--y:#c98a00;--g:#188038;--i:#5b6b7f;--rb:#fdecea;--yb:#fff6dd;--gb:#e6f4ea;--ib:#eef1f5}
@media (prefers-color-scheme:dark){:root{--bg:#121417;--card:#1b1e23;--fg:#e7e9ec;--mut:#9aa3ad;--line:#2c3138;--r:#ff6b5e;--y:#f2b84b;--g:#5cc27a;--i:#9aa9bb;--rb:#3a1d1b;--yb:#3a3018;--gb:#183222;--ib:#232830}}
*{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--fg);font:15px/1.5 -apple-system,Segoe UI,Roboto,sans-serif}
.w{max-width:980px;margin:0 auto;padding:16px}h1{font-size:22px;margin:4px 0}h2{font-size:18px;margin:28px 0 10px}h3{font-size:14px;margin:16px 0 6px;color:var(--mut)}
.mut{color:var(--mut);font-size:13px}.card{background:var(--card);border:1px solid var(--line);border-radius:10px;padding:14px;margin:10px 0}
.sum{display:grid;grid-template-columns:repeat(auto-fill,minmax(210px,1fr));gap:8px}.pill{display:flex;justify-content:space-between;align-items:center;padding:10px 12px;border-radius:8px;font-weight:600}
.pill.r{background:var(--rb);color:var(--r)}.pill.y{background:var(--yb);color:var(--y)}.pill.g{background:var(--gb);color:var(--g)}.pill.i{background:var(--ib);color:var(--i)}
.f{border-left:4px solid var(--i);padding:6px 10px;margin:6px 0;background:var(--card);border-radius:0 6px 6px 0}.f.r{border-color:var(--r)}.f.y{border-color:var(--y)}.f.g{border-color:var(--g)}
.f b{display:block}.f span{color:var(--mut);font-size:13px}.tw{overflow-x:auto}table{border-collapse:collapse;width:100%;font-size:13px}th,td{text-align:left;padding:6px 8px;border-bottom:1px solid var(--line);vertical-align:top;word-break:break-word}
th{color:var(--mut);font-weight:600}.st-TAMAM{color:var(--g)}.st-HATA{color:var(--r)}.st-ATLANDI{color:var(--mut)}.cnt{font-size:14px;margin:6px 0 0}
</style></head><body><div class="w">
'@)
[void]$h.Append('<h1>Android Teşhis Raporu</h1>')
[void]$h.Append('<div class="mut">' + (H ('{0} · {1} · {2}' -f $PhoneNow.ToString('yyyy-MM-dd HH:mm'), $modeName, $devLine)) + '</div>')
[void]$h.Append('<div class="mut">' + (H ('Pil %{0} {1:N1}°C → %{2} {3:N1}°C · Bu araç telefonda hiçbir şeyi değiştirmedi.' -f $lvlStart, $tStart, $lvlEnd, $tEnd)) + '</div>')
[void]$h.Append('<div class="cnt">' + (H ("🔴 $cntR sorun · 🟡 $cntY dikkat · 🟢 $cntG sağlam")) + '</div>')
[void]$h.Append('<h2>Özet</h2><div class="sum">')
foreach ($s in $sections) { $w = Worst $s; [void]$h.Append(('<a href="#s{0}" style="text-decoration:none"><div class="pill {1}"><span>{2}</span><span>{3}</span></div></a>' -f [array]::IndexOf($sections, $s), $cls[$w], (H $s), (H $lvlName[$w]))) }
[void]$h.Append('</div><h2>Öne çıkanlar</h2>')
$imp = @($script:Findings | Where-Object { $_.Level -in @('R', 'Y') } | Sort-Object { $lvlRank[$_.Level] })
if (-not $imp) { [void]$h.Append('<div class="f g"><b>Sorun ya da dikkat gerektiren bulgu yok.</b></div>') }
foreach ($f in $imp) { [void]$h.Append(('<div class="f {0}"><b>{1} {2}</b>{3}</div>' -f $cls[$f.Level], $lvlIcon[$f.Level], (H "[$($f.Section)] $($f.Title)"), $(if ($f.Detail) { '<span>' + (H $f.Detail) + '</span>' } else { '' }))) }
foreach ($s in $sections) {
    [void]$h.Append(('<h2 id="s{0}">{1} {2}</h2><div class="card">' -f [array]::IndexOf($sections, $s), $lvlIcon[(Worst $s)], (H $s)))
    foreach ($f in ($script:Findings | Where-Object Section -eq $s | Sort-Object { $lvlRank[$_.Level] })) {
        [void]$h.Append(('<div class="f {0}"><b>{1} {2}</b>{3}</div>' -f $cls[$f.Level], $lvlIcon[$f.Level], (H $f.Title), $(if ($f.Detail) { '<span>' + (H $f.Detail) + '</span>' } else { '' })))
    }
    foreach ($t in ($script:Tables | Where-Object Section -eq $s)) {
        [void]$h.Append('<h3>' + (H $t.Title) + '</h3><div class="tw"><table><tr>')
        foreach ($c in $t.Headers) { [void]$h.Append('<th>' + (H $c) + '</th>') }
        [void]$h.Append('</tr>')
        foreach ($r in $t.Rows) { [void]$h.Append('<tr>'); foreach ($c in @($r)) { [void]$h.Append('<td>' + (H ([string]$c)) + '</td>') }; [void]$h.Append('</tr>') }
        [void]$h.Append('</table></div>')
    }
    [void]$h.Append('</div>')
}
[void]$h.Append('<h2>Adımlar</h2><div class="card tw"><table><tr><th>Adım</th><th>Ad</th><th>Durum</th><th>Süre</th><th>Not</th></tr>')
foreach ($st in $script:Steps) { [void]$h.Append(('<tr><td>{0}</td><td>{1}</td><td class="st-{2}">{2}</td><td>{3} sn</td><td>{4}</td></tr>' -f (H $st.Id), (H $st.Name), $st.Status, $st.Sec, (H $st.Note))) }
[void]$h.Append('</table></div><p class="mut">Ham çıktılar rapor klasöründeki <b>ham</b> alt klasöründedir.</p></div></body></html>')
$htmlPath = Join-Path $OutDir 'rapor.html'
[IO.File]::WriteAllText($htmlPath, $h.ToString(), (New-Object Text.UTF8Encoding $false))

# ------------------------------------------------------------ bitiş
Say ''
Say ('Bitti: {0} sorun, {1} dikkat, {2} sağlam.' -f $cntR, $cntY, $cntG) 'Cyan'
foreach ($s in $sections) {
    $w = Worst $s
    $col = switch ($w) { 'R' { 'Red' } 'Y' { 'Yellow' } 'G' { 'Green' } default { 'Gray' } }
    Say ('  {0,-22} {1}' -f $s, $lvlName[$w]) $col
}
$failed = @($script:Steps | Where-Object Status -eq 'HATA')
if ($failed) { Say ("{0} adım hata verdi; ayrıntı raporda." -f $failed.Count) 'Yellow' }
Say ''
Say "Rapor klasörü: $OutDir" 'Cyan'
Say 'rapor.html (tarayıcıda açılır) ve rapor.txt dosyalarını Claude''a gönderin.' 'Cyan'
try { Start-Process $htmlPath } catch { }
