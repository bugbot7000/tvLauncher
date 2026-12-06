/*
 * Amadi additions to Arc Launcher (GPL-3.0-or-later).
 * Remote volume buttons, handled before any app sees them. Some apps (YouTube for
 * Android TV on these TVs) swallow the volume buttons, so the volume can't change and no
 * volume bar shows while they're open. This service takes Volume up/down/mute first and
 * sets the TV volume itself, with the normal volume bar, in every app.
 * During quiet hours it won't go above the quiet limit (see AmadiQuietHours).
 * Switched on through the TV's own ADB (AmadiDeviceOwner.enableKeyService).
 */
package com.omeda.arc;

import android.accessibilityservice.AccessibilityService;
import android.content.Context;
import android.media.AudioManager;
import android.view.KeyEvent;
import android.view.accessibility.AccessibilityEvent;

public class AmadiKeyService extends AccessibilityService {
    static volatile AmadiKeyService instance;
    /** SystemClock.uptimeMillis() of the last volume press (0 = none yet). */
    static volatile long lastKeyAt = 0;
    private AmadiVolumeBar bar;
    private AmadiCardView dinnerCard, quietCard;

    @Override
    protected void onServiceConnected() {
        super.onServiceConnected();
        bar = AmadiVolumeBar.attach(this);
        // Restaurant: top right. Quiet hours: just left of the volume bar, in the middle.
        dinnerCard = AmadiCardView.attach(this, android.view.Gravity.TOP | android.view.Gravity.END, 96, 122);
        quietCard = AmadiCardView.attach(this, android.view.Gravity.CENTER_VERTICAL | android.view.Gravity.END, 128, 0);
        instance = this;
    }

    @Override
    public void onDestroy() {
        instance = null;
        super.onDestroy();
    }

    /** Shows a message card; false if it can't be drawn. */
    boolean showCard(String kind) {
        String[] t = AmadiCards.text(this, kind);
        if ("dinner".equals(kind)) {
            if (dinnerCard == null) return false;
            dinnerCard.show(t[0], t[1], AmadiCardView.ICON_FORK, 10000);
            return true;
        }
        if (quietCard == null) return false;
        quietCard.show(t[0], t[1], AmadiCardView.ICON_MOON, 4000);
        AudioManager am = (AudioManager) getSystemService(Context.AUDIO_SERVICE);
        if (am != null) showBar(am, AmadiQuietHours.limitNow(this, am));
        return true;
    }

    /** Our own volume bar if it could be added; otherwise Android's. */
    private int ui() {
        return bar == null ? AudioManager.FLAG_SHOW_UI : 0;
    }

    private void showBar(AudioManager am, int limit) {
        if (bar == null) return;
        bar.show(am.getStreamVolume(AudioManager.STREAM_MUSIC), am.getStreamMaxVolume(AudioManager.STREAM_MUSIC),
                am.isStreamMute(AudioManager.STREAM_MUSIC), limit);
    }

    private final android.os.Handler h = new android.os.Handler(android.os.Looper.getMainLooper());
    private long downHeldSince = 0;
    /** Holding volume down: after a short pause, keeps lowering (about 3 s from 100 to 0). */
    private final Runnable downRepeat = new Runnable() {
        @Override
        public void run() {
            AudioManager am = (AudioManager) getSystemService(Context.AUDIO_SERVICE);
            if (am == null) return;
            int cur = am.getStreamVolume(AudioManager.STREAM_MUSIC);
            // Stop at 0, and never run on for more than 15 s (in case a release is missed).
            if (cur <= 0 || android.os.SystemClock.uptimeMillis() - downHeldSince > 15000) return;
            step(am, -2);
            h.postDelayed(this, 60);
        }
    };

    /** Sets the volume [delta] steps from where it is (within 0..max) and shows the bar. */
    private void step(AudioManager am, int delta) {
        int max = am.getStreamMaxVolume(AudioManager.STREAM_MUSIC);
        int cur = am.getStreamVolume(AudioManager.STREAM_MUSIC);
        int nv = Math.max(0, Math.min(max, cur + delta));
        if (nv != cur) am.setStreamVolume(AudioManager.STREAM_MUSIC, nv, ui());
        showBar(am, AmadiQuietHours.limitNow(this, am));
    }

    @Override
    protected boolean onKeyEvent(KeyEvent event) {
        int code = event.getKeyCode();
        if (code != KeyEvent.KEYCODE_VOLUME_UP && code != KeyEvent.KEYCODE_VOLUME_DOWN && code != KeyEvent.KEYCODE_VOLUME_MUTE) {
            return false; // every other button goes on as normal
        }
        lastKeyAt = android.os.SystemClock.uptimeMillis();
        try {
            AudioManager am = (AudioManager) getSystemService(Context.AUDIO_SERVICE);
            if (am == null) return false;
            boolean down = event.getAction() == KeyEvent.ACTION_DOWN;
            boolean first = down && event.getRepeatCount() == 0;
            if (code == KeyEvent.KEYCODE_VOLUME_DOWN) {
                if (first) {
                    step(am, -1);
                    downHeldSince = android.os.SystemClock.uptimeMillis();
                    h.removeCallbacks(downRepeat);
                    h.postDelayed(downRepeat, 400);
                } else if (!down) {
                    h.removeCallbacks(downRepeat);
                }
                // (Repeats from the remote, if any, are covered by the hold above.)
            } else if (code == KeyEvent.KEYCODE_VOLUME_UP) {
                if (down) {
                    int limit = AmadiQuietHours.limitNow(this, am);
                    int cur = am.getStreamVolume(AudioManager.STREAM_MUSIC);
                    if (limit >= 0 && cur >= limit) {
                        // Quiet hours: stay at the limit; show the bar and the quiet-hours card.
                        if (cur > limit) am.setStreamVolume(AudioManager.STREAM_MUSIC, limit, ui());
                        showBar(am, limit);
                        if (first) AmadiQuietHours.notifyLimited(this);
                    } else {
                        step(am, +1); // one step per press (or per repeat)
                    }
                }
            } else if (first) {
                am.adjustStreamVolume(AudioManager.STREAM_MUSIC, AudioManager.ADJUST_TOGGLE_MUTE, ui());
                showBar(am, AmadiQuietHours.limitNow(this, am));
            }
            return true; // handled here (both press and release), so apps can't swallow it
        } catch (Throwable t) {
            return false; // on any problem, let the TV handle the button the usual way
        }
    }

    @Override
    public void onAccessibilityEvent(AccessibilityEvent event) {}

    @Override
    public void onInterrupt() {}
}
