/*
 * Amadi additions to Arc Launcher (GPL-3.0-or-later).
 * Amadi start-up screens on the MediaTek room TVs (MT9255T and MT9255L; Airnet is an MT9255L too) and on Bluey (hi352t, below).
 * On the MediaTek ones:
 *  - the first still picture ("SMART TV"): /vendor/tvconfig/bootlogo.jpg, and boot0.jpg next to it,
 *    which boot.ini names as the logo; and the maker's sound with it (boot0.mp3, replaced by a
 *    silent one). The start-up program shows its own stored copy of these files and only reads
 *    them again when its "db_table" setting is 0, so that is set after a change, through the maker's
 *    own service, like the maker's menu does (assets/amadi_boot/env.jar, source in tools/amadi-env).
 *  - the animation after it: /product/media/bootanimation.zip, which Android looks for before
 *    the maker's own one in /system/media (that one is left as it is),
 *  - on Airnet, the "Cloud TV" video between the two: /vendor/stream/video.ts (an MP4 inside). The
 *    start-up waits for it to end, so it isn't removed but replaced by 4 silent seconds of the palm,
 *  - the TV opens our launcher after starting, not the last used HDMI or AV input: the maker's
 *    start-up app (com.vstv.fbhome) first opens the app named in "auto_start_activity".
 *
 * On Bluey (HiSilicon Hi3751):
 *  - the first still picture is a JPEG inside the "logo" partition: 8192 bytes of header, which hold
 *    its length at 0x78, then the picture. Ours is smaller than the maker's, so it is written over it
 *    (filled up with zeros to the same length) and the header is never touched. Any other layout is
 *    left alone. A picture cut off by a power cut is written again at the next start,
 *  - the animation: /atv/bootvideo/bootanimation.zip, where this firmware looks for it,
 *  - no start-up sound to silence, and it opens our launcher already.
 *  The maker's own files are not kept (Boss, Dec 29 2026).
 *
 * Done 15 seconds after every start, over the TV's own ADB, and tried again later if that fails.
 * The last result is shown in the hotel settings ("Start-up logo, animation and sound").
 * Files are written only if they aren't ours yet: first next to the old one, checked, saved to disk, then renamed over it. A power cut leaves either the old
 * or the new file, never half of one. Seen from the TV's next restart on.
 *
 * To undo on the MediaTek ones: delete /system/product/media/bootanimation.zip, put bootlogo-maker.jpg back as
 * bootlogo.jpg, boot0-maker.jpg as boot0.jpg and boot0-maker.mp3 as boot0.mp3, set db_table to 0,
 * and "settings put global auto_start_activity NULL".
 * Log tag: AmadiBootScreens.
 */
package com.omeda.arc;

import android.content.Context;
import android.content.SharedPreferences;
import android.os.Build;
import android.util.Log;

import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.io.RandomAccessFile;
import java.nio.channels.FileLock;
import java.text.SimpleDateFormat;
import java.util.Date;
import java.util.Locale;

import dadb.Dadb;

final class AmadiBootScreens {
    private static final String TAG = "AmadiBootScreens";
    /** Counted from the start of the launcher's service (at power-on, and after an update). */
    private static final long[] TRY_AFTER_MS = {15_000, 45_000, 2 * 60_000, 5 * 60_000, 15 * 60_000, 30 * 60_000};
    /** A TV on which writing fails is left alone after this many tries, until the pictures change or staff run it. */
    private static final int MAX_WRITES = 18;
    /** The connection can only wait this long for the "Allow debugging?" question on the TV. */
    private static final long ANSWER_MS = 20_000;
    /** All the work takes seconds: a connection still open after this long hangs, so it's cut and tried again. */
    private static final long WORK_MS = 90_000;

    private static final String ANIMATION = "amadi_boot/bootanimation.zip";
    private static final String LOGO = "amadi_boot/bootlogo.jpg";
    /** The same picture in a smaller file, to fit over the maker's one. */
    private static final String BLUEY_LOGO = "amadi_boot/bluey-logo.jpg";
    private static final String SOUND = "amadi_boot/bootsound.mp3";
    private static final String ENV = "amadi_boot/env.jar";
    private static final String VIDEO = "amadi_boot/airnet-video.mp4";
    private static final String TMP_VIDEO = "/data/local/tmp/amadi-boot-video";
    private static final String TMP_ANIMATION = "/data/local/tmp/amadi-boot-animation";
    private static final String TMP_SOUND = "/data/local/tmp/amadi-boot-sound";
    private static final String TMP_ENV = "/data/local/tmp/amadi-boot-env.jar";
    private static final String TMP_LOGO = "/data/local/tmp/amadi-boot-logo";

