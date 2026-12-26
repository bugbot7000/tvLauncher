/*
 * Amadi additions to Arc Launcher (GPL-3.0-or-later).
 * Message cards shown over any app, all in one look: a dark card with a thin gold edge, a
 * small moving beach scene, a title in the home screen's lettering and a line or two under it.
 * Tall ("postcard"): sunset and restaurant closing. Wide: quiet hours.
 * On the home screen with a promo, a tall card takes exactly the promo's place, and a wide
 * one sits on the promo's top part.
 * Slides up into place, stays, and leaves by itself. Drawn by the remote-volume service as an
 * accessibility overlay. Sizes are design units for 1920x1080, scaled to the screen.
 */
package com.omeda.arc;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.PixelFormat;
import android.graphics.RectF;
import android.graphics.Typeface;
import android.os.SystemClock;
import android.util.DisplayMetrics;
import android.view.Gravity;
import android.view.View;
import android.view.WindowManager;
import android.view.animation.PathInterpolator;

import java.util.ArrayList;
import java.util.List;

final class AmadiCardView extends View {
    private static final int YELLOW = 0xFFFFC225, PANEL = 0xFF121718, EDGE = 0x66F3D9A4;
    private static final float RADIUS = 30, PAD = 48, IN = 1.05f, OUT = .6f; // PAD: room for the shadow and the slide
    private static final PathInterpolator EASE_OUT = new PathInterpolator(.16f, 1, .3f, 1), EASE_IN = new PathInterpolator(.6f, 0, .85f, .2f);

    /** The home screen shows a promo right now (told by the launcher). */
    static volatile boolean besidePromo = false;

    private final float s;
    private final WindowManager wm;
    private final WindowManager.LayoutParams lp;
    private final Paint p = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Path clip = new Path();
    private final RectF box = new RectF();
    private final Typeface serif, sans, medium;
    private AmadiCardScene scene;
    private boolean tall;
    private List<String> title = new ArrayList<>();
    private String[] lines = {};
    private float w, h, artW, artH, titleSize, titleStep, lineSize, lineStep, textX, titleY, linesY, length;
    private long start;

    AmadiCardView(Context c, float scale, WindowManager wm, WindowManager.LayoutParams lp) {
        super(c);
        s = scale;
        this.wm = wm;
        this.lp = lp;
        serif = font(c, "PlayfairDisplay-Regular", Typeface.SERIF);
        sans = font(c, "Roboto-Regular", Typeface.SANS_SERIF);
        medium = font(c, "Roboto-Medium", Typeface.create("sans-serif-medium", Typeface.NORMAL));
        setVisibility(GONE);
    }

    private static Typeface font(Context c, String name, Typeface otherwise) {
        try {
            return Typeface.createFromAsset(c.getAssets(), "flutter_assets/assets/fonts/" + name + ".ttf");
        } catch (Throwable t) {
            return otherwise;
        }
    }

    /** Adds a hidden card to the screen, or returns null if that isn't possible. */
    static AmadiCardView attach(Context service) {
        try {
            WindowManager wm = (WindowManager) service.getSystemService(Context.WINDOW_SERVICE);
            DisplayMetrics dm = new DisplayMetrics();
            wm.getDefaultDisplay().getRealMetrics(dm);
            float scale = Math.min(dm.widthPixels / 1920f, dm.heightPixels / 1080f);
            WindowManager.LayoutParams lp = new WindowManager.LayoutParams(1, 1,
                    WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
                    WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE | WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE
                            | WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN | WindowManager.LayoutParams.FLAG_HARDWARE_ACCELERATED,
                    PixelFormat.TRANSLUCENT);
            lp.gravity = Gravity.TOP | Gravity.END;
            AmadiCardView v = new AmadiCardView(service, scale, wm, lp);
            wm.addView(v, lp);
            return v;
        } catch (Throwable t) {
            return null;
        }
    }

    /** A tall card is on screen: a wide one shouldn't take its place. */
    boolean showingTall() {
        return tall && getVisibility() == VISIBLE;
    }

    /** [lines]: words between stars are yellow. [seconds]: how long it is on screen, in all. */
    void show(int sceneKind, boolean tall, String title, String[] lines, float seconds) {
        lay(sceneKind, tall, tall && besidePromo, title, lines, seconds);
        // Right edge at 80 (the promo's too); a wide card is a little inside the promo.
        float right = !tall && besidePromo ? 100 : 80, top = !besidePromo ? 122 : tall ? 54 : 74;
        lp.width = Math.round((w + 2 * PAD) * s);
        lp.height = Math.round((h + 2 * PAD) * s);
        lp.x = Math.round((right - PAD) * s);
        lp.y = Math.round((top - PAD) * s);
        start = SystemClock.uptimeMillis();
        setVisibility(VISIBLE);
        try {
            wm.updateViewLayout(this, lp);
        } catch (Throwable t) {
            setVisibility(GONE);
            return;
        }
        invalidate();
    }

