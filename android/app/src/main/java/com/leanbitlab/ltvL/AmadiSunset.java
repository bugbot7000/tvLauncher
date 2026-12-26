/*
 * Amadi additions to Arc Launcher (GPL-3.0-or-later).
 * Sunset message: every day 15 minutes before the sun goes down. The time is worked out on
 * the TV (NOAA's formula) from the same place as the weather, so it needs no internet.
 * Checked every 2 seconds by the Wi-Fi service.
 */
package com.omeda.arc;

import android.content.Context;
import android.content.SharedPreferences;

import java.util.Calendar;
import java.util.TimeZone;

public class AmadiSunset {
    static final int BEFORE = 15;
    private static int shownDay = 0;

    /** Sunset in minutes after midnight, UTC, for day [n] of the year (0 = January 1); -1 where the sun doesn't set. */
    static double utcMinutes(int n, double lat, double lon) {
        double r = Math.PI / 180, g = 2 * Math.PI / 365 * (n + .5);
        double eq = 229.18 * (.000075 + .001868 * Math.cos(g) - .032077 * Math.sin(g) - .014615 * Math.cos(2 * g) - .040849 * Math.sin(2 * g));
        double de = .006918 - .399912 * Math.cos(g) + .070257 * Math.sin(g) - .006758 * Math.cos(2 * g) + .000907 * Math.sin(2 * g)
                - .002697 * Math.cos(3 * g) + .00148 * Math.sin(3 * g);
        double x = Math.cos(90.833 * r) / (Math.cos(lat * r) * Math.cos(de)) - Math.tan(lat * r) * Math.tan(de);
        return x < -1 || x > 1 ? -1 : 720 - 4 * (lon - Math.acos(x) / r) - eq;
    }

    /** Today's sunset in minutes after midnight on the TV's clock, or -1. */
    @SuppressWarnings("deprecation")
    static int today(Context c) {
        SharedPreferences p = c.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE | Context.MODE_MULTI_PROCESS);
        double lat = number(p.getString("flutter.amadi_weather_lat", null), 15.55);
        double lon = number(p.getString("flutter.amadi_weather_lon", null), 73.75);
        double utc = utcMinutes(Calendar.getInstance().get(Calendar.DAY_OF_YEAR) - 1, lat, lon);
        if (utc < 0) return -1;
        long offset = TimeZone.getDefault().getOffset(System.currentTimeMillis()) / 60000;
        return (int) Math.floorMod(Math.round(utc) + offset, 1440L);
    }

    private static double number(String s, double otherwise) {
        try {
            return Double.parseDouble(s.trim());
        } catch (Exception e) {
            return otherwise;
        }
    }

    static void check(Context c) {
        try {
            if (System.currentTimeMillis() < 1767225600000L) return; // TV clock not set yet
            Calendar n = Calendar.getInstance();
            int now = n.get(Calendar.HOUR_OF_DAY) * 60 + n.get(Calendar.MINUTE);
            int day = n.get(Calendar.YEAR) * 1000 + n.get(Calendar.DAY_OF_YEAR);
            if (shownDay == day) return;
            int set = today(c);
            if (set < BEFORE || now != set - BEFORE) return;
            shownDay = day;
            AmadiCards.show(c, "sunset");
        } catch (Throwable ignored) {
        }
    }
}
