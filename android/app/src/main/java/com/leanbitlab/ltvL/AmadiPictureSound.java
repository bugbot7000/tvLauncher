/*
 * Amadi additions to Arc Launcher (GPL-3.0-or-later).
 * Sets the TV's picture mode and sound mode back to Standard at every power-on
 * (boot or screen on), so a guest never gets what the last guest left.
 *
 * Every TV brand keeps these modes somewhere else, so there is one way per brand.
 * Each does nothing on a TV that doesn't have that brand's software:
 *  - MediaTek (MT9255L and relatives): through the TV's own settings app, see mediatek().
 *  - CVTE (Onwa): CVTE's TV API service, the same one AmadiCvtePower uses.
 *  - HiSilicon: the firmware's HitvManager library.
 * Log tag: AmadiPictureSound.
 */
package com.omeda.arc;

import android.content.BroadcastReceiver;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.ServiceConnection;
import android.content.pm.PackageManager;
import android.os.Handler;
import android.os.HandlerThread;
import android.os.IBinder;
import android.os.Parcel;
import android.util.Log;

import java.lang.reflect.Method;

final class AmadiPictureSound {
    private static final String TAG = "AmadiPictureSound";
    /** The service starts early in the boot, while the TV is still busy. */
    private static final long AFTER_BOOT_MS = 20_000;
    private static final long AFTER_SCREEN_ON_MS = 5_000;
    private static final long RETRY_MS = 60_000;

    private final Context c;
    private final HandlerThread thread = new HandlerThread("amadi-picture-sound");
    private Handler h;

    private final BroadcastReceiver screenOn = new BroadcastReceiver() {
        @Override public void onReceive(Context ctx, Intent i) { schedule(AFTER_SCREEN_ON_MS); }
    };

    AmadiPictureSound(Context c) {
        this.c = c.getApplicationContext();
    }

    void start() {
        thread.start();
        h = new Handler(thread.getLooper());
        c.registerReceiver(screenOn, new IntentFilter(Intent.ACTION_SCREEN_ON));
        schedule(AFTER_BOOT_MS);
    }

    void stop() {
        try { c.unregisterReceiver(screenOn); } catch (Throwable ignored) {}
        thread.quit();
    }

    private void schedule(long delayMs) {
        h.removeCallbacksAndMessages(null);
        h.postDelayed(() -> apply(true), delayMs);
    }

    private void apply(boolean mayRetry) {
        boolean ok = true;
        try {
            if (hasMediatekService()) ok = mediatek();
            else if (!cvte()) hisilicon();
        } catch (Throwable t) {
            Log.w(TAG, "failed", t);
            ok = false;
        }
        if (!ok && mayRetry) h.postDelayed(() -> apply(false), RETRY_MS);
    }

    // ---------------------------------------------------------------- MediaTek

    private static final String MTK_SERVICE =
            "com.android.tv.settings.partnercustomizer.tvsettingservice.TVMenuSettingsService";
    private static final String MTK_STARTER =
            "com.android.tv.settings/.users.UserSwitchListenerService\\$BootReceiver";

    private boolean hasMediatekService() {
        try {
            c.getPackageManager().getServiceInfo(new ComponentName(AmadiDeviceOwner.TV_SETTINGS, MTK_SERVICE),
                    PackageManager.MATCH_DISABLED_COMPONENTS | PackageManager.MATCH_UNINSTALLED_PACKAGES);
            return true;
        } catch (Throwable t) {
            return false;
        }
    }