    /** Works out every size and position. [big]: as large as the promo poster. */
    void lay(int sceneKind, boolean tall, boolean big, String title, String[] lines, float seconds) {
        this.tall = tall;
        this.lines = lines;
        length = seconds;
        scene = new AmadiCardScene(sceneKind);
        titleSize = big ? 60 : tall ? 46 : 36;
        titleStep = big ? 68 : tall ? 54 : 42;
        lineSize = big ? 34 : tall ? 28 : 26;
        lineStep = big ? 46 : tall ? 38 : 35;
        float gap = big ? 18 : tall ? 12 : 10;
        if (tall) {
            w = big ? 540 : 400;
            artW = w;
            artH = big ? 640 : 360;
            textX = big ? 44 : 32;
            this.title = wrap(title, w - 2 * textX);
            titleY = artH + (big ? 42 : 28);
            linesY = titleY + this.title.size() * titleStep + gap;
            h = big ? 960 : linesY + lines.length * lineStep + 34;
        } else {
            w = 500;
            h = 200;
            artW = 150;
            artH = h;
            textX = artW + 30;
            this.title = wrap(title, w - textX - 24);
            titleY = (h - this.title.size() * titleStep - gap - lines.length * lineStep) / 2;
            linesY = titleY + this.title.size() * titleStep + gap;
        }
        box.set(0, 0, w, h);
        clip.reset();
        clip.addRoundRect(box, RADIUS, RADIUS, Path.Direction.CW);
    }

    /** One line, or two of about the same length. */
    private List<String> wrap(String text, float max) {
        p.setTypeface(serif);
        p.setTextSize(titleSize);
        List<String> out = new ArrayList<>();
        int best = -1;
        float least = Float.MAX_VALUE;
        if (p.measureText(text) > max) {
            for (int i = text.indexOf(' '); i > 0; i = text.indexOf(' ', i + 1)) {
                float longest = Math.max(p.measureText(text, 0, i), p.measureText(text, i + 1, text.length()));
                if (longest < least) {
                    least = longest;
                    best = i;
                }
            }
        }
        if (best < 0) {
            out.add(text);
        } else {
            out.add(text.substring(0, best));
            out.add(text.substring(best + 1));
        }
        return out;
    }

    @Override
    protected void onDraw(Canvas c) {
        float t = (SystemClock.uptimeMillis() - start) / 1000f;
        if (t >= length) {
            post(() -> {
                if ((SystemClock.uptimeMillis() - start) / 1000f >= length) setVisibility(GONE);
            });
            return;
        }
        float in = EASE_OUT.getInterpolation(Math.min(1, t / IN));
        float out = EASE_IN.getInterpolation(Math.max(0, Math.min(1, (t - length + OUT) / OUT)));
        float alpha = in * (1 - out);
        // The view's own alpha: the TV's graphics chip fades the finished card as a whole.
        if (getAlpha() != alpha) setAlpha(alpha);
        c.save();
        c.scale(s, s);
        c.translate(PAD, PAD + 44 * (1 - in) + 36 * out);
        float z = .96f + .04f * in - .02f * out;
        c.scale(z, z, w / 2, h / 2);
        paint(c, t);
        c.restore();
        // Every frame while it moves in or out, then about 30 a second: enough for the slow scene.
        if (t < IN + 1 || t > length - OUT - .1f) postInvalidateOnAnimation();
        else postInvalidateDelayed(33);
    }

    /** The finished card at [t] seconds, from 0,0 to w,h. */
    void paint(Canvas c, float t) {
        p.setShader(null);
        p.setStyle(Paint.Style.FILL);
        p.setColor(0x26000000);
        c.drawRoundRect(0, 8, w, h + 8, RADIUS, RADIUS, p);
        p.setStyle(Paint.Style.STROKE);
        p.setStrokeWidth(6);
        for (int i = 0; i < 6; i++) { // soft shadow
            float d = 3 + i * 6;
            p.setColor((0x26 - i * 6) << 24);
            c.drawRoundRect(-d, 8 - d, w + d, h + 8 + d, RADIUS + d, RADIUS + d, p);
        }
        p.setStyle(Paint.Style.FILL);
        p.setColor(PANEL);
        c.drawRoundRect(box, RADIUS, RADIUS, p);
        c.save();
        c.clipPath(clip);
        c.clipRect(0, 0, artW, artH);
        scene.draw(c, artW, artH, t, length);
        c.restore();
        p.setStyle(Paint.Style.STROKE);
        p.setStrokeWidth(2);
        p.setColor(PANEL); // hides the clip's hard edge
        c.drawRoundRect(box, RADIUS, RADIUS, p);
        p.setColor(EDGE);
        c.drawRoundRect(box, RADIUS, RADIUS, p);
        p.setStyle(Paint.Style.FILL);
        float a = EASE_OUT.getInterpolation(Math.max(0, Math.min(1, (t - .45f) / 1.05f)));
        for (int i = 0; i < title.size(); i++) text(c, title.get(i), titleY + i * titleStep + 18 * (1 - a), titleStep, serif, titleSize, 0xFFFFFFFF, a);
        a = EASE_OUT.getInterpolation(Math.max(0, Math.min(1, (t - .75f) / 1.05f)));
        for (int i = 0; i < lines.length; i++) text(c, lines[i], linesY + i * lineStep + 18 * (1 - a), lineStep, sans, lineSize, 0xD9FFFFFF, a);
    }

    /** One line of text, in the middle of a row that starts at [top]; parts between stars in yellow. */
    private void text(Canvas c, String line, float top, float step, Typeface face, float size, int color, float alpha) {
        if (alpha <= 0) return;
        p.setTextSize(size);
        p.setTypeface(face);
        Paint.FontMetrics m = p.getFontMetrics();
        float y = top + (step - m.ascent - m.descent) / 2, x = textX;
        String[] parts = line.split("\\*", -1);
        for (int i = 0; i < parts.length; i++) {
            boolean mark = i % 2 == 1;
            p.setTypeface(mark ? medium : face);
            p.setColor(mark ? YELLOW : color);
            p.setAlpha(Math.round((mark ? 255 : color >>> 24) * alpha));
            c.drawText(parts[i], x, y, p);
            x += p.measureText(parts[i]);
        }
    }

    float cardWidth() { return w; }

    float cardHeight() { return h; }
}
