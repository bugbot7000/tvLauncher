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
// ignore: depend_on_referenced_packages
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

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
  List<Promo> current = const [];
  void set(List<Promo> v) {
    current = v;
    notifyListeners();
  }

  @override
  void refreshSoon() {}
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

/// A video that is ready at once, shown as a striped box.
class _Videos extends VideoPlayerPlatform {
  int open = 0, _made = 0;
  bool playing = false;
  @override
  Future<void> init() async {}
  @override
  Future<int?> create(DataSource source) async {
    open++;
    return ++_made;
  }

  @override
  Future<int?> createWithOptions(VideoCreationOptions options) => create(options.dataSource);
  @override
  Stream<VideoEvent> videoEventsFor(int id) => Stream.fromIterable(
      [VideoEvent(eventType: VideoEventType.initialized, duration: const Duration(seconds: 12), size: const Size(720, 1280))]);
  @override
  Future<void> dispose(int id) async => open--;
  @override
  Future<void> play(int id) async => playing = true;
  @override
  Future<void> pause(int id) async => playing = false;
  @override
  Future<void> setLooping(int id, bool looping) async {}
  @override
  Future<void> setVolume(int id, double volume) async {}
  @override
  Future<void> setPlaybackSpeed(int id, double speed) async {}
  @override
  Future<void> setMixWithOthers(bool mix) async {}
  @override
  Future<Duration> getPosition(int id) async => const Duration(seconds: 1);
  @override
  Widget buildView(int id) => const DecoratedBox(
      decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Colors.pink, Colors.green])));
  @override
  Widget buildViewWithOptions(VideoViewOptions options) => buildView(options.playerId);
}

Promo _promo(String id, File picture, String title, String line, {bool video = false}) =>
    Promo(id: id, video: video, size: 1, title: title, line: line, start: 0, end: null, file: picture, small: picture);

Future<void> _font(String family, List<String> files) async {
  final loader = FontLoader(family);
  for (final f in files) {
    loader.addFont(File(f).readAsBytes().then((b) => ByteData.sublistView(b)));
  }
  await loader.load();
}

/// Set SHUTTER_FRAMES to a folder to look at the pictures; PROMO_A and PROMO_B for real promos.
final _out = Platform.environment['SHUTTER_FRAMES'];

