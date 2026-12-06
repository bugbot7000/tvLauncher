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
    private static final ExecutorService pool = Executors.newCachedThreadPool();
    private static final LinkedBlockingQueue<Integer> keys = new LinkedBlockingQueue<>();
    private static Thread keyThread;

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

    /** Presses queued keys: through the key helper (instant), else the slower `input` command. */
    private static void keyLoop(Context c) {
        while (true) {
            try {
                int first = keys.take();
                if (helperKey(c, first)) continue;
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

    // ---------- key helper (AmadiKeyHelper, runs as the shell user) ----------

    private static final Object HELPER_LOCK = new Object();
    private static Socket helper;
    private static OutputStream helperOut;
    private static long helperStartedAt;
    private static long helperLastUse;

    private static boolean helperKey(Context c, int code) {
        synchronized (HELPER_LOCK) {
            // The helper quits after 10 idle minutes; after a long pause reconnect first, so the
            // first press isn't written into a connection that has already closed.
            long now = android.os.SystemClock.uptimeMillis();
            if (helperOut != null && now - helperLastUse > 8 * 60 * 1000L) helperClose();
            helperLastUse = now;
            for (int attempt = 0; attempt < 2; attempt++) {
                if (helperOut == null && !helperConnect(c, true)) return false;
                try {
                    helperOut.write(("k " + code + "\n").getBytes(StandardCharsets.UTF_8));
                    helperOut.flush();
                    return true;
                } catch (Throwable t) {
                    helperClose();
                }
            }
            return false;
        }
    }

    /** Starts the helper ahead of the first press (a phone just connected). */
    static void helperWarmUp(final Context c) {
        pool.execute(() -> {
            synchronized (HELPER_LOCK) {
                if (helperOut == null) helperConnect(c, true);
            }
        });
    }

    private static void helperClose() {
        try { if (helper != null) helper.close(); } catch (Throwable ignored) {}
        helper = null;
        helperOut = null;
    }

    /** Connects to the helper; starts it if it isn't running or is an old version. Holds HELPER_LOCK. */
    private static boolean helperConnect(Context c, boolean mayStart) {
        if (tryHelper()) return true;
        if (!mayStart) return false;
        // Don't hammer ADB if the helper keeps failing to start.
        long now = android.os.SystemClock.uptimeMillis();
        if (now - helperStartedAt < 15000) return false;
        helperStartedAt = now;
        String apk = c.getApplicationInfo().sourceDir;
        String run = "CLASSPATH=" + apk + " app_process /system/bin com.omeda.arc.AmadiKeyHelper";
        // Any helper still there isn't answering (or is an old one): stop it first.
        AmadiSelfAdb.shellKeep(c, "pkill -f com.omeda.arc.AmadiKeyHelper; sleep 0.3; (setsid sh -c '" + run + "' || nohup sh -c '" + run + "')"
                + " </dev/null >/dev/null 2>&1 &");
        for (int i = 0; i < 30; i++) {
            try { Thread.sleep(100); } catch (InterruptedException e) { return false; }
            if (tryHelper()) return true;
        }
        return false;
    }

    private static boolean tryHelper() {
        Socket s = new Socket();
        try {
            s.connect(new java.net.InetSocketAddress("127.0.0.1", AmadiKeyHelper.PORT), 300);
            s.setTcpNoDelay(true);
            s.setSoTimeout(1500);
            OutputStream o = s.getOutputStream();
            o.write("v\n".getBytes(StandardCharsets.UTF_8));
            o.flush();
            String v = readLine(s.getInputStream());
            if (!AmadiKeyHelper.VERSION.equals(v == null ? "" : v.trim())) {
                // An older helper from before a launcher update: stop it, start the new one.
                try { o.write("q\n".getBytes(StandardCharsets.UTF_8)); o.flush(); } catch (Throwable ignored) {}
                try { s.close(); } catch (Throwable ignored) {}
                try { Thread.sleep(300); } catch (InterruptedException ignored) {}
                helperStartedAt = 0; // allow starting the new one straight away
                return false;
            }
            s.setSoTimeout(0);
            helper = s;
            helperOut = o;
            helperLastUse = android.os.SystemClock.uptimeMillis();
            return true;
        } catch (Throwable t) {
            try { s.close(); } catch (Throwable ignored) {}
            return false;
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
            Map<String, String> headers = new HashMap<>();
            while ((h = readLine(in)) != null && !h.isEmpty()) {
                int i = h.indexOf(':');
                if (i > 0) headers.put(h.substring(0, i).trim().toLowerCase(java.util.Locale.ROOT), h.substring(i + 1).trim());
            }
            try { len = Integer.parseInt(headers.containsKey("content-length") ? headers.get("content-length") : "0"); } catch (Exception ignored) {}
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
            if (path.equals("/ws") && "websocket".equalsIgnoreCase(headers.get("upgrade"))) {
                webSocket(svc, sock, in, headers.get("sec-websocket-key"), q.get("t"));
                return;
            }
            route(svc, sock.getOutputStream(), method, path, q, new String(body, 0, got, StandardCharsets.UTF_8));
        } catch (Throwable t) {
            Log.w(TAG, "request failed", t);
        }
    }

    // ---------- websocket: one open connection per phone ----------
    // Taps arrive the moment they're made (no new connection per tap). The TV pushes the
    // room, name, volume and whether a text box is waiting whenever they change. Both sides
    // ping every few seconds; the page reconnects by itself if the link drops.

    private static void webSocket(AmadiKeyService svc, Socket sock, InputStream in, String key, String t) {
        Context c = svc.getApplicationContext();
        try {
            OutputStream out = sock.getOutputStream();
            if (key == null) return;
            String accept = android.util.Base64.encodeToString(java.security.MessageDigest.getInstance("SHA-1")
                    .digest((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").getBytes(StandardCharsets.UTF_8)),
                    android.util.Base64.NO_WRAP);
            out.write(("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
                    + "Sec-WebSocket-Accept: " + accept + "\r\n\r\n").getBytes(StandardCharsets.UTF_8));
            out.flush();
            sock.setTcpNoDelay(true);
            sock.setSoTimeout(30000); // the page pings every 5 s; 30 s of silence = gone
            final WsOut w = new WsOut(out);
            if (t == null || !t.equals(token(c))) {
                w.text("{\"ok\":false,\"error\":\"expired\"}");
                w.close();
                return;
            }
            helperWarmUp(c);
            // State pusher: sends only when something changed (checked twice a second).
            final boolean[] open = {true};
            final String tok = t;
            Thread pusher = new Thread(() -> {
                String last = null;
                long lastSent = 0;
                while (open[0]) {
                    try {
                        if (!tok.equals(token(c))) {
                            w.text("{\"ok\":false,\"error\":\"expired\"}");
                            w.close();
                            break;
                        }
                        String st = stateJson(svc);
                        long now = android.os.SystemClock.uptimeMillis();
                        if (!st.equals(last) || now - lastSent > 10000) {
                            w.text(st);
                            last = st;
                            lastSent = now;
                        }
                        Thread.sleep(500);
                    } catch (Throwable e) {
                        break;
                    }
                }
            }, "amadi-remote-push");
            pusher.setDaemon(true);
            pusher.start();
            try {
                while (true) {
                    int b0 = in.read();
                    int b1 = in.read();
                    if (b0 < 0 || b1 < 0) break;
                    int op = b0 & 0x0f;
                    long n = b1 & 0x7f;
                    if (n == 126) n = (in.read() << 8) | in.read();
                    else if (n == 127) {
                        n = 0;
                        for (int i = 0; i < 8; i++) n = (n << 8) | in.read();
                    }
                    if (n > 16384) break;
                    byte[] mask = new byte[4];
                    if ((b1 & 0x80) != 0) readFully(in, mask);
                    byte[] data = new byte[(int) n];
                    readFully(in, data);
                    if ((b1 & 0x80) != 0) for (int i = 0; i < data.length; i++) data[i] ^= mask[i & 3];
                    if (op == 8) break;                        // close
                    if (op == 9) { w.frame(10, data); continue; } // ping -> pong
                    if (op != 1) continue;                     // only text from here
                    String msg = new String(data, StandardCharsets.UTF_8);
                    if (msg.equals("p")) { w.text("p"); continue; }
                    if (msg.startsWith("k:")) press(svc, msg.substring(2));
                    else if (msg.startsWith("t:")) setFocusedText(svc, msg.substring(2));
                }
            } finally {
                open[0] = false;
                w.close();
            }
        } catch (Throwable e) {
            Log.w(TAG, "websocket ended", e);
        }
    }

    private static void readFully(InputStream in, byte[] b) throws java.io.IOException {
        int got = 0;
        while (got < b.length) {
            int r = in.read(b, got, b.length - got);
            if (r < 0) throw new java.io.EOFException();
            got += r;
        }
    }

    /** Writes websocket frames; shared by the reader (pongs) and the state pusher. */
    private static final class WsOut {
        private final OutputStream out;
        private boolean closed;
        WsOut(OutputStream out) { this.out = out; }

        synchronized void text(String s) throws java.io.IOException {
            frame(1, s.getBytes(StandardCharsets.UTF_8));
        }

        synchronized void frame(int op, byte[] d) throws java.io.IOException {
            if (closed) throw new java.io.IOException("closed");
            ByteArrayOutputStream b = new ByteArrayOutputStream(d.length + 10);
            b.write(0x80 | op);
            if (d.length < 126) b.write(d.length);
            else { b.write(126); b.write((d.length >> 8) & 0xff); b.write(d.length & 0xff); }
            b.write(d, 0, d.length);
            out.write(b.toByteArray());
            out.flush();
        }

        synchronized void close() {
            if (closed) return;
            try { frame(8, new byte[0]); } catch (Throwable ignored) {}
            closed = true;
            try { out.close(); } catch (Throwable ignored) {}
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
                json(out, 200, stateJson(svc));
                return;
            }
            case "/api/key": {
                json(out, 200, "{\"ok\":" + press(svc, q.get("k")) + "}");
                return;
            }
            case "/api/text": {
                boolean ok = setFocusedText(svc, body);
                json(out, 200, "{\"ok\":" + ok + "}");
                return;
            }
            default:
                json(out, 404, "{\"ok\":false}");
        }
    }

    /** One button from the phone. */
    private static boolean press(AmadiKeyService svc, String k) {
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
                    default: return false;
                }
                return true;
    }

    private static String stateJson(AmadiKeyService svc) {
        Context c = svc.getApplicationContext();
        AudioManager am = (AudioManager) c.getSystemService(Context.AUDIO_SERVICE);
        String[] typing = focusedText(svc);
        return "{\"ok\":true"
                + ",\"room\":\"" + esc(pref(c, "room")) + "\""
                + ",\"name\":\"" + esc(pref(c, "cached_guest")) + "\""
                + ",\"typing\":" + (typing != null)
                + ",\"text\":\"" + esc(typing == null ? "" : typing[0]) + "\""
                + ",\"vol\":" + (am == null ? 0 : am.getStreamVolume(AudioManager.STREAM_MUSIC))
                + ",\"muted\":" + (am != null && am.isStreamMute(AudioManager.STREAM_MUSIC))
                + "}";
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
