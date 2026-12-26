/*
 * Amadi additions to Arc Launcher (GPL-3.0-or-later).
 * Keeps the TV healthy by itself while it is on:
 *  - a launcher update that failed is tried again, first after a minute, then less and less often,
 *  - if the TV maker's own home screen is showing, ours comes back,
 *  - when storage runs low, leftover downloads and other apps' temporary files are deleted.
 * (Missing apps are put back by the launcher's home screen: see amadi_home.dart.)
 *
 * Does nothing while the screen is off or the TV is shutting down, so it can't slow a power-off.
 */
package com.omeda.arc;

import android.content.BroadcastReceiver;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.pm.PackageManager;
import android.content.pm.ResolveInfo;
import android.os.Handler;
import android.os.HandlerThread;
import android.os.PowerManager;
import android.os.SystemClock;
import android.util.Log;

import java.io.File;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

final class AmadiHealth {
    private static final String TAG = "AmadiHealth";
    private static final long MINUTE = 60_000;

    /** The home screen is checked this long after power-on, then every HOME_EVERY_MS. */
    private static final long[] HOME_AFTER_POWER_ON_MS = {20_000, MINUTE, 2 * MINUTE};
    private static final long HOME_EVERY_MS = 5 * MINUTE;
    private static final long SPACE_EVERY_MS = 15 * MINUTE;

    /** Waits between tries of a failed update. The last one repeats. */
    private static final long[] RETRY_MS =
            {MINUTE, 2 * MINUTE, 5 * MINUTE, 15 * MINUTE, 30 * MINUTE, 60 * MINUTE, 120 * MINUTE, 360 * MINUTE};

    /** Below this, clean up. Promos need 300 MB to stay free, an update 80 MB. */
    private static final long LOW_SPACE = 300L * 1024 * 1024;
    /** Other apps' temporary files are deleted at most this often: they need them again. */
    private static final long TRIM_EVERY_MS = 6 * 60 * MINUTE;

    private final Context c;
    private final HandlerThread thread = new HandlerThread("amadi-health");
    private Handler h;
    private volatile boolean shuttingDown = false;
    private int tries = 0;
    private static long trimmedAt = -TRIM_EVERY_MS;

    AmadiHealth(Context c) {
        this.c = c.getApplicationContext();
    }

    private final Runnable homeOnce = this::checkHome;
    private final Runnable home = new Runnable() {
        @Override public void run() {
            checkHome();
            h.postDelayed(this, HOME_EVERY_MS);
        }
    };
    private final Runnable space = new Runnable() {
        @Override public void run() {
            guarded(() -> freeSpace(c));
            h.postDelayed(this, SPACE_EVERY_MS);
        }
    };
    private final Runnable retry = new Runnable() {
        @Override public void run() {
            guarded(() -> {
                if (!AmadiUpdater.unfinished) {
                    tries = 0;
                    return;
                }
                tries++;
                String r = AmadiUpdater.check(c, true);
                Log.i(TAG, "update, try " + tries + " again: " + r);
                // No internet, or the TV's clock isn't set yet: costs nothing, so keep trying often.
                if (r.startsWith("Check failed")) tries = Math.min(tries, 3);
            });
            h.postDelayed(this, RETRY_MS[Math.min(tries, RETRY_MS.length - 1)]);
        }
    };

    private final BroadcastReceiver events = new BroadcastReceiver() {
        @Override public void onReceive(Context ctx, Intent i) {
            if (Intent.ACTION_SHUTDOWN.equals(i.getAction())) {
                shuttingDown = true;
            } else {
                shuttingDown = false; // powered on again
                schedule();
            }
        }
    };

    void start() {
        thread.start();
        h = new Handler(thread.getLooper());
        IntentFilter f = new IntentFilter(Intent.ACTION_SCREEN_ON);
        f.addAction(Intent.ACTION_SHUTDOWN);
        c.registerReceiver(events, f);
        schedule();
    }

