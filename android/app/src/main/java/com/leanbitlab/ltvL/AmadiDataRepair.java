/*
 * Amadi additions to Arc Launcher (GPL-3.0-or-later).
 * Repairs a TV where Android has locked the launcher out of its own data folder.
 *
 * While Android links an app's native code (after an update, and at every boot) it hands the
 * top of the app's data folder to its own "install" user for a moment. If the power goes at
 * that moment the folder stays that way: the launcher can't read its settings or ADB key any
 * more ("adbkey/lock: open failed: EACCES"), its app installs fail, and a restart doesn't help.
 *
 * The files inside are untouched, so giving the folder back to the launcher is enough. That
 * needs root, which the TV's own ADB only gives on some TVs (the Onwa ones, for example). On
 * the others the ADB key's spare copy (see AmadiSelfAdb) keeps installs working.
 */
package com.omeda.arc;

import android.app.ActivityManager;
import android.app.AlarmManager;
import android.app.PendingIntent;
import android.content.Context;
import android.content.Intent;
import android.os.Process;
import android.os.SystemClock;
import android.system.Os;
import android.system.OsConstants;
import android.util.Log;

import dadb.Dadb;

final class AmadiDataRepair {
    private static final String TAG = "AmadiDataRepair";
    private static boolean tried;

    private AmadiDataRepair() {}

    /** True if this app can't get into its own data folder. */
    static boolean locked(Context c) {
        try {
            Os.access(c.getApplicationInfo().dataDir, OsConstants.R_OK | OsConstants.W_OK | OsConstants.X_OK);
            return false;
        } catch (android.system.ErrnoException e) {
            return e.errno == OsConstants.EACCES;
        }
    }

    /** Makes sure folder changes are on the disk, so a power cut can't leave them half done. */
    static void flush() {
        try {
            Runtime.getRuntime().exec("sync").waitFor();
        } catch (Throwable ignored) {}
    }

    /**
     * Repairs the folder if needed, once per start. After a repair the launcher restarts
     * itself, because it started without its settings. Blocking; call off the main thread.
     */
    static synchronized void repairIfLocked(Context c) {
        if (tried || !locked(c)) return;
        tried = true;
        Log.w(TAG, "locked out of " + c.getApplicationInfo().dataDir + ", repairing");
        boolean becameRoot = false;
        try {
            if (!"0".equals(run(c, "id -u"))) {
                becameRoot = true;
                try (Dadb d = AmadiSelfAdb.connect(c)) {
                    d.root();
                } catch (Throwable t) {
                    // Normal when ADB restarts under us; waitForRoot tells whether it worked.
                    Log.i(TAG, "root: " + t.getMessage());
                }
                waitForRoot(c);
            }
            int uid = Process.myUid();
            String dir = c.getApplicationInfo().dataDir;
            run(c, "chown " + uid + ":" + uid + " '" + dir + "' && sync");
        } catch (Throwable t) {
            Log.w(TAG, "repair failed", t);
        } finally {
            if (becameRoot) {
                try (Dadb d = AmadiSelfAdb.connect(c)) {
                    d.unroot();
                } catch (Throwable t) {
                    Log.i(TAG, "unroot: " + t.getMessage());
                }
            }
        }
        if (locked(c)) return;
        Log.i(TAG, "repaired, restarting the launcher");
        restart(c);
    }

    private static String run(Context c, String command) throws Exception {
        try (Dadb d = AmadiSelfAdb.connect(c)) {
            return d.shell(command).getAllOutput().trim();
        }
    }

    /** ADB restarts when it changes to root: wait until it answers as root. */
    private static void waitForRoot(Context c) throws Exception {
        for (int i = 0; i < 20; i++) {
            Thread.sleep(1000);
            try {
                if ("0".equals(run(c, "id -u"))) return;
            } catch (Throwable ignored) {}
        }
        throw new Exception("ADB didn't come back as root");
    }

    /**
     * Ends all of the launcher's processes. Android starts the services again, but may go back
     * to the TV maker's own home screen, so the launcher is set to open again a moment later.
     */
    private static void restart(Context c) {
        AlarmManager alarms = (AlarmManager) c.getSystemService(Context.ALARM_SERVICE);
        if (alarms != null) {
            Intent home = new Intent(c, MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            alarms.set(AlarmManager.ELAPSED_REALTIME, SystemClock.elapsedRealtime() + 2000,
                    PendingIntent.getActivity(c, 0, home, PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE));
        }
        ActivityManager am = (ActivityManager) c.getSystemService(Context.ACTIVITY_SERVICE);
        if (am != null && am.getRunningAppProcesses() != null) {
            for (ActivityManager.RunningAppProcessInfo p : am.getRunningAppProcesses()) {
                if (p.uid == Process.myUid() && p.pid != Process.myPid()) Process.killProcess(p.pid);
            }
        }
        Process.killProcess(Process.myPid());
    }
}
