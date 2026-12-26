/*
 * Amadi additions to Arc Launcher (GPL-3.0-or-later).
 * The small moving picture on the message cards: the same beach at another time of day.
 * SUN: the sun goes down into the sea. LAMPS: dinner by the sea. MOON: the moon comes up.
 * Drawn on a square of 100 units that covers the box it is given.
 */
package com.omeda.arc;

import android.graphics.Canvas;
import android.graphics.LinearGradient;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.RadialGradient;
import android.graphics.Shader;
import android.view.animation.PathInterpolator;

final class AmadiCardScene {
    static final int SUN = 0, LAMPS = 1, MOON = 2;
    private static final float HORIZON = 70;
    private static final float[][] GLINTS = {{76, 46}, {82, 34}, {88, 24}, {94, 14}}; // y, width
    private static final float[][] STARS = {{22, 14}, {74, 12}, {84, 34}, {18, 42}, {66, 52}, {34, 26}};
    private static final float[][] BULBS = {{6, 20}, {22, 27}, {38, 26}, {54, 19}, {70, 23.5f}, {86, 27}};
    private static final PathInterpolator SINK = new PathInterpolator(.35f, 0, .5f, 1), RISE = new PathInterpolator(.2f, .6f, .3f, 1);

    private final int kind, bright;
    private final Paint p = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Shader sky, dusk, sea, ball, halo;
    private final Path crescent = new Path(), roof = new Path(), wire = new Path(), flame = new Path();

    AmadiCardScene(int kind) {
        this.kind = kind;
        sky = down(0, HORIZON, kind == SUN ? new int[]{0xFF33305F, 0xFF93497A, 0xFFEE7550, 0xFFFFC26B}
                : kind == LAMPS ? new int[]{0xFF14163A, 0xFF3C2A5C, 0xFF9C4A5C, 0xFFE88A58} : new int[]{0xFF080C24, 0xFF16204C, 0xFF33427E});
        sea = down(HORIZON, 100, kind == SUN ? new int[]{0xFF8D4260, 0xFF2A2450}
                : kind == LAMPS ? new int[]{0xFF5A3358, 0xFF1B1A3C} : new int[]{0xFF1F2B5C, 0xFF0A0F2A});
        dusk = down(0, HORIZON, 0xFF171A3E, 0xFF5A2F63, 0xFFC14F52, 0xFFF08A55);
        ball = down(-17, 17, 0xFFFFF3C4, 0xFFFFC225, 0xFFFF9D3C);
        bright = kind == SUN ? 0xFFFFD277 : kind == LAMPS ? 0xFFFFB865 : 0xFFE9DFC0;
        int g = kind == MOON ? 0xCDD6FF : 0xFFCF7A;
        halo = new RadialGradient(0, 0, 1, new int[]{0xCC000000 | g, 0x40000000 | g, g}, new float[]{0, .4f, 1}, Shader.TileMode.CLAMP);
        // Crescent moon, round its own centre.
        crescent.addCircle(0, 0, 17, Path.Direction.CW);
        Path cut = new Path();
        cut.addCircle(9.5f, -7, 14.5f, Path.Direction.CW);
        crescent.op(cut, Path.Op.DIFFERENCE);
        roof.moveTo(27, 60);
        roof.quadTo(50, 33, 73, 60);
        roof.quadTo(61, 57, 50, 60);
        roof.quadTo(39, 57, 27, 60);
        roof.close();
        wire.moveTo(-4, 12);
        wire.quadTo(30, 36, 54, 15);
        wire.quadTo(78, 34, 104, 14);
        flame.moveTo(56, 70);
        flame.quadTo(58.5f, 73.5f, 56, 76);
        flame.quadTo(53.5f, 73.5f, 56, 70);
    }

    private static Shader down(float y0, float y1, int... colors) {
        return new LinearGradient(0, y0, 0, y1, colors, null, Shader.TileMode.CLAMP);
    }

    /** 0 to 1 and back, smoothly, every 2 x [half] seconds. */
    private static float wave(float t, float half, float delay) {
        return .5f - .5f * (float) Math.cos(Math.PI * (t + delay) / half);
    }

