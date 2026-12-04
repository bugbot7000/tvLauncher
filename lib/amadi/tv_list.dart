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
