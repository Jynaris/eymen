package com.eymen.pillog;

import android.Manifest;
import android.app.Activity;
import android.app.job.JobScheduler;
import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.pm.PackageManager;
import android.content.res.Configuration;
import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.net.Uri;
import android.os.BatteryManager;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.PowerManager;
import android.provider.Settings;
import android.text.format.Formatter;
import android.view.Gravity;
import android.view.MotionEvent;
import android.view.View;
import android.view.ViewGroup;
import android.view.WindowInsets;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.HorizontalScrollView;
import android.widget.ScrollView;
import android.widget.TextView;
import android.widget.Toast;

import java.text.SimpleDateFormat;
import java.util.ArrayList;
import java.util.Date;
import java.util.List;
import java.util.Locale;

/**
 * Durum ekranı: kaydın çalışıp çalışmadığı, canlı pil bilgisi, yalnızca eksik izinler ve
 * güncel log dosyalarının son kısmı (birkaç saniyede bir yenilenir).
 * Kayıt bu ekrandan bağımsız olarak arka planda saatte bir alınır.
 */
public class MainActivity extends Activity {
    private static final long TICK_MS = 3000;
    private static final int TAIL_BYTES = 48 * 1024;
    private static final String PREFS_UI = "ui";

    // Renkler (açık / koyu temaya göre onCreate'te seçilir)
    private int cBg, cCard, cText, cMuted, cAccent, cOk, cWarn, cBad, cLogBg, cChipOff;

    private final Handler handler = new Handler(Looper.getMainLooper());
    private final Runnable ticker = new Runnable() {
        @Override public void run() {
            refreshStatus();
            refreshBattery();
            refreshLog(false);
            handler.postDelayed(this, TICK_MS);
        }
    };

    private float dp;
    private TextView statusPill, statusLine, statusSub;
    private TextView battBig, battSub;
    private LinearLayout permBody;
    private TextView filesText;
    private Button runNow, openFile;
    private TextView logText, logMeta, tabMain, tabBt;
    private ScrollView logScroll;
    private ScrollView page;
    private boolean showBt;
    private String shownName;
    private long shownSize = -1, shownModified = -1;
    private volatile boolean collecting;

    // ---------- yaşam döngüsü ----------

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        boolean night = (getResources().getConfiguration().uiMode & Configuration.UI_MODE_NIGHT_MASK)
                == Configuration.UI_MODE_NIGHT_YES;
        setTheme(night ? android.R.style.Theme_DeviceDefault_NoActionBar
                : android.R.style.Theme_DeviceDefault_Light_NoActionBar);
        super.onCreate(savedInstanceState);
        pickColors(night);
        dp = getResources().getDisplayMetrics().density;
        showBt = getSharedPreferences(PREFS_UI, MODE_PRIVATE).getBoolean("showBt", false);