    /** Starts over, counted from now (= power-on). */
    private void schedule() {
        h.removeCallbacksAndMessages(null);
        h.post(() -> tries = 0);
        for (long ms : HOME_AFTER_POWER_ON_MS) h.postDelayed(homeOnce, ms);
        h.postDelayed(home, HOME_EVERY_MS);
        h.postDelayed(space, 3 * MINUTE);
        h.postDelayed(retry, 2 * MINUTE); // the first check for an update is 45 s after power-on
    }

    void stop() {
        try { c.unregisterReceiver(events); } catch (Throwable ignored) {}
        thread.quit();
    }

    private void checkHome() {
        guarded(() -> backToOurHome(c));
    }

    private void guarded(Runnable r) {
        PowerManager pm = (PowerManager) c.getSystemService(Context.POWER_SERVICE);
        if (shuttingDown || (pm != null && !pm.isInteractive())) return;
        try {
            r.run();
        } catch (Throwable t) {
            Log.w(TAG, "check failed", t);
        }
    }

    // ------------------------------------------------------------------ home screen

    private static final Pattern FRONT = Pattern.compile("ResumedActivity[:=] ?ActivityRecord\\{\\S+ u\\d+ ([^\\s/}]+/[^\\s}]+)");

    /** The screen in front, out of "dumpsys activity activities"; null if it can't be told. */
    static ComponentName front(String dump) {
        if (dump == null) return null;
        Matcher m = FRONT.matcher(dump);
        return m.find() ? ComponentName.unflattenFromString(m.group(1)) : null;
    }

    private static ComponentName front(Context c) {
        return front(AmadiSelfAdb.shell(c, "dumpsys activity activities | grep ResumedActivity"));
    }

    /** Another app's home screen. Only that exact screen: not the maker's settings or inputs. */
    private static boolean isOtherHome(Context c, ComponentName front) {
        if (front == null || front.getPackageName().equals(c.getPackageName())) return false;
        if (front.getPackageName().equals("com.cvte.tv.launcher")) return true;
        // Android's own stand-in while the TV starts up.
        if (front.getClassName().endsWith("FallbackHome")) return false;
        Intent home = new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME);
        for (ResolveInfo r : c.getPackageManager().queryIntentActivities(home, PackageManager.MATCH_ALL)) {
            if (front.getPackageName().equals(r.activityInfo.packageName)
                    && (front.getClassName().equals(r.activityInfo.name)
                    || front.getClassName().equals(r.activityInfo.targetActivity))) return true;
        }
        return false;
    }

    /** If the TV maker's home screen is showing, opens ours. Anything else is left alone. Blocking. */
    static void backToOurHome(Context c) {
        ComponentName front = front(c);
        if (!isOtherHome(c, front)) return;
        // Through ADB: newer Android doesn't let an app in the background open a screen.
        AmadiSelfAdb.shell(c, "am start -n " + c.getPackageName() + "/" + MainActivity.class.getName());
        Log.i(TAG, "home screen was " + front.flattenToShortString() + ", opened ours");
    }

    // ------------------------------------------------------------------ storage

    /** Deletes what isn't needed when little space is left. Blocking. */
    static synchronized void freeSpace(Context c) {
        File data = c.getFilesDir();
        long before = data.getUsableSpace();
        if (before >= LOW_SPACE) return;
        // Leftovers of installs that were cut off, and old logs: a day old, so nothing in use.
        AmadiSelfAdb.shell(c, "find /data/local/tmp -maxdepth 1 -type f \\( -name 'amadi*.apk' -o -name 'amadi-net-*' \\)"
                + " -mtime +0 -exec rm -f {} \\;");
        // Other apps' temporary files (not sign-ins or settings), and only while our own home
        // screen is in front, so nothing a guest is watching is touched.
        long now = SystemClock.elapsedRealtime();
        if (now - trimmedAt >= TRIM_EVERY_MS && data.getUsableSpace() < LOW_SPACE) {
            ComponentName front = front(c);
            if (front != null && front.getPackageName().equals(c.getPackageName())) {
                trimmedAt = now;
                AmadiSelfAdb.shell(c, "pm trim-caches " + LOW_SPACE);
            }
        }
        Log.i(TAG, "low space: " + (before >> 20) + " MB free, now " + (data.getUsableSpace() >> 20) + " MB");
    }
}
