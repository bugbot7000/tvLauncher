/*
 * Amadi additions to Arc Launcher (GPL-3.0-or-later).
 * Restaurant reminder: daily at the reminder time (default 22:15) a short message that the
 * kitchen closes in 15 minutes. When the launcher's home screen is in front it shows its own
 * card; otherwise (an app is open) this shows a plain Android message over the app.
 * Checked every 2 seconds by the Wi-Fi service.
 */
package com.omeda.arc;

import android.content.Context;
import android.content.SharedPreferences;
import android.os.Handler;
import android.os.Looper;
import android.widget.Toast;

import java.util.Calendar;

public class AmadiDinnerReminder {
    private static int shownDay = 0;

    @SuppressWarnings("deprecation")
    private static SharedPreferences flutter(Context c) {
        return c.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE | Context.MODE_MULTI_PROCESS);
    }

    static void check(final Context c) {
        try {
            if (System.currentTimeMillis() < 1767225600000L) return; // TV clock not set yet
            SharedPreferences p = flutter(c);
            String t = p.getString("flutter.amadi_dinner_time", "22:15");
            if (t == null || t.trim().isEmpty()) return; // off
            int at = AmadiQuietHours.minutes(t);
            if (at < 0) return;
            Calendar n = Calendar.getInstance();
            int now = n.get(Calendar.HOUR_OF_DAY) * 60 + n.get(Calendar.MINUTE);
            int day = n.get(Calendar.YEAR) * 1000 + n.get(Calendar.DAY_OF_YEAR);
            if (now != at || shownDay == day) return;
            shownDay = day;
            // The home screen shows its own card.
            if (p.getBoolean("flutter.amadi_home_visible", false)) return;
            String dial = p.getString("flutter.amadi_restaurant", "Dial 77");
            final String msg = "Kitchen closes in 15 minutes. Last orders " + AmadiQuietHours.label((at + 15) % 1440)
                    + (dial == null || dial.trim().isEmpty() ? "." : ". " + dial.trim() + " for dinner.");
            new Handler(Looper.getMainLooper()).post(() -> {
                try {
                    // Two long messages in a row: about 7 seconds on screen.
                    Toast.makeText(c.getApplicationContext(), msg, Toast.LENGTH_LONG).show();
                    Toast.makeText(c.getApplicationContext(), msg, Toast.LENGTH_LONG).show();
                } catch (Throwable ignored) {
                }
            });
        } catch (Throwable ignored) {
        }
    }
}
