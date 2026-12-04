/*
 * Amadi additions to Arc Launcher (GPL-3.0-or-later).
 * Asks for a message card ("quiet" or "dinner") from any process. The card is drawn by the
 * remote-volume service (main process); if that isn't running, a plain Android message
 * shows instead.
 */
package com.omeda.arc;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.widget.Toast;

public class AmadiCards extends BroadcastReceiver {
    static void show(Context c, String kind) {
        try {
            c.sendBroadcast(new Intent(c, AmadiCards.class).putExtra("kind", kind));
        } catch (Throwable ignored) {
        }
    }

    @SuppressWarnings("deprecation")
    private static String pref(Context c, String key, String def) {
        SharedPreferences p = c.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE | Context.MODE_MULTI_PROCESS);
        String v = p.getString("flutter." + key, def);
        return v == null ? def : v;
    }

    /** Title and second line for each card. */
    static String[] text(Context c, String kind) {
        if ("dinner".equals(kind)) {
            int at = AmadiQuietHours.minutes(pref(c, "amadi_dinner_time", "22:15"));
            String dial = pref(c, "amadi_restaurant", "Dial 77").trim();
            String sub = "Last orders " + AmadiQuietHours.label(((at < 0 ? 1335 : at) + 15) % 1440)
                    + (dial.isEmpty() ? "" : "  ·  " + dial + " for dinner");
            return new String[]{"Kitchen closes in 15 minutes", sub};
        }
        return new String[]{"Quiet hours",
                "Volume is limited until " + AmadiQuietHours.label(AmadiQuietHours.minutes(pref(c, "amadi_quiet_end", "07:00")))};
    }

    @Override
    public void onReceive(Context context, Intent intent) {
        String kind = intent.getStringExtra("kind");
        if (kind == null) return;
        AmadiKeyService svc = AmadiKeyService.instance;
        if (svc != null && svc.showCard(kind)) return;
        String[] t = text(context, kind);
        Toast.makeText(context.getApplicationContext(), t[0] + ". " + t[1] + ".", Toast.LENGTH_LONG).show();
    }
}
