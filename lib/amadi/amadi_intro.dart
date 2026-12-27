/*
 * Amadi additions to Arc Launcher (GPL-3.0-or-later).
 * At power-on: the still palm of the start-up logo gets a star, grows into its outline and
 * fades while the welcome screen opens behind it. Timed to its sound (AmadiStartSound).
 *
 * The palm has the size and place of the start-up logo (assets/amadi_boot/bootlogo.jpg) and of
 * the picture shown while the launcher starts (drawable/start_logo), so nothing jumps.
 * As in amadi_scene.dart everything is drawn once beforehand; moving it only copies pictures.
 */
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'amadi_scene.dart';

const _kGold = Color(0xFFFFC225);
const _kCentre = Offset(kStageW / 2, kStageH / 2);

/// The logo is a square of this size, and grows to [_kGrown] times that.
const double _kSize = 384, _kGrown = 1.74;

double _clamp(double v) => v.clamp(0.0, 1.0);
double _mix(double a, double b, double p) => a + (b - a) * p;
double _ease(double from, double to, double v) {
  final p = _clamp((v - from) / (to - from));
  return p * p * (3 - 2 * p);
}

/// The timing, in seconds since the first note.
abstract final class AmadiIntro {
  /// Whether it still has to play for this power-on. Set before the first picture.
  static bool due = false;

  static const double length = 2.9;

  /// The welcome's words start to come in.
  static const double textAt = 1.72;

  // Eight notes climb to the top one at [_peak]: there the palm grows fastest. It speeds up
  // with the climb (_up) and slows down with the top note as it rings out (_down).
  static const double _peak = .90, _up = .31, _down = .40, _end = 2.1;

  /// The black opens this much after the palm grows.
  static const double _openLater = .14;

  static double _erf(double v) {
    final t = 1 / (1 + .3275911 * v.abs());
    final y = 1 - (((((1.061405429 * t - 1.453152027) * t) + 1.421413741) * t - .284496736) * t + .254829592) * t * math.exp(-v * v);
    return v < 0 ? -y : y;
  }

  static double _bell(double t) =>
      t < _peak ? _up * (1 + _erf((t - _peak) / (_up * math.sqrt2))) : _up + _down * _erf((t - _peak) / (_down * math.sqrt2));
  static final double _first = _bell(0), _last = _bell(_end);

  /// 0..1: how far the palm has grown and faded.
  static double grown(double t) => t <= 0 ? 0 : (t >= _end ? 1 : (_bell(t) - _first) / (_last - _first));
  static double opened(double t) => grown(t - _openLater);
  static double star(double t) => _ease(0, _peak * .95, t) * (1 - _ease(_peak + .16, _peak + .85, t));
  static double starTurn(double t) => math.pi * (.25 * _clamp(t / _end) + .75 * grown(t));

  /// Size of the photo behind it.
  static double photo(double t) => _mix(1.06, 1, grown(t));

  /// A line of the welcome comes in, [turn] seconds after the first.
  static double text(double t, double turn) => _ease(textAt + turn, textAt + turn + .6, t);
}

/// The palm on the stage, at rest.
final Path _palm = () {
  const across = 5.90170646, down = 5.88533803, unit = _kSize / 368;
  final p = Path();
  var i = 0;
  double x() => _kCentre.dx + (_points[i++] * across - 39.0870935 - 256) * unit;
  double y() => _kCentre.dy + (_points[i++] * down - 38.266313 - 257.5) * unit;
  for (final step in _steps.split('')) {
    switch (step) {
      case 'M':
        p.moveTo(x(), y());
      case 'L':
        p.lineTo(x(), y());
      case 'C':
        p.cubicTo(x(), y(), x(), y(), x(), y());
      default:
        p.close();
    }
  }
  return p;
}();

/// The palm, its outline and the star, drawn once.
class IntroSheet {
  static const double _half = _kSize / 2 * _kGrown + 30;

