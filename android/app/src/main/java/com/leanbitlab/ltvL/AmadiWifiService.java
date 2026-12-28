/*
 * Amadi additions to Arc Launcher (GPL-3.0-or-later).
 * Keeps the TV's Wi-Fi out of power-save mode all the time (power-save causes
 * lag spikes and buffering on these TVs). Runs in its own small process so it
 * stays alive when Android closes the launcher to make room for YouTube.
 */
package com.omeda.arc;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.net.wifi.WifiManager;
import android.os.Build;
import android.os.IBinder;

public class AmadiWifiService extends Service {
    private WifiManager.WifiLock lock;
    private android.content.BroadcastReceiver screenOn;
    private android.os.HandlerThread lockThread;
    private android.content.BroadcastReceiver volumeChanged;
    private AmadiWifiOn wifiOn;
    private AmadiWifiMove wifiMove;
    private AmadiPictureSound pictureSound;
    private AmadiHealth health;

    /**
     * Sets the TV volume to the "volume at power-on" setting (default 5), so a guest
     * never turns the TV on to whatever the last guest left it at. Empty = off.
     */
    public static void applyStartVolume(Context c) {
        try {
            String v = pref(c, "flutter.amadi_start_volume", "5");
            if (v == null || v.trim().isEmpty()) return;
            int want = Integer.parseInt(v.trim());
            android.media.AudioManager am = (android.media.AudioManager) c.getSystemService(Context.AUDIO_SERVICE);
            if (am == null) return;
            int max = am.getStreamMaxVolume(android.media.AudioManager.STREAM_MUSIC);
            am.setStreamVolume(android.media.AudioManager.STREAM_MUSIC, Math.max(0, Math.min(want, max)), 0);
        } catch (Throwable ignored) {}
    }

    /** Re-reads the launcher's settings file (it is written by the launcher process). */
    @SuppressWarnings("deprecation")
    private static String pref(Context c, String key, String def) {
        android.content.SharedPreferences p = c.getSharedPreferences("FlutterSharedPreferences",
                Context.MODE_PRIVATE | Context.MODE_MULTI_PROCESS);
        return p.getString(key, def);
    }

    @SuppressWarnings("deprecation")
    private static boolean online(Context c) {
        try {
            android.net.ConnectivityManager cm =
                    (android.net.ConnectivityManager) c.getSystemService(Context.CONNECTIVITY_SERVICE);
            android.net.NetworkInfo ni = cm == null ? null : cm.getActiveNetworkInfo();
            return ni != null && ni.isConnected();
        } catch (Throwable t) {
            return true;
        }
    }

    /** Saves the system log (max ~5 MB per run, last 4 runs kept) while the TV starts offline. */
    private static void startNetLog(Context c) {
        String f = "/data/local/tmp/amadi-net-$(date +%m%d-%H%M%S).log";
        String rec = "logcat -v time -b main -b system -b events -f " + f + " -r 1024 -n 4 & P=$!; sleep 1800; kill $P";
        AmadiSelfAdb.shellAsync(c, "cd /data/local/tmp && ls -t amadi-net-*.log* 2>/dev/null | tail -n +17 | xargs rm -f 2>/dev/null; "
                + "(setsid sh -c '" + rec + "' || nohup sh -c '" + rec + "') </dev/null >/dev/null 2>&1 &");
    }

    public static void start(Context c) {
        start(c, false);
    }

    /** moveWifi: also join the hotel's own Wi-Fi straight away. */
    static void start(Context c, boolean moveWifi) {
        try {
            Intent i = new Intent(c, AmadiWifiService.class);
            if (moveWifi) i.putExtra("wifimove", true);
            if (Build.VERSION.SDK_INT >= 26) c.startForegroundService(i); else c.startService(i);
        } catch (Throwable ignored) {}
    }

