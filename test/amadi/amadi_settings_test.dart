import 'package:flauncher/amadi/amadi_settings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('settings no longer shown to staff go back to the defaults once', () async {
    SharedPreferences.setMockInitialValues({
      'amadi_start_volume': '15',
      'amadi_dinner_time': '',
      'amadi_auto_off_minutes': '60',
      'amadi_quiet_volume': '15',
      'amadi_quiet_start': '23:00',
      'amadi_ui_zoom': '1.30',
      'amadi_room': '204',
    });
    final prefs = await SharedPreferences.getInstance();
    var s = AmadiSettings(prefs);
    await Future<void>.delayed(Duration.zero);

    expect(s.startVolume, '5');
    expect(s.dinnerTime, '22:15');
    expect(s.autoOffMinutes, '120');
    expect(s.quietVolume, '11');
    expect(s.quietStart, '23:00');
    expect(s.uiZoom, 1.3);
    expect(s.roomNumber, '204');

    // Only once: a value set later survives a launcher restart.
    await s.setStartVolume('7');
    s = AmadiSettings(prefs);
    await Future<void>.delayed(Duration.zero);
    expect(s.startVolume, '7');
  });
}
