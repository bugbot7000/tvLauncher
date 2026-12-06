/*
 * Amadi additions to Arc Launcher (GPL-3.0-or-later).
 * Phone as the TV remote. The TV shows a QR code with its own address on the hotel Wi-Fi
 * and a secret code (token). Scanning it opens a small remote page in the phone's browser,
 * served from here. Each tap comes back to this little web server and is pressed on the TV:
 * Back and Home directly, arrows/OK/play through the TV's own ADB, volume through the same
 * code as the remote's volume buttons (so quiet hours still apply).
 * The token changes whenever the guest changes (see AmadiDeviceOwner.signOutAll), so the
 * last guest's phone stops working.
 * Runs inside AmadiKeyService, which Android keeps running in every app.
 */
package com.omeda.arc;

import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
import android.media.AudioManager;
import android.util.Log;
import android.view.KeyEvent;
import android.view.accessibility.AccessibilityNodeInfo;

import java.io.BufferedInputStream;
import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.Inet4Address;
import java.net.InetAddress;
import java.net.NetworkInterface;
import java.net.ServerSocket;
import java.net.Socket;
import java.net.URLDecoder;
import java.nio.charset.StandardCharsets;
import java.security.SecureRandom;
import java.util.Collections;
import java.util.HashMap;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.LinkedBlockingQueue;

public final class AmadiRemote {
    private static final String TAG = "AmadiRemote";
    public static final int PORT = 8090;
    private static ServerSocket server;
    private static Thread acceptThread;
    private static final ExecutorService pool = Executors.newFixedThreadPool(4);
    private static final LinkedBlockingQueue<Integer> keys = new LinkedBlockingQueue<>();
    private static Thread keyThread;

    /** The dock's four apps (same packages as the TV dock). */
    private static final Map<String, String> APPS = new HashMap<>();
    static {
        APPS.put("youtube", "com.google.android.youtube.tv");
        APPS.put("prime", "com.amazon.amazonvideo.livingroom");
        APPS.put("hotstar", "in.startv.hotstar");
        APPS.put("appletv", "com.apple.atve.androidtv.appletv");
    }

    private AmadiRemote() {}

    // ---------- token ----------

    @SuppressWarnings("deprecation")
    private static SharedPreferences sp(Context c) {
        // Multi-process: the code may be changed from the launcher's other process.
        return c.getApplicationContext().getSharedPreferences("amadi_remote",
                Context.MODE_PRIVATE | Context.MODE_MULTI_PROCESS);
    }

    public static synchronized String token(Context c) {
        String t = sp(c).getString("t", "");
        if (t == null || t.isEmpty()) t = newToken(c);
        return t;
    }

    /** A new secret code: phones that scanned the old QR code stop working. */
    public static synchronized String newToken(Context c) {
        final String abc = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";
        SecureRandom r = new SecureRandom();
        StringBuilder b = new StringBuilder();
        for (int i = 0; i < 8; i++) b.append(abc.charAt(r.nextInt(abc.length())));
        String t = b.toString();
        sp(c).edit().putString("t", t).commit();
        return t;
    }

    /** This TV's address on the local network (Wi-Fi or cable), or null. */
    public static String ip() {
        try {
            String fallback = null;
            for (NetworkInterface ni : Collections.list(NetworkInterface.getNetworkInterfaces())) {
                if (!ni.isUp() || ni.isLoopback()) continue;
                for (InetAddress a : Collections.list(ni.getInetAddresses())) {
                    if (!(a instanceof Inet4Address) || a.isLoopbackAddress()) continue;
                    String n = ni.getName();
                    if (n.startsWith("wlan") || n.startsWith("eth")) return a.getHostAddress();
                    if (fallback == null) fallback = a.getHostAddress();
                }
            }
            return fallback;
        } catch (Throwable t) {
            return null;
        }
    }

    /** What the QR code holds, or null when the TV has no network address. */
    public static String url(Context c) {
        String ip = ip();
        if (ip == null) return null;
        return "http://" + ip + ":" + PORT + "/r/" + token(c);
    }

    // ---------- server ----------

    public static synchronized void start(final AmadiKeyService svc) {
        if (acceptThread != null && acceptThread.isAlive()) return;
        acceptThread = new Thread(() -> {
            while (true) {
                try (ServerSocket ss = new ServerSocket()) {
                    ss.setReuseAddress(true);
                    ss.bind(new java.net.InetSocketAddress(PORT));
                    server = ss;
                    while (!ss.isClosed()) {
                        final Socket s = ss.accept();
                        pool.execute(() -> handle(svc, s));
                    }
                } catch (Throwable t) {
                    Log.w(TAG, "server stopped, restarting", t);
                }
                if (AmadiKeyService.instance == null) return;
                try { Thread.sleep(3000); } catch (InterruptedException e) { return; }
            }
        }, "amadi-remote");
        acceptThread.setDaemon(true);
        acceptThread.start();
        if (keyThread == null || !keyThread.isAlive()) {
            keyThread = new Thread(() -> keyLoop(svc.getApplicationContext()), "amadi-remote-keys");
            keyThread.setDaemon(true);
            keyThread.start();
        }
    }

