import 'dart:io';
import 'dart:ui' as ui;

import 'package:flauncher/amadi/amadi_scene.dart';
import 'package:flauncher/amadi/wifi_password.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// With AMADI_FRAMES=<folder>, the frames are also saved there as pictures to look at.
final String? _framesDir = Platform.environment['AMADI_FRAMES'];

Future<void> _font(String family, List<String> files) async {
  final loader = FontLoader(family);
  for (final f in files) {
    loader.addFont(File('assets/fonts/$f').readAsBytes().then((b) => ByteData.sublistView(b)));
  }
  await loader.load();
}

Future<ui.Image> _decode(String path) async {
  final codec = await ui.instantiateImageCodec(await File(path).readAsBytes());
  return (await codec.getNextFrame()).image;
}

class _Scene {
  final GreetingSheet greeting;
  final ClockSheet clock;
  final InfoSheet info;
  final DockSheet dock;
  final ui.Image sharp, blur;
  _Scene(this.greeting, this.clock, this.info, this.dock, this.sharp, this.blur);

  static Future<_Scene> make(String name, {int wall = 1, ScenePlace place = ScenePlace.normal}) async => _Scene(
        await GreetingSheet.make(GreetingWords(name: name, part: 'evening'), 1, place),
        await ClockSheet.make(const ClockWords(time: '7:42', half: 'PM', date: 'Thursday, 24 December  ·  27°C', room: '204'), 1, place),
        await InfoSheet.make(InfoWords(network: 'Amadi_Guest', password: wifiPassword(name) ?? 'your first name + 1234', desk: '99', restaurant: '77'), 1, place),
        await DockSheet.make([for (final a in ['youtube', 'prime', 'jiohotstar', 'appletv']) await _decode('assets/dock/$a.png')], 1, place),
        await _decode('assets/home/Wall_$wall.jpg'),
        await _decode('assets/home/Wall_${wall}_blur.jpg'),
      );

  Future<ui.Image> frame(double s, {List<double> weights = const [1, 0, 0, 0], bool photo = true, bool online = true, bool wired = false}) async {
    final rec = ui.PictureRecorder();
    final c = Canvas(rec, const Rect.fromLTWH(0, 0, kStageW, kStageH));
    const size = Size(kStageW, kStageH), still = AlwaysStoppedAnimation<double>(1);
    if (photo) {
      ScenePhotoPainter(repaint: still, seconds: () => s, wallFade: still, sharp: sharp, blur: blur).paint(c, size);
    }
    SceneTextPainter(repaint: still, seconds: () => s, greeting: greeting, clock: clock).paint(c, size);
    SceneInfoPainter(repaint: still, seconds: () => s, info: info).paint(c, size);
    c.save();
    c.translate(1784, 62);
    SceneNetworkPainter(wired: wired, online: online).paint(c, const Size(40, 40));
    c.restore();
    SceneDockPainter(repaint: still, seconds: () => s, weights: () => weights, dock: dock, slots: const [0, 1, 2, 3]).paint(c, size);
    return rec.endRecording().toImage(kStageW.toInt(), kStageH.toInt());
  }
}

Future<void> _save(ui.Image img, String name) async {
  if (_framesDir == null) return;
  final png = await img.toByteData(format: ui.ImageByteFormat.png);
  File('$_framesDir/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
}

/// Whether anything is drawn in the given columns.
Future<bool> _inked(ui.Image img, int fromX, int toX) async {
  final px = (await img.toByteData())!;
  for (var y = 0; y < img.height; y++) {
    for (var x = fromX; x < toX; x++) {
      if (px.getUint8((y * img.width + x) * 4 + 3) > 40) return true;
    }
  }
  return false;
}

void main() {
  setUpAll(() async {
    await _font('Playfair Display', ['PlayfairDisplay-Regular.ttf', 'PlayfairDisplay-Italic.ttf']);
    await _font('Roboto', ['Roboto-Light.ttf', 'Roboto-Regular.ttf', 'Roboto-Medium.ttf']);
  });

  testWidgets('long, short and missing names stay inside the screen margins', (tester) async {
    await tester.runAsync(() async {
      for (final name in ['Maya', 'Venkatanarasimharajuvaripeta', '']) {
        final scene = await _Scene.make(name);
        for (final s in [0.0, 9.0]) {
          final img = await scene.frame(s, photo: false);
          await _save(img, 'fit-${name.isEmpty ? 'empty' : name}-${s == 0 ? 'welcome' : 'home'}');
          expect(await _inked(img, 0, 90), isFalse, reason: '"$name" left at $s');
          expect(await _inked(img, 1850, 1920), isFalse, reason: '"$name" right at $s');
        }
      }
    });
  });

  testWidgets('beside a promo, everything stays left of the poster', (tester) async {
    await tester.runAsync(() async {
      for (final name in ['Maya', 'Venkatanarasimharajuvaripeta', '']) {
        final scene = await _Scene.make(name, place: ScenePlace.besidePromo);
        final img = await scene.frame(9, photo: false);
        await _save(img, 'promo-${name.isEmpty ? 'empty' : name}');
        expect(await _inked(img, 0, 40), isFalse, reason: '"$name" left');
        expect(await _inked(img, 1285, 1700), isFalse, reason: '"$name" right');
      }
    });
  });

  test('gaps between the apps are equal, whichever is selected', () {
    for (final place in [ScenePlace.normal, ScenePlace.besidePromo]) {
      for (var sel = 0; sel < 4; sel++) {
        final r = DockSheet.layout([for (var i = 0; i < 4; i++) i == sel ? 1 : 0], place: place);
        for (var i = 0; i < 3; i++) {
          // The outline of the selected app counts as part of it.
          final ring = DockSheet.ringGap * place.dockSize;
          final left = r[i].right + (i == sel ? ring : 0), right = r[i + 1].left - (i + 1 == sel ? ring : 0);
          expect(right - left, closeTo(DockSheet.gap * place.dockSize, .001));
        }
      }
    }
  });

  testWidgets('frames of the animation', (tester) async {
    await tester.runAsync(() async {
      final scene = await _Scene.make('Maya');
      for (final f in [0, 3, 6, 9, 12, 15, 18, 21, 24, 27, 30, 34, 40, 44, 48, 52, 60, 100]) {
        await _save(await scene.frame(f * .05), 'f${'$f'.padLeft(2, '0')}');
      }
      for (var w = 1; w <= 8; w++) {
        final photo = await _Scene.make('Maya', wall: w);
        await _save(await photo.frame(9, online: w != 5, wired: w > 5), 'wall$w');
      }
    });
  }, skip: _framesDir == null);
}
