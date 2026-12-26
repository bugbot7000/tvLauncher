/*
 * Amadi additions to Arc Launcher (GPL-3.0-or-later).
 * Amadi start-up screens on the MediaTek room TVs (MT9255T and MT9255L), and only on those:
 *  - the first still picture ("SMART TV"): /vendor/tvconfig/bootlogo.jpg,
 *  - the animation after it: /product/media/bootanimation.zip, which Android looks for before
 *    the maker's own one in /system/media (that one is left as it is),
 *  - the TV opens our launcher after starting, not the last used HDMI or AV input: the maker's
 *    start-up app (com.vstv.fbhome) first opens the app named in "auto_start_activity".
 *
 * Checked once after every start. Files are written only if they aren't ours yet: first next to
 * the old one, checked, saved to disk, then renamed over it. A power cut leaves either the old
 * or the new file, never half of one. Seen from the TV's next restart on.
 *
 * To undo: delete /system/product/media/bootanimation.zip, put bootlogo-maker.jpg back as
 * bootlogo.jpg, and "settings put global auto_start_activity NULL".
 * Log tag: AmadiBootScreens.
 */
package com.omeda.arc;

import android.content.Context;
import android.content.SharedPreferences;
import android.os.Build;
import android.os.PowerManager;
import android.util.Log;

import java.io.File;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.io.OutputStream;

final class AmadiBootScreens {
    private static final String TAG = "AmadiBootScreens";
    /** After the busy first minute of a start, and after the check for a launcher update. */
    private static final long[] TRY_AFTER_MS = {90_000, 10 * 60_000, 30 * 60_000};
    /** A TV on which writing fails is left alone after this many tries, until the pictures change. */
    private static final int MAX_WRITES = 5;

    private static final String ANIMATION = "amadi_boot/bootanimation.zip";
    private static final String LOGO = "amadi_boot/bootlogo.jpg";
    private static final String TMP_ANIMATION = "/data/local/tmp/amadi-boot-animation";
    private static final String TMP_LOGO = "/data/local/tmp/amadi-boot-logo";

    private AmadiBootScreens() {}

    static boolean supported(Context c) {
        if (!"mt9255t".equalsIgnoreCase(Build.MODEL) && !"mt9255l".equalsIgnoreCase(Build.MODEL)) return false;
        try {
            c.getPackageManager().getPackageInfo("com.vstv.fbhome", 0);
            return true;
        } catch (Throwable t) {
            return false;
        }
    }

    static void start(Context context) {
        final Context c = context.getApplicationContext();
        if (!supported(c)) return;
        Thread t = new Thread(() -> {
            long waited = 0;
            for (long at : TRY_AFTER_MS) {
                try {
                    Thread.sleep(at - waited);
                } catch (InterruptedException e) {
                    return;
                }
                waited = at;
                PowerManager pm = (PowerManager) c.getSystemService(Context.POWER_SERVICE);
                if (pm != null && !pm.isInteractive()) continue;
                if (apply(c).startsWith("ok")) return;
            }
        }, "amadi-boot-screens");
        t.setPriority(Thread.MIN_PRIORITY);
        t.start();
    }

    /** Blocking. Starts with "ok" when everything is in place. */
    static synchronized String apply(Context c) {
        String r;
        try {
            r = supported(c) ? work(c) : "not an MT9255T or MT9255L, left alone";
        } catch (Throwable t) {
            Log.w(TAG, "failed", t);
            r = "failed: " + t;
        }
        Log.i(TAG, r);
        return r;
    }

    private static String work(Context c) throws Exception {
        File animation = null, logo = null;
        try {
            animation = unpack(c, ANIMATION);
            logo = unpack(c, LOGO);
            String animationSha = AmadiUpdater.sha256(animation), logoSha = AmadiUpdater.sha256(logo);

            String state = AmadiSelfAdb.shell(c, checkScript(c.getPackageName()));
            if (state == null) return "no ADB: " + AmadiSelfAdb.lastError();
            if (!state.contains("root=0")) return "no root here, files left alone. " + state.trim();
            boolean needAnimation = !state.contains("animation=" + animationSha);
            boolean needLogo = !state.contains("logo=" + logoSha);
            if (!needAnimation && !needLogo) return "ok, all in place";

            SharedPreferences p = c.getSharedPreferences("amadi_boot_screens", Context.MODE_PRIVATE);
            String version = animationSha + logoSha;
            int writes = version.equals(p.getString("version", "")) ? p.getInt("writes", 0) : 0;
            if (writes >= MAX_WRITES) return "gave up after " + writes + " tries. " + state.trim();
            p.edit().putString("version", version).putInt("writes", writes + 1).commit();

            StringBuilder out = new StringBuilder();
            if (needAnimation) {
                String e = AmadiSelfAdb.push(c, animation, TMP_ANIMATION);
                out.append(e != null ? "animation not copied: " + e : AmadiSelfAdb.shell(c, animationScript(animationSha)));
            }
            if (needLogo) {
                String e = AmadiSelfAdb.push(c, logo, TMP_LOGO);
                out.append(' ').append(e != null ? "logo not copied: " + e : AmadiSelfAdb.shell(c, logoScript(logoSha)));
            }
            AmadiSelfAdb.shell(c, "rm -f " + TMP_ANIMATION + " " + TMP_LOGO);
            state = AmadiSelfAdb.shell(c, checkScript(c.getPackageName()));
            boolean ok = state != null && state.contains("animation=" + animationSha) && state.contains("logo=" + logoSha);
            return (ok ? "ok, written: " : "failed: ") + out.toString().replaceAll("\\s+", " ").trim();
        } finally {
            if (animation != null) animation.delete();
            if (logo != null) logo.delete();
        }
    }

