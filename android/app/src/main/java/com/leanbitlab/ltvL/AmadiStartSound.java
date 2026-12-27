/*
 * Amadi additions to Arc Launcher (GPL-3.0-or-later).
 * The sound of the palm at power-on (res/raw/start_up.mp3), decoded beforehand so it starts at once.
 */
package com.omeda.arc;

import android.content.Context;
import android.media.AudioAttributes;
import android.media.SoundPool;
import android.os.Handler;
import android.os.Looper;
import android.util.Log;

final class AmadiStartSound {
    private static SoundPool pool;
    private static int sound;

    private AmadiStartSound() {}

    static synchronized void load(Context c) {
        if (pool != null) return;
        try {
            pool = new SoundPool.Builder().setMaxStreams(1).setAudioAttributes(new AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA).setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build()).build();
            sound = pool.load(c, R.raw.start_up, 1);
        } catch (Throwable t) {
            Log.w("AmadiStartSound", "not loaded", t);
        }
    }

    /** Silent if it isn't ready. Its memory is given back afterwards. */
    static synchronized void play() {
        final SoundPool p = pool;
        if (p == null) return;
        int stream = p.play(sound, 1, 1, 1, 0, 1);
        Log.i("AmadiStartSound", stream == 0 ? "not ready" : "playing");
        new Handler(Looper.getMainLooper()).postDelayed(() -> {
            synchronized (AmadiStartSound.class) {
                p.release();
                if (pool == p) pool = null;
            }
        }, 5000);
    }
}
