import 'dart:io';
import 'dart:ui' as ui;

import 'package:flauncher/amadi/amadi_home.dart';
import 'package:flauncher/amadi/amadi_intro.dart';
import 'package:flauncher/amadi/amadi_scene.dart';
import 'package:flauncher/amadi/amadi_settings.dart';
import 'package:flauncher/amadi/guest_service.dart';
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
  @override
  NetworkType get networkType => NetworkType.Wifi;
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _Promos extends ChangeNotifier implements PromoService {
  @override
  List<Promo> get current => const [];
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  setUpAll(() async {
    Future<void> font(String family, List<String> files) async {
      final loader = FontLoader(family);
      for (final f in files) {
        loader.addFont(File('assets/fonts/$f').readAsBytes().then((b) => ByteData.sublistView(b)));
      }
      await loader.load();
    }

    await font('Playfair Display', ['PlayfairDisplay-Regular.ttf', 'PlayfairDisplay-Italic.ttf']);
    await font('Roboto', ['Roboto-Light.ttf', 'Roboto-Regular.ttf', 'Roboto-Medium.ttf']);
  });

  final key = GlobalKey();
  final calls = <String>[];
  Finder intro() => find.byWidgetPredicate((w) => w is CustomPaint && w.painter is AmadiIntroPainter);
  double revealed(WidgetTester tester) =>
      tester.widgetList<CustomPaint>(find.byType(CustomPaint)).map((w) => w.painter).whereType<SceneInfoPainter>().single.seconds();

  Future<void> settle(WidgetTester tester, int rounds) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> open(WidgetTester tester, {required bool start}) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    calls.clear();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('amadi/bridge'), (call) async {
      calls.add(call.method);
      if (call.method == 'introStart') return start;
      return call.method.toLowerCase().contains('version') ? '1.0' : null;
    });
    SharedPreferences.setMockInitialValues({'amadi_room': '204', 'amadi_cached_guest': 'Maya', 'amadi_cached_guest_room': '204'});
    final settings = AmadiSettings(await SharedPreferences.getInstance());
    final apps = MockAppsService();
    when(apps.applications).thenReturn([]);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<AmadiSettings>.value(value: settings),
        ChangeNotifierProvider(create: (_) => GuestService(settings), lazy: false),
        ChangeNotifierProvider(create: (_) => WeatherService(settings)),
        ChangeNotifierProvider<AppsService>.value(value: apps),
        ChangeNotifierProvider<NetworkService>(create: (_) => _Network()),
        ChangeNotifierProvider<PromoService>(create: (_) => _Promos()),
      ],
      child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: ThemeData(brightness: Brightness.dark, fontFamily: 'Roboto'),
          home: RepaintBoundary(key: key, child: const AmadiHome())),
    ));
  }

  Future<Uint8List> pixels(WidgetTester tester, [String? save]) async => (await tester.runAsync(() async {
        final img = await (key.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
        final dir = Platform.environment['AMADI_FRAMES'];
        if (dir != null && save != null) {
          final png = await img.toByteData(format: ui.ImageByteFormat.png);
          File('$dir/intro-$save.png').writeAsBytesSync(png!.buffer.asUint8List());
        }
        return (await img.toByteData())!.buffer.asUint8List();
      }))!;

  testWidgets('the start-up palm opens the welcome once, and takes no button before that', (tester) async {
    AmadiIntro.due = true;
    await open(tester, start: true);

    // The first picture is the start-up logo, to the pixel.
    final first = await pixels(tester, 'first');
    final logo = (await tester.runAsync(() async {
      final codec = await ui.instantiateImageCodec(File('android/app/src/main/assets/amadi_boot/bootlogo.jpg').readAsBytesSync());
      return (await (await codec.getNextFrame()).image.toByteData())!.buffer.asUint8List();
    }))!;
    var difference = 0;
    for (var i = 0; i < first.length; i++) {
      difference += (first[i] - logo[i]).abs();
    }
    expect(difference / first.length, lessThan(.3));
    expect(calls, contains('introSound'));

    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    for (var i = 0; i < 80 && !calls.contains('introStart'); i++) {
      await settle(tester, 1);
    }
    expect(calls, contains('introStart'));
    expect(intro(), findsOneWidget);
    for (var t = 0; t < 32; t++) {
      if (t % 3 == 0) await pixels(tester, t.toString().padLeft(2, '0'));
      if (t == 10) await tester.sendKeyEvent(LogicalKeyboardKey.select);
      expect(revealed(tester), 0);
      await tester.pump(const Duration(milliseconds: 100));
    }
    await settle(tester, 4);
    expect(intro(), findsNothing);
    expect(tester.takeException(), isNull);
    await pixels(tester, 'end');

    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await settle(tester, 90);
    expect(revealed(tester), greaterThan(kPulseAt));
    expect(calls.where((c) => c == 'introStart'), hasLength(1));
    await tester.pumpWidget(const SizedBox());
    expect(AmadiIntro.due, isFalse);
  });

  testWidgets('not when it has played already since power-on', (tester) async {
    await open(tester, start: true);
    await settle(tester, 20);
    expect(intro(), findsNothing);
    expect(calls, isNot(contains('introStart')));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('straight to the welcome when another screen of the launcher was first', (tester) async {
    AmadiIntro.due = true;
    await open(tester, start: false);
    await settle(tester, 60);
    expect(calls, contains('introStart'));
    expect(intro(), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