    private static File unpack(Context c, String asset) throws Exception {
        File f = File.createTempFile("amadi-boot", null, c.getCacheDir());
        try (InputStream in = c.getAssets().open(asset); OutputStream out = new FileOutputStream(f)) {
            byte[] buf = new byte[65536];
            int n;
            while ((n = in.read(buf)) > 0) out.write(buf, 0, n);
        }
        return f;
    }

    // ------------------------------------------------------------------ on the TV

    private static final String HASH = "hash() { su 0 sha256sum \"$1\" 2>/dev/null | cut -d' ' -f1; }\n";

    /** Sets the app the TV opens first, and prints what is on the TV now. */
    static String checkScript(String pkg) {
        return HASH
                + "[ \"$(settings get global auto_start_activity)\" = " + pkg + " ]"
                + " || settings put global auto_start_activity " + pkg + "\n"
                + "echo \"root=$(su 0 id -u 2>/dev/null)\"\n"
                + "echo \"animation=$(hash /system/product/media/bootanimation.zip)\"\n"
                + "echo \"logo=$(hash /vendor/tvconfig/bootlogo.jpg)\"\n";
    }

    /** The system partition is opened for writing only for the few seconds this takes. */
    static String animationScript(String sha) {
        return HASH
                + "D=/system/product/media; N=$D/bootanimation.new; S=u:object_r:system_file:s0\n"
                + "put() {\n"
                + "  [ \"$(hash " + TMP_ANIMATION + ")\" = " + sha + " ] || { echo 'animation: copy is damaged'; return; }\n"
                + "  su 0 mkdir -p $D && su 0 cp " + TMP_ANIMATION + " $N && su 0 chmod 755 $D && su 0 chmod 644 $N"
                + " && su 0 chcon $S $D && su 0 chcon $S $N && sync"
                + " && [ \"$(hash $N)\" = " + sha + " ] && su 0 mv -f $N $D/bootanimation.zip"
                + " && echo 'animation: written' || echo 'animation: write failed'\n"
                + "  su 0 rm -f $N\n"
                + "}\n"
                + "if su 0 mount -o rw,remount /; then\n"
                + "  put\n"
                + "else\n"
                + "  echo 'animation: system stays read-only'\n"
                + "fi\n"
                + "sync\n"
                + "su 0 mount -o ro,remount / || echo '(system not read-only again until the next restart)'\n";
    }

    /** This partition also holds the panel settings: only the one picture is touched. */
    static String logoScript(String sha) {
        return HASH
                + "D=/vendor/tvconfig; N=$D/bootlogo.new; O=$D/bootlogo-maker.jpg; S=u:object_r:tv_config_file:s0\n"
                + "put() {\n"
                + "  su 0 test -f $D/bootlogo.jpg || { echo 'logo: not kept here on this TV'; return; }\n"
                + "  [ \"$(hash " + TMP_LOGO + ")\" = " + sha + " ] || { echo 'logo: copy is damaged'; return; }\n"
                // The maker's picture is kept once, to be able to go back.
                + "  su 0 test -f $O || { su 0 cp $D/bootlogo.jpg $O && su 0 chmod 644 $O && su 0 chcon $S $O; }\n"
                + "  su 0 cp " + TMP_LOGO + " $N && su 0 chmod 666 $N && su 0 chcon $S $N && sync"
                + " && [ \"$(hash $N)\" = " + sha + " ] && su 0 mv -f $N $D/bootlogo.jpg"
                + " && echo 'logo: written' || echo 'logo: write failed'\n"
                + "  su 0 rm -f $N\n"
                + "}\n"
                + "put\n"
                + "sync\n";
    }
}
