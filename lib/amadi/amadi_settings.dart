/*
 * Amadi additions to Arc Launcher (GPL-3.0-or-later).
 */
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'amadi_bridge.dart';

/// Dock slots in display order. Each slot has a default name matcher used to
/// find the app automatically; staff can override it in Hotel settings.
class DockSlot {
  final String id;
  final String label;
  final String package;
  final List<String> nameMatches;
  const DockSlot(this.id, this.label, this.package, this.nameMatches);
}

const List<DockSlot> kDockSlots = [
  DockSlot('youtube', 'YouTube', 'com.google.android.youtube.tv', ['youtube']),
  DockSlot('prime', 'Prime Video', 'com.amazon.amazonvideo.livingroom', ['prime video', 'primevideo', 'amazon video']),
  DockSlot('hotstar', 'JioHotstar', 'in.startv.hotstar', ['hotstar']),
  DockSlot('appletv', 'Apple TV', 'com.apple.atve.androidtv.appletv', ['apple tv']),
];

/// Google Drive file ID of amadi-tv-apps.json, the list of apps the TV installs.
const String kDefaultAppsManifestId = '1dB21sV_ZEcecWgwYkmmAsIOyqGG-AeU_';

const String kSettingsPasscode = '2580';
/// Google script (web app) that adds a TV's model, MAC addresses and room to the "TVs" tab.
const String kDefaultTvListUrl =
    'https://script.google.com/macros/s/AKfycbwDiQi-qombK52wT1SsEUHcg_MLTn3O0540AVdUyKMLUo3myMhYRhOAbVhTBQSs6dAlwg/exec';
const String kDefaultGuestUrl =
    'https://script.google.com/macros/s/AKfycbwDiQi-qombK52wT1SsEUHcg_MLTn3O0540AVdUyKMLUo3myMhYRhOAbVhTBQSs6dAlwg/exec?tv=1';
const String kDefaultSheetId = '1907vOmNeuiRroHDYzcmXfz-iiv_MSmO4xDxoeSG57Q8';

class AmadiSettings extends ChangeNotifier {
  final SharedPreferences _prefs;
  AmadiSettings(this._prefs) {
    _resetHiddenOnce();
  }

  /// Volume at power-on, restaurant reminder and idle turn-off are no longer shown in
  /// Hotel settings. Values staff saved earlier are cleared once, so every TV uses the
  /// defaults below. (Quiet hours times and zoom keep whatever the TV already has.)
  Future<void> _resetHiddenOnce() async {
    if (_prefs.getBool('amadi_hidden_defaults_v1') ?? false) return;
    for (final key in const ['start_volume', 'dinner_time', 'auto_off_minutes']) {
      await _prefs.remove('amadi_$key');
    }
    await _prefs.setBool('amadi_hidden_defaults_v1', true);
  }

  String _s(String key, String def) => _prefs.getString('amadi_$key') ?? def;
  Future<void> _set(String key, String value) async {
    await _prefs.setString('amadi_$key', value);
    notifyListeners();
  }

  String get appsManifestId => _s('apps_manifest_id', kDefaultAppsManifestId);
  Future<void> setAppsManifestId(String v) => _set('apps_manifest_id', v.trim());

  /// Set by the setup script; the launcher opens the app installer once.
  bool get runSetupPending => _s('run_setup', '') == '1';
  Future<void> clearRunSetup() => _set('run_setup', '');

  /// TV volume set at every power-on / screen-on. Empty = leave the volume alone.
  /// Whole-screen magnification for low-resolution panels (1.0 = off).
  double get uiZoom => double.tryParse(_s('ui_zoom', '1.0')) ?? 1.0;
  Future<void> setUiZoom(double v) => _set('ui_zoom', v.toStringAsFixed(2));

  String get startVolume => _s('start_volume', '5');
  Future<void> setStartVolume(String v) => _set('start_volume', v.trim());

  /// Quiet hours: the volume can't go above [quietVolume] between [quietStart] and
  /// [quietEnd] (24h). Empty limit = off. Read by the Android side.
  /// Staff remote (All TVs page on staff phones): PIN needed before a phone can control
  /// this TV. Read by the Android side (AmadiRemote).
  String get staffPin => _s('staff_pin', '2580');
  Future<void> setStaffPin(String v) => _set('staff_pin', v.replaceAll(RegExp(r'[^0-9]'), ''));

  String get quietVolume => _s('quiet_volume', '10');
  Future<void> setQuietVolume(String v) => _set('quiet_volume', v.trim());
  String get quietStart => _s('quiet_start', '22:00');
  Future<void> setQuietStart(String v) => _set('quiet_start', v.trim());
  String get quietEnd => _s('quiet_end', '07:00');
  Future<void> setQuietEnd(String v) => _set('quiet_end', v.trim());

  /// Daily restaurant reminder ("kitchen closes in 15 minutes"), 24h. Empty = off.
  String get dinnerTime => _s('dinner_time', '22:15');
  Future<void> setDinnerTime(String v) => _set('dinner_time', v.trim());

  /// Web address of the Google script that adds this TV to the "TVs" tab.
  String get tvListUrl => _s('tv_list_url', kDefaultTvListUrl);
  Future<void> setTvListUrl(String v) => _set('tv_list_url', v.trim());

  /// Set once this TV's details have been added to the "TVs" tab (then never sent again
  /// automatically).
  String get tvListSent => _s('tv_list_sent', '');
  Future<void> setTvListSent(String v) => _set('tv_list_sent', v);