    public static synchronized void stop() {
        try { if (server != null) server.close(); } catch (Throwable ignored) {}
        server = null;
    }

    /** Presses queued keys through the TV's own ADB; several waiting keys go in one command. */
    private static void keyLoop(Context c) {
        while (true) {
            try {
                int first = keys.take();
                StringBuilder cmd = new StringBuilder("input keyevent ").append(first);
                Integer more;
                int n = 1;
                while (n < 8 && (more = keys.poll()) != null) {
                    cmd.append(' ').append(more);
                    n++;
                }
                AmadiSelfAdb.shellKeep(c, cmd.toString());
            } catch (InterruptedException e) {
                return;
            } catch (Throwable t) {
                Log.w(TAG, "key failed", t);
            }
        }
    }

    private static void handle(AmadiKeyService svc, Socket s) {
        try (Socket sock = s) {
            sock.setSoTimeout(8000);
            InputStream in = new BufferedInputStream(sock.getInputStream());
            String line = readLine(in);
            if (line == null) return;
            String[] parts = line.split(" ");
            if (parts.length < 2) return;
            String method = parts[0];
            String target = parts[1];
            int len = 0;
            String h;
            while ((h = readLine(in)) != null && !h.isEmpty()) {
                int i = h.indexOf(':');
                if (i > 0 && h.substring(0, i).trim().equalsIgnoreCase("content-length")) {
                    try { len = Integer.parseInt(h.substring(i + 1).trim()); } catch (Exception ignored) {}
                }
            }
            byte[] body = new byte[Math.max(0, Math.min(len, 8192))];
            int got = 0;
            while (got < body.length) {
                int r = in.read(body, got, body.length - got);
                if (r < 0) break;
                got += r;
            }
            String path = target;
            Map<String, String> q = new HashMap<>();
            int qi = target.indexOf('?');
            if (qi >= 0) {
                path = target.substring(0, qi);
                for (String kv : target.substring(qi + 1).split("&")) {
                    int e = kv.indexOf('=');
                    if (e > 0) q.put(dec(kv.substring(0, e)), dec(kv.substring(e + 1)));
                }
            }
            route(svc, sock.getOutputStream(), method, path, q, new String(body, 0, got, StandardCharsets.UTF_8));
        } catch (Throwable t) {
            Log.w(TAG, "request failed", t);
        }
    }

    private static String dec(String v) {
        try { return URLDecoder.decode(v, "UTF-8"); } catch (Exception e) { return v; }
    }

    private static String readLine(InputStream in) throws java.io.IOException {
        ByteArrayOutputStream b = new ByteArrayOutputStream();
        int c;
        while ((c = in.read()) >= 0) {
            if (c == '\n') break;
            if (c != '\r') b.write(c);
            if (b.size() > 8192) return null;
        }
        if (c < 0 && b.size() == 0) return null;
        return b.toString("UTF-8");
    }

    private static void send(OutputStream out, int code, String type, byte[] data, boolean cache) throws java.io.IOException {
        String status = code == 200 ? "OK" : code == 403 ? "Forbidden" : code == 404 ? "Not Found" : "Error";
        String head = "HTTP/1.1 " + code + " " + status + "\r\n"
                + "Content-Type: " + type + "\r\n"
                + "Content-Length: " + data.length + "\r\n"
                + (cache ? "Cache-Control: max-age=86400\r\n" : "Cache-Control: no-store\r\n")
                + "Connection: close\r\n\r\n";
        out.write(head.getBytes(StandardCharsets.UTF_8));
        out.write(data);
        out.flush();
    }

    private static void json(OutputStream out, int code, String j) throws java.io.IOException {
        send(out, code, "application/json; charset=utf-8", j.getBytes(StandardCharsets.UTF_8), false);
    }

    private static byte[] asset(Context c, String name) throws java.io.IOException {
        try (InputStream in = c.getAssets().open(name)) {
            ByteArrayOutputStream b = new ByteArrayOutputStream();
            byte[] buf = new byte[16384];
            int r;
            while ((r = in.read(buf)) > 0) b.write(buf, 0, r);
            return b.toByteArray();
        }
    }

    private static String esc(String s) {
        StringBuilder b = new StringBuilder();
        for (char ch : (s == null ? "" : s).toCharArray()) {
            if (ch == '"' || ch == '\\') b.append('\\').append(ch);
            else if (ch < 0x20) b.append(String.format("\\u%04x", (int) ch));
            else b.append(ch);
        }
        return b.toString();
    }