  /// The palm's pictures are as big as it gets; the star's are for a star of size 1.
  final ui.Image fill, line, glow, halo, ray, core;
  IntroSheet._(this.fill, this.line, this.glow, this.halo, this.ray, this.core);

  void dispose() {
    for (final i in [fill, line, glow, halo, ray, core]) {
      i.dispose();
    }
  }

  static Future<ui.Image> _draw(Size size, double k, void Function(Canvas) draw) async {
    final rec = ui.PictureRecorder(), canvas = Canvas(rec);
    canvas.scale(k);
    canvas.translate(size.width / 2, size.height / 2);
    draw(canvas);
    final picture = rec.endRecording();
    try {
      return await picture.toImage((size.width * k).ceil(), (size.height * k).ceil());
    } finally {
      picture.dispose();
    }
  }

  /// [k]: real screen pixels per stage unit.
  static Future<IntroSheet> make(double k) async {
    void palm(Canvas c, void Function() draw) {
      c.scale(_kGrown);
      c.translate(-_kCentre.dx, -_kCentre.dy);
      draw();
    }

    Paint stroke(double width, Color color) => Paint()
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = width / _kGrown
      ..color = color;
    Gradient radial(int steps, Color Function(double) at) =>
        RadialGradient(colors: [for (var i = 0; i <= steps; i++) at(i / steps)], stops: [for (var i = 0; i <= steps; i++) i / steps]);

    const square = Size.square(_half * 2);
    return IntroSheet._(
      await _draw(square, k, (c) => palm(c, () => c.drawPath(_palm, Paint()..color = _kGold))),
      await _draw(
          square,
          k,
          (c) => palm(c, () {
                c.clipPath(_palm);
                c.drawPath(_palm, stroke(6.4, const Color(0xFFFFCC44)));
              })),
      await _draw(
          square,
          k,
          (c) => palm(c, () {
                for (final (width, alpha) in const [(26.0, .08), (17.0, .128), (10.0, .208), (6.0, .32)]) {
                  c.drawPath(_palm, stroke(width, Color.fromRGBO(255, 170, 20, alpha)));
                }
              })),
      await _draw(const Size.square(190), k, (c) {
        final r = Rect.fromCircle(center: Offset.zero, radius: 95);
        c.drawRect(r, Paint()..shader = radial(10, (p) => Color.fromRGBO(95, 150, 255, .7 * math.exp(-p * 4.5) * (1 - p))).createShader(r));
      }),
      await _draw(const Size(360, 8), k, (c) {
        for (final (height, alpha) in const [(6.0, .35), (3.0, .8)]) {
          final r = Rect.fromCenter(center: Offset.zero, width: 360, height: height);
          Color at(int i) {
            final d = (i / 10 - 1).abs();
            return Color.fromRGBO(170, 205, 255, .8 * math.exp(-d * 3.6) * (1 - d) * alpha);
          }

          c.drawRect(
              r,
              Paint()
                ..blendMode = BlendMode.plus
                ..shader = LinearGradient(colors: [for (var i = 0; i <= 20; i++) at(i)], stops: [for (var i = 0; i <= 20; i++) i / 20]).createShader(r));
        }
      }),
      await _draw(const Size.square(44), k, (c) {
        final r = Rect.fromCircle(center: Offset.zero, radius: 22);
        c.drawRect(
            r,
            Paint()
              ..shader = const RadialGradient(colors: [Color(0xFFFFFFFF), Color(0xF2FFFFFF), Color(0x00FFFFFF)], stops: [0, .35, 1]).createShader(r));
      }),
    );
  }
}

class AmadiIntroPainter extends CustomPainter {
  final double Function() seconds;
  final IntroSheet? sheet;
  AmadiIntroPainter({required Listenable repaint, required this.seconds, required this.sheet}) : super(repaint: repaint);

