/*
 * Amadi additions to Arc Launcher (GPL-3.0-or-later).
 * Lets the setup script set the room number and start the app installer:
 *   am broadcast -f 32 -n in.amadi.tvlauncher/com.omeda.arc.AmadiSetupReceiver --es room 207 --ez setup true
 * and to update the launcher right away (from a Mac):  ... --ez update true
 * and on CVTE (Onwa) TVs, set Power Mode to Bootup:     ... --ez poweron true
 * and to put the Amadi start-up screens on right away (MT9255T/L; logs AmadiBootScreens): ... --ez bootscreens true
 * and to join the hotel's own Wi-Fi right away (result: settings get global amadi_wifi_move): ... --ez wifimove true
 * Setting the room from the Mac (find-tvs / set-room) also updates the running launcher,
 * the TV name and the sheet's TVs tab, so the 15-minute sheet check doesn't put it back.
 * Protected by the DUMP permission, which only the ADB shell (not apps) holds.
 */
package com.omeda.arc;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;

public class AmadiSetupReceiver extends BroadcastReceiver {
    @Override
    public void onReceive(Context context, Intent intent) {
        // Same file and key prefix the Flutter shared_preferences plugin uses.
        SharedPreferences p = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE);
        SharedPreferences.Editor e = p.edit();
        String room = intent.getStringExtra("room");
        boolean roomSet = false;
        if (room != null && !room.trim().isEmpty()) {
            String clean = room.trim().replaceAll("[^A-Za-z0-9 _.-]", "");
            if (!clean.isEmpty()) {
                e.putString("flutter.amadi_room", clean);
                // The launcher sends this room to the TVs tab, then clears the flag.
                e.putString("flutter.amadi_room_push", "1");
                roomSet = true;
            }
        }
        String zoom = intent.getStringExtra("zoom");
        if (zoom != null && !zoom.trim().isEmpty()) e.putString("flutter.amadi_ui_zoom", zoom.trim());
        if (intent.getBooleanExtra("setup", false)) e.putString("flutter.amadi_run_setup", "1");
        e.commit();
        if (roomSet) AmadiBridge.roomChangedFromAdb();
        if (intent.getBooleanExtra("update", false)) AmadiUpdater.checkAsync(context, true);
        if (intent.getBooleanExtra("poweron", false)) AmadiCvtePower.applyAsync(context);
        if (intent.getBooleanExtra("wifimove", false)) AmadiWifiService.start(context.getApplicationContext(), true);
        if (intent.getBooleanExtra("bootscreens", false)) {
            final Context app = context.getApplicationContext();
            new Thread(() -> AmadiBootScreens.apply(app, true)).start();
        }
        setResultData("ok");
    }
}
