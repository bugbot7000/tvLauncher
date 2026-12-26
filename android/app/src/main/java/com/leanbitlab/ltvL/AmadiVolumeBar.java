/*
 * Amadi additions to Arc Launcher (GPL-3.0-or-later).
 * The volume bar ("A"): a solid dark pill glued to the right edge of the screen, with the
 * volume number on top, a gold bar filling from the bottom and a speaker at the foot.
 * Drawn by the remote-volume service as an accessibility overlay, so it shows over any app.
 * Sizes are in design units for a 1920x1080 screen, scaled to the real screen.
 */
package com.omeda.arc;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.PixelFormat;
import android.graphics.RectF;
import android.graphics.Typeface;
import android.os.Handler;
import android.os.Looper;
import android.util.DisplayMetrics;
import android.view.Gravity;
import android.view.View;
import android.view.WindowManager;

final class AmadiVolumeBar extends View {
    private static final int GOLD = 0xFFFFC225, EDGE = 0x66F3D9A4, PANEL = 0xFF121718, TRACK = 0x2EFFFFFF;
    private final float s; // design px -> screen px
    private final Paint p = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Handler h = new Handler(Looper.getMainLooper());
    private final Runnable hide = () -> animate().alpha(0f).setDuration(300).withEndAction(() -> setVisibility(GONE)).start();
    private int level, max = 100, limit = -1;
    private boolean muted;

    private AmadiVolumeBar(Context c, float scale) {
        super(c);
        s = scale;
        setVisibility(GONE);
    }

    /** Adds the (hidden) bar to the screen. Returns null if the overlay can't be added. */
    static AmadiVolumeBar attach(Context service) {
        try {
            WindowManager wm = (WindowManager) service.getSystemService(Context.WINDOW_SERVICE);
            DisplayMetrics dm = new DisplayMetrics();
            wm.getDefaultDisplay().getRealMetrics(dm);
            float scale = Math.min(dm.widthPixels / 1920f, dm.heightPixels / 1080f);
            AmadiVolumeBar bar = new AmadiVolumeBar(service, scale);
            WindowManager.LayoutParams lp = new WindowManager.LayoutParams(
                    Math.round(120 * scale), Math.round(440 * scale),
                    WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
                    WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE | WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE
                            | WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
                    PixelFormat.TRANSLUCENT);
            // Just under the place of the quiet-hours card.
            lp.gravity = Gravity.END | Gravity.TOP;
            lp.y = Math.round(350 * scale);
            wm.addView(bar, lp);
            return bar;
        } catch (Throwable t) {
            return null;
        }
    }

    /** Shows the bar with the current volume for 2.5 seconds. [limit] = quiet-hours limit or -1. */
    void show(int level, int max, boolean muted, int limit) {
        this.level = level;
        this.max = Math.max(1, max);
        this.muted = muted;
        this.limit = limit;
        h.removeCallbacks(hide);
        animate().cancel();
        setAlpha(1f);
        setVisibility(VISIBLE);
        invalidate();
        h.postDelayed(hide, 2500);
    }

    @Override
    protected void onDraw(Canvas c) {
        float w = getWidth(), ht = getHeight(), r = 30 * s;
        // Panel: rounded on the left, square against the screen edge.
        p.setStyle(Paint.Style.FILL);
        p.setColor(PANEL);
        c.drawRoundRect(new RectF(0, 0, w + r, ht), r, r, p);
        // The thin gold edge of the message cards.
        p.setStyle(Paint.Style.STROKE);
        p.setStrokeWidth(2 * s);
        p.setColor(EDGE);
        c.drawRoundRect(new RectF(s, s, w + r, ht - s), r, r, p);
        p.setStyle(Paint.Style.FILL);
        // Number.
        p.setColor(0xFFFFFFFF);
        p.setTextAlign(Paint.Align.CENTER);
        p.setTextSize(38 * s);
        p.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        String num = muted ? "0" : String.valueOf(level);
        c.drawText(num, w / 2, 30 * s + 38 * s * 0.76f, p);
        // Track and gold fill.
        float tw = 16 * s, tx = (w - tw) / 2, top = 30 * s + 38 * s + 22 * s, bottom = ht - 26 * s - 40 * s - 22 * s;
        p.setColor(TRACK);
        c.drawRoundRect(new RectF(tx, top, tx + tw, bottom), tw / 2, tw / 2, p);
        float f = muted ? 0 : Math.min(1f, level / (float) max);
        if (f > 0) {
            p.setColor(GOLD);
            float fh = Math.max(tw, (bottom - top) * f);
            c.drawRoundRect(new RectF(tx, bottom - fh, tx + tw, bottom), tw / 2, tw / 2, p);
        }
        if (limit >= 0) {
            // Quiet hours: a small mark at the highest allowed level.
            float y = bottom - (bottom - top) * Math.min(1f, limit / (float) max);
            p.setColor(0xFFFFFFFF);
            c.drawRect(tx - 8 * s, y - 1.5f * s, tx + tw + 8 * s, y + 1.5f * s, p);
        }
        // Speaker icon (24-unit icon drawn at 40 px).
        float is = 40 * s / 24f, ix = (w - 40 * s) / 2, iy = ht - 26 * s - 40 * s;
        c.save();
        c.translate(ix, iy);
        c.scale(is, is);
        p.setStyle(Paint.Style.STROKE);
        p.setStrokeWidth(1.8f);
        p.setStrokeCap(Paint.Cap.ROUND);
        p.setStrokeJoin(Paint.Join.ROUND);
        p.setColor(0xFFFFFFFF);
        Path sp = new Path();
        sp.moveTo(4, 9); sp.lineTo(4, 15); sp.lineTo(8, 15); sp.lineTo(13, 19); sp.lineTo(13, 5); sp.lineTo(8, 9); sp.close();
        c.drawPath(sp, p);
        if (muted) {
            c.drawLine(16, 9, 22, 15, p);
            c.drawLine(22, 9, 16, 15, p);
        } else {
            c.drawArc(new RectF(12, 8, 20, 16), -50, 100, false, p);
            if (f > .5f) c.drawArc(new RectF(11, 4.5f, 26, 19.5f), -50, 100, false, p);
        }
        c.restore();
    }
}