    @SuppressWarnings("deprecation")
    private static String pref(Context c, String key) {
        try {
            return c.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE | Context.MODE_MULTI_PROCESS)
                    .getString("flutter.amadi_" + key, "");
        } catch (Throwable t) {
            return "";
        }
    }

    private static void route(AmadiKeyService svc, OutputStream out, String method, String path,
                              Map<String, String> q, String body) throws java.io.IOException {
        Context c = svc.getApplicationContext();
        if (path.startsWith("/r/") || path.equals("/") || path.equals("/r")) {
            send(out, 200, "text/html; charset=utf-8", asset(c, "amadi_remote.html"), false);
            return;
        }
        if (path.equals("/bg.jpg")) {
            send(out, 200, "image/jpeg", asset(c, "amadi_remote_bg.jpg"), true);
            return;
        }
        if (!path.startsWith("/api/")) {
            send(out, 404, "text/plain", "Not found".getBytes(StandardCharsets.UTF_8), false);
            return;
        }
        String t = q.get("t");
        if (t == null || !t.equals(token(c))) {
            json(out, 403, "{\"ok\":false,\"error\":\"expired\"}");
            return;
        }
        switch (path) {
            case "/api/state": {
                AudioManager am = (AudioManager) c.getSystemService(Context.AUDIO_SERVICE);
                String[] typing = focusedText(svc);
                json(out, 200, "{\"ok\":true"
                        + ",\"room\":\"" + esc(pref(c, "room")) + "\""
                        + ",\"name\":\"" + esc(pref(c, "cached_guest")) + "\""
                        + ",\"typing\":" + (typing != null)
                        + ",\"text\":\"" + esc(typing == null ? "" : typing[0]) + "\""
                        + ",\"vol\":" + (am == null ? 0 : am.getStreamVolume(AudioManager.STREAM_MUSIC))
                        + ",\"muted\":" + (am != null && am.isStreamMute(AudioManager.STREAM_MUSIC))
                        + "}");
                return;
            }
            case "/api/key": {
                String k = q.get("k");
                if (k == null) k = "";
                switch (k) {
                    case "back": svc.remoteGlobal(android.accessibilityservice.AccessibilityService.GLOBAL_ACTION_BACK); break;
                    case "home": svc.remoteGlobal(android.accessibilityservice.AccessibilityService.GLOBAL_ACTION_HOME); break;
                    case "volup": svc.remoteVolume(+1); break;
                    case "voldown": svc.remoteVolume(-1); break;
                    case "mute": svc.remoteVolume(0); break;
                    case "up": keys.offer(KeyEvent.KEYCODE_DPAD_UP); break;
                    case "down": keys.offer(KeyEvent.KEYCODE_DPAD_DOWN); break;
                    case "left": keys.offer(KeyEvent.KEYCODE_DPAD_LEFT); break;
                    case "right": keys.offer(KeyEvent.KEYCODE_DPAD_RIGHT); break;
                    case "ok": keys.offer(KeyEvent.KEYCODE_DPAD_CENTER); break;
                    case "play": keys.offer(KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE); break;
                    case "enter": keys.offer(KeyEvent.KEYCODE_ENTER); break;
                    case "power": keys.offer(KeyEvent.KEYCODE_POWER); break;
                    default: json(out, 200, "{\"ok\":false}"); return;
                }
                json(out, 200, "{\"ok\":true}");
                return;
            }
            case "/api/text": {
                boolean ok = setFocusedText(svc, body);
                json(out, 200, "{\"ok\":" + ok + "}");
                return;
            }
            case "/api/app": {
                String pkg = APPS.get(q.get("a") == null ? "" : q.get("a"));
                boolean ok = pkg != null && open(c, pkg);
                json(out, 200, "{\"ok\":" + ok + "}");
                return;
            }
            default:
                json(out, 404, "{\"ok\":false}");
        }
    }

    private static boolean open(Context c, String pkg) {
        try {
            PackageManager pm = c.getPackageManager();
            Intent i = pm.getLeanbackLaunchIntentForPackage(pkg);
            if (i == null) i = pm.getLaunchIntentForPackage(pkg);
            if (i == null) return false;
            i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            c.startActivity(i);
            return true;
        } catch (Throwable t) {
            return false;
        }
    }

    /** The focused text box on the TV and its current text, or null when none is waiting for typing. */
    private static String[] focusedText(AmadiKeyService svc) {
        AccessibilityNodeInfo n = svc.focusedEditable();
        if (n == null) return null;
        CharSequence t = n.getText();
        // A hint shows as text in some boxes when they're empty.
        if (android.os.Build.VERSION.SDK_INT >= 26 && t != null && n.getHintText() != null
                && t.toString().equals(n.getHintText().toString())) t = "";
        return new String[]{t == null ? "" : t.toString()};
    }

    private static boolean setFocusedText(AmadiKeyService svc, String text) {
        AccessibilityNodeInfo n = svc.focusedEditable();
        if (n == null) return false;
        android.os.Bundle b = new android.os.Bundle();
        b.putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, text);
        return n.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, b);
    }
}
