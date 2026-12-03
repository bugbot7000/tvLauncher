/*
 * Amadi additions to Arc Launcher (GPL-3.0-or-later).
 * Checkout lock: from shortly after checkout time (11:05) until the unlock time (12:15),
 * streaming apps are closed if they run, when the room's guest has changed or the
 * launcher could not confirm the guest is staying.
 *
 * The launcher decides (it reads the guest sheet). As a backstop, an alarm a little after
 * 11:05 locks if the launcher has not decided by then (e.g. Android closed it, or no
 * internet). A later successful check by the launcher can lift a backstop/offline lock.
 *
 * The lock is kept in a small preferences file read by the Wi-Fi service process, which
 * stays alive while apps play, and checks every 2 seconds which app is in front.
 */
package com.omeda.arc;

import android.annotation.SuppressLint;
import android.app.AlarmManager;
import android.app.PendingIntent;
import android.app.usage.UsageEvents;
import android.app.usage.UsageStatsManager;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.os.Build;

import java.util.Calendar;
import java.util.HashMap;

public class AmadiCheckoutLock extends BroadcastReceiver {
    private static final String PREFS = "amadi_checkout_lock";
    static final String K_UNTIL = "locked_until";
    static final String K_DAY = "decided_day";
    static final String K_SOURCE = "source"; // launcher | offline | backstop | staff
    private static final int ALARM_ID = 1105;
    /** The backstop waits this long after the lock time for the launcher's own check. */
    private static final int BACKSTOP_DELAY_S = 90;

    @SuppressWarnings("deprecation")
    static SharedPreferences prefs(Context c) {
        return c.getSharedPreferences(PREFS, Context.MODE_PRIVATE | Context.MODE_MULTI_PROCESS);
    }

