/*
 * Amadi additions to Arc Launcher (GPL-3.0-or-later).
 * Talks to the TV's own ADB over the local network port so the launcher can run
 * shell commands it has no Android permission for (clearing app data, hiding the
 * settings app). The TV asks "Allow debugging?" once; tick "Always allow".
 */
package com.omeda.arc;

import android.content.Context;
import android.util.Log;

import java.io.File;

import dadb.AdbKeyPair;
import dadb.AdbShellResponse;
import dadb.Dadb;

public final class AmadiSelfAdb {
    private static final String TAG = "AmadiSelfAdb";
    private static final Object LOCK = new Object();
    private static volatile String lastError = "";
    private static volatile boolean lastOk = false;

    private AmadiSelfAdb() {}

    public static String lastError() { return lastError; }
    public static boolean lastOk() { return lastOk; }

    /**
     * The launcher's ADB key. If the saved key can't be read (damaged file), a new one is
     * made; the TV then asks "Allow debugging?" once more. A new key is written to temporary
     * files and renamed into place, under a file lock, so two processes can never write
     * the key files at the same time (a half-written key can't be read later).
     */
    private static AdbKeyPair keys(Context c) throws Exception {
        File dir = new File(c.getFilesDir(), "adbkey");
        if (!dir.exists()) dir.mkdirs();
        File priv = new File(dir, "adbkey");
        File pub = new File(dir, "adbkey.pub");
        if (priv.exists() && pub.exists()) {
            try {
                return AdbKeyPair.Companion.read(priv, pub);
            } catch (Exception e) {
                Log.w(TAG, "saved key unreadable, making a new one", e);
            }
        }
        try (java.io.RandomAccessFile raf = new java.io.RandomAccessFile(new File(dir, "lock"), "rw");
             java.nio.channels.FileLock ignored = raf.getChannel().lock()) {
            // Another process may have made a good key while we waited.
            if (priv.exists() && pub.exists()) {
                try {
                    return AdbKeyPair.Companion.read(priv, pub);
                } catch (Exception ignoredToo) {
                }
            }
            File tPriv = new File(dir, "adbkey.tmp");
            File tPub = new File(dir, "adbkey.pub.tmp");
            tPriv.delete();
            tPub.delete();
            AdbKeyPair.Companion.generate(tPriv, tPub);
            if (!tPub.renameTo(pub) || !tPriv.renameTo(priv)) throw new java.io.IOException("could not save the ADB key");
        }
        return AdbKeyPair.Companion.read(priv, pub);
    }

    /** Runs one shell command on this TV. Blocking; call off the main thread. */
    public static String shell(Context c, String command) {
        synchronized (LOCK) {
            Dadb dadb = null;
            try {
                dadb = Dadb.Companion.create("127.0.0.1", 5555, keys(c.getApplicationContext()));
                AdbShellResponse r = dadb.shell(command);
                lastOk = true;
                lastError = "";
                return r.getAllOutput();
            } catch (Throwable t) {
                lastOk = false;
                lastError = String.valueOf(t.getMessage());
                Log.w(TAG, "shell failed: " + command, t);
                return null;
            } finally {
                if (dadb != null) {
                    try { dadb.close(); } catch (Throwable ignored) {}
                }
            }
        }
    }

    /**
     * Copies a file from the launcher's own storage to the TV (e.g. /data/local/tmp) over the
     * TV's own ADB, like "adb push". The shell can't always read the launcher's storage
     * (Onwa / CVTE TVs), so this avoids "cp" there. Returns null on success, else the error.
     */
    public static String push(Context c, java.io.File src, String remotePath) {
        synchronized (LOCK) {
            Dadb dadb = null;
            try {
                dadb = Dadb.Companion.create("127.0.0.1", 5555, keys(c.getApplicationContext()));
                dadb.push(src, remotePath, 0644, src.lastModified());
                lastOk = true;
                lastError = "";
                return null;
            } catch (Throwable t) {
                lastOk = false;
                lastError = String.valueOf(t.getMessage());
                Log.w(TAG, "push failed: " + src, t);
                return lastError;
            } finally {
                if (dadb != null) {
                    try { dadb.close(); } catch (Throwable ignored) {}
                }
            }
        }
    }

    private static final Object KEEP_LOCK = new Object();
    private static Dadb kept;

    /**
     * Like shell(), but keeps the ADB connection open between calls (for the phone remote,
     * where every tap runs a command and opening a new connection each time adds a delay).
     */
    public static String shellKeep(Context c, String command) {
        synchronized (KEEP_LOCK) {
            for (int attempt = 0; attempt < 2; attempt++) {
                try {
                    if (kept == null) kept = Dadb.Companion.create("127.0.0.1", 5555, keys(c.getApplicationContext()));
                    return kept.shell(command).getAllOutput();
                } catch (Throwable t) {
                    Log.w(TAG, "kept shell failed: " + command, t);
                    try { if (kept != null) kept.close(); } catch (Throwable ignored) {}
                    kept = null;
                }
            }
            return null;
        }
    }

    public static void shellAsync(Context c, String command) {
        final Context app = c.getApplicationContext();
        new Thread(() -> shell(app, command)).start();
    }
}
