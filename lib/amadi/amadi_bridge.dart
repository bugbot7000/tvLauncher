/*
 * Amadi additions to Arc Launcher (GPL-3.0-or-later).
 */
import 'package:flutter/services.dart';

class AmadiBridge {
  static const _channel = MethodChannel('amadi/bridge');

  static void Function()? _screenOn;
  static void Function()? _roomChanged;

  static void _listen() {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'screenOn') _screenOn?.call();
      if (call.method == 'roomChanged') _roomChanged?.call();
      return null;
    });
  }

  static void onScreenOn(void Function() handler) {
    _screenOn = handler;
    _listen();
  }

  /// The room number was set from the Mac over ADB (find-tvs / set-room).
  static void onRoomChanged(void Function() handler) {
    _roomChanged = handler;
    _listen();
  }

  static Future<Map<String, dynamic>> ownerStatus() async {
    try {
      final m = await _channel.invokeMethod<Map<dynamic, dynamic>>('ownerStatus');
      return (m ?? {}).cast<String, dynamic>();
    } on PlatformException {
      return {};
    } on MissingPluginException {
      return {};
    }
  }

  /// Start-up logo, animation and home screen first: the last result, '' on TVs without it.
  /// With [run] it's done now (a few seconds).
  static Future<String> bootScreens({bool run = false}) async {
    try {
      return await _channel.invokeMethod<String>('bootScreens', {'run': run}) ?? '';
    } catch (_) {
      return '';
    }
  }

  /// Milliseconds since the last remote volume press (handled by the volume service), or -1.
  static Future<int> msSinceVolumeKey() async {
    try {
      return await _channel.invokeMethod<int>('msSinceVolumeKey') ?? -1;
    } catch (_) {
      return -1;
    }
  }

  /// Whether the home screen shows a promo right now: message cards then use its place.
  static Future<void> besidePromo(bool on) async {
    try {
      await _channel.invokeMethod('besidePromo', {'on': on});
    } catch (_) {}
  }

  /// This TV's address on the hotel network (cheap; no shell commands), or ''.
  static Future<String> localIp() async {
    try {
      return await _channel.invokeMethod<String>('localIp') ?? '';
    } catch (_) {
      return '';
    }
  }

  /// Copies the room number into Android's settings (global "amadi_room") so tools on the
  /// Mac (find-tvs) can read it over ADB. Does nothing if it's already there.
  static Future<void> publishRoom(String room) async {
    try {
      await _channel.invokeMethod('publishRoom', {'room': room});
    } catch (_) {}
  }

  static Future<bool> signOutNow() async {
    try {
      return await _channel.invokeMethod<bool>('signOutNow') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Sets the TV's network/Bluetooth device name, e.g. "212 TV".
  static Future<bool> setDeviceName(String name) async {
    try {
      return await _channel.invokeMethod<bool>('setDeviceName', {'name': name}) ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Enables (if disabled) and opens an app by package name.
  static Future<bool> openPackage(String package) async {
    try {
      return await _channel.invokeMethod<bool>('openPackage', {'package': package}) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> setSettingsHidden(bool hidden) async {
    try {
      await _channel.invokeMethod('setSettingsHidden', {'hidden': hidden});
    } catch (_) {}
  }

  /// True when the welcome was already dismissed since the TV last booted.
  static Future<bool> welcomeAlreadyShownThisBoot() async {
    try {
      return await _channel.invokeMethod<bool>('welcomeShownThisBoot') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// True until the palm has opened the welcome screen since the TV was switched on.
  static Future<bool> introDue() => _yes('introDue');

  /// Decodes the sound of the palm.
  static Future<void> introSound() async {
    try {
      await _channel.invokeMethod('introSound');
    } catch (_) {}
  }

  /// Plays the sound and remembers it for this power-on. False when it has played already.
  static Future<bool> introStart() => _yes('introStart');

  static Future<bool> _yes(String method) async {
    try {
      return await _channel.invokeMethod<bool>(method) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> markWelcomeShown() async {
    try {
      await _channel.invokeMethod('markWelcomeShown');
    } catch (_) {}
  }

  static Future<bool> removeOwner() async {
    try {
      return await _channel.invokeMethod<bool>('removeOwner') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Connects to the staff network, falling back to the guest network.
  static Future<String> ensureWifi(String ssid, String password, String fallbackSsid, String fallbackPassword) async {
    try {
      return await _channel.invokeMethod<String>('ensureWifi', {
            'ssid': ssid,
            'password': password,
            'fallbackSsid': fallbackSsid,
            'fallbackPassword': fallbackPassword,
          }) ??
          'error';
    } catch (e) {
      return 'error:$e';
    }
  }

  static Future<String> connectWifi(String ssid, String password) async {
    try {
      return await _channel.invokeMethod<String>('connectWifi', {'ssid': ssid, 'password': password}) ?? 'error';
    } on PlatformException catch (e) {
      return 'error:${e.message}';
    }
  }

  /// versionCode of an installed app (as text), or null when it isn't installed.
  static Future<String?> installedVersion(String package) async {
    try {
      return await _channel.invokeMethod<String>('installedVersion', {'package': package});
    } catch (_) {
      return null;
    }
  }

  /// Claims the app installer for this TV; false if another installer screen is
  /// already running (the launcher screen can exist twice right after a restart).
  static Future<bool> installerBegin() async {
    try {
      return await _channel.invokeMethod<bool>('installerBegin') ?? true;
    } catch (_) {
      return true;
    }
  }

  static Future<void> installerEnd() async {
    try {
      await _channel.invokeMethod('installerEnd');
    } catch (_) {}
  }

  /// Installs an app from downloaded APK files (base first, then splits). "ok" or an error.
  static Future<String> installApks(List<String> paths) async {
    try {
      return await _channel.invokeMethod<String>('installApks', {'paths': paths}) ?? 'failed';
    } catch (e) {
      return '$e';
    }
  }

  /// Network details for the settings page: ssid, ip, wifiMac, ethMac, type.
  static Future<Map<String, String>> networkInfo() async {
    try {
      final m = await _channel.invokeMethod<Map<dynamic, dynamic>>('networkInfo');
      return (m ?? {}).map((k, v) => MapEntry('$k', '${v ?? ''}'));
    } catch (_) {
      return {};
    }
  }

  /// Launcher updates: {'installed': build, 'latest': build, 'lastCheck': ms, 'result': text}.
  static Future<Map<String, dynamic>> updateStatus() async {
    try {
      final m = await _channel.invokeMethod<Map<dynamic, dynamic>>('updateStatus');
      return (m ?? {}).map((k, v) => MapEntry('$k', v));
    } catch (_) {
      return {};
    }
  }

  /// Checks for a released build and installs it now (the launcher restarts).
  static Future<String> updateNow() async {
    try {
      return await _channel.invokeMethod<String>('updateNow') ?? '';
    } catch (e) {
      return 'Failed: $e';
    }
  }

  /// Free storage for the launcher's files, or null when unknown.
  static Future<int?> freeBytes() async {
    try {
      return await _channel.invokeMethod<int>('freeBytes');
    } catch (_) {
      return null;
    }
  }

  /// Puts the TV into standby (like pressing the power button).
  static Future<void> sleepNow() async {
    try {
      await _channel.invokeMethod('sleepNow');
    } catch (_) {}
  }

  static Future<void> wifiHighPerf(bool on) async {
    try {
      await _channel.invokeMethod('wifiHighPerf', {'on': on});
    } catch (_) {}
  }
}