    private AmadiBootScreens() {}

    private static boolean bluey() {
        return "hi352t".equalsIgnoreCase(Build.MODEL);
    }

    static boolean supported(Context c) {
        if (bluey()) return true;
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
            if (!status(c).startsWith("ok")) report(c, "starts by itself in a few seconds");
            long waited = 0;
            for (long at : TRY_AFTER_MS) {
                try {
                    Thread.sleep(at - waited);
                } catch (InterruptedException e) {
                    return;
                }
                waited = at;
                if (apply(c, false).startsWith("ok")) return;
            }
        }, "amadi-boot-screens");
        t.setPriority(Thread.MIN_PRIORITY);
        t.start();
    }

    /** What happened last, in words for the hotel settings; "" if this TV is another type. */
    static String status(Context c) {
        if (!supported(c)) return "";
        try (InputStream in = new FileInputStream(statusFile(c))) {
            byte[] buf = new byte[2000];
            int n = in.read(buf);
            if (n > 0) return new String(buf, 0, n, "UTF-8");
        } catch (Throwable ignored) {}
        return "Not done yet";
    }

    private static File statusFile(Context c) {
        return new File(c.getNoBackupFilesDir(), "amadi_boot_screens.txt");
    }

    /** The service and the settings page run in different processes, so the result is kept in a file. */
    private static void report(Context c, String text) {
        Log.i(TAG, text);
        String at = new SimpleDateFormat("d MMM HH:mm", Locale.US).format(new Date());
        try (OutputStream out = new FileOutputStream(statusFile(c))) {
            out.write((text + "  (" + at + ")").getBytes("UTF-8"));
        } catch (Throwable t) {
            Log.w(TAG, "status not saved", t);
        }
    }

    /** Blocking. Starts with "ok" when everything is in place. byStaff: also after too many failed tries. */
    static synchronized String apply(Context context, boolean byStaff) {
        final Context c = context.getApplicationContext();
        if (!supported(c)) return "not an MT9255T, MT9255L or Bluey, left alone";
        String r;
        // The launcher and its service never do this at the same time.
        try (RandomAccessFile f = new RandomAccessFile(new File(c.getNoBackupFilesDir(), "amadi_boot_screens.lock"), "rw");
             FileLock ignored = f.getChannel().lock()) {
            if (!status(c).startsWith("ok")) report(c, "working on it");
            r = work(c, byStaff);
        } catch (Throwable t) {
            Log.w(TAG, "failed", t);
            r = "failed: " + t;
        }
        report(c, r);
        return r;
    }

    /**
     * Its own connection, not the shared one of AmadiSelfAdb.shell: a command of another part that
     * hangs can't hold this up. Null if the TV doesn't answer in time (it then waits for someone to
     * accept "Allow debugging?").
     */
    private static Dadb connect(Context c) throws Exception {
        final Dadb d = AmadiSelfAdb.connect(c);
        final Throwable[] error = new Throwable[1];
        final boolean[] answered = new boolean[1];
        Thread t = new Thread(() -> {
            try {
                answered[0] = d.shell("echo hello").getAllOutput().contains("hello");
            } catch (Throwable e) {
                error[0] = e;
            }
        }, "amadi-boot-adb");
        t.setDaemon(true);
        t.start();
        t.join(ANSWER_MS);
        if (error[0] != null) throw new Exception("the TV's ADB can't be reached: " + error[0].getMessage(), error[0]);
        return answered[0] ? d : null;
    }

    private static String work(Context c, boolean byStaff) throws Exception {
        File animation = null, logo = null, sound = null, env = null, video = null;
        Dadb d = connect(c);
        if (d == null) return "failed: the TV hasn't allowed the launcher to use ADB (\"Allow debugging?\" on the TV)";
        final Dadb open = d;
        final Thread cut = new Thread(() -> {
            try {
                Thread.sleep(WORK_MS);
                Log.w(TAG, "no answer, closing the connection");
                open.close();
            } catch (Throwable ignored) {}
        }, "amadi-boot-cut");
        cut.setDaemon(true);
        cut.start();
        try {
            animation = unpack(c, ANIMATION);
            if (bluey()) {
                logo = unpack(c, BLUEY_LOGO);
                return workBluey(c, d, animation, logo, byStaff);
            }
            logo = unpack(c, LOGO);
            sound = unpack(c, SOUND);
            env = unpack(c, ENV);
            video = unpack(c, VIDEO);
            String videoSha = AmadiUpdater.sha256(video);
            String animationSha = AmadiUpdater.sha256(animation), logoSha = AmadiUpdater.sha256(logo), soundSha = AmadiUpdater.sha256(sound);
            SharedPreferences p = c.getSharedPreferences("amadi_boot_screens", Context.MODE_PRIVATE);
            String pkg = c.getPackageName();

            String state = d.shell(checkScript(pkg)).getAllOutput();
            if (!state.contains("root=0")) return "failed: no root on this TV, pictures left alone. " + oneLine(state);
            boolean needAnimation = !state.contains("animation=" + animationSha);
            boolean needLogo = !logoInPlace(state, logoSha), needSound = !soundInPlace(state, soundSha);
            // What the start-up program was last told to read again.
            String told = logoSha + soundSha;
            boolean needTell = needLogo || needSound || !told.equals(p.getString("told", ""));
            boolean needVideo = !videoInPlace(state, videoSha);
            if (!needAnimation && !needTell && !needVideo) return result(state, pkg, animationSha, logoSha, soundSha, videoSha, true, "nothing to change");

            String version = animationSha + logoSha + soundSha + videoSha;
            int writes = version.equals(p.getString("version", "")) && !byStaff ? p.getInt("writes", 0) : 0;
            if (writes >= MAX_WRITES) return "failed: gave up after " + writes + " tries. " + oneLine(state);
            p.edit().putString("version", version).putInt("writes", writes + 1).commit();

            StringBuilder out = new StringBuilder();
            if (needAnimation) {
                d.push(animation, TMP_ANIMATION, 0644, System.currentTimeMillis());
                out.append(d.shell(animationScript(animationSha)).getAllOutput());
            }
            if (needLogo) {
                d.push(logo, TMP_LOGO, 0644, System.currentTimeMillis());
                out.append(d.shell(logoScript(logoSha)).getAllOutput());
            }
            if (needSound) {
                d.push(sound, TMP_SOUND, 0644, System.currentTimeMillis());
                out.append(d.shell(soundScript(soundSha)).getAllOutput());
            }
            if (needVideo) {
                d.push(video, TMP_VIDEO, 0644, System.currentTimeMillis());
                out.append(d.shell(videoScript(videoSha)).getAllOutput());
            }
            if (needTell) out.append(d.shell(saveScript()).getAllOutput());
            state = d.shell(checkScript(pkg)).getAllOutput();
            // Only once the files are in place: it reads them at the next start.
            if (needTell && logoInPlace(state, logoSha) && soundInPlace(state, soundSha)) {
                d.push(env, TMP_ENV, 0644, System.currentTimeMillis());
                String answer = d.shell(tellScript()).getAllOutput();
                out.append(answer);
                if (answer.contains("db_table=0")) {
                    p.edit().putString("told", told).commit();
                    needTell = false;
                }
            }
            d.shell("rm -f " + TMP_ANIMATION + " " + TMP_LOGO + " " + TMP_SOUND + " " + TMP_ENV + " " + TMP_VIDEO);
            return result(state, pkg, animationSha, logoSha, soundSha, videoSha, !needTell, oneLine(out.toString()));
        } finally {
            cut.interrupt();
            if (animation != null) animation.delete();
            if (logo != null) logo.delete();
            if (sound != null) sound.delete();
            if (env != null) env.delete();
            if (video != null) video.delete();
            try { d.close(); } catch (Throwable ignored) {}
        }
    }

    private static String workBluey(Context c, Dadb d, File animation, File logo, boolean byStaff) throws Exception {
        String animationSha = AmadiUpdater.sha256(animation), logoSha = AmadiUpdater.sha256(logo);
        long size = logo.length();
        SharedPreferences p = c.getSharedPreferences("amadi_boot_screens", Context.MODE_PRIVATE);

        String state = d.shell(blueyCheckScript(size)).getAllOutput();
        if (!state.contains("root=0")) return "failed: no root on this TV, pictures left alone. " + oneLine(state);
        boolean needAnimation = !state.contains("animation=" + animationSha), needLogo = !state.contains("logo=" + logoSha);
        if (!needAnimation && !needLogo) return blueyResult(state, animationSha, logoSha, "nothing to change");

        String version = animationSha + logoSha;
        int writes = version.equals(p.getString("version", "")) && !byStaff ? p.getInt("writes", 0) : 0;
        if (writes >= MAX_WRITES) return "failed: gave up after " + writes + " tries. " + oneLine(state);
        p.edit().putString("version", version).putInt("writes", writes + 1).commit();

        StringBuilder out = new StringBuilder();
        if (needAnimation) {
            d.push(animation, TMP_ANIMATION, 0644, System.currentTimeMillis());
            out.append(d.shell(blueyAnimationScript(animationSha)).getAllOutput());
        }
        if (needLogo) {
            d.push(logo, TMP_LOGO, 0644, System.currentTimeMillis());
            out.append(d.shell(blueyLogoScript(logoSha, size)).getAllOutput());
        }
        state = d.shell(blueyCheckScript(size)).getAllOutput();
        d.shell("rm -f " + TMP_ANIMATION + " " + TMP_LOGO + " " + TMP_LOGO + ".full");
        return blueyResult(state, animationSha, logoSha, oneLine(out.toString()));
    }

    private static String blueyResult(String state, String animationSha, String logoSha, String did) {
        boolean a = state.contains("animation=" + animationSha), l = state.contains("logo=" + logoSha);
        return (a && l ? "ok" : "failed") + ": logo " + (l ? "yes" : "NO") + ", animation " + (a ? "yes" : "NO") + ". " + did;
    }

    /** Only what was read back from the TV counts. */
    private static String result(String state, String pkg, String animationSha, String logoSha, String soundSha, String videoSha, boolean told, String did) {
        boolean a = state.contains("animation=" + animationSha), l = logoInPlace(state, logoSha), f = state.contains("first=" + pkg);
        boolean s = soundInPlace(state, soundSha), v = videoInPlace(state, videoSha);
        return (a && l && f && s && v && told ? "ok" : "failed") + ": logo " + (l ? "yes" : "NO") + ", animation " + (a ? "yes" : "NO")
                + ", silent " + (s ? "yes" : "NO") + (v ? "" : ", video NO") + ", passed on to the start-up program " + (told ? "yes" : "NO") + ", opens our launcher " + (f ? "yes" : "NO") + ". " + did;
    }

    private static boolean logoInPlace(String state, String sha) {
        return state.contains("logo=" + sha) && state.contains("logo0=" + sha);
    }

    /** Followed by nothing: this TV has no such file. */
    private static boolean soundInPlace(String state, String sha) {
        return state.contains("sound=" + sha) || state.contains("sound=none");
    }

    /** "none": this TV has no start-up video, or doesn't play it. */
    private static boolean videoInPlace(String state, String sha) {
        return state.contains("video=" + sha) || state.contains("video=none");
    }

    private static String oneLine(String s) {
        return s.replaceAll("\\s+", " ").trim();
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

    /** On Airnet (CloudWalker MT9255L) the maker's "su" is called "xu". */
    private static final String ROOT = "command -v su >/dev/null 2>&1 || su() { xu \"$@\"; }\n";

    private static final String HELPERS = ROOT + "sum_of() { su 0 sha256sum \"$1\" 2>/dev/null | cut -d' ' -f1; }\n"
            // su runs programs only: "test" is part of the shell on these TVs, "ls" is a program.
            + "there() { su 0 ls \"$1\" >/dev/null 2>&1; }\n";

    /** Sets the app the TV opens first, and prints what is on the TV now. */
    static String checkScript(String pkg) {
        return HELPERS
                + "[ \"$(settings get global auto_start_activity)\" = " + pkg + " ]"
                + " || settings put global auto_start_activity " + pkg + "\n"
                + "echo \"first=$(settings get global auto_start_activity)\"\n"
                + "echo \"root=$(su 0 id -u 2>/dev/null)\"\n"
                + "echo \"animation=$(sum_of /system/product/media/bootanimation.zip)\"\n"
                + "echo \"logo=$(sum_of /vendor/tvconfig/bootlogo.jpg)\"\n"
                + "echo \"logo0=$(sum_of /vendor/tvconfig/boot0.jpg)\"\n"
                + "if [ \"$(getprop ro.product.manufacturer)\" = 'CloudWalker Tech' ] && grep -q bootvideo.enable=1 /proc/cmdline && there /vendor/stream/video.ts; then\n"
                + "  echo \"video=$(sum_of /vendor/stream/video.ts)\"\n"
                + "else echo video=none; fi\n"
                + "there /vendor/tvconfig/boot0.mp3 && echo \"sound=$(sum_of /vendor/tvconfig/boot0.mp3)\" || echo sound=none\n";
    }

    /** The system partition is opened for writing only for the few seconds this takes. */
    static String animationScript(String sha) {
        return HELPERS
                + "D=/system/product/media; N=$D/bootanimation.new; S=u:object_r:system_file:s0\n"
                + "put() {\n"
                + "  [ \"$(sum_of " + TMP_ANIMATION + ")\" = " + sha + " ] || { echo 'animation: copy is damaged'; return; }\n"
                + "  su 0 mkdir -p $D && su 0 cp " + TMP_ANIMATION + " $N && su 0 chmod 755 $D && su 0 chmod 644 $N"
                + " && su 0 chcon $S $D && su 0 chcon $S $N && sync"
                + " && [ \"$(sum_of $N)\" = " + sha + " ] && su 0 mv -f $N $D/bootanimation.zip"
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

    // ------------------------------------------------------------------ on a Bluey

    private static final String BLUEY_HELPERS = HELPERS
            + "P=/dev/block/by-name/logo; D=/atv/bootvideo\n"
            // The first $1 bytes of the picture in the partition.
            + "logo_sum() { su 0 dd if=$P bs=8192 skip=1 count=64 2>/dev/null | head -c $1 | sha256sum | cut -d' ' -f1; }\n"
            // $2 words of 4 bytes, from word $1.
            + "hex() { su 0 dd if=$P bs=4 skip=$1 count=$2 2>/dev/null | xxd -p | tr -d '\\n'; }\n";

    static String blueyCheckScript(long size) {
        return BLUEY_HELPERS
                + "echo \"root=$(su 0 id -u 2>/dev/null)\"\n"
                + "echo \"animation=$(sum_of $D/bootanimation.zip)\"\n"
                + "echo \"logo=$(logo_sum " + size + ")\"\n";
    }

    static String blueyAnimationScript(String sha) {
        return BLUEY_HELPERS
                + "N=$D/bootanimation.new\n"
                + "if [ \"$(sum_of " + TMP_ANIMATION + ")\" != " + sha + " ]; then echo 'animation: copy is damaged'\n"
                + "else\n"
                + "  su 0 cp " + TMP_ANIMATION + " $N && su 0 chmod 644 $N && su 0 chcon u:object_r:atv_file:s0 $N && sync"
                + " && [ \"$(sum_of $N)\" = " + sha + " ] && su 0 mv -f $N $D/bootanimation.zip"
                + " && echo 'animation: written' || echo 'animation: write failed'\n"
                + "  su 0 rm -f $N\n"
                + "fi\n"
                + "sync\n";
    }

    /** Writes only over the maker's picture, and only if the partition looks exactly as expected. */
    static String blueyLogoScript(String sha, long size) {
        return BLUEY_HELPERS
                + "L=" + TMP_LOGO + "; S=" + size + "\n"
                + "H=$(hex 2 3); K=$(hex 30 1); J=$(hex 2048 1)\n"
                + "LEN=$(printf %d 0x$(echo $K | sed 's/\\(..\\)\\(..\\)\\(..\\)\\(..\\)/\\4\\3\\2\\1/'))\n"
                + "if [ \"$(sum_of $L)\" != " + sha + " ]; then echo 'logo: copy is damaged'\n"
                // LOGO_TABLE, and the start of a JPEG.
                + "elif [ \"$H\" != 4c4f474f5f5441424c450000 ] || [ \"$J\" != ffd8ffe0 ] || [ \"$LEN\" -lt $S ] || [ \"$LEN\" -gt 500000 ]; then\n"
                + "  echo \"logo: another layout, left alone ($H $K $J)\"\n"
                + "else\n"
                + "  { cat $L; head -c $((LEN-S)) /dev/zero; } > $L.full\n"
                + "  [ \"$(ls -l $L.full | awk '{print $5}')\" = $LEN ] && su 0 dd if=$L.full of=$P bs=8192 seek=1 2>/dev/null\n"
                + "  sync\n"
                + "  [ \"$(logo_sum $S)\" = " + sha + " ] && echo 'logo: written' || echo 'logo: write failed'\n"
                + "fi\n";
    }

    // ------------------------------------------------------------------ on the MediaTek ones

    /** /vendor is opened for writing only for the few seconds this takes. */
    static String videoScript(String sha) {
        return HELPERS
                + "V=/vendor/stream/video.ts; N=/vendor/stream/amadi.new; S=u:object_r:vendor_file:s0\n"
                + "if [ \"$(sum_of " + TMP_VIDEO + ")\" != " + sha + " ]; then echo 'video: copy is damaged'\n"
                // "ftyp": the maker's file is an MP4, like ours.
                + "elif [ \"$(su 0 dd if=$V bs=1 skip=4 count=4 2>/dev/null)\" != ftyp ]; then echo 'video: another format, left alone'\n"
                + "elif su 0 mount -o rw,remount /vendor; then\n"
                + "  su 0 cp " + TMP_VIDEO + " $N && su 0 chmod 644 $N && su 0 chcon $S $N && sync"
                + " && [ \"$(sum_of $N)\" = " + sha + " ] && su 0 mv -f $N $V && echo 'video: written' || echo 'video: write failed'\n"
                + "  su 0 rm -f $N\n"
                + "  sync\n"
                + "  su 0 mount -o ro,remount /vendor || echo '(vendor not read-only again until the next restart)'\n"
                + "else echo 'video: vendor stays read-only'; fi\n";
    }

    static String logoScript(String sha) {
        return putScript(TMP_LOGO, sha)
                + "put bootlogo.jpg 666 bootlogo-maker.jpg\n"
                + "put boot0.jpg 644 boot0-maker.jpg\n"
                + "sync\n";
    }

    static String soundScript(String sha) {
        return putScript(TMP_SOUND, sha)
                + "put boot0.mp3 644 boot0-maker.mp3\n"
                + "sync\n";
    }

    /** This partition also holds the panel settings: only the start-up pictures and sound are touched. */
    private static String putScript(String from, String sha) {
        return HELPERS
                + "D=/vendor/tvconfig; N=$D/amadi.new; S=u:object_r:tv_config_file:s0\n"
                // $1 = file, $2 = its rights, $3 = where the maker's file is kept (once), to be able to go back.
                + "put() {\n"
                + "  F=$D/$1; O=$D/$3\n"
                + "  there $F || { echo \"$1: not on this TV\"; return; }\n"
                + "  [ \"$(sum_of $F)\" = " + sha + " ] && return\n"
                + "  [ \"$(sum_of " + from + ")\" = " + sha + " ] || { echo \"$1: copy is damaged\"; return; }\n"
                + "  there $O || { su 0 cp $F $O && su 0 chmod 644 $O && su 0 chcon $S $O; }\n"
                + "  su 0 cp " + from + " $N && su 0 chmod $2 $N && su 0 chcon $S $N && sync"
                + " && [ \"$(sum_of $N)\" = " + sha + " ] && su 0 mv -f $N $F"
                + " && echo \"$1: written\" || echo \"$1: write failed\"\n"
                + "  su 0 rm -f $N\n"
                + "}\n";
    }

    /** The maker's classes for this are in its own start-up app. */
    static String tellScript() {
        return ROOT + "A=$(pm path com.vstv.fbhome | head -n 1); A=${A#package:}\n"
                + "su 0 env CLASSPATH=" + TMP_ENV + ":$A timeout 40 app_process /system/bin in.amadi.Env set db_table 0 2>&1 | tail -n 2\n"
                + "sync\n";
    }

    /**
     * The first picture and sound are read before Android runs, straight from the disk: what is only
     * in the partition's journal isn't seen until the start after next. Read-only for a moment makes
     * Android finish the journal. If the partition is in use this does nothing, and it's one start later.
     */
    static String saveScript() {
        return ROOT + "P=/vendor/tvconfig\n"
                + "sync\n"
                + "if su 0 mount -o ro,remount $P; then\n"
                + "  su 0 mount -o rw,remount $P || { sleep 1; su 0 mount -o rw,remount $P; } || echo '(tvconfig read-only until the next restart)'\n"
                + "  echo 'saved to disk'\n"
                + "else\n"
                + "  echo 'seen after a second restart'\n"
                + "fi\n";
    }
}
