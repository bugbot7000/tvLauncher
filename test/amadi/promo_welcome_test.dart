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
    testWidgets('promo on the welcome, for "$name"', (tester) async {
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
      // A promo starts while the welcome shows: it comes beside it.
      final folder = Directory.systemTemp.createTempSync('poster');
      addTearDown(() => folder.deleteSync(recursive: true));
      final file = File('${folder.path}/tall');
      await tester.runAsync(() async {
        final rec = ui.PictureRecorder();
        Canvas(rec).drawColor(const Color(0xFF2A6F78), BlendMode.src);
        final png = await (await rec.endRecording().toImage(540, 960)).toByteData(format: ui.ImageByteFormat.png);
        await file.writeAsBytes(png!.buffer.asUint8List());
      });
      await settle(20);
      promos.set([_promo('1', file, 'Dinner by the sea', 'Restaurant, dial 77')]);
      await settle(40);
      PromoPoster poster() => tester.widget<PromoPoster>(find.byType(PromoPoster));
      expect(_painter<SceneInfoPainter>(tester).seconds(), 0); // still the welcome
      expect(find.text('Dinner by the sea'), findsOneWidget);
      expect(poster().active, isTrue);

      // Any button: the home screen comes in beside it, with an app selected, not the promo.
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await settle(60);
      expect(_painter<SceneInfoPainter>(tester).seconds(), greaterThan(kPulseAt));
      expect(find.text('Dinner by the sea'), findsOneWidget);
      expect(poster().full, isFalse);
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'amadi-dock-0');
      expect(_painter<SceneDockPainter>(tester).dock!.place, ScenePlace.besidePromo);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 60));
    });
  }
}
