/*
 * Amadi additions to Arc Launcher (GPL-3.0-or-later).
 * Message cards shown over any app, in the launcher's style ("A: floating"): a dark card
 * with a thin gold outline, a gold icon, a title and a line under it. Slides in from the
 * right edge, stays a few seconds, slides back out. Drawn by the remote-volume service
 * as an accessibility overlay. Sizes are design units for 1920x1080, scaled to the screen.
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
import android.view.animation.AccelerateInterpolator;
import android.view.animation.OvershootInterpolator;

final class AmadiCardView extends View {
    static final int ICON_FORK = 0, ICON_MOON = 1;
    private static final int GOLD = 0xFFF3D9A4, PANEL = 0xFF121718, OUTLINE = 0x66F3D9A4;
    private final float s;
    /** Space between the card and the screen's right edge (the card slides in across it). */
    private final float margin;
    private final Paint p = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Handler h = new Handler(Looper.getMainLooper());
    private String title = "", sub = "";
    private int icon = ICON_FORK;
    private float cardW = 470, cardH = 120; // design units

    private final Runnable hide = () -> animate().translationX(getWidth()).setDuration(450)
            .setInterpolator(new AccelerateInterpolator()).withEndAction(() -> setVisibility(GONE)).start();

    private AmadiCardView(Context c, float scale, float marginDesign) {
        super(c);
        s = scale;
        margin = marginDesign;
        setVisibility(GONE);
    }

    /** Adds a hidden card to the screen. [gravity] e.g. TOP|END; [y] from the top, design units. */
    static AmadiCardView attach(Context service, int gravity, float marginDesign, float yDesign) {
        try {
            WindowManager wm = (WindowManager) service.getSystemService(Context.WINDOW_SERVICE);
            DisplayMetrics dm = new DisplayMetrics();
            wm.getDefaultDisplay().getRealMetrics(dm);
            float scale = Math.min(dm.widthPixels / 1920f, dm.heightPixels / 1080f);
            AmadiCardView v = new AmadiCardView(service, scale, marginDesign);
            WindowManager.LayoutParams lp = new WindowManager.LayoutParams(
                    WindowManager.LayoutParams.WRAP_CONTENT, WindowManager.LayoutParams.WRAP_CONTENT,
                    WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
                    WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE | WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE
                            | WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
                    PixelFormat.TRANSLUCENT);
            lp.gravity = gravity;
            lp.y = Math.round(yDesign * scale);
            wm.addView(v, lp);
            return v;
        } catch (Throwable t) {
            return null;
        }
    }

    void show(String title, String sub, int icon, long millis) {
        this.title = title;
        this.sub = sub;
        this.icon = icon;
        // Card width from the text: padding 30 + icon 46 + gap 22 + text + padding 30.
        p.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        p.setTextSize(30);
        float tw = p.measureText(title);
        p.setTypeface(Typeface.DEFAULT);
        p.setTextSize(24);
        tw = Math.max(tw, p.measureText(sub));
        cardW = Math.max(420, 30 + 46 + 22 + tw + 34);
        cardH = 120;
        h.removeCallbacks(hide);
        animate().cancel();
        setVisibility(VISIBLE);
        requestLayout();
        post(() -> {
            setTranslationX(getWidth());
            animate().translationX(0).setDuration(700).setInterpolator(new OvershootInterpolator(1.1f)).start();
        });
        h.postDelayed(hide, millis);
    }

    @Override
    protected void onMeasure(int wSpec, int hSpec) {
        setMeasuredDimension(Math.round((cardW + margin) * s) + 2, Math.round(cardH * s) + 2);
    }

    @Override
    protected void onDraw(Canvas c) {
        c.save();
        c.scale(s, s);
        RectF r = new RectF(1, 1, cardW, cardH);
        p.setStyle(Paint.Style.FILL);
        p.setColor(PANEL);
        c.drawRoundRect(r, 22, 22, p);
        p.setStyle(Paint.Style.STROKE);
        p.setStrokeWidth(1.5f);
        p.setColor(OUTLINE);
        c.drawRoundRect(r, 22, 22, p);
        // Icon (24-unit icon at 46 px), gold outline style.
        float isz = icon == ICON_MOON ? 42 : 46;
        c.save();
        c.translate(30, (cardH - isz) / 2);
        c.scale(isz / 24f, isz / 24f);
        p.setStrokeWidth(1.6f);
        p.setStrokeCap(Paint.Cap.ROUND);
        p.setStrokeJoin(Paint.Join.ROUND);
        p.setColor(GOLD);
        Path ip = new Path();
        if (icon == ICON_MOON) {
            // Crescent moon.
            ip.addCircle(11, 12, 8, Path.Direction.CW);
            Path cut = new Path();
            cut.addCircle(15.5f, 8.5f, 6.5f, Path.Direction.CW);
            ip.op(cut, Path.Op.DIFFERENCE);
        } else {
            // Knife and fork.
            ip.moveTo(7, 3); ip.lineTo(7, 21);
            ip.moveTo(5, 3); ip.lineTo(5, 7); ip.quadTo(5, 9, 7, 9); ip.quadTo(9, 9, 9, 7); ip.lineTo(9, 3);
            ip.moveTo(17, 21); ip.lineTo(17, 3); ip.cubicTo(15, 4, 14, 6.5f, 14, 10); ip.cubicTo(14, 11.5f, 15, 12, 17, 12);
        }
        c.drawPath(ip, p);
        c.restore();
        // Text.
        float tx = 30 + 46 + 22;
        p.setStyle(Paint.Style.FILL);
        p.setColor(0xFFFFFFFF);
        p.setTextAlign(Paint.Align.LEFT);
        p.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        p.setTextSize(30);
        c.drawText(title, tx, cardH / 2 - 6, p);
        p.setTypeface(Typeface.DEFAULT);
        p.setTextSize(24);
        p.setColor(0xD9FFFFFF);
        c.drawText(sub, tx, cardH / 2 + 30, p);
        c.restore();
    }
}
