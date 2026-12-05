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
        dinnerCard = AmadiCardView.attach(this, android.view.Gravity.TOP | android.view.Gravity.END, 96, 96);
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

    @Override
    protected boolean onKeyEvent(KeyEvent event) {
        int code = event.getKeyCode();
        if (code != KeyEvent.KEYCODE_VOLUME_UP && code != KeyEvent.KEYCODE_VOLUME_DOWN && code != KeyEvent.KEYCODE_VOLUME_MUTE) {
            return false; // every other button goes on as normal
        }
        lastKeyAt = android.os.SystemClock.uptimeMillis();
        try {
            if (event.getAction() == KeyEvent.ACTION_DOWN) {
                AudioManager am = (AudioManager) getSystemService(Context.AUDIO_SERVICE);
                if (am == null) return false;
                if (code == KeyEvent.KEYCODE_VOLUME_MUTE) {
                    if (event.getRepeatCount() == 0) {
                        am.adjustStreamVolume(AudioManager.STREAM_MUSIC, AudioManager.ADJUST_TOGGLE_MUTE, ui());
                    }
                } else if (code == KeyEvent.KEYCODE_VOLUME_UP) {
                    int limit = AmadiQuietHours.limitNow(this, am);
                    int cur = am.getStreamVolume(AudioManager.STREAM_MUSIC);
                    if (limit >= 0 && cur >= limit) {
                        // Quiet hours: stay at the limit; show the bar and the short message.
                        if (cur > limit) am.setStreamVolume(AudioManager.STREAM_MUSIC, limit, ui());
                        else am.adjustStreamVolume(AudioManager.STREAM_MUSIC, AudioManager.ADJUST_SAME, ui());
                        AmadiQuietHours.notifyLimited(this);
                    } else {
                        am.adjustStreamVolume(AudioManager.STREAM_MUSIC, AudioManager.ADJUST_RAISE, ui());
                    }
                } else {
                    am.adjustStreamVolume(AudioManager.STREAM_MUSIC, AudioManager.ADJUST_LOWER, ui());
                }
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
