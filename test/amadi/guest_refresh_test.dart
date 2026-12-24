import 'package:flauncher/amadi/amadi_settings.dart';
import 'package:flauncher/amadi/guest_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('a name that disappears for one check does not sign the guest out', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    var signOuts = 0, name = 'Maya';
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('amadi/bridge'), (c) async {
      if (c.method.toLowerCase().contains('signout')) signOuts++;
      return null;
    });
    SharedPreferences.setMockInitialValues({'amadi_room': '204', 'amadi_cached_guest': 'Maya', 'amadi_cached_guest_room': '204'});
    final settings = AmadiSettings(await SharedPreferences.getInstance());
    final client = MockClient((_) async => http.Response('"Room","First Name"\n"204","$name"', 200));
    await http.runWithClient(() async {
      final guests = GuestService(settings);
      await guests.refresh();
      name = '';
      await guests.refresh();
      expect(guests.guest?.name, 'Maya');
      name = 'Maya';
      await guests.refresh();
      expect(signOuts, 0);

      name = ''; // really checked out: gone twice in a row
      await guests.refresh();
      await guests.refresh();
      expect(guests.guest, isNull);
      expect(signOuts, 1);

      name = 'Raj'; // a new guest is shown at once
      await guests.refresh();
      expect(guests.guest?.name, 'Raj');
      expect(signOuts, 2);
      guests.dispose();
    }, () => client);
  });
}