    /**
     * Only the TV's own settings app may change the modes. Its TVMenuSettingsService first
     * copies the real modes into Settings.Global, then applies whatever is changed there.
     * The settings app is normally switched off on the room TVs, so it is switched on for a
     * few seconds. 99 marks "not copied yet": it is written while the app is stopped, so the
     * service never sees it as a change.
     *
     * With little memory free Android kills the settings app again within seconds, so the
     * change is written straight after the copy, without waiting for the broadcast to finish.
     * Each round starts by reading the real modes, so a round after a change also checks it.
     *
     * picture_mode 7 = Standard (5, 6 and 12 are Dolby Vision, left alone), sound_style 1 = Standard.
     */
    private static final String MTK_SCRIPT =
            "P=com.android.tv.settings; G='settings get global'; S='settings put global'\n"
            + "front() { dumpsys activity activities | grep mResumedActivity | grep -q $P/; }\n"
            + "off() { pm disable-user --user 0 $P >/dev/null 2>&1; }\n"
            + "R='failed:'; n=0\n"
            + "while [ $n -lt 5 ]; do\n"
            + "  n=$((n+1))\n"
            + "  if front; then echo \"ok: stopped, TV settings are open. $R\"; exit; fi\n"
            + "  off\n"
            + "  $S picture_mode 99; $S sound_style 99\n"
            + "  pm enable $P >/dev/null 2>&1\n"
            + "  am broadcast -n \"" + MTK_STARTER + "\" >/dev/null 2>&1 &\n"
            + "  i=0; while [ $i -lt 60 ]; do\n"
            + "    p=$($G picture_mode); s=$($G sound_style)\n"
            + "    [ \"$p\" != 99 ] && [ \"$s\" != 99 ] && break\n"
            + "    sleep 0.2; i=$((i+1))\n"
            + "  done\n"
            + "  R=\"$R [picture $p sound $s]\"\n"
            + "  [ \"$p\" = 99 ] || [ \"$s\" = 99 ] && continue\n"
            + "  same=1\n"
            + "  case $p in 5|6|7|12) ;; *) $S picture_mode 7; same=0 ;; esac\n"
            + "  [ \"$s\" = 1 ] || { $S sound_style 1; same=0; }\n"
            + "  if [ $same = 1 ]; then R=\"ok: ${R#failed:}\"; break; fi\n"
            + "  sleep 2\n"
            + "done\n"
            + "front || off\n"
            // Never leave the marker behind.
            + "[ \"$($G picture_mode)\" = 99 ] && $S picture_mode 7\n"
            + "[ \"$($G sound_style)\" = 99 ] && $S sound_style 1\n"
            + "echo \"$R\"\n";

    private boolean mediatek() {
        // On device-owner TVs the settings app is hidden instead of switched off.
        boolean owner = AmadiDeviceOwner.isOwner(c);
        if (owner) AmadiDeviceOwner.setSettingsHidden(c, false);
        String out;
        try {
            out = AmadiSelfAdb.shell(c, MTK_SCRIPT);
        } finally {
            if (owner) AmadiDeviceOwner.setSettingsHidden(c, true);
        }
        Log.i(TAG, "MediaTek " + (out == null ? "no ADB: " + AmadiSelfAdb.lastError() : out.trim()));
        return out != null && out.contains("ok:");
    }

    // ---------------------------------------------------------------- CVTE (Onwa)

    private static final String CVTE_MGR = "com.cvte.tv.api.aidl.ITvApiManager";
    /** ITvApiManager.getTVApiPictureControl / getTVApiSoundEq. */
    private static final int CVTE_GET_PICTURE = 135, CVTE_GET_SOUND = 132;
    private static final String CVTE_PICTURE = "com.cvte.tv.api.aidl.ITVApiPictureControlAidl";
    private static final String CVTE_SOUND = "com.cvte.tv.api.aidl.ITVApiSoundEqAidl";
    /** EnumModeOptionId: OPTION_PICTURE_MODE_STANDARD and OPTION_SOUND_MODE_STANDARD, sent as ordinals. */
    private static final int CVTE_PICTURE_STANDARD = 0, CVTE_SOUND_STANDARD = 13;

    /** False if this isn't a CVTE TV. */
    private boolean cvte() {
        final Intent i = new Intent("com.cvte.tv.api.TV_API_SERVICE").setPackage("com.cvte.tv.api.impl");
        if (c.getPackageManager().resolveService(i, 0) == null) return false;
        ServiceConnection conn = new ServiceConnection() {
            @Override public void onServiceConnected(ComponentName n, IBinder mgr) {
                final ServiceConnection self = this;
                h.post(() -> {
                    try {
                        cvteStandard("picture", mgr, CVTE_GET_PICTURE, CVTE_PICTURE, 6, 7, CVTE_PICTURE_STANDARD);
                        cvteStandard("sound", mgr, CVTE_GET_SOUND, CVTE_SOUND, 12, 13, CVTE_SOUND_STANDARD);
                    } finally {
                        try { c.unbindService(self); } catch (Throwable ignored) {}
                    }
                });
            }
            @Override public void onServiceDisconnected(ComponentName n) {}
        };
        if (!c.bindService(i, conn, Context.BIND_AUTO_CREATE)) Log.w(TAG, "CVTE bind refused");
        return true;
    }