    private void fill(Shader shader, int color, float alpha) {
        p.setStyle(Paint.Style.FILL);
        p.setShader(shader);
        p.setColor(color);
        p.setAlpha(Math.round(255 * alpha));
    }

    private void glow(Canvas c, float x, float y, float r, float alpha) {
        c.save();
        c.translate(x, y);
        c.scale(r, r);
        fill(halo, 0xFF000000, alpha);
        c.drawCircle(0, 0, 1, p);
        c.restore();
    }

    /** Draws it over the box from 0,0 to [w],[h]; the caller clips. [t]: seconds so far, [length]: seconds in all. */
    void draw(Canvas c, float w, float h, float t, float length) {
        c.save();
        float k = Math.max(w, h) / 100;
        c.translate((w - 100 * k) / 2, (h - 100 * k) / 2);
        c.scale(k, k);
        fill(sky, 0xFF000000, 1);
        c.drawRect(0, 0, 100, HORIZON + .5f, p);
        if (kind == SUN) {
            float f = SINK.getInterpolation(Math.min(1, t / Math.max(1, length - .6f)));
            fill(dusk, 0xFF000000, .85f * f);
            c.drawRect(0, 0, 100, HORIZON + .5f, p);
            float y = 26 + 45 * f;
            glow(c, 50, y, 44, 1);
            c.save();
            c.translate(50, y);
            fill(ball, 0xFF000000, 1);
            c.drawCircle(0, 0, 17, p);
            c.restore();
        } else if (kind == MOON) {
            for (int i = 0; i < STARS.length; i++) {
                fill(null, 0xFFFFFFFF, .45f + .55f * wave(t, 1.8f, i * .7f));
                c.drawCircle(STARS[i][0], STARS[i][1], 1, p);
            }
            float y = 38 + 22 * (1 - RISE.getInterpolation(Math.min(1, t / Math.max(1, length * .7f))));
            glow(c, 50, y, 36, 1);
            c.save();
            c.translate(50, y);
            fill(null, 0xFFFBEEC6, 1);
            c.drawPath(crescent, p);
            c.restore();
        }
        fill(sea, 0xFF000000, 1);
        c.drawRect(0, HORIZON, 100, 100, p);
        fill(null, bright, .6f);
        c.drawRect(0, HORIZON, 100, HORIZON + .7f, p);
        for (int i = 0; i < GLINTS.length; i++) {
            float v = wave(t, 2.6f, i * .9f), half = GLINTS[i][1] / 2 * (.65f + .35f * v), x = 50 - 3 + 6 * v, y = GLINTS[i][0];
            fill(null, bright, .5f + .45f * v);
            c.drawRoundRect(x - half, y, x + half, y + 2, 1, 1, p);
        }
        if (kind == LAMPS) dinner(c, t);
        c.restore();
    }

    private void dinner(Canvas c, float t) {
        final int dark = 0xFF120F22;
        fill(null, dark, 1);
        c.drawRect(0, 88, 100, 100, p);
        c.drawPath(roof, p);
        p.setStyle(Paint.Style.STROKE);
        p.setStrokeCap(Paint.Cap.ROUND);
        p.setStrokeWidth(2);
        c.drawLine(50, 40, 50, 90, p);
        c.drawLine(37, 78, 63, 78, p);
        c.drawLine(40, 78, 40, 90, p);
        c.drawLine(60, 78, 60, 90, p);
        glow(c, 56, 74, 13, .45f + .55f * wave(t, 2.4f, 0));
        fill(null, 0xFFFFE9A8, 1);
        c.drawPath(flame, p);
        // The string of lamps, moving a little in the wind.
        c.save();
        c.rotate(-1.2f + 2.4f * wave(t, 4, 0), 50, 0);
        p.setColor(dark);
        p.setStyle(Paint.Style.STROKE);
        p.setStrokeWidth(1);
        c.drawPath(wire, p);
        for (int i = 0; i < BULBS.length; i++) {
            float a = .45f + .55f * wave(t, 2.4f, i * .8f);
            glow(c, BULBS[i][0], BULBS[i][1], 9, a);
            fill(null, 0xFFFFE9A8, a);
            c.drawCircle(BULBS[i][0], BULBS[i][1], 2.6f, p);
        }
        c.restore();
    }
}
