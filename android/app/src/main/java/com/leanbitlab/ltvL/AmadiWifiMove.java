/*
 * Amadi additions to Arc Launcher (GPL-3.0-or-later).
 * Moves the TV from the guests' Wi-Fi to the hotel's own network, Staff_Wi-Fi.
 *
 * It saves Staff_Wi-Fi on the TV and joins it. If that doesn't give the TV internet within
 * JOIN_MS, it goes back to the network it was on and tries again later. The old network stays
 * saved, so a TV that can't join Staff_Wi-Fi is never left without Wi-Fi.
 *
 * Joining cuts the connection for some seconds, so it is only done:
 *  - while our own home screen is in front (never while a guest watches something),
 *  - with the screen on, Wi-Fi on and no network cable in.
 * A TV already on Staff_Wi-Fi is left alone.
 *
 * The last result is in Android's settings, for the Mac:  settings get global amadi_wifi_move
 */
package com.omeda.arc;

import android.content.BroadcastReceiver;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.net.ConnectivityManager;
import android.net.Network;
import android.net.NetworkCapabilities;
import android.net.wifi.WifiConfiguration;
import android.net.wifi.WifiManager;
import android.os.Build;
import android.os.Handler;
import android.os.HandlerThread;
import android.os.PowerManager;
import android.os.SystemClock;
import android.util.Log;

import java.util.regex.Matcher;
import java.util.regex.Pattern;

final class AmadiWifiMove {
    private static final String TAG = "AmadiWifiMove";
    static final String SSID = "Staff_Wi-Fi";
    private static final String PASSWORD = "beach1234";

    private static final long MINUTE = 60_000;
    /** First look after power-on: Wi-Fi is up by then, and the update check (45 s) has started. */
    private static final long FIRST_MS = 90_000;
    /** How often to look whether the TV can be moved now. Costs one small command. */
    private static final long EVERY_MS = 5 * MINUTE;
    /** Time to join and get internet, and to get the old network back. */
    private static final long JOIN_MS = 45_000;
    /** Waits after a failed join. The last one repeats. A power-on starts over. */
    private static final long[] RETRY_MS = {15 * MINUTE, 60 * MINUTE, 6 * 60 * MINUTE};

    private final Context c;
    private final HandlerThread thread = new HandlerThread("amadi-wifi-move");
    private Handler h;
    private volatile boolean shuttingDown = false;
    private int failures = 0;
    private long notBefore = 0;

    private final Runnable regular = new Runnable() {
        @Override public void run() {
            check(false);
            h.postDelayed(this, EVERY_MS);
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

    AmadiWifiMove(Context c) {
        this.c = c.getApplicationContext();
    }

    void start() {
        // From Android 10 on apps can't pick the network. All room TVs run Android 9.
        if (Build.VERSION.SDK_INT >= 29) return;
        thread.start();
        h = new Handler(thread.getLooper());
        IntentFilter f = new IntentFilter(Intent.ACTION_SCREEN_ON);
        f.addAction(Intent.ACTION_SHUTDOWN);
        c.registerReceiver(events, f);
        schedule();
    }

    void stop() {
        if (h == null) return;
        try { c.unregisterReceiver(events); } catch (Throwable ignored) {}
        thread.quit();
    }

    /** Straight away, also with an app open (asked for from the Mac). */
    void now() {
        if (h != null) h.post(() -> check(true));
    }

    private void schedule() {
        h.removeCallbacks(regular);
        h.post(() -> {
            failures = 0;
            notBefore = 0;
        });
        h.postDelayed(regular, FIRST_MS);
    }

    private void check(boolean asked) {
        try {
            if (!asked && SystemClock.elapsedRealtime() < notBefore) return;
            if (!ready()) return;
            WifiManager wm = (WifiManager) c.getSystemService(Context.WIFI_SERVICE);
            if (wm == null || !wm.isWifiEnabled()) return; // AmadiWifiOn switches it on

            Now was = now(dump());
            if (was == null) return; // can't tell: change nothing
            if (SSID.equals(was.ssid)) {
                failures = 0;
                report("ok");
                return;
            }
            if (!asked && !homeInFront()) return;
            move(wm, was);
        } catch (Throwable t) {
            Log.w(TAG, "check failed", t);
        }
    }

    private void move(WifiManager wm, Now was) {
        String why;
        int id = save(wm);
        if (id < 0) {
            why = "could not save " + SSID;
        } else {
            Log.i(TAG, "joining " + SSID + " (was on " + was.ssid + ", id " + was.id + ")");
            // No disconnect() or reconnect(): they make the TV re-pick its strongest saved network.
            wm.enableNetwork(id, true);
            if (waitFor(SSID)) {
                failures = 0;
                report("ok");
                return;
            }
            why = SSID.equals(ssidNow()) ? SSID + " has no internet" : "could not join " + SSID;
            if (was.id >= 0 && !was.ssid.isEmpty()) {
                wm.enableNetwork(was.id, true);
                why += waitFor(was.ssid) ? ", back on " + was.ssid : ", and not back on " + was.ssid + " yet";
            }
        }
        notBefore = SystemClock.elapsedRealtime() + RETRY_MS[Math.min(failures, RETRY_MS.length - 1)];
        failures++;
        report("failed: " + why);
    }

    /** Saves the network on the TV, or finds the one already saved. Returns its id, or -1. */
    @SuppressWarnings("deprecation")
    private int save(WifiManager wm) {
        WifiConfiguration conf = new WifiConfiguration();
        conf.SSID = "\"" + SSID + "\"";
        conf.preSharedKey = "\"" + PASSWORD + "\"";
        conf.allowedKeyManagement.set(WifiConfiguration.KeyMgmt.WPA_PSK);
        int id = wm.addNetwork(conf);
        // Refused when someone saved it by hand in the TV's settings: then use that one.
        return id >= 0 ? id : savedId(dump(), SSID);
    }

    /** True once the TV is on this network with working internet. */
    private boolean waitFor(String ssid) {
        long end = SystemClock.elapsedRealtime() + JOIN_MS;
        while (SystemClock.elapsedRealtime() < end) {
            SystemClock.sleep(3000);
            if (internet() && ssid.equals(ssidNow())) return true;
        }
        return false;
    }

    private String ssidNow() {
        Now n = now(dump());
        return n == null ? "" : n.ssid;
    }

    private boolean internet() {
        ConnectivityManager cm = (ConnectivityManager) c.getSystemService(Context.CONNECTIVITY_SERVICE);
        if (cm == null) return false;
        for (Network n : cm.getAllNetworks()) {
            NetworkCapabilities nc = cm.getNetworkCapabilities(n);
            if (nc != null && nc.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)
                    && nc.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)) return true;
        }
        return false;
    }

