import 'dart:io';
import 'dart:ui' as ui;

import 'package:flauncher/amadi/amadi_home.dart';
import 'package:flauncher/amadi/amadi_scene.dart';
import 'package:flauncher/amadi/amadi_settings.dart';
import 'package:flauncher/amadi/guest_service.dart';
import 'package:flauncher/amadi/promo_poster.dart';
import 'package:flauncher/amadi/promo_service.dart';
import 'package:flauncher/amadi/weather_service.dart';
import 'package:flauncher/providers/apps_service.dart';
import 'package:flauncher/providers/network_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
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

Promo _promo(String id, File picture, String title, String line) =>
    Promo(id: id, video: false, size: 1, title: title, line: line, start: 0, end: null, file: picture, small: picture);

Future<void> _font(String family, List<String> files) async {
  final loader = FontLoader(family);
  for (final f in files) {
    loader.addFont(File(f).readAsBytes().then((b) => ByteData.sublistView(b)));
  }
  await loader.load();
}

T _painter<T extends CustomPainter>(WidgetTester tester) =>
    tester.widgetList<CustomPaint>(find.byType(CustomPaint)).map((w) => w.painter).whereType<T>().single;

void main() {
  setUpAll(() async {
    const f = 'assets/fonts';
    await _font('Playfair Display', ['$f/PlayfairDisplay-Regular.ttf', '$f/PlayfairDisplay-Italic.ttf']);
    await _font('Roboto', ['$f/Roboto-Light.ttf', '$f/Roboto-Regular.ttf', '$f/Roboto-Medium.ttf']);
    final flutter = Platform.environment['FLUTTER_ROOT'];
    final icons = File('$flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
    if (icons.existsSync()) await _font('MaterialIcons', [icons.path]);
  });

  for (final name in ['Maya', '']) {
    testWidgets('welcome, any button, home screen, for "$name"', (tester) async {
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('amadi/bridge'),
          (call) async => call.method.toLowerCase().contains('version') ? '1.0' : null);
      SharedPreferences.setMockInitialValues(
          {'amadi_room': '204', 'amadi_cached_guest': name, 'amadi_cached_guest_room': '204'});
      final settings = AmadiSettings(await SharedPreferences.getInstance());
      final apps = MockAppsService(), network = _Network(), promos = _Promos();
      when(apps.applications).thenReturn([]);

      // Pictures are decoded outside the test clock.
      Future<void> settle(int rounds) async {
        for (var i = 0; i < rounds; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
          await tester.pump(const Duration(milliseconds: 100));
        }
      }

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final key = GlobalKey();
      await tester.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider<AmadiSettings>.value(value: settings),
          ChangeNotifierProvider(create: (_) => GuestService(settings), lazy: false),
          ChangeNotifierProvider(create: (_) => WeatherService(settings)),
          ChangeNotifierProvider<AppsService>.value(value: apps),
          ChangeNotifierProvider<NetworkService>.value(value: network),
          ChangeNotifierProvider<PromoService>.value(value: promos),
        ],
        child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: ThemeData(brightness: Brightness.dark, fontFamily: 'Roboto'),
            home: RepaintBoundary(key: key, child: const AmadiHome())),
      ));
      await settle(20);
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await settle(60);

      SceneInfoPainter info() => _painter<SceneInfoPainter>(tester);
      expect(info().info, isNotNull);
      expect(info().seconds(), greaterThan(kPulseAt));
      expect(_painter<SceneNetworkPainter>(tester).wired, isFalse);
      network.plugIn();
      await settle(1);
      expect(_painter<SceneNetworkPainter>(tester).wired, isTrue);

      // Move along the dock and open an app that isn't there.
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'amadi-dock-0');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await settle(5);
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'amadi-dock-1');
      // The pulse runs once: after that nothing moves.
      final still = info().seconds();
      await tester.pump(const Duration(seconds: 20));
      expect(info().seconds(), still);
      expect(tester.hasRunningAnimations, isFalse);
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await settle(3);
      expect(find.textContaining('is not installed on this TV'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 0000 shows the welcome again; three zeros or a mix of numbers don't.
      Future<void> type(String digits) async {
        for (final d in digits.split('')) {
          await tester.sendKeyEvent(d == '0' ? LogicalKeyboardKey.digit0 : LogicalKeyboardKey.digit2);
          await tester.pump(const Duration(milliseconds: 100));
        }
      }

      await type('0002');
      await settle(3);
      expect(info().seconds(), still);
      await type('0000');
      await settle(3);
      expect(info().seconds(), 0);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await settle(60);
      expect(info().seconds(), still);
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'amadi-dock-0');

      // 580 opens the settings, and so does the old 2580: once, with nothing left typed.
      const digit5 = LogicalKeyboardKey.digit5, digit8 = LogicalKeyboardKey.digit8, digit0 = LogicalKeyboardKey.digit0;
      Future<void> press(List<LogicalKeyboardKey> keys) async {
        for (final k in keys) {
          await tester.sendKeyEvent(k);
          await tester.pump(const Duration(milliseconds: 100));
        }
        await settle(10);
      }

      await press([LogicalKeyboardKey.digit2, digit5, digit8, digit0]);
      expect(find.text('Hotel settings', skipOffstage: false), findsOneWidget);
      Navigator.of(tester.element(find.text('Hotel settings'))).pop();
      await settle(10);
      expect(find.text('Hotel settings', skipOffstage: false), findsNothing);
      await press([digit8, digit0]);
      expect(find.text('Hotel settings'), findsNothing);
      await press([digit5, digit8, digit0]);
      expect(find.text('Hotel settings'), findsOneWidget);
      expect(find.text('Show only YouTube'), findsNothing);
      await tester.scrollUntilVisible(find.text('Test promo'), 100, scrollable: find.byType(Scrollable).first);
      expect(find.text('Test promo'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('Amadi TV launcher'), 200, scrollable: find.byType(Scrollable).first);
      expect(find.text('About and updates'), findsOneWidget);
      expect(find.text('Updates'), findsNothing);
      Navigator.of(tester.element(find.text('Hotel settings'))).pop();
      await settle(10);
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'amadi-dock-0');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await settle(5);

      // With AMADI_FRAMES=<folder>, the screen is also saved there as a picture.
      Future<void> save(String what) async {
        final dir = Platform.environment['AMADI_FRAMES'];
        if (dir == null) return;
        await tester.runAsync(() async {
          final img = await (key.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
          final png = await img.toByteData(format: ui.ImageByteFormat.png);
          File('$dir/home-${name.split(' ').first}-$what.png').writeAsBytesSync(png!.buffer.asUint8List());
        });
      }

      // The message at the bottom goes away.
      await tester.pump(const Duration(seconds: 5));
      await settle(10);
      await save('normal');

      // Two promos start: the poster comes, everything else moves left.
      final folder = Directory.systemTemp.createTempSync('poster');
      addTearDown(() => folder.deleteSync(recursive: true));
      final tall = File('${folder.path}/tall'), wide = File('${folder.path}/wide');
      await tester.runAsync(() async {
        for (final (file, w, h) in [(tall, 540, 960), (wide, 960, 540)]) {
          final rec = ui.PictureRecorder();
          Canvas(rec)
            ..drawColor(const Color(0xFF2A6F78), BlendMode.src)
            ..drawCircle(Offset(w / 2, h / 2), 200, Paint()..color = const Color(0xFFE8A04C));
          final png = await (await rec.endRecording().toImage(w, h)).toByteData(format: ui.ImageByteFormat.png);
          await file.writeAsBytes(png!.buffer.asUint8List());
        }
      });
      final one = _promo('1', tall, 'Seafood night on the beach', 'Tonight, 7 pm'), two = _promo('2', wide, '', '');
      promos.set([one, two]);
      await settle(25);
      expect(find.text('Seafood night on the beach'), findsOneWidget);
      expect(_painter<SceneDockPainter>(tester).dock!.place, ScenePlace.besidePromo);
      await save('promo');
      // Right past the last app, OK: full screen. OK again: back.
      for (var i = 0; i < 3; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await settle(3);
      }
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'amadi-promo');
      PromoPoster poster() => tester.widget<PromoPoster>(find.byType(PromoPoster));
      await save('selected');
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await settle(6);
      expect(poster().full, isTrue);
      await save('full');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await settle(10);
      await save('full-second');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(6);
      expect(poster().full, isFalse);
      await save('second');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await settle(3);
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'amadi-dock-3');

      // The last promo ends while it is on the full screen: the normal home screen again.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await settle(6);
      promos.set(const []);
      await settle(25);
      expect(find.byType(PromoPoster), findsNothing);
      expect(_painter<SceneDockPainter>(tester).dock!.place, ScenePlace.normal);
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'amadi-dock-0');
      expect(tester.hasRunningAnimations, isFalse);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 1));
    });
  }
}
