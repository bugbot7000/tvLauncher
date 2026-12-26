import 'package:flauncher/amadi/amadi_settings.dart';
import 'package:flauncher/amadi/app_installer_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  // Missing apps are put back behind the home screen: nothing to see, and it says when it's done.
  for (final free in [true, false]) {
    testWidgets('unseen installer, ${free ? 'no app list' : 'another one is running'}', (tester) async {
      final calls = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('amadi/bridge'), (call) async {
        calls.add(call.method);
        return call.method == 'installerBegin' ? free : null;
      });
      SharedPreferences.setMockInitialValues({'amadi_apps_manifest_id': ''});
      final settings = AmadiSettings(await SharedPreferences.getInstance());
      var done = 0;
      await tester.pumpWidget(ChangeNotifierProvider<AmadiSettings>.value(
          value: settings,
          child: MaterialApp(home: Stack(children: [const Text('home'), AppInstallerPage(unseen: () => done++)]))));
      expect(find.text('home'), findsOneWidget);
      expect(find.byType(Text), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await tester.pump(const Duration(seconds: 5));
      if (free) {
        expect(settings.appsManifestId, isEmpty);
        expect(calls, contains('installerEnd'));
      }
      expect(done, 1);
      expect(find.text('home'), findsOneWidget);
    });
  }
}
