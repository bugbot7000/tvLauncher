/*
 * Amadi additions to Arc Launcher (GPL-3.0-or-later).
 * CVTE (Onwa) TVs come without Android's own TV settings app: only the maker's limited page
 * opens. This adds Android 9's TV settings, in the background, after the launcher update check.
 *
 * Only on Android 9 CVTE TVs whose system is signed with Android's public test key: the
 * settings app carries that same key, which is what lets it change Wi-Fi and system settings.
 * The maker's page stays installed and opens if the Android one isn't there.
 *
 * Where to get the app comes from amadi-release.json: "stockSettings": {"url": …, "sha256": …}.
 */
package com.omeda.arc;

import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.content.pm.Signature;
import android.os.Build;
import android.util.Log;

import org.json.JSONObject;

import java.io.File;
import java.security.MessageDigest;

final class AmadiStockSettings {
    private static final String TAG = "AmadiStockSettings";
    private static final String MAKER_SETTINGS = "com.cvte.settings";
    /** SHA-256 of the certificate of Android's public platform test key. */
    private static final String TEST_KEY = "c8a2e9bccf597c2fb6dc66bee293fc13f2fc47ec77bc6b2b0d52c11f51192ab8";

    private AmadiStockSettings() {}

    private static boolean installed(Context c, String pkg) {
        try {
            c.getPackageManager().getPackageInfo(pkg, PackageManager.MATCH_DISABLED_COMPONENTS);
            return true;
        } catch (PackageManager.NameNotFoundException e) {
            return false;
        }
    }

    @SuppressWarnings("deprecation")
    private static boolean systemHasTestKey(Context c) {
        try {
            PackageInfo p = c.getPackageManager().getPackageInfo("android", PackageManager.GET_SIGNATURES);
            for (Signature s : p.signatures) {
                byte[] d = MessageDigest.getInstance("SHA-256").digest(s.toByteArray());
                StringBuilder b = new StringBuilder();
                for (byte x : d) b.append(String.format("%02x", x));
                if (TEST_KEY.contentEquals(b)) return true;
            }
        } catch (Exception ignored) {}
        return false;
    }

    /** On these TVs: the Android settings screen for this action, or null to open it the usual way. */
    static Intent screen(Context c, String action) {
        if (action == null || !action.startsWith("android.settings.") || !installed(c, MAKER_SETTINGS)) return null;
        Intent i = new Intent(action).setPackage(AmadiDeviceOwner.TV_SETTINGS);
        return c.getPackageManager().resolveActivity(i, 0) == null ? null : i;
    }

    /** Downloads and installs the settings app if this TV needs it. Blocking. False: try again later. */
    static boolean installIfNeeded(Context c, JSONObject release) {
        if (Build.VERSION.SDK_INT != 28 || !installed(c, MAKER_SETTINGS)
                || installed(c, AmadiDeviceOwner.TV_SETTINGS) || !systemHasTestKey(c)) return true;
        JSONObject from = release.optJSONObject("stockSettings");
        if (from == null) return true;
        File dir = c.getExternalFilesDir(null);
        if (dir == null) dir = c.getCacheDir();
        File apk = new File(dir, "amadi-stock-settings.apk");
        String tmp = "/data/local/tmp/amadi_stock_settings.apk";
        try {
            AmadiUpdater.download(from.getString("url"), apk);
            if (!from.getString("sha256").equalsIgnoreCase(AmadiUpdater.sha256(apk))) {
                Log.w(TAG, "download didn't match its checksum; will try again");
                return false;
            }
            String err = AmadiSelfAdb.push(c, apk, tmp);
            if (err != null) {
                Log.w(TAG, "copy failed: " + err);
                return false;
            }
            // Switched off straight away, like on the other room TVs: only the launcher's
            // settings page switches it on, so guests can't get into it.
            String out = AmadiSelfAdb.shell(c, "pm install -r " + tmp + "; pm disable-user --user 0 "
                    + AmadiDeviceOwner.TV_SETTINGS + "; sync");
            Log.i(TAG, "install: " + (out == null ? AmadiSelfAdb.lastError() : out.trim()));
            return installed(c, AmadiDeviceOwner.TV_SETTINGS);
        } catch (Throwable t) {
            Log.w(TAG, "failed; will try again", t);
            return false;
        } finally {
            AmadiSelfAdb.shell(c, "rm -f " + tmp);
            apk.delete();
            new File(apk.getPath() + ".part").delete();
        }
    }
}
