/*
 * Amadi additions to Arc Launcher (GPL-3.0-or-later).
 * "This TV will turn off": the message card in the same look as the ones drawn over apps
 * (AmadiCardView and AmadiCardScene on the Android side; keep the two alike), on a black screen.
 */
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

const _kYellow = Color(0xFFFFC225);

class OffCard extends StatefulWidget {
  final int seconds;
  const OffCard({super.key, required this.seconds});

  @override
  State<OffCard> createState() => _OffCardState();
}

class _OffCardState extends State<OffCard> with SingleTickerProviderStateMixin {
  final _time = ValueNotifier<double>(0);
  late final Ticker _ticker = createTicker((d) => _time.value = d.inMicroseconds / 1e6);

  @override
  void initState() {
    super.initState();
    _ticker.start();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _time.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final n = widget.seconds;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 900),
      curve: const Cubic(.16, 1, .3, 1),
      builder: (_, v, child) => Opacity(opacity: v, child: Transform.translate(offset: Offset(0, 24 * (1 - v)), child: child)),
      child: Container(
        width: 640,
        height: 220,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(color: const Color(0xFF121718), borderRadius: BorderRadius.circular(30)),
        foregroundDecoration:
            BoxDecoration(border: Border.all(color: const Color(0x66F3D9A4), width: 2), borderRadius: BorderRadius.circular(30)),
        child: Row(children: [
          SizedBox(width: 180, height: 220, child: RepaintBoundary(child: CustomPaint(painter: MoonPainter(_time)))),
          const SizedBox(width: 30),
          Expanded(
            child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text.rich(
                TextSpan(text: 'This TV will turn\noff in ', children: [
                  TextSpan(text: '$n second${n == 1 ? '' : 's'}', style: const TextStyle(color: _kYellow)),
                ]),
                style: const TextStyle(fontFamily: 'Playfair Display', fontSize: 42, height: 50 / 42, color: Colors.white),
              ),
              const SizedBox(height: 10),
              const Text('Press any button to keep it on',
                  style: TextStyle(fontFamily: 'Roboto', fontSize: 26, height: 35 / 26, color: Color(0xD9FFFFFF))),
            ]),
          ),
        ]),
      ),
    );
  }
}

/// The moon coming up over the sea.
class MoonPainter extends CustomPainter {
  final ValueNotifier<double> time;
  MoonPainter(this.time) : super(repaint: time);

  static const _rise = Cubic(.2, .6, .3, 1);
  static const _stars = [Offset(22, 14), Offset(74, 12), Offset(84, 34), Offset(18, 42), Offset(66, 52), Offset(34, 26)];
  static const _glints = [Offset(76, 46), Offset(82, 34), Offset(88, 24), Offset(94, 14)]; // y, width
  static final Path _moon = Path.combine(PathOperation.difference, Path()..addOval(Rect.fromCircle(center: Offset.zero, radius: 17)),
      Path()..addOval(Rect.fromCircle(center: const Offset(9.5, -7), radius: 14.5)));
  static const _skyBox = Rect.fromLTRB(0, 0, 100, 70.5), _seaBox = Rect.fromLTRB(0, 70, 100, 100);
  static Paint _down(Rect box, List<Color> colors) =>
      Paint()..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: colors).createShader(box);
  static final Paint _sky = _down(_skyBox, const [Color(0xFF080C24), Color(0xFF16204C), Color(0xFF33427E)]);
  static final Paint _sea = _down(_seaBox, const [Color(0xFF1F2B5C), Color(0xFF0A0F2A)]);
  static final Paint _halo = Paint()
    ..shader = const RadialGradient(colors: [Color(0xCCCDD6FF), Color(0x40CDD6FF), Color(0x00CDD6FF)], stops: [0, .4, 1])
        .createShader(Rect.fromCircle(center: Offset.zero, radius: 36));

  static double _wave(double t, double half) => .5 - .5 * math.cos(math.pi * t / half);

  @override
  void paint(Canvas canvas, Size size) {
    final t = time.value, k = size.longestSide / 100, p = Paint();
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.translate((size.width - 100 * k) / 2, (size.height - 100 * k) / 2);
    canvas.scale(k);
    canvas.drawRect(_skyBox, _sky);
    for (var i = 0; i < _stars.length; i++) {
      canvas.drawCircle(_stars[i], 1, p..color = Colors.white.withValues(alpha: .45 + .55 * _wave(t + i * .7, 1.8)));
    }
    canvas.save();
    canvas.translate(50, 38 + 22 * (1 - _rise.transform((t / 9).clamp(0, 1))));
    canvas.drawCircle(Offset.zero, 36, _halo);
    canvas.drawPath(_moon, p..color = const Color(0xFFFBEEC6));
    canvas.restore();
    canvas.drawRect(_seaBox, _sea);
    const bright = Color(0xFFE9DFC0);
    canvas.drawRect(const Rect.fromLTWH(0, 70, 100, .7), p..color = bright.withValues(alpha: .6));
    for (var i = 0; i < _glints.length; i++) {
      final v = _wave(t + i * .9, 2.6);
      final box = Rect.fromCenter(center: Offset(47 + 6 * v, _glints[i].dx + 1), width: _glints[i].dy * (.65 + .35 * v), height: 2);
      canvas.drawRRect(RRect.fromRectAndRadius(box, const Radius.circular(1)), p..color = bright.withValues(alpha: .5 + .45 * v));
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(MoonPainter old) => old.time != time;
}
