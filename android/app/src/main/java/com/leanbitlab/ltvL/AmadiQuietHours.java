/*
 * Amadi additions to Arc Launcher (GPL-3.0-or-later).
 * Quiet hours: between the quiet start and end times (default 22:00 to 06:00) the TV
 * volume can't go above the quiet volume limit. If it does (remote, app, lag), it is
 * brought back down to the limit and a short, friendly message is shown.
 * Checked when the volume changes and every 2 seconds by the Wi-Fi service.
 */
package com.omeda.arc;

import android.content.Context;
import android.content.SharedPreferences;
import android.media.AudioManager;
import android.os.Handler;
import android.os.Looper;
import android.widget.Toast;

import java.util.Calendar;

public class AmadiQuietHours {
    private static long lastToast = 0;

    @SuppressWarnings("deprecation")
    private static String pref(Context c, String key, String def) {
        try {
            SharedPreferences p = c.getSharedPreferences("FlutterSharedPreferences",
                    Context.MODE_PRIVATE | Context.MODE_MULTI_PROCESS);
            return p.getString("flutter." + key, def);
        } catch (Throwable t) {
            return def;
        }
    }

    /** Minutes after midnight for "HH:MM", or -1. */
    static int minutes(String hhmm) {
        try {
            String[] p = hhmm.trim().split(":");
            int h = Integer.parseInt(p[0].trim());
            int m = p.length > 1 ? Integer.parseInt(p[1].trim()) : 0;
            if (h < 0 || h > 23 || m < 0 || m > 59) return -1;
            return h * 60 + m;
        } catch (Exception e) {
            return -1;
        }
    }

    static String label(int min) {
        int h = min / 60, m = min % 60;
        String ap = h < 12 ? "AM" : "PM";
        int h12 = h % 12 == 0 ? 12 : h % 12;
        return m == 0 ? h12 + " " + ap : h12 + ":" + (m < 10 ? "0" : "") + m + " " + ap;
    }

    static boolean inQuietHours(int start, int end) {
        Calendar n = Calendar.getInstance();
        int now = n.get(Calendar.HOUR_OF_DAY) * 60 + n.get(Calendar.MINUTE);
        if (start == end) return false;
        return start < end ? (now >= start && now < end) : (now >= start || now < end);
    }

    /** The quiet-hours volume limit right now (capped to the TV's maximum), or -1 if none. */
    static int limitNow(Context c, AudioManager am) {
        try {
            String lim = pref(c, "amadi_quiet_volume", "20");
            if (lim == null || lim.trim().isEmpty()) return -1;
            int start = minutes(pref(c, "amadi_quiet_start", "22:00"));
            int end = minutes(pref(c, "amadi_quiet_end", "06:00"));
            if (start < 0 || end < 0 || !inQuietHours(start, end)) return -1;
            if (System.currentTimeMillis() < 1767225600000L) return -1;
            int max = am.getStreamMaxVolume(AudioManager.STREAM_MUSIC);
            return Math.max(0, Math.min(Integer.parseInt(lim.trim()), max));
        } catch (Throwable t) {
            return -1;
        }
    }

    /** Shows the short quiet-hours message (at most once every 10 seconds). */
    static void notifyLimited(final Context c) {
        long now = System.currentTimeMillis();
        if (now - lastToast < 10000) return;
        lastToast = now;
        final String msg = "Quiet hours: volume is limited until " + label(minutes(pref(c, "amadi_quiet_end", "06:00"))) + ".";
        new Handler(Looper.getMainLooper()).post(() -> {
            try {
                Toast.makeText(c.getApplicationContext(), msg, Toast.LENGTH_LONG).show();
            } catch (Throwable ignored) {
            }
        });
    }

    /** Brings the volume down to the limit if it is above it during quiet hours. */
    static void check(final Context c) {
        try {
            String lim = pref(c, "amadi_quiet_volume", "20");
            if (lim == null || lim.trim().isEmpty()) return; // off
            int limit = Integer.parseInt(lim.trim());
            int start = minutes(pref(c, "amadi_quiet_start", "22:00"));
            int end = minutes(pref(c, "amadi_quiet_end", "06:00"));
            if (start < 0 || end < 0 || !inQuietHours(start, end)) return;
            if (System.currentTimeMillis() < 1767225600000L) return; // TV clock not set yet
            AudioManager am = (AudioManager) c.getSystemService(Context.AUDIO_SERVICE);
            if (am == null) return;
            int max = am.getStreamMaxVolume(AudioManager.STREAM_MUSIC);
            limit = Math.max(0, Math.min(limit, max));
            if (am.getStreamVolume(AudioManager.STREAM_MUSIC) <= limit) return;
            am.setStreamVolume(AudioManager.STREAM_MUSIC, limit, 0);
            long now = System.currentTimeMillis();
            if (now - lastToast < 10000) return;
            lastToast = now;
            final String msg = "Quiet hours: volume is limited until " + label(end) + ".";
            new Handler(Looper.getMainLooper()).post(() -> {
                try {
                    Toast.makeText(c.getApplicationContext(), msg, Toast.LENGTH_LONG).show();
                } catch (Throwable ignored) {
                }
            });
        } catch (Throwable ignored) {
        }
    }
}
