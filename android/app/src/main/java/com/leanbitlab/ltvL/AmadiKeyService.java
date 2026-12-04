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

    @Override
    protected boolean onKeyEvent(KeyEvent event) {
        int code = event.getKeyCode();
        if (code != KeyEvent.KEYCODE_VOLUME_UP && code != KeyEvent.KEYCODE_VOLUME_DOWN && code != KeyEvent.KEYCODE_VOLUME_MUTE) {
            return false; // every other button goes on as normal
        }
        try {
            if (event.getAction() == KeyEvent.ACTION_DOWN) {
                AudioManager am = (AudioManager) getSystemService(Context.AUDIO_SERVICE);
                if (am == null) return false;
                if (code == KeyEvent.KEYCODE_VOLUME_MUTE) {
                    if (event.getRepeatCount() == 0) {
                        am.adjustStreamVolume(AudioManager.STREAM_MUSIC, AudioManager.ADJUST_TOGGLE_MUTE, AudioManager.FLAG_SHOW_UI);
                    }
                } else if (code == KeyEvent.KEYCODE_VOLUME_UP) {
                    int limit = AmadiQuietHours.limitNow(this, am);
                    int cur = am.getStreamVolume(AudioManager.STREAM_MUSIC);
                    if (limit >= 0 && cur >= limit) {
                        // Quiet hours: stay at the limit; show the bar and the short message.
                        if (cur > limit) am.setStreamVolume(AudioManager.STREAM_MUSIC, limit, AudioManager.FLAG_SHOW_UI);
                        else am.adjustStreamVolume(AudioManager.STREAM_MUSIC, AudioManager.ADJUST_SAME, AudioManager.FLAG_SHOW_UI);
                        AmadiQuietHours.notifyLimited(this);
                    } else {
                        am.adjustStreamVolume(AudioManager.STREAM_MUSIC, AudioManager.ADJUST_RAISE, AudioManager.FLAG_SHOW_UI);
                    }
                } else {
                    am.adjustStreamVolume(AudioManager.STREAM_MUSIC, AudioManager.ADJUST_LOWER, AudioManager.FLAG_SHOW_UI);
                }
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
