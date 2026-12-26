import 'dart:async';
import 'dart:io';

import 'package:flauncher/amadi/amadi_home.dart';
import 'package:flauncher/amadi/amadi_settings.dart';
import 'package:flauncher/amadi/app_installer_page.dart';
import 'package:flauncher/amadi/guest_service.dart';
import 'package:flauncher/amadi/promo_service.dart';
import 'package:flauncher/amadi/weather_service.dart';
import 'package:flauncher/providers/apps_service.dart';
import 'package:flauncher/providers/network_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../mocks.mocks.dart';

class _Network extends ChangeNotifier implements NetworkService {
  @override
  bool get hasInternetAccess => true;
  NetworkType type = NetworkType.Wifi;
  @override
  NetworkType get networkType => type;
  void plugIn() {
    type = NetworkType.Wired;
    notifyListeners();
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _Promos extends ChangeNotifier implements PromoService {
  @override
  List<Promo> current = const [];
  @override
  bool testing = false;
  void set(List<Promo> v) {
    current = v;
    notifyListeners();
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

Future<void> _font(String family, List<String> files) async {
  final loader = FontLoader(family);
  for (final f in files) {
    loader.addFont(File(f).readAsBytes().then((b) => ByteData.sublistView(b)));
  }
  await loader.load();
}

void main() {
  setUpAll(() async {
    const f = 'assets/fonts';
    await _font('Playfair Display', ['$f/PlayfairDisplay-Regular.ttf', '$f/PlayfairDisplay-Italic.ttf']);
    await _font('Roboto', ['$f/Roboto-Light.ttf', '$f/Roboto-Regular.ttf', '$f/Roboto-Medium.ttf']);
    final flutter = Platform.environment['FLUTTER_ROOT'];
    final icons = File('$flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
    if (icons.existsSync()) await _font('MaterialIcons', [icons.path]);
  });

  testWidgets('apps missing at power-on are put back without showing the installer', (tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var asked = 0;
    final hold = Completer<bool>();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('amadi/bridge'), (call) async {
      if (call.method == 'installerBegin') {
        asked++;
        return hold.future; // still busy
      }
      return null; // no app is installed
    });
    SharedPreferences.setMockInitialValues({'amadi_room': '204', 'amadi_apps_manifest_id': ''});
    final settings = AmadiSettings(await SharedPreferences.getInstance());
    final apps = MockAppsService();
    when(apps.applications).thenReturn([]);
    Future<void> settle(int rounds) async {
      for (var i = 0; i < rounds; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<AmadiSettings>.value(value: settings),
        ChangeNotifierProvider(create: (_) => GuestService(settings), lazy: false),
        ChangeNotifierProvider(create: (_) => WeatherService(settings)),
        ChangeNotifierProvider<AppsService>.value(value: apps),
        ChangeNotifierProvider<NetworkService>.value(value: _Network()),
        ChangeNotifierProvider<PromoService>.value(value: _Promos()),
      ],
      child: const MaterialApp(home: AmadiHome()),
    ));
    await settle(20);
    // The welcome is on screen, and nothing else came over it.
    expect(asked, 0);
    expect(find.byType(AppInstallerPage), findsNothing);
    await tester.pump(const Duration(seconds: 20));
    await settle(10);
    expect(asked, 1);
    expect(find.byType(AppInstallerPage), findsOneWidget);
    expect(find.textContaining('app list'), findsNothing);
    expect(find.text('Setting up apps'), findsNothing);
    expect(ModalRoute.of(tester.element(find.byType(AmadiHome)))!.isCurrent, isTrue);

    // Opening one says that it is on its way.
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await settle(40);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await settle(5);
    expect(find.textContaining('is being installed on this TV'), findsOneWidget);
    // The settings show how far it is.
    AppInstallerPage.background.value = const [
      (label: 'YouTube', status: 'Downloading YouTube: 43.20%', progress: .4, failed: false),
      (label: 'Prime Video', status: 'Waiting', progress: 0, failed: false),
    ];
    for (final k in [LogicalKeyboardKey.digit5, LogicalKeyboardKey.digit8, LogicalKeyboardKey.digit0]) {
      await tester.sendKeyEvent(k);
    }
    await settle(10);
    expect(find.text('Hotel settings'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Prime Video: waiting'), 100, scrollable: find.byType(Scrollable).first);
    expect(find.text('Downloading YouTube: 43.20%'), findsOneWidget);
    hold.complete(false);
    await settle(5);
    expect(find.byType(AppInstallerPage, skipOffstage: false), findsNothing);
    expect(find.text('Installing missing apps in the background'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 60));
  });
}