void main() {
  setUpAll(() async {
    const f = 'assets/fonts';
    await _font('Playfair Display', ['$f/PlayfairDisplay-Regular.ttf', '$f/PlayfairDisplay-Italic.ttf']);
    await _font('Roboto', ['$f/Roboto-Light.ttf', '$f/Roboto-Regular.ttf', '$f/Roboto-Medium.ttf']);
  });

  test('every slat ends flat, and the way is free before the app tiles come back', () {
    const last = Shutters.slats - 1;
    for (final (move, end) in [(ShutterMove.open, 180.0), (ShutterMove.turn, 180.0)]) {
      for (var i = 0; i < Shutters.slats; i++) {
        expect(Shutters.angle(move, i, Shutters.length(move)), closeTo(end, 1.5));
      }
    }
    expect(Shutters.angle(ShutterMove.open, last, 0), isNull);
    expect(Shutters.angle(ShutterMove.close, 0, 0), 0);
    expect(Shutters.angle(ShutterMove.close, last, Shutters.length(ShutterMove.close)), isNull);
  });

  for (final welcome in [true, false]) {
    testWidgets('comes, changes and leaves on the ${welcome ? 'welcome' : 'home screen'}', (tester) async {
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('amadi/bridge'),
          (call) async => call.method.toLowerCase().contains('version') ? '1.0' : null);
      SharedPreferences.setMockInitialValues(
          {'amadi_room': '204', 'amadi_cached_guest': 'Maya', 'amadi_cached_guest_room': '204'});
      final settings = AmadiSettings(await SharedPreferences.getInstance());
      final apps = MockAppsService(), promos = _Promos();
      when(apps.applications).thenReturn([]);
      Future<void> settle(int rounds, [int ms = 100]) async {
        for (var i = 0; i < rounds; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
          await tester.pump(Duration(milliseconds: ms));
        }
      }

      final key = GlobalKey();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider<AmadiSettings>.value(value: settings),
          ChangeNotifierProvider(create: (_) => GuestService(settings), lazy: false),
          ChangeNotifierProvider(create: (_) => WeatherService(settings)),
          ChangeNotifierProvider<AppsService>.value(value: apps),
          ChangeNotifierProvider<NetworkService>(create: (_) => _Network()),
          ChangeNotifierProvider<PromoService>.value(value: promos),
        ],
        child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: ThemeData(brightness: Brightness.dark, fontFamily: 'Roboto'),
            home: RepaintBoundary(key: key, child: const AmadiHome())),
      ));
      final folder = Directory.systemTemp.createTempSync('poster');
      addTearDown(() => folder.deleteSync(recursive: true));
      Future<File> picture(String name, Color color) async {
        final real = Platform.environment['PROMO_${name.toUpperCase()}'];
        if (real != null) return File(real);
        final rec = ui.PictureRecorder();
        Canvas(rec).drawColor(color, BlendMode.src);
        final png = await (await rec.endRecording().toImage(540, 960)).toByteData(format: ui.ImageByteFormat.png);
        return File('${folder.path}/$name')..writeAsBytesSync(png!.buffer.asUint8List());
      }

      late final File a, b;
      await tester.runAsync(() async {
        a = await picture('a', const Color(0xFFC0561F));
        b = await picture('b', const Color(0xFF2A6F78));
      });
      await settle(20);
      if (!welcome) {
        await tester.sendKeyEvent(LogicalKeyboardKey.select);
        await settle(60);
      }
      final screen = welcome ? 'welcome' : 'home';
      ShutterMove? move() => tester
          .widgetList<CustomPaint>(find.byType(CustomPaint))
          .map((w) => w.painter)
          .whereType<ShutterPainter>()
          .map((p) => p.move)
          .firstOrNull;
      // Runs until [end] is true; returns every move seen. Saves a picture every 100 ms.
      Future<Set<ShutterMove>> film(String name, bool Function() end) async {
        final seen = <ShutterMove>{};
        for (var i = 0; i < 160; i++) {
          await settle(1, 50);
          if (move() != null) seen.add(move()!);
          expect(tester.takeException(), isNull);
          if (_out != null && i.isEven && seen.isNotEmpty | (tester.binding.transientCallbackCount > 0)) {
            await tester.runAsync(() async {
              final img = await (key.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage(pixelRatio: .5);
              final png = await img.toByteData(format: ui.ImageByteFormat.png);
              File('$_out/$screen-$name-${'$i'.padLeft(3, '0')}.png').writeAsBytesSync(png!.buffer.asUint8List());
            });
          }
          if (i > 20 && end()) break;
        }
        return seen;
      }

      bool rest() => find.byType(PromoPoster).evaluate().isNotEmpty && move() == null && !tester.binding.hasScheduledFrame;
      ScenePlace place() =>
          tester.widgetList<CustomPaint>(find.byType(CustomPaint)).map((w) => w.painter).whereType<SceneDockPainter>().single.dock!.place;

      final one = _promo('1', a, '', ''), two = _promo('2', b, 'Dinner by the sea', 'Restaurant, dial 77');
      promos.set([one]);
      expect(await film('1-in', () => rest() && place() == ScenePlace.besidePromo), {ShutterMove.open});
      promos.set([two]);
      expect(await film('2-swap', () => rest() && find.text('Dinner by the sea').evaluate().isNotEmpty), {ShutterMove.turn});

      // An app in front: nothing is kept. Back again: the shutters open once more.
      for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      for (final s in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
      expect(await film('3-back', () => rest() && find.text('Dinner by the sea').evaluate().isNotEmpty), {ShutterMove.open});

      promos.set(const []);
      expect(await film('4-out', () => find.byType(PromoPoster).evaluate().isEmpty && !tester.binding.hasScheduledFrame),
          {ShutterMove.close});
      expect(place(), ScenePlace.normal);
      expect(find.byType(PromoPoster), findsNothing);

      // And it can come again.
      promos.set([one]);
      expect(await film('5-again', () => rest() && place() == ScenePlace.besidePromo), {ShutterMove.open});
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 60));
    });
  }

  testWidgets('a video turns away on the slats, and is closed after that', (tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final videos = VideoPlayerPlatform.instance = _Videos();
    final folder = Directory.systemTemp.createTempSync('poster');
    addTearDown(() => folder.deleteSync(recursive: true));
    final file = File('${folder.path}/a');
    await tester.runAsync(() async {
      final rec = ui.PictureRecorder();
      Canvas(rec).drawColor(const Color(0xFF2A6F78), BlendMode.src);
      file.writeAsBytesSync(
          (await (await rec.endRecording().toImage(540, 960)).toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List());
    });
    final film = _promo('1', file, 'Film', 'Tonight', video: true), photo = _promo('2', file, 'Photo', '');
    final key = GlobalKey<PromoPosterState>(), shot = GlobalKey();
    var gone = false;
    Widget poster(List<Promo> list) => Directionality(
        textDirection: TextDirection.ltr,
        child: RepaintBoundary(key: shot, child: PromoPoster(key: key, promos: list, active: true, onGone: () => gone = true)));
    Future<void> settle(int rounds) async {
      for (var i = 0; i < rounds; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    Future<void> save(String name) async {
      if (_out == null) return;
      await tester.runAsync(() async {
        final img = await (shot.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage(pixelRatio: .5);
        File('$_out/$name.png').writeAsBytesSync((await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List());
      });
    }

    await tester.pumpWidget(poster([film]));
    await settle(70);
    expect((videos.open, videos.playing), (1, true));
    expect(find.byType(DecoratedBox), findsWidgets);
    await save('video-0');

    await tester.pumpWidget(poster([photo]));
    await settle(12);
    expect(find.byType(Flow), findsOneWidget);
    expect((videos.open, videos.playing), (1, false)); // its last picture is still on the slats
    await save('video-1');
    await settle(50);
    expect(find.byType(Flow), findsNothing);
    expect(videos.open, 0);

    await tester.pumpWidget(poster([film]));
    await settle(70);
    expect((videos.open, videos.playing), (1, true));
    var free = false;
    key.currentState!.leave().then((_) => free = true);
    await settle(12);
    expect((free, gone), (false, false));
    await save('video-2');
    await settle(30);
    expect((free, gone, videos.open), (true, true, 0));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