        if (Build.VERSION.SDK_INT >= 21) {
            getWindow().setStatusBarColor(cBg);
            getWindow().setNavigationBarColor(cBg);
            if (!night && Build.VERSION.SDK_INT >= 26) {
                getWindow().getDecorView().setSystemUiVisibility(
                        View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR | View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR);
            }
        }
        setContentView(buildUi());

        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q
                && checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE) != PackageManager.PERMISSION_GRANTED) {
            requestPermissions(new String[]{Manifest.permission.WRITE_EXTERNAL_STORAGE}, 1);
        }
        List<String> req = new ArrayList<>();
        if (!BluetoothReader.hasConnectPermission(this)) req.add("android.permission.BLUETOOTH_CONNECT");
        if (Build.VERSION.SDK_INT >= 33 && checkSelfPermission("android.permission.POST_NOTIFICATIONS") != PackageManager.PERMISSION_GRANTED) {
            req.add("android.permission.POST_NOTIFICATIONS");
        }
        if (!req.isEmpty() && savedInstanceState == null) requestPermissions(req.toArray(new String[0]), 2);
        DailyReceiver.schedule(this);
        try {
            Scheduler.schedule(this);
        } catch (Exception e) {
            Toast.makeText(this, "Zamanlama hatası: " + e, Toast.LENGTH_LONG).show();
        }
    }

    @Override
    protected void onResume() {
        super.onResume();
        refreshPermissions();
        refreshLog(true);
        handler.removeCallbacks(ticker);
        handler.post(ticker);
    }

    @Override
    protected void onPause() {
        super.onPause();
        handler.removeCallbacks(ticker);
    }

    @Override
    public void onRequestPermissionsResult(int requestCode, String[] permissions, int[] results) {
        super.onRequestPermissionsResult(requestCode, permissions, results);
        if (requestCode == 3) {
            for (int i = 0; i < permissions.length; i++) {
                if (results.length > i && results[i] != PackageManager.PERMISSION_GRANTED
                        && !shouldShowRequestPermissionRationale(permissions[i])) {
                    // Kalıcı olarak reddedilmiş: uygulama ayarlarından açılmalı
                    openAppDetails();
                    break;
                }
            }
        }
        refreshPermissions();
    }

    // ---------- arayüz kurulumu ----------

    private void pickColors(boolean night) {
        if (night) {
            cBg = 0xFF111315; cCard = 0xFF1C1F23; cText = 0xFFE8EAED; cMuted = 0xFF9AA0A6;
            cAccent = 0xFF8AB4F8; cOk = 0xFF6DD58C; cWarn = 0xFFF6BE5C; cBad = 0xFFF28B82;
            cLogBg = 0xFF0B0C0E; cChipOff = 0xFF2A2E33;
        } else {
            cBg = 0xFFF3F4F6; cCard = 0xFFFFFFFF; cText = 0xFF1B1D21; cMuted = 0xFF5F6670;
            cAccent = 0xFF1A5FD6; cOk = 0xFF167A3E; cWarn = 0xFF9A5B00; cBad = 0xFFB3261E;
            cLogBg = 0xFFF7F8FA; cChipOff = 0xFFE6E8EB;
        }
    }

    private View buildUi() {
        int pad = px(16);
        LinearLayout root = new LinearLayout(this);
        root.setOrientation(LinearLayout.VERTICAL);
        root.setPadding(pad, pad, pad, pad);

        TextView title = text("Pil Log", 26, cText, true);
        root.addView(title);
        String ver = "";
        try { ver = getPackageManager().getPackageInfo(getPackageName(), 0).versionName; } catch (Exception ignored) { }
        TextView subtitle = text("Sürüm " + ver + " · kayıt arka planda saatte bir alınır", 13, cMuted, false);
        subtitle.setPadding(0, px(2), 0, px(12));
        root.addView(subtitle);

        // Durum
        LinearLayout status = card(root);
        LinearLayout row = new LinearLayout(this);
        row.setGravity(Gravity.CENTER_VERTICAL);
        statusPill = text("", 13, cOk, true);
        statusPill.setPadding(px(10), px(4), px(10), px(4));
        row.addView(statusPill);
        status.addView(row);
        statusLine = text("", 16, cText, true);
        statusLine.setPadding(0, px(10), 0, 0);
        status.addView(statusLine);
        statusSub = text("", 13, cMuted, false);
        statusSub.setPadding(0, px(4), 0, 0);
        status.addView(statusSub);

        // Canlı pil
        LinearLayout batt = card(root);
        batt.addView(sectionTitle("Pil (canlı)"));
        battBig = text("", 32, cText, true);
        batt.addView(battBig);
        battSub = text("", 13, cMuted, false);
        battSub.setLineSpacing(0, 1.2f);
        batt.addView(battSub);

        // İzinler
        LinearLayout perms = card(root);
        perms.addView(sectionTitle("İzinler"));
        permBody = new LinearLayout(this);
        permBody.setOrientation(LinearLayout.VERTICAL);
        perms.addView(permBody);

        // Dosyalar
        LinearLayout files = card(root);
        files.addView(sectionTitle("Bugünkü kayıt dosyaları"));
        filesText = text("", 13, cMuted, false);
        filesText.setLineSpacing(0, 1.25f);
        filesText.setTextIsSelectable(true);
        files.addView(filesText);
        LinearLayout btnRow = new LinearLayout(this);
        btnRow.setPadding(0, px(10), 0, 0);
        runNow = button("Şimdi kayıt al", true);
        runNow.setOnClickListener(v -> collectNow());
        btnRow.addView(runNow, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1));
        View gap = new View(this);
        btnRow.addView(gap, new LinearLayout.LayoutParams(px(8), 1));
        openFile = button("Dosyayı aç", false);
        openFile.setOnClickListener(v -> openCurrentFile());
        btnRow.addView(openFile, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1));
        files.addView(btnRow);

        // Log görüntüleyici
        LinearLayout log = card(root);
        LinearLayout logHead = new LinearLayout(this);
        logHead.setGravity(Gravity.CENTER_VERTICAL);
        TextView lt = sectionTitle("Log");
        lt.setPadding(0, 0, 0, 0);
        logHead.addView(lt, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1));
        tabMain = chip("Pil log");
        tabBt = chip("BT log");
        tabMain.setOnClickListener(v -> switchTab(false));
        tabBt.setOnClickListener(v -> switchTab(true));
        logHead.addView(tabMain);
        View g2 = new View(this);
        logHead.addView(g2, new LinearLayout.LayoutParams(px(6), 1));
        logHead.addView(tabBt);
        log.addView(logHead);
        logMeta = text("", 12, cMuted, false);
        logMeta.setPadding(0, px(6), 0, px(8));
        log.addView(logMeta);

        logScroll = new ScrollView(this);
        logScroll.setBackground(rounded(cLogBg, 10));
        logScroll.setPadding(px(10), px(8), px(10), px(8));
        logText = text("", 11, cText, false);
        logText.setTypeface(Typeface.MONOSPACE);
        logText.setTextIsSelectable(true);
        // Uzun satırlar kırılmasın: yatay kaydırma (HorizontalScrollView genişliği sınırlamaz)
        HorizontalScrollView hScroll = new HorizontalScrollView(this);
        hScroll.setFillViewport(true);
        hScroll.setHorizontalScrollBarEnabled(true);
        hScroll.addView(logText, new ViewGroup.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT));
        logScroll.addView(hScroll);
        logText.setOnTouchListener((v, e) -> {
            // Log kutusundaki kaydırma, sayfa kaydırmasıyla çakışmasın (yalnızca dış sayfayı durdur)
            if (page != null && (e.getAction() == MotionEvent.ACTION_DOWN || e.getAction() == MotionEvent.ACTION_MOVE)) {
                page.requestDisallowInterceptTouchEvent(true);
            }
            return false;
        });
        int h = (int) (getResources().getDisplayMetrics().heightPixels * 0.6f);
        log.addView(logScroll, new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, h));
        updateTabs();

        page = new ScrollView(this);
        page.setBackgroundColor(cBg);
        page.setFillViewport(true);
        page.setClipToPadding(true);
        page.addView(root);
        // Android 15+ uçtan uca çizim: boşluk kaydırılan içeriğe değil sayfanın kendisine verilir,
        // böylece kaydırınca içerik durum çubuğunun arkasında görünmez (kırpılır).
        page.setOnApplyWindowInsetsListener((v, insets) -> {
            int top, bottom;
            if (Build.VERSION.SDK_INT >= 30) {
                android.graphics.Insets in = insets.getInsets(WindowInsets.Type.systemBars() | WindowInsets.Type.displayCutout());
                top = in.top; bottom = in.bottom;
            } else {
                top = insets.getSystemWindowInsetTop(); bottom = insets.getSystemWindowInsetBottom();
            }
            v.setPadding(0, top, 0, bottom);
            return insets;
        });
        return page;
    }

    // ---------- yenileme ----------

    private void refreshStatus() {
        long now = System.currentTimeMillis();
        long last = getSharedPreferences("state", MODE_PRIVATE).getLong("lastRun", 0);
        JobScheduler js = getSystemService(JobScheduler.class);
        boolean scheduled = js != null && js.getPendingJob(Scheduler.PERIODIC_JOB_ID) != null;
        SimpleDateFormat hm = new SimpleDateFormat("HH:mm", Locale.getDefault());

        String pill;
        int color;
        if (collecting) {
            pill = "Kayıt alınıyor…"; color = cAccent;
        } else if (!scheduled) {
            pill = "Zamanlanmamış"; color = cBad;
        } else if (last == 0) {
            pill = "İlk kayıt bekleniyor"; color = cWarn;
        } else if (now - last <= Scheduler.INTERVAL_MS + 20 * 60_000L) {
            pill = "Çalışıyor"; color = cOk;
        } else {
            pill = "Gecikmiş"; color = cWarn;
        }
        statusPill.setText(pill);
        statusPill.setTextColor(color);
        statusPill.setBackground(rounded(withAlpha(color, 0x26), 999));

        if (last > 0) {
            statusLine.setText("Son kayıt " + hm.format(new Date(last)) + " · " + ago(now - last));
            long next = last + Scheduler.INTERVAL_MS;
            String nextTxt = next > now ? "Sonraki kayıt ≈ " + hm.format(new Date(next))
                    : "Sonraki kayıt sistem uygun gördüğünde (telefon uykudaysa gecikebilir)";
            statusSub.setText(nextTxt);
        } else {
            statusLine.setText("Henüz kayıt alınmadı");
            statusSub.setText("İlk kayıt birkaç dakika içinde alınır. Beklemek istemezseniz \"Şimdi kayıt al\"a dokunun.");
        }
    }

    private void refreshBattery() {
        Intent b = registerReceiver(null, new IntentFilter(Intent.ACTION_BATTERY_CHANGED));
        if (b == null) return;
        int level = b.getIntExtra(BatteryManager.EXTRA_LEVEL, -1);
        int scale = b.getIntExtra(BatteryManager.EXTRA_SCALE, 100);
        int pct = level >= 0 && scale > 0 ? Math.round(level * 100f / scale) : -1;
        int st = b.getIntExtra(BatteryManager.EXTRA_STATUS, -1);
        int plug = b.getIntExtra(BatteryManager.EXTRA_PLUGGED, 0);
        float temp = b.getIntExtra(BatteryManager.EXTRA_TEMPERATURE, 0) / 10f;
        int mv = b.getIntExtra(BatteryManager.EXTRA_VOLTAGE, 0);

        String state;
        if (st == BatteryManager.BATTERY_STATUS_FULL) state = "dolu";
        else if (st == BatteryManager.BATTERY_STATUS_CHARGING) state = "şarj oluyor" + plugName(plug);
        else state = "şarjda değil";
        battBig.setText(pct >= 0 ? "%" + pct : "—");

        StringBuilder sb = new StringBuilder(state);
        BatteryManager bm = getSystemService(BatteryManager.class);
        if (bm != null) {
            long ua = bm.getLongProperty(BatteryManager.BATTERY_PROPERTY_CURRENT_NOW);
            if (ua != Long.MIN_VALUE && ua != 0) {
                // Samsung bazı modellerde mA, çoğu cihazda µA verir
                long ma = Math.abs(ua) > 20000 ? ua / 1000 : ua;
                sb.append(" · ").append(ma > 0 ? "+" : "").append(ma).append(" mA");
            }
        }
        sb.append("\n").append(String.format(Locale.getDefault(), "%.1f °C", temp))
                .append(" · ").append(String.format(Locale.getDefault(), "%.2f V", mv / 1000f));
        battSub.setText(sb);
    }

    private interface Action { void run(); }

    private void refreshPermissions() {
        permBody.removeAllViews();
        List<String> adb = new ArrayList<>();
        int missing = 0;

        if (!BatteryStatsReader.hasPermission(this)) adb.add("android.permission.DUMP");
        if (!UsageReader.hasAccess(this)) adb.add("android.permission.PACKAGE_USAGE_STATS");
        if (checkSelfPermission("android.permission.INTERACT_ACROSS_USERS") != PackageManager.PERMISSION_GRANTED) {
            adb.add("android.permission.INTERACT_ACROSS_USERS");
        }

        if (!UsageReader.hasAccess(this)) {
            missing++;
            permRow("Kullanım erişimi", "Hangi uygulamanın ne kadar ekranda kaldığı için.", "Ayarı aç", this::openUsageSettings);
        }
        if (!BluetoothReader.hasConnectPermission(this)) {
            missing++;
            permRow("Yakındaki cihazlar", "Bluetooth cihazları, bağlanma ve kopmalar için.", "İzin ver",
                    () -> requestPermissions(new String[]{"android.permission.BLUETOOTH_CONNECT"}, 3));
        }
        if (!DailyReceiver.canNotify(this)) {
            missing++;
            permRow("Bildirim", "Sabah 10:00'daki \"kayıt tamamlandı\" bildirimi için.", "İzin ver", () -> {
                if (Build.VERSION.SDK_INT >= 33
                        && checkSelfPermission("android.permission.POST_NOTIFICATIONS") != PackageManager.PERMISSION_GRANTED) {
                    requestPermissions(new String[]{"android.permission.POST_NOTIFICATIONS"}, 3);
                } else {
                    openNotificationSettings();
                }
            });
        }
        if (!DailyReceiver.exactAllowed(this)) {
            missing++;
            permRow("Tam zamanlı alarm", "Dosya tam 10:00'da değişsin diye. Yoksa birkaç dakika gecikebilir.", "Ayarı aç",
                    this::openExactAlarmSettings);
        }
        PowerManager pm = getSystemService(PowerManager.class);
        if (pm != null && !pm.isIgnoringBatteryOptimizations(getPackageName())) {
            missing++;
            permRow("Pil optimizasyonu muafiyeti", "Android kayıtları günde bire düşürmesin diye. Tüketimi artırmaz.", "Muaf tut",
                    this::openBatteryOptimization);
        }

        if (!adb.isEmpty()) {
            missing += adb.size();
            StringBuilder cmd = new StringBuilder();
            for (String p : adb) {
                if (cmd.length() > 0) cmd.append('\n');
                cmd.append("adb shell pm grant ").append(getPackageName()).append(' ').append(p);
            }
            LinearLayout box = new LinearLayout(this);
            box.setOrientation(LinearLayout.VERTICAL);
            box.setPadding(0, px(8), 0, px(4));
            box.addView(text("Bilgisayardan bir kez verilmesi gereken izinler", 15, cText, true));
            TextView c = text(cmd.toString(), 11, cText, false);
            c.setTypeface(Typeface.MONOSPACE);
            c.setTextIsSelectable(true);
            c.setBackground(rounded(cLogBg, 8));
            c.setPadding(px(10), px(8), px(10), px(8));
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
            lp.topMargin = px(6);
            box.addView(c, lp);
            Button copy = button("Komutları kopyala", false);
            final String all = cmd.toString();
            copy.setOnClickListener(v -> {
                ClipboardManager cm = getSystemService(ClipboardManager.class);
                if (cm != null) cm.setPrimaryClip(ClipData.newPlainText("adb", all));
                Toast.makeText(this, "Kopyalandı", Toast.LENGTH_SHORT).show();
            });
            LinearLayout.LayoutParams blp = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
            blp.topMargin = px(8);
            box.addView(copy, blp);
            permBody.addView(box);
        }

        if (missing == 0) {
            TextView ok = text("✓  Tüm izinler verilmiş", 15, cOk, true);
            permBody.addView(ok);
        }
    }

    private void permRow(String title, String why, String btn, Action action) {
        LinearLayout row = new LinearLayout(this);
        row.setGravity(Gravity.CENTER_VERTICAL);
        row.setPadding(0, px(8), 0, px(8));
        LinearLayout col = new LinearLayout(this);
        col.setOrientation(LinearLayout.VERTICAL);
        col.addView(text(title, 15, cText, true));
        TextView w = text(why, 13, cMuted, false);
        w.setPadding(0, px(2), px(8), 0);
        col.addView(w);
        row.addView(col, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1));
        Button b = button(btn, true);
        b.setOnClickListener(v -> action.run());
        row.addView(b);
        permBody.addView(row);
    }

    private void refreshLog(boolean force) {
        long now = System.currentTimeMillis();
        String mainName = LogWriter.fileNameFor(now);
        String btName = LogWriter.btFileNameFor(now);
        final String name = showBt ? btName : mainName;
        final boolean forceLoad = force || !name.equals(shownName);
        new Thread(() -> {
            LogFiles.Info mi = LogFiles.info(this, mainName);
            LogFiles.Info bi = LogFiles.info(this, btName);
            LogFiles.Info cur = showBt ? bi : mi;
            boolean changed = forceLoad || cur.size != shownSize || cur.modified != shownModified;
            String body = null;
            if (changed) {
                try {
                    body = cur.exists() ? LogFiles.tail(this, cur, TAIL_BYTES) : null;
                } catch (Exception e) {
                    body = "Dosya okunamadı: " + e.getMessage();
                }
            }
            final String fBody = body;
            runOnUiThread(() -> {
                if (isFinishing()) return;
                filesText.setText(fileLine(mainName, mi) + "\n" + fileLine(btName, bi)
                        + "\nKlasör: İndirilenler/" + LogWriter.FOLDER + "/");
                openFile.setEnabled(cur.uri != null);
                if (!changed) return;
                boolean atBottom = isAtBottom();
                shownName = name;
                shownSize = cur.size;
                shownModified = cur.modified;
                if (!cur.exists()) {
                    logText.setText("Bu dönemin dosyası henüz oluşmadı.");
                    logMeta.setText(name);
                } else {
                    logText.setText(fBody == null || fBody.isEmpty() ? "(boş)" : fBody);
                    String part = cur.size > TAIL_BYTES ? "son " + Formatter.formatShortFileSize(this, TAIL_BYTES) + " gösteriliyor · " : "";
                    logMeta.setText(name + " · " + part + "her " + (TICK_MS / 1000) + " sn'de yenilenir");
                }
                if (forceLoad || atBottom) logScroll.post(() -> logScroll.fullScroll(View.FOCUS_DOWN));
            });
        }, "pillog-ui").start();
    }

    private boolean isAtBottom() {
        View child = logScroll.getChildAt(0);
        if (child == null) return true;
        return logScroll.getScrollY() + logScroll.getHeight() >= child.getHeight() - px(24);
    }

    private String fileLine(String name, LogFiles.Info i) {
        if (!i.exists()) return name + " — henüz yok";
        SimpleDateFormat hm = new SimpleDateFormat("HH:mm", Locale.getDefault());
        return name + " — " + Formatter.formatShortFileSize(this, i.size) + ", son yazım " + hm.format(new Date(i.modified));
    }

    // ---------- eylemler ----------

    private void switchTab(boolean bt) {
        if (showBt == bt) return;
        showBt = bt;
        getSharedPreferences(PREFS_UI, MODE_PRIVATE).edit().putBoolean("showBt", bt).apply();
        updateTabs();
        refreshLog(true);
    }

    private void updateTabs() {
        styleChip(tabMain, !showBt);
        styleChip(tabBt, showBt);
    }

    private void collectNow() {
        if (collecting) return;
        collecting = true;
        runNow.setEnabled(false);
        runNow.setText("Kayıt alınıyor…");
        refreshStatus();
        final Context app = getApplicationContext();
        new Thread(() -> {
            String err = null;
            try {
                Collector.collectAndWrite(app);
            } catch (Throwable t) {
                err = String.valueOf(t);
                try {
                    LogWriter.append(app, "\n[HATA] " + android.util.Log.getStackTraceString(t) + "\n");
                } catch (Throwable ignored) {
                }
            }
            final String fErr = err;
            runOnUiThread(() -> {
                collecting = false;
                if (isFinishing()) return;
                runNow.setEnabled(true);
                runNow.setText("Şimdi kayıt al");
                Toast.makeText(this, fErr == null ? "Kayıt eklendi" : "Hata: " + fErr, Toast.LENGTH_LONG).show();
                refreshStatus();
                refreshLog(true);
            });
        }, "pillog-manual").start();
    }

    private void openCurrentFile() {
        LogFiles.Info i = LogFiles.info(this, showBt ? LogWriter.btFileNameFor(System.currentTimeMillis()) : LogWriter.todayFileName());
        if (i.uri == null) return;
        Intent v = new Intent(Intent.ACTION_VIEW).setDataAndType(i.uri, "text/plain")
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
        try {
            startActivity(Intent.createChooser(v, "Log dosyasını aç"));
        } catch (Exception e) {
            Toast.makeText(this, "Açacak uygulama bulunamadı", Toast.LENGTH_SHORT).show();
        }
    }

    private void openUsageSettings() {
        Intent i = new Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS);
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) i.setData(Uri.parse("package:" + getPackageName()));
        try {
            startActivity(i);
        } catch (Exception e) {
            startActivity(new Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS));
        }
    }

    private void openBatteryOptimization() {
        try {
            startActivity(new Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                    Uri.parse("package:" + getPackageName())));
        } catch (Exception e) {
            startActivity(new Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS));
        }
    }

    private void openExactAlarmSettings() {
        if (Build.VERSION.SDK_INT < 31) return;
        try {
            startActivity(new Intent(Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM, Uri.parse("package:" + getPackageName())));
        } catch (Exception e) {
            openAppDetails();
        }
    }

    private void openNotificationSettings() {
        try {
            startActivity(new Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                    .putExtra(Settings.EXTRA_APP_PACKAGE, getPackageName()));
        } catch (Exception e) {
            openAppDetails();
        }
    }

    private void openAppDetails() {
        try {
            startActivity(new Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:" + getPackageName())));
        } catch (Exception ignored) {
        }
    }

    // ---------- küçük yardımcılar ----------

    private int px(float v) { return Math.round(v * dp); }

    private static int withAlpha(int color, int alpha) {
        return (color & 0x00FFFFFF) | (alpha << 24);
    }

    private GradientDrawable rounded(int color, float radiusDp) {
        GradientDrawable g = new GradientDrawable();
        g.setColor(color);
        g.setCornerRadius(radiusDp * dp);
        return g;
    }

    private TextView text(String s, float sp, int color, boolean bold) {
        TextView t = new TextView(this);
        t.setText(s);
        t.setTextSize(sp);
        t.setTextColor(color);
        if (bold) t.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        return t;
    }

    private TextView sectionTitle(String s) {
        TextView t = text(s, 15, cText, true);
        t.setPadding(0, 0, 0, px(6));
        return t;
    }

    private LinearLayout card(LinearLayout parent) {
        LinearLayout c = new LinearLayout(this);
        c.setOrientation(LinearLayout.VERTICAL);
        c.setBackground(rounded(cCard, 16));
        c.setPadding(px(16), px(14), px(16), px(16));
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        lp.bottomMargin = px(12);
        parent.addView(c, lp);
        return c;
    }

    private Button button(String label, boolean primary) {
        Button b = new Button(this);
        b.setText(label);
        b.setAllCaps(false);
        b.setTextSize(14);
        b.setMinHeight(px(44));
        b.setMinimumHeight(px(44));
        b.setPadding(px(14), 0, px(14), 0);
        b.setStateListAnimator(null);
        b.setTextColor(primary ? Color.WHITE : cAccent);
        GradientDrawable bg = rounded(primary ? cAccent : withAlpha(cAccent, 0x1F), 12);
        b.setBackground(bg);
        if (primary && (cAccent & 0x00FFFFFF) > 0x808080) b.setTextColor(0xFF0B1A33); // koyu temada açık mavi üstüne koyu yazı
        return b;
    }

    private TextView chip(String label) {
        TextView t = text(label, 13, cText, true);
        t.setPadding(px(12), px(6), px(12), px(6));
        t.setClickable(true);
        return t;
    }

    private void styleChip(TextView t, boolean on) {
        t.setBackground(rounded(on ? cAccent : cChipOff, 999));
        int onText = (cAccent & 0x00FFFFFF) > 0x808080 ? 0xFF0B1A33 : Color.WHITE;
        t.setTextColor(on ? onText : cText);
    }

    private static String plugName(int p) {
        switch (p) {
            case BatteryManager.BATTERY_PLUGGED_AC: return " (adaptör)";
            case BatteryManager.BATTERY_PLUGGED_USB: return " (USB)";
            case BatteryManager.BATTERY_PLUGGED_WIRELESS: return " (kablosuz)";
            default: return "";
        }
    }

    private static String ago(long ms) {
        long min = ms / 60_000L;
        if (min < 1) return "az önce";
        if (min < 60) return min + " dk önce";
        long h = min / 60;
        return h + " sa " + (min % 60) + " dk önce";
    }
}
