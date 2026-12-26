/*
 * Amadi additions to Arc Launcher (GPL-3.0-or-later).
 * Tries to bring the launcher to the front after the TV boots, and after an update.
 */
package com.omeda.arc;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;

public class AmadiBootReceiver extends BroadcastReceiver {
    @Override
    public void onReceive(Context context, Intent intent) {
        String action = intent.getAction();
        if (Intent.ACTION_MY_PACKAGE_REPLACED.equals(action)) {
            final Context app = context.getApplicationContext();
            final PendingResult done = goAsync();
            new Thread(() -> {
                try {
                    backFromMakersHome(app);
                } finally {
                    done.finish();
                }
            }).start();
            return;
        }
        if (Intent.ACTION_BOOT_COMPLETED.equals(action)
                || "android.intent.action.QUICKBOOT_POWERON".equals(action)
                || Intent.ACTION_LOCKED_BOOT_COMPLETED.equals(action)) {
            final Context app = context.getApplicationContext();
            AmadiWifiService.applyStartVolume(app);
            new Thread(() -> AmadiDeviceOwner.onWake(app)).start();
            try {
                Intent launch = new Intent(context, MainActivity.class);
                launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_REORDER_TO_FRONT);
                context.startActivity(launch);
            } catch (Exception ignored) {
            }
        }
    }

    /**
     * An update ends the launcher, and Onwa (CVTE) TVs then may show their own home screen.
     * Only then open the launcher; a guest watching something is left alone.
     */
    private static void backFromMakersHome(Context c) {
        try { Thread.sleep(1500); } catch (InterruptedException ignored) {}
        String front = AmadiSelfAdb.shell(c, "dumpsys activity activities | grep mResumedActivity");
        if (front == null || !front.contains("com.cvte.tv.launcher")) return;
        try {
            c.startActivity(new Intent(c, MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
        } catch (Exception ignored) {
        }
    }
}
