/*
 * Amadi additions to Arc Launcher (GPL-3.0-or-later).
 * Turns the TV's Wi-Fi back on when it is off. Some room TVs switch Wi-Fi off by
 * themselves after a cold boot, sometimes after the launcher has started, so it checks
 * a few times shortly after power-on (boot or screen on) and then every 15 minutes.
 * It only flips the Wi-Fi switch: Android then joins the saved network itself.
 *
 * Leaves Wi-Fi alone while:
 *  - a network cable is connected (some firmware allows only one of the two),
 *  - the screen is off or the TV is shutting down (so it can't slow a power-off).
 */
package com.omeda.arc;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.net.ConnectivityManager;
import android.net.Network;
import android.net.NetworkCapabilities;
import android.net.wifi.WifiManager;
import android.os.Handler;
import android.os.HandlerThread;
import android.os.PowerManager;
import android.util.Log;

final class AmadiWifiOn {
    private static final String TAG = "AmadiWifiOn";
    /** Checks this long after power-on, then every EVERY_MS. */
    private static final long[] AFTER_POWER_ON_MS = {10_000, 30_000, 60_000, 2 * 60_000, 4 * 60_000};
    private static final long EVERY_MS = 15 * 60_000;
    /** Wi-Fi is in the middle of switching on or off: look again after this. */
    private static final long BUSY_MS = 5_000;

    private final Context c;
    private final HandlerThread thread = new HandlerThread("amadi-wifi-on");
    private Handler h;
    private volatile boolean shuttingDown = false;

    private final Runnable once = this::check;
    private final Runnable regular = new Runnable() {
        @Override public void run() {
            check();
            h.postDelayed(this, EVERY_MS);
        }
    };

    private final BroadcastReceiver events = new BroadcastReceiver() {
        @Override public void onReceive(Context ctx, Intent i) {
            String a = i.getAction();
            if (Intent.ACTION_SHUTDOWN.equals(a)) {
                shuttingDown = true;
            } else if (Intent.ACTION_SCREEN_ON.equals(a)) {
                shuttingDown = false; // powered on again
                schedule();
            }
        }
    };

    AmadiWifiOn(Context c) {
        this.c = c.getApplicationContext();
    }

    void start() {
        thread.start();
        h = new Handler(thread.getLooper());
        IntentFilter f = new IntentFilter(Intent.ACTION_SCREEN_ON);
        f.addAction(Intent.ACTION_SHUTDOWN);
        c.registerReceiver(events, f);
        schedule();
    }

    /** Starts the checks over, counted from now (= power-on). */
    private void schedule() {
        h.removeCallbacksAndMessages(null);
        for (long ms : AFTER_POWER_ON_MS) h.postDelayed(once, ms);
        h.postDelayed(regular, EVERY_MS);
    }

    void stop() {
        try { c.unregisterReceiver(events); } catch (Throwable ignored) {}
        thread.quit();
    }

    private void check() {
        try {
            WifiManager wm = (WifiManager) c.getSystemService(Context.WIFI_SERVICE);
            if (wm == null) return;
            int state = wm.getWifiState();
            if (state == WifiManager.WIFI_STATE_ENABLED) return;
            if (shuttingDown || !screenOn() || cableConnected()) return;
            if (state == WifiManager.WIFI_STATE_ENABLING || state == WifiManager.WIFI_STATE_DISABLING) {
                h.postDelayed(once, BUSY_MS);
                return;
            }

            // Older Android lets the app do it; from Android 10 on this returns false and
            // the TV's own ADB does it instead.
            boolean asked = false;
            try { asked = wm.setWifiEnabled(true); } catch (Throwable ignored) {}
            if (!asked) asked = AmadiSelfAdb.shell(c, "svc wifi enable") != null;
            Log.i(TAG, "Wi-Fi was off, switching it on: " + (asked ? "asked" : "failed"));
        } catch (Throwable t) {
            Log.w(TAG, "check failed", t);
        }
    }

    private boolean screenOn() {
        PowerManager pm = (PowerManager) c.getSystemService(Context.POWER_SERVICE);
        return pm == null || pm.isInteractive();
    }

    private boolean cableConnected() {
        ConnectivityManager cm = (ConnectivityManager) c.getSystemService(Context.CONNECTIVITY_SERVICE);
        if (cm == null) return false;
        for (Network n : cm.getAllNetworks()) {
            NetworkCapabilities nc = cm.getNetworkCapabilities(n);
            if (nc != null && nc.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)) return true;
        }
        return false;
    }
}
