/*
 * Amadi additions to Arc Launcher (GPL-3.0-or-later).
 * Adds this TV (model, Wi-Fi and wired MAC addresses, room number) to the "TVs" tab of
 * the front office sheet, through a small Google script. Done automatically once, at
 * start-up, as soon as the TV has a room number; never again after it succeeds.
 * Staff can send it again from the settings page.
 */
import 'package:http/http.dart' as http;

import 'amadi_bridge.dart';
import 'amadi_settings.dart';

class TvList {
  static bool _busy = false;
  static bool _syncing = false;
  static String? _wifi, _eth; // read once per launcher start

  static Future<(String, String)> _macs() async {
    if (_wifi == null && _eth == null) {
      final n = await AmadiBridge.networkInfo();
      final w = n['wifiMac'] ?? '', e = n['ethMac'] ?? '';
      if (w.isNotEmpty || e.isNotEmpty) {
        _wifi = w;
        _eth = e;
      }
    }
    return (_wifi ?? '', _eth ?? '');
  }

  /// After this TV has been added to the TVs tab: if staff changed its room number in the
  /// tab, take that room number. A blank room in the tab, or no row, changes nothing.
  /// Returns the new room number, or null when unchanged.
  static Future<String?> syncRoom(AmadiSettings settings) async {
    if (_syncing || settings.tvListSent.isEmpty) return null;
    final url = settings.tvListUrl.trim();
    if (url.isEmpty) return null;
    _syncing = true;
    try {
      final (wifi, eth) = await _macs();
      if (wifi.isEmpty && eth.isEmpty) return null;
      final base = Uri.parse(url);
      final uri = base.replace(queryParameters: {
        ...base.queryParameters,
        'action': 'tvroom', // read only; an older script ignores it (answers without "room:")
        'wifi': wifi,
        'eth': eth,
      });
      final res = await http.get(uri).timeout(const Duration(seconds: 30));
      final body = res.body.trim();
      if (res.statusCode != 200 || !body.startsWith('room:')) return null;
      final room = body.substring(5).trim();
      if (room.isEmpty || room == settings.roomNumber.trim()) return null;
      await settings.setRoomNumber(room);
      return room;
    } catch (_) {
      return null;
    } finally {
      _syncing = false;
    }
  }

  // ---------- staff remote: where this TV is on the network ----------
  static bool _reporting = false;
  static String _lastIp = '', _lastRoom = '';
  static DateTime? _lastIpSent;

  /// Tells the sheet this TV's current network address (for the staff "All TVs" page),
  /// when it changed, when the room changed, or every 6 hours. Cheap to call often.
  static Future<void> reportIp(AmadiSettings settings) async {
    if (_reporting) return;
    final url = settings.tvListUrl.trim();
    if (url.isEmpty) return;
    final ip = await AmadiBridge.localIp();
    if (ip.isEmpty) return;
    final room = settings.roomNumber.trim();
    final due = _lastIpSent == null || DateTime.now().difference(_lastIpSent!) > const Duration(hours: 6);
    if (ip == _lastIp && room == _lastRoom && !due) return;
    _reporting = true;
    try {
      final (wifi, eth) = await _macs();
      if (wifi.isEmpty && eth.isEmpty) return;
      final base = Uri.parse(url);
      final uri = base.replace(queryParameters: {
        ...base.queryParameters,
        'action': 'tvip',
        'wifi': wifi,
        'eth': eth,
        'ip': ip,
        'room': room,
      });
      final res = await http.get(uri).timeout(const Duration(seconds: 30));
      if (res.statusCode == 200 && res.body.trim().startsWith('ok')) {
        _lastIp = ip;
        _lastRoom = room;
        _lastIpSent = DateTime.now();
      }
    } catch (_) {
    } finally {
      _reporting = false;
    }
  }

  /// Result text for the settings page.
  static String lastResult = '';

  /// At start-up: send once, if not sent before.
  static Future<void> sendIfNeeded(AmadiSettings settings) async {
    if (settings.tvListSent.isNotEmpty) return;
    await send(settings);
  }

  /// Sends this TV's details. Returns true when the sheet confirmed it.
  static Future<bool> send(AmadiSettings settings) async {
    if (_busy) return false;
    final url = settings.tvListUrl.trim();
    final room = settings.roomNumber.trim();
    if (url.isEmpty) {
      lastResult = 'No sheet link set';
      return false;
    }
    if (room.isEmpty) {
      lastResult = 'Room number not set';
      return false;
    }
    _busy = true;
    try {
      final n = await AmadiBridge.networkInfo();
      final wifi = n['wifiMac'] ?? '';
      final eth = n['ethMac'] ?? '';
      if (wifi.isEmpty && eth.isEmpty) {
        lastResult = 'Could not read the MAC addresses';
        return false;
      }
      final uri = Uri.parse(url).replace(queryParameters: {
        ...Uri.parse(url).queryParameters,
        'action': 'tv',
        'model': n['model'] ?? '',
        'wifi': wifi,
        'eth': eth,
        'room': room,
      });
      // The script's answer comes after a redirect; GET follows it.
      final res = await http.get(uri).timeout(const Duration(seconds: 30));
      final ok = res.statusCode == 200 && res.body.trim().startsWith('ok');
      if (ok) {
        await settings.setTvListSent(DateTime.now().toIso8601String());
        lastResult = 'Added to the TVs tab';
      } else {
        lastResult = 'Sheet did not confirm (${res.statusCode})';
      }
      return ok;
    } catch (e) {
      lastResult = 'Could not send: $e';
      return false;
    } finally {
      _busy = false;
    }
  }
}