  /// Whether the home screen is in front (read by the Android side, so it doesn't
  /// show its own message on top of the home screen's card).
  Future<void> setHomeVisible(bool v) => _prefs.setBool('amadi_home_visible', v);

  /// Minutes the home screen may sit untouched before the TV goes to standby. Empty = off.
  String get autoOffMinutes => _s('auto_off_minutes', '120');
  Future<void> setAutoOffMinutes(String v) => _set('auto_off_minutes', v.trim());

  String get roomNumber => _s('room', '');
  Future<void> setRoomNumber(String v) async {
    await _set('room', v.trim());
    if (v.trim().isNotEmpty) await AmadiBridge.setDeviceName('${v.trim()} TV');
  }

  /// Set by the Mac's set-room command: send the new room to the TVs tab before the
  /// sheet check runs, so the sheet doesn't put the old room back.
  bool get roomPushPending => _s('room_push', '') == '1';
  Future<void> clearRoomPush() => _prefs.setString('amadi_room_push', '');

  /// Re-reads values the Android side wrote while the launcher was running.
  Future<void> reloadFromDisk() async {
    await _prefs.reload();
    notifyListeners();
  }

  String get sheetId => _s('sheet_id', kDefaultSheetId);
  Future<void> setSheetId(String v) => _set('sheet_id', v.trim());

  /// Optional web address that returns guest data as CSV (e.g. the front office
  /// sheet's Apps Script). When empty the sheet is read directly by its ID.
  String get guestUrl => _s('guest_url', kDefaultGuestUrl);
  Future<void> setGuestUrl(String v) => _set('guest_url', v.trim());

  /// Last guest name and ticker messages, shown instantly when the launcher restarts.
  String get cachedGuest => _s('cached_guest', '');
  Future<void> setCachedGuest(String v) async => _prefs.setString('amadi_cached_guest', v);
  String get cachedGuestRoom => _s('cached_guest_room', '');
  Future<void> setCachedGuestRoom(String v) async => _prefs.setString('amadi_cached_guest_room', v);
  List<String> get cachedTicker => _prefs.getStringList('amadi_cached_ticker') ?? const [];
  Future<void> setCachedTicker(List<String> v) async => _prefs.setStringList('amadi_cached_ticker', v);

  /// Slow zoom and pan on the home screen photos (off for TVs that struggle).
  bool get welcomeMotion => _prefs.getBool('amadi_welcome_motion') ?? true;
  Future<void> setWelcomeMotion(bool v) async {
    await _prefs.setBool('amadi_welcome_motion', v);
    notifyListeners();
  }

  /// Hides Apple TV, Prime Video and JioHotstar from the dock.
  bool get youtubeOnly => _prefs.getBool('amadi_youtube_only') ?? false;
  Future<void> setYoutubeOnly(bool v) async {
    await _prefs.setBool('amadi_youtube_only', v);
    notifyListeners();
  }

  String get checkoutTime => _s('checkout_time', '11:00');
  Future<void> setCheckoutTime(String v) => _set('checkout_time', v.trim());

  String get breakfast => _s('breakfast', '8:30 to 10:30 AM');
  Future<void> setBreakfast(String v) => _set('breakfast', v.trim());

  String get housekeeping => _s('housekeeping', 'Until 5 PM');
  Future<void> setHousekeeping(String v) => _set('housekeeping', v.trim());

  String get frontDesk => _s('front_desk', 'Dial 99');
  Future<void> setFrontDesk(String v) => _set('front_desk', v.trim());

  String get restaurant => _s('restaurant', 'Dial 77');
  Future<void> setRestaurant(String v) => _set('restaurant', v.trim());

  String get wifiSsid => _s('wifi_ssid', 'Amadi_Staff');
  Future<void> setWifiSsid(String v) => _set('wifi_ssid', v.trim());

  String get wifiPassword => _s('wifi_password', 'beach12345');
  Future<void> setWifiPassword(String v) => _set('wifi_password', v);

  String get fallbackSsid => _s('fallback_ssid', 'Amadi_Guest');
  Future<void> setFallbackSsid(String v) => _set('fallback_ssid', v.trim());
  String get fallbackPassword => _s('fallback_password', 'beach1234');
  Future<void> setFallbackPassword(String v) => _set('fallback_password', v);

  String get weatherPlace => _s('weather_place', 'Goa');
  Future<void> setWeatherPlace(String v) => _set('weather_place', v.trim());

  double get weatherLat => double.tryParse(_s('weather_lat', '15.55')) ?? 15.55;
  double get weatherLon => double.tryParse(_s('weather_lon', '73.75')) ?? 73.75;
  Future<void> setWeatherLatLon(String lat, String lon) async {
    if (double.tryParse(lat.trim()) != null) await _prefs.setString('amadi_weather_lat', lat.trim());
    if (double.tryParse(lon.trim()) != null) await _prefs.setString('amadi_weather_lon', lon.trim());
    notifyListeners();
  }

  /// Package chosen by staff for a dock slot, or null to auto-detect.
  String? dockPackage(String slotId) => _prefs.getString('amadi_dock_$slotId');
  Future<void> setDockPackage(String slotId, String? pkg) async {
    if (pkg == null) {
      await _prefs.remove('amadi_dock_$slotId');
    } else {
      await _prefs.setString('amadi_dock_$slotId', pkg);
    }
    notifyListeners();
  }
}
