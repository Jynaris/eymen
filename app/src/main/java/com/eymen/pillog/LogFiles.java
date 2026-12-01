package com.eymen.pillog;

import android.content.ContentResolver;
import android.content.Context;
import android.database.Cursor;
import android.net.Uri;
import android.os.Build;
import android.os.Environment;
import android.provider.MediaStore;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;

/** Arayüz için: güncel log dosyalarının bilgisi ve son kısmını okuma. */
final class LogFiles {
    private LogFiles() {}

    static final class Info {
        Uri uri;          // Android 10+ (MediaStore)
        File file;        // Android 9 ve altı
        long size;
        long modified;    // ms
        boolean exists() { return uri != null || file != null; }
    }

    static Info info(Context ctx, String name) {
        Info i = new Info();
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            ContentResolver cr = ctx.getContentResolver();
            String[] proj = {MediaStore.MediaColumns._ID, MediaStore.MediaColumns.SIZE, MediaStore.MediaColumns.DATE_MODIFIED};
            String sel = MediaStore.MediaColumns.DISPLAY_NAME + "=? AND " + MediaStore.MediaColumns.RELATIVE_PATH + "=?";
            String[] args = {name, Environment.DIRECTORY_DOWNLOADS + "/" + LogWriter.FOLDER + "/"};
            try (Cursor c = cr.query(MediaStore.Downloads.EXTERNAL_CONTENT_URI, proj, sel, args, null)) {
                if (c != null && c.moveToFirst()) {
                    i.uri = Uri.withAppendedPath(MediaStore.Downloads.EXTERNAL_CONTENT_URI, String.valueOf(c.getLong(0)));
                    i.size = c.getLong(1);
                    i.modified = c.getLong(2) * 1000L;
                }
            } catch (Exception ignored) {
            }
        } else {
            File f = new File(new File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS),
                    LogWriter.FOLDER), name);
            if (f.isFile()) {
                i.file = f;
                i.size = f.length();
                i.modified = f.lastModified();
            }
        }
        return i;
    }

    /** Dosyanın son {@code maxBytes} baytını, ilk yarım satır atılmış olarak döndürür. */
    static String tail(Context ctx, Info i, int maxBytes) throws Exception {
        if (!i.exists()) return "";
        try (InputStream in = i.uri != null ? ctx.getContentResolver().openInputStream(i.uri) : new FileInputStream(i.file)) {
            if (in == null) return "";
            long skip = Math.max(0, i.size - maxBytes);
            long skipped = 0;
            while (skipped < skip) {
                long n = in.skip(skip - skipped);
                if (n <= 0) break;
                skipped += n;
            }
            ByteArrayOutputStream bos = new ByteArrayOutputStream(maxBytes);
            byte[] buf = new byte[8192];
            int n;
            while ((n = in.read(buf)) > 0) bos.write(buf, 0, n);
            String s = new String(bos.toByteArray(), StandardCharsets.UTF_8);
            if (skipped > 0) {
                int nl = s.indexOf('\n');
                if (nl >= 0) s = s.substring(nl + 1);
            }
            return s;
        }
    }
}