    @SuppressWarnings("deprecation")
    private static String flutterPref(Context c, String key, String def) {
        try {
            return c.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE | Context.MODE_MULTI_PROCESS)
                    .getString("flutter." + key, def);
        } catch (Throwable t) {
            return def;
        }
    }

    @SuppressWarnings("deprecation")
    private static boolean enabled(Context c) {
        try {
            return c.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE | Context.MODE_MULTI_PROCESS)
                    .getBoolean("flutter.amadi_checkout_lock", true);
        } catch (Throwable t) {
            return true;
        }
    }

    static int today() {
        Calendar n = Calendar.getInstance();
        return n.get(Calendar.YEAR) * 10000 + (n.get(Calendar.MONTH) + 1) * 100 + n.get(Calendar.DAY_OF_MONTH);
    }

    /** Today's time for "HH:MM" plus [addMinutes]; falls back to [defH]:[defM]. */
    static long todayAt(String hhmm, int defH, int defM, int addMinutes) {
        int h = defH, m = defM;
        try {
            String[] p = hhmm.trim().split(":");
            h = Integer.parseInt(p[0].trim());
            m = p.length > 1 ? Integer.parseInt(p[1].trim()) : 0;
        } catch (Exception ignored) {
        }
        Calendar c = Calendar.getInstance();
        c.set(Calendar.HOUR_OF_DAY, h);
        c.set(Calendar.MINUTE, m);
        c.set(Calendar.SECOND, 0);
        c.set(Calendar.MILLISECOND, 0);
        c.add(Calendar.MINUTE, addMinutes);
        return c.getTimeInMillis();
    }

    static long lockStart(Context c) {
        return todayAt(flutterPref(c, "amadi_checkout_time", "11:00"), 11, 0, 5);
    }

    static long unlockAt(Context c) {
        return todayAt(flutterPref(c, "amadi_unlock_time", "12:15"), 12, 15, 0);
    }

    static boolean clockLooksReal() {
        // The TV clock starts in 2021 until it syncs.
        return System.currentTimeMillis() > 1767225600000L; // 1 Jan 2026
    }

    public static long lockedUntil(Context c) {
        long u = prefs(c).getLong(K_UNTIL, 0);
        return u > System.currentTimeMillis() ? u : 0;
    }

    public static HashMap<String, Object> state(Context c) {
        SharedPreferences p = prefs(c);
        HashMap<String, Object> m = new HashMap<>();
        m.put("lockedUntil", lockedUntil(c));
        m.put("decidedToday", p.getInt(K_DAY, 0) == today());
        m.put("source", p.getString(K_SOURCE, ""));
        return m;
    }

    /** [until] 0 = no lock today. Records the decision for today. */
    public static void decide(Context c, long until, String source) {
        prefs(c).edit().putLong(K_UNTIL, until).putInt(K_DAY, today()).putString(K_SOURCE, source).commit();
        if (until > System.currentTimeMillis()) enforceNow(c);
    }

    /** Runs at launcher start, boot and screen-on: schedule the backstop; apply it if overdue. */
    public static void onWake(Context c) {
        try {
            schedule(c);
            backstop(c);
        } catch (Throwable ignored) {
        }
    }

    /** Locks if it is inside today's window and nobody has decided yet. */
    static void backstop(Context c) {
        if (!enabled(c) || !clockLooksReal()) return;
        long now = System.currentTimeMillis();
        long start = lockStart(c) + BACKSTOP_DELAY_S * 1000L, end = unlockAt(c);
        if (now < start || now >= end) return;
        if (prefs(c).getInt(K_DAY, 0) == today()) return;
        decide(c, end, "backstop");
    }

    @SuppressLint({"MissingPermission", "ScheduleExactAlarm"})
    static void schedule(Context c) {
        AlarmManager am = (AlarmManager) c.getSystemService(Context.ALARM_SERVICE);
        if (am == null) return;
        long at = lockStart(c) + BACKSTOP_DELAY_S * 1000L;
        if (at <= System.currentTimeMillis()) at += 24L * 60 * 60 * 1000;
        Intent i = new Intent(c, AmadiCheckoutLock.class);
        PendingIntent pi = PendingIntent.getBroadcast(c, ALARM_ID, i,
                PendingIntent.FLAG_UPDATE_CURRENT | (Build.VERSION.SDK_INT >= 23 ? PendingIntent.FLAG_IMMUTABLE : 0));
        try {
            if (Build.VERSION.SDK_INT >= 23) am.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, pi);
            else am.setExact(AlarmManager.RTC_WAKEUP, at, pi);
        } catch (SecurityException e) {
            am.set(AlarmManager.RTC_WAKEUP, at, pi);
        }
    }

    @Override
    public void onReceive(Context context, Intent intent) {
        final PendingResult pending = goAsync();
        final Context app = context.getApplicationContext();
        new Thread(() -> {
            try {
                backstop(app);
                schedule(app);
            } finally {
                pending.finish();
            }
        }).start();
    }

    // ------------------------------------------------------------------ enforcement

    static boolean isStreaming(String pkg) {
        if (pkg == null) return false;
        for (String s : AmadiDeviceOwner.STREAMING_APPS) if (s.equals(pkg)) return true;
        return false;
    }

    /** Package of the app in front, from usage events (null if unknown). */
    static String foreground(Context c) {
        try {
            UsageStatsManager usm = (UsageStatsManager) c.getSystemService(Context.USAGE_STATS_SERVICE);
            if (usm == null) return null;
            long now = System.currentTimeMillis();
            UsageEvents ev = usm.queryEvents(now - 6L * 60 * 60 * 1000, now);
            UsageEvents.Event e = new UsageEvents.Event();
            String last = null;
            while (ev.hasNextEvent()) {
                ev.getNextEvent(e);
                if (e.getEventType() == UsageEvents.Event.MOVE_TO_FOREGROUND) last = e.getPackageName();
            }
            return last;
        } catch (Throwable t) {
            return null;
        }
    }

    /** Package of the app in front, asked from the activity manager (slower; fallback). */
    static String foregroundByShell(Context c) {
        String out = AmadiSelfAdb.shell(c, "dumpsys activity activities | grep -m1 -E 'mResumedActivity|topResumedActivity'");
        if (out == null) return null;
        for (String s : AmadiDeviceOwner.STREAMING_APPS) if (out.contains(s + "/")) return s;
        return "";
    }

    private static long lastCheck = 0;

    /** Called every 2 seconds by the Wi-Fi service. Cheap when unlocked. */
    static void tick(Context c) {
        if (lockedUntil(c) == 0) return;
        String fg = foreground(c);
        if (fg == null) {
            // Usage events unavailable: ask the activity manager, at most every 4 seconds.
            long now = System.currentTimeMillis();
            if (now - lastCheck < 4000) return;
            lastCheck = now;
            fg = foregroundByShell(c);
        }
        if (isStreaming(fg)) close(c, fg);
    }

    static void enforceNow(Context c) {
        new Thread(() -> {
            String fg = foreground(c);
            if (fg == null) fg = foregroundByShell(c);
            if (isStreaming(fg)) close(c, fg);
        }).start();
    }

    private static String lastClosed = null;
    private static long lastClosedAt = 0;

    /** Closes the app and returns to the home screen, which shows the checkout message. */
    static synchronized void close(Context c, String pkg) {
        long now = System.currentTimeMillis();
        // Usage events can trail by a few seconds: don't close the same app twice in a row.
        if (pkg.equals(lastClosed) && now - lastClosedAt < 8000) return;
        lastClosed = pkg;
        lastClosedAt = now;
        AmadiSelfAdb.shell(c, "am force-stop " + pkg + "; input keyevent KEYCODE_HOME");
    }

    /** Lets the service read usage events (once; harmless if already allowed). */
    static void allowUsageAccess(Context c) {
        AmadiSelfAdb.shell(c, "appops set " + c.getPackageName() + " GET_USAGE_STATS allow");
    }
}