    /** Screen on, not shutting down, no network cable. */
    private boolean ready() {
        PowerManager pm = (PowerManager) c.getSystemService(Context.POWER_SERVICE);
        if (shuttingDown || (pm != null && !pm.isInteractive())) return false;
        ConnectivityManager cm = (ConnectivityManager) c.getSystemService(Context.CONNECTIVITY_SERVICE);
        if (cm == null) return false;
        for (Network n : cm.getAllNetworks()) {
            NetworkCapabilities nc = cm.getNetworkCapabilities(n);
            if (nc != null && nc.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)) return false;
        }
        return true;
    }

    private boolean homeInFront() {
        ComponentName front = AmadiHealth.front(AmadiSelfAdb.shell(c, "dumpsys activity activities | grep ResumedActivity"));
        return front != null && front.getPackageName().equals(c.getPackageName());
    }

    /** Only what is needed: the full text is several MB on some TVs. */
    private String dump() {
        return AmadiSelfAdb.shell(c, "dumpsys wifi | grep -E 'mWifiInfo|ID: [0-9]+ SSID: '");
    }

    private void report(String s) {
        Log.i(TAG, s);
        if (s.equals(android.provider.Settings.Global.getString(c.getContentResolver(), "amadi_wifi_move"))) return;
        AmadiSelfAdb.shell(c, "settings put global amadi_wifi_move '" + s + "'");
    }

    // ------------------------------------------------------------------ reading "dumpsys wifi"

    /** The network the TV is on: name ("" = none) and Android's number for it (-1 = none). */
    static final class Now {
        final String ssid;
        final int id;
        Now(String ssid, int id) {
            this.ssid = ssid;
            this.id = id;
        }
    }

    private static final Pattern INFO = Pattern.compile("mWifiInfo SSID: (.*?), BSSID: .*?Net ID: (-?\\d+)");
    private static final Pattern SAVED = Pattern.compile("ID: (\\d+) SSID: \"([^\"]*)\"");

    static Now now(String dump) {
        if (dump == null) return null;
        Matcher m = INFO.matcher(dump);
        if (!m.find()) return null;
        String s = m.group(1).replace("\"", "").trim();
        return new Now(s.equals("<unknown ssid>") || s.equals("<none>") ? "" : s, Integer.parseInt(m.group(2)));
    }

    static int savedId(String dump, String ssid) {
        if (dump == null) return -1;
        Matcher m = SAVED.matcher(dump);
        while (m.find()) if (m.group(2).equals(ssid)) return Integer.parseInt(m.group(1));
        return -1;
    }
}
