/*
 * Amadi additions to Arc Launcher (GPL-3.0-or-later).
 * Asks for a message card ("quiet", "dinner" or "sunset") from any process. The card is drawn by the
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

    /** Title, then the lines under it. Words between stars are yellow on the card. */
    static String[] text(Context c, String kind) {
        if ("dinner".equals(kind)) {
            int at = AmadiQuietHours.minutes(pref(c, "amadi_dinner_time", "22:15"));
            String last = "Last orders *" + clock(((at < 0 ? 1335 : at) + 15) % 1440) + "*";
            String dial = pref(c, "amadi_restaurant", "Dial 77").replace("*", "").trim();
            return dial.isEmpty() ? new String[]{"Kitchen closes in 15 minutes", last}
                    : new String[]{"Kitchen closes in 15 minutes", last, dial.replaceFirst("(\\d+)", "*$1*") + " for dinner"};
        }
        if ("sunset".equals(kind)) {
            int at = AmadiSunset.today(c);
            String where = "See it from the beach", title = "Sunset starts in " + AmadiSunset.BEFORE + " minutes";
            return at < 0 ? new String[]{title, where} : new String[]{title, "*" + clock(at) + "*", where};
        }
        int end = AmadiQuietHours.minutes(pref(c, "amadi_quiet_end", "07:00"));
        return new String[]{"Quiet hours", "Volume is limited until", "*" + clock(end < 0 ? 420 : end) + "*"};
    }

    /** "6:12 PM", "7:00 AM". */
    private static String clock(int min) {
        return (min / 60 % 12 == 0 ? 12 : min / 60 % 12) + (min % 60 < 10 ? ":0" : ":") + min % 60 + (min < 720 ? " AM" : " PM");
    }

    @Override
    public void onReceive(Context context, Intent intent) {
        String kind = intent.getStringExtra("kind");
        if (kind == null) return;
        AmadiKeyService svc = AmadiKeyService.instance;
        if (svc != null && svc.showCard(kind)) return;
        String[] t = text(context, kind);
        StringBuilder words = new StringBuilder(t[0]).append(".");
        for (int i = 1; i < t.length; i++) words.append(' ').append(t[i].replace("*", ""));
        Toast.makeText(context.getApplicationContext(), words + ".", Toast.LENGTH_LONG).show();
    }
}