    @Override
    public void onCreate() {
        super.onCreate();
        Notification.Builder b;
        if (Build.VERSION.SDK_INT >= 26) {
            NotificationManager nm = (NotificationManager) getSystemService(Context.NOTIFICATION_SERVICE);
            nm.createNotificationChannel(new NotificationChannel("amadi_wifi", "Wi-Fi", NotificationManager.IMPORTANCE_MIN));
            b = new Notification.Builder(this, "amadi_wifi");
        } else {
            b = new Notification.Builder(this);
        }
        startForeground(7, b.setContentTitle("Wi-Fi at full speed").setSmallIcon(android.R.drawable.stat_sys_download_done).build());
        WifiManager wm = (WifiManager) getApplicationContext().getSystemService(Context.WIFI_SERVICE);
        if (wm != null) {
            lock = wm.createWifiLock(WifiManager.WIFI_MODE_FULL_HIGH_PERF, "amadi-always");
            lock.setReferenceCounted(false);
            lock.acquire();
        }
        // Some TVs switch Wi-Fi off after a cold boot: switch it back on.
        wifiOn = new AmadiWifiOn(this);
        wifiOn.start();
        // From the guests' Wi-Fi to the hotel's own network.
        wifiMove = new AmadiWifiMove(this);
        wifiMove.start();
        // Android has just re-linked the launcher's folder (boot or update): save that to disk now,
        // so a power cut can't lock the launcher out of it.
        new Thread(AmadiDataRepair::flush).start();
        // Picture and sound mode back to Standard at every power-on.
        pictureSound = new AmadiPictureSound(this);
        pictureSound.start();
        // Failed updates, the maker's home screen, low storage.
        health = new AmadiHealth(this);
        health.start();
        // Amadi start-up logo and animation, and always our home screen first (MT9255T/L only).
        AmadiBootScreens.start(this);
        // The TV's "power button" usually just turns the screen off and on: reset volume then too.
        screenOn = new android.content.BroadcastReceiver() {
            @Override public void onReceive(Context c, Intent i) {
                applyStartVolume(c);
                AmadiUpdater.checkAsync(c, true); // power on: update straight away if there's a new build
            }
        };
        registerReceiver(screenOn, new android.content.IntentFilter(Intent.ACTION_SCREEN_ON));
        // Started at boot: check for a launcher update (after a moment for Wi-Fi to connect).
        new android.os.Handler(android.os.Looper.getMainLooper())
                .postDelayed(() -> AmadiUpdater.checkAsync(AmadiWifiService.this, true), 45 * 1000L);
        // Diagnosis: if the TV has no network 40 s after starting, save the TV's system log
        // for 30 minutes to /data/local/tmp/amadi-net-*.log (read later over ADB). Catches the
        // "no Wi-Fi networks found / slow power-off" problem that only happens when offline.
        new android.os.Handler(android.os.Looper.getMainLooper()).postDelayed(() -> {
            if (!online(AmadiWifiService.this)) startNetLog(AmadiWifiService.this);
        }, 40 * 1000L);
        // CVTE (Onwa) TVs: make sure the TV powers on when mains power returns.
        AmadiCvtePower.applyAsync(this);
        // Quiet hours: every 2 seconds (and on each volume change), keep the volume
        // at or below the quiet limit.
        lockThread = new android.os.HandlerThread("amadi-quiet");
        lockThread.start();
        final android.os.Handler h = new android.os.Handler(lockThread.getLooper());
        // Quiet hours: react straight away when the volume is changed.
        volumeChanged = new android.content.BroadcastReceiver() {
            @Override public void onReceive(Context c, Intent i) {
                h.post(() -> AmadiQuietHours.check(AmadiWifiService.this));
            }
        };
        registerReceiver(volumeChanged, new android.content.IntentFilter("android.media.VOLUME_CHANGED_ACTION"));
        h.postDelayed(new Runnable() {
            @Override public void run() {
                AmadiQuietHours.check(AmadiWifiService.this);
                AmadiDinnerReminder.check(AmadiWifiService.this);
                AmadiSunset.check(AmadiWifiService.this);
                h.postDelayed(this, 2000);
            }
        }, 2000);
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        if (intent != null && intent.getBooleanExtra("wifimove", false)) wifiMove.now();
        return START_STICKY;
    }

    @Override
    public void onDestroy() {
        if (screenOn != null) try { unregisterReceiver(screenOn); } catch (Throwable ignored) {}
        if (wifiOn != null) wifiOn.stop();
        if (wifiMove != null) wifiMove.stop();
        if (pictureSound != null) pictureSound.stop();
        if (health != null) health.stop();
        if (lock != null && lock.isHeld()) lock.release();
        if (volumeChanged != null) try { unregisterReceiver(volumeChanged); } catch (Throwable ignored) {}
        if (lockThread != null) lockThread.quit();
        super.onDestroy();
    }

    @Override
    public IBinder onBind(Intent intent) { return null; }
}
