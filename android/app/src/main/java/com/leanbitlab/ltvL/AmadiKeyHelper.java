/*
 * Amadi additions to Arc Launcher (GPL-3.0-or-later).
 * Phone remote: a tiny helper started through the TV's own ADB (as the "shell" user, like
 * the `input` command) and kept running, so key presses are injected straight away instead
 * of starting a new `input` program for every press (which takes a moment on these TVs).
 *
 * Started by AmadiRemote with:
 *   CLASSPATH=<this APK> app_process /system/bin com.omeda.arc.AmadiKeyHelper
 * Listens on 127.0.0.1:8091 (this TV only). One line per command:
 *   "k <keycode>"  press and release the key
 *   "v"            answers the helper version
 *   "q"            quit
 * Quits by itself after 10 minutes with nothing to do, to give the memory back.
 * Each connection is served on its own thread.
 */
package com.omeda.arc;

import android.os.SystemClock;
import android.view.InputDevice;
import android.view.InputEvent;
import android.view.KeyCharacterMap;
import android.view.KeyEvent;

import java.io.BufferedReader;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.lang.reflect.Method;
import java.net.InetAddress;
import java.net.ServerSocket;
import java.net.Socket;
import java.nio.charset.StandardCharsets;

public final class AmadiKeyHelper {
    public static final int PORT = 8091;
    public static final String VERSION = "2";
    private static final int IDLE_MS = 10 * 60 * 1000;

    private static Object inputManager;
    private static Method inject;

    public static void main(String[] args) {
        try {
            Class<?> imc = Class.forName("android.hardware.input.InputManager");
            inputManager = imc.getMethod("getInstance").invoke(null);
            inject = imc.getMethod("injectInputEvent", InputEvent.class, int.class);
        } catch (Throwable t) {
            System.err.println("amadi-keys: no input manager " + t);
            System.exit(1);
        }
        // Quit after 10 minutes with no presses or connections, to give the memory back.
        Thread idle = new Thread(() -> {
            while (true) {
                try { Thread.sleep(30000); } catch (InterruptedException e) { return; }
                if (SystemClock.uptimeMillis() - lastActive > IDLE_MS) System.exit(0);
            }
        });
        idle.setDaemon(true);
        idle.start();
        try (ServerSocket ss = new ServerSocket(PORT, 8, InetAddress.getByName("127.0.0.1"))) {
            while (true) {
                final Socket s = ss.accept();
                lastActive = SystemClock.uptimeMillis();
                // Each connection on its own thread, so a stale one never blocks the launcher's.
                Thread t = new Thread(() -> serve(s));
                t.setDaemon(true);
                t.start();
            }
        } catch (Throwable t) {
            System.err.println("amadi-keys: " + t);
        } finally {
            System.exit(0);
        }
    }

    private static volatile long lastActive = SystemClock.uptimeMillis();

    private static void serve(Socket s) {
        try (Socket sock = s) {
            sock.setSoTimeout(IDLE_MS);
            sock.setTcpNoDelay(true);
            BufferedReader in = new BufferedReader(new InputStreamReader(sock.getInputStream(), StandardCharsets.UTF_8));
            OutputStream out = sock.getOutputStream();
            String line;
            while ((line = in.readLine()) != null) {
                line = line.trim();
                lastActive = SystemClock.uptimeMillis();
                if (line.startsWith("k ")) {
                    try {
                        press(Integer.parseInt(line.substring(2).trim()));
                    } catch (NumberFormatException ignored) {}
                } else if (line.equals("v")) {
                    out.write((VERSION + "\n").getBytes(StandardCharsets.UTF_8));
                    out.flush();
                } else if (line.equals("q")) {
                    System.exit(0);
                }
            }
        } catch (Throwable ignored) {
            // Connection ended (launcher restarted): the others carry on.
        }
    }

    private static synchronized void press(int code) throws Exception {
        long now = SystemClock.uptimeMillis();
        KeyEvent down = new KeyEvent(now, now, KeyEvent.ACTION_DOWN, code, 0, 0,
                KeyCharacterMap.VIRTUAL_KEYBOARD, 0, 0, InputDevice.SOURCE_KEYBOARD);
        KeyEvent up = new KeyEvent(now, SystemClock.uptimeMillis(), KeyEvent.ACTION_UP, code, 0, 0,
                KeyCharacterMap.VIRTUAL_KEYBOARD, 0, 0, InputDevice.SOURCE_KEYBOARD);
        inject.invoke(inputManager, down, 0); // 0 = don't wait for the app to handle it
        inject.invoke(inputManager, up, 0);
    }
}