  static void _put(Canvas canvas, ui.Image img, Rect to, double alpha, [BlendMode blend = BlendMode.srcOver]) {
    if (alpha <= 0) return;
    canvas.drawImageRect(
        img,
        Offset.zero & Size(img.width.toDouble(), img.height.toDouble()),
        to,
        Paint()
          ..filterQuality = FilterQuality.low
          ..blendMode = blend
          ..color = Color.fromRGBO(255, 255, 255, _clamp(alpha)));
  }

  @override
  void paint(Canvas canvas, Size size) {
    final t = seconds(), s = sheet;
    if (t <= 0 || s == null) {
      canvas.drawColor(const Color(0xFF000000), BlendMode.src);
      // The pictures are used once out of sight, so the TV has them ready.
      if (s != null) {
        for (final img in [s.fill, s.line, s.glow, s.halo, s.ray, s.core]) {
          _put(canvas, img, const Rect.fromLTWH(0, 0, 4, 4), .01);
        }
      }
      canvas.drawPath(_palm, Paint()..color = _kGold);
      return;
    }

    // The black opens from the palm outwards.
    const soft = 620.0, steps = 16;
    final open = AmadiIntro.opened(t), edge = _mix(-soft, 1160, open);
    if (open <= 0) {
      canvas.drawColor(const Color(0xFF000000), BlendMode.src);
    } else if (edge < 1150) {
      final reach = edge + soft;
      canvas.drawRect(
          const Rect.fromLTWH(0, 0, kStageW, kStageH),
          Paint()
            ..shader = ui.Gradient.radial(_kCentre, reach, [
              for (var i = 0; i <= steps; i++) Color.fromRGBO(0, 0, 0, _ease(edge, reach, reach * i / steps)),
            ], [
              for (var i = 0; i <= steps; i++) i / steps,
            ]));
    }

    // The outline fades more slowly than the palm it comes out of.
    final p = AmadiIntro.grown(t), scale = 1 + (_kGrown - 1) * p, fill = 1 - p, left = 1 - math.pow(p, 2.4).toDouble();
    if (left > .002) {
      final to = Rect.fromCenter(center: _kCentre, width: 2 * IntroSheet._half * scale / _kGrown, height: 2 * IntroSheet._half * scale / _kGrown);
      _put(canvas, s.fill, to, fill);
      _put(canvas, s.glow, to, left * _ease(0, .7, p));
      _put(canvas, s.line, to, left - fill);
    }

    final star = AmadiIntro.star(t);
    if (star > 0) {
      final w = _kSize * scale, r = (1 + .5 * star) * (.75 + .33 * scale) * 1.5;
      canvas.save();
      canvas.translate(_kCentre.dx + (.318 - .5) * w, _kCentre.dy + (.07 - .5) * w);
      _put(canvas, s.halo, Rect.fromCircle(center: Offset.zero, radius: 95 * r), star, BlendMode.plus);
      canvas.rotate(AmadiIntro.starTurn(t));
      for (final (length, turned) in const [(26.0, math.pi / 2), (17.0, 0.0)]) {
        canvas.save();
        canvas.rotate(turned);
        _put(canvas, s.ray, Rect.fromCenter(center: Offset.zero, width: 2 * length * r * 3.6, height: 8), star, BlendMode.plus);
        canvas.restore();
      }
      _put(canvas, s.core, Rect.fromCircle(center: Offset.zero, radius: 11 * r), star, BlendMode.plus);
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(AmadiIntroPainter old) => old.sheet != sheet;
}

const _steps = 'MCCCCCCCCCCLCCCCCCCCCCCCCCCCCCCCCCLCCCCCCCCCCCCCCCCCCCCCZ';
const List<double> _points = [
  78.75, 67.266, 75.485, 67.199, 75.395, 69.102, 72.637, 69.21, 71.472, 69.21, 70.96, 68.884, 70.251, 68.433, 64.539, 64.553, 62.268,
  71.387, 58.035, 68.434, 56.561, 66.959, 52.067, 66.958, 50.587, 68.434, 49.941, 68.845, 49.453, 69.149, 48.491, 69.2, 47.736,
  68.656, 46.983, 68.072, 46.239, 67.438, 49.574, 64.432, 58.929, 54.637, 59.015, 39.287, 63.866, 42.502, 64.416, 47.214, 64.44,
  47.45, 64.486, 47.956, 64.835, 48.384, 65.32, 48.532, 65.805, 48.679, 66.333, 48.519, 66.654, 48.125, 68.54, 45.807, 70.176,
  47.629, 71.078, 51.443, 71.308, 52.956, 71.391, 53.504, 71.826, 53.933, 72.376, 54.007, 72.433, 54.015, 72.489, 54.018, 72.544,
  54.018, 73.031, 54.018, 73.482, 53.733, 73.685, 53.279, 77.166, 45.496, 75.185, 38.038, 68.64, 34.279, 66.155, 32.852, 63.44,
  32.764, 61.094, 33.148, 68.577, 27.205, 75.839, 29.176, 76.185, 29.274, 76.718, 29.431, 77.291, 29.216, 77.591, 28.748, 77.891,
  28.28, 77.844, 27.67, 77.479, 27.251, 72.373, 21.416, 65.452, 20.218, 59.851, 24.202, 58.022, 25.503, 56.948, 27.32, 56.314,
  29.129, 55.703, 27.186, 54.606, 25.187, 52.637, 23.787, 47.034, 19.803, 40.115, 21.001, 35.009, 26.836, 34.644, 27.253, 34.599,
  27.861, 34.897, 28.329, 35.195, 28.797, 35.766, 29.016, 36.299, 28.86, 36.617, 28.769, 42.623, 27.137, 49.323, 31.274, 47.651,
  30.889, 45.824, 30.813, 43.956, 31.372, 36.725, 33.539, 33.096, 40.349, 34.71, 48.721, 34.815, 49.265, 35.267, 49.676, 35.819,
  49.728, 35.859, 49.731, 35.899, 49.733, 35.938, 49.733, 36.445, 49.733, 36.907, 49.425, 37.098, 48.948, 37.667, 47.527, 39.415,
  44.02, 41.423, 42.618, 42.731, 45.305, 42.952, 45.76, 43.418, 46.025, 43.932, 46.003, 44.437, 45.972, 44.875, 45.637, 45.039,
  45.158, 45.117, 44.93, 46.732, 40.456, 52.205, 38.435, 51.754, 53.875, 39.345, 60.057, 36.27, 60.761, 36.218, 60.773, 36.18,
  60.806, 36.131, 60.824, 27.657, 58.85, 20.486, 65.442, 20.393, 65.53, 19.891, 66.003, 19.868, 66.792, 20.339, 67.295, 20.812,
  67.797, 21.602, 67.823, 22.105, 67.351, 22.535, 66.95, 32.73, 57.625, 42.431, 67.324, 53.367, 78.261, 66.83, 78.536, 67.397,
  78.542, 67.402, 78.542, 67.407, 78.542, 67.412, 78.542, 68.095, 78.542, 68.652, 77.992, 68.661, 77.308, 68.67, 76.618, 68.117,
  76.052, 67.428, 76.042, 67.327, 76.041, 59.47, 75.862, 51.184, 70.964, 52.072, 70.441, 52.78, 69.826, 54.312, 69.766, 57.062,
  69.876, 57.157, 71.778, 60.415, 71.71, 63.676, 71.778, 63.771, 69.875, 66.524, 69.766, 69.281, 69.875, 69.373, 71.777, 72.637,
  71.711, 74.529, 71.711, 75.547, 71.064, 76.365, 70.544, 77.202, 69.485, 79.918, 70.366, 80, 68.517, 80, 67.825, 79.44, 67.266,
  78.75, 67.266,
];