    private static void cvteStandard(String what, IBinder mgr, int getApi, String api, int set, int get, int standard) {
        try {
            IBinder b = cvteApi(mgr, getApi);
            if (b == null) { Log.w(TAG, "CVTE has no " + what + " api"); return; }
            int was = cvteGet(b, api, get);
            if (was != standard) cvteSet(b, api, set, standard);
            Log.i(TAG, "CVTE " + what + " mode was " + was + ", now " + cvteGet(b, api, get));
        } catch (Throwable t) {
            Log.w(TAG, "CVTE " + what + " failed", t);
        }
    }

    private static IBinder cvteApi(IBinder mgr, int code) throws Exception {
        Parcel d = Parcel.obtain(), r = Parcel.obtain();
        try {
            d.writeInterfaceToken(CVTE_MGR);
            mgr.transact(code, d, r, 0);
            r.readException();
            return r.readStrongBinder();
        } finally { d.recycle(); r.recycle(); }
    }

    private static int cvteGet(IBinder b, String api, int code) throws Exception {
        Parcel d = Parcel.obtain(), r = Parcel.obtain();
        try {
            d.writeInterfaceToken(api);
            b.transact(code, d, r, 0);
            r.readException();
            return r.readInt() == 0 ? -1 : r.readInt();
        } finally { d.recycle(); r.recycle(); }
    }

    private static void cvteSet(IBinder b, String api, int code, int mode) throws Exception {
        Parcel d = Parcel.obtain(), r = Parcel.obtain();
        try {
            d.writeInterfaceToken(api);
            d.writeInt(1);
            d.writeInt(mode);
            b.transact(code, d, r, 0);
            r.readException();
        } finally { d.recycle(); r.recycle(); }
    }

    // ---------------------------------------------------------------- HiSilicon

    private static final String HISI = "com.hisilicon.android.tvapi.";

    private static void hisilicon() {
        Object tv;
        try {
            tv = Class.forName(HISI + "HitvManager").getMethod("getInstance").invoke(null);
        } catch (Throwable t) {
            return; // not a HiSilicon TV
        }
        if (tv == null) return;
        hisiStandard(tv, "PictureMode");
        hisiStandard(tv, "SoundMode");
    }

    /** Finds set<mode>(int) on one of HitvManager's parts and calls it with Enum<mode>'s Standard value. */
    private static void hisiStandard(Object tv, String mode) {
        try {
            int standard = -1;
            for (java.lang.reflect.Field f : Class.forName(HISI + "constant.Enum" + mode).getFields()) {
                if (f.getType() == int.class && f.getName().endsWith("_STANDARD")) standard = f.getInt(null);
            }
            if (standard < 0) { Log.w(TAG, "HiSilicon " + mode + ": no Standard value"); return; }
            for (Method part : tv.getClass().getMethods()) {
                if (part.getParameterTypes().length != 0 || part.getReturnType().isPrimitive()) continue;
                Method set, get;
                try {
                    set = part.getReturnType().getMethod("set" + mode, int.class);
                    get = part.getReturnType().getMethod("get" + mode);
                } catch (NoSuchMethodException e) { continue; }
                Object api = part.invoke(tv);
                if (api == null) continue;
                Object was = get.invoke(api);
                if (!Integer.valueOf(standard).equals(was)) set.invoke(api, standard);
                Log.i(TAG, "HiSilicon " + mode + " was " + was + ", now " + get.invoke(api) + ", Standard is " + standard);
                return;
            }
            Log.w(TAG, "HiSilicon " + mode + ": not found");
        } catch (Throwable t) {
            Log.w(TAG, "HiSilicon " + mode + " failed", t);
        }
    }
}
