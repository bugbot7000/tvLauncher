/*
 * Amadi additions to Arc Launcher (GPL-3.0-or-later).
 * The welcome and home screens as finished pictures, and the painters that move them.
 *
 * Built for slow TVs:
 *  - Every letter, icon and app tile is drawn once into a "sheet" (one picture). During
 *    the animation the TV only copies pieces of those sheets to new places and sizes:
 *    no text layout, no blur, no clipping of rounded corners, no extra layers.
 *  - Shadows are part of the sheets.
 *  - Pieces are cut on whole screen pixels at the place where they come to rest, so
 *    the finished screen is as sharp as normal text.
 *  - The photos come already shaded (tools/shade_wallpapers.py).
 *
 * All positions are on a 1920x1080 stage; times are seconds since the button press.
 */
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

const double kStageW = 1920, kStageH = 1080;

/// The pulse that runs once through the Wi-Fi and phone details starts here.
const double kPulseAt = 2.35;

/// Where the home screen's parts rest: in the middle, or to the left of a promo.
class ScenePlace {
  final double centre, maxWidth, infoSize, dockTop, dockSize;
  const ScenePlace._(this.centre, this.maxWidth, this.infoSize, this.dockTop, this.dockSize);
  static const normal = ScenePlace._(kStageW / 2, _kMaxWidth, 1, 790, 1);
  static const besidePromo = ScenePlace._(650, 1100, .95, 800, .86);
}

const double _kMaxWidth = 1700;
const Color _kWhite = Color(0xFFFFFFFF), _kYellow = Color(0xFFFFC225);
const String _kSerif = 'Playfair Display';
const String _kSans = 'Roboto';

// ==================================================================== timing

/// CSS cubic-bezier, solved exactly. (Flutter's own Cubic stops at 0.001, which shows
/// as half-pixel steps on long moves.)
class Bez {
  final double x1, y1, x2, y2;
  const Bez(this.x1, this.y1, this.x2, this.y2);
  double call(double x) {
    if (x <= 0) return 0;
    if (x >= 1) return 1;
    var lo = 0.0, hi = 1.0, t = x;
    for (var i = 0; i < 24; i++) {
      t = (lo + hi) / 2;
      final v = 3 * (1 - t) * (1 - t) * t * x1 + 3 * (1 - t) * t * t * x2 + t * t * t;
      if (v < x) {
        lo = t;
      } else {
        hi = t;
      }
    }
    return 3 * (1 - t) * (1 - t) * t * y1 + 3 * (1 - t) * t * t * y2 + t * t * t;
  }
}

const _grow = Bez(.3, 1.3, .5, 1);

/// 0 to 1 over the part of the animation that starts at [from] and takes [length] s.
double _part(double s, double from, double length) => ((s - from) / length).clamp(0.0, 1.0);

double _square(double p) => p * p;
double _cube(double p) => p * p * p;

double _smooth(double p) => p * p * p * (p * (p * 6 - 15) + 10);

double _mix(double a, double b, double p) => a + (b - a) * p;

/// 0 to 1, a little past it, and back to rest.
double _spring(double t, double speed, double damping) => t <= 0 ? 0 : 1 - math.exp(-damping * t) * math.cos(speed * t);

/// Scattered but always the same, so every run of the animation is identical.
double _scatter(int i) {
  final x = math.sin(i * 127.1 + 3.7) * 43758.5;
  return x - x.floorToDouble();
}

const double _degree = math.pi / 180;

/// When the breeze brings something that rests at [x]: from left to right, the top first.
double _breezeAt(double x, [double later = 0]) => .68 + x / kStageW * .4 + later;

/// The way of everything beside a promo that comes or goes: from the middle to the left, or
/// back. Each line sets off at its own moment.
class SceneGlide {
  static const double length = 2.1;
  final ScenePlace from, to;

  /// Seconds since it began; before [length] is over the parts are still on their way.
  final double Function() seconds;
  const SceneGlide(this.from, this.to, this.seconds);

  bool get _leaving => to == ScenePlace.normal;

  /// How far a part has come that sets off after [delay] seconds.
  double at(double delay) {
    final t = seconds() - delay, p = _spring(t, 3.1, 4.6);
    return t > 1.6 ? _mix(p, 1, _part(t, 1.6, .3)) : p;
  }

  /// The app tiles make way from the left, and come back from the right.
  double tile(int i, int of) => at(_leaving ? .15 + .04 * (of - 1 - i) : .05 + .03 * i);

  /// Puts what is drawn next, at rest on a line whose middle is at [y], where it is now.
  /// [before] is how large it was at the old place, compared with the new one.
  void line(List<_Batch> batches, double y, double delay, [double before = 1]) {
    final p = at(delay), z = _mix(before, 1, p), centre = _mix(from.centre, to.centre, p);
    for (final b in batches) {
      b.place(z, Offset(centre - to.centre * z, y - y * z));
    }
  }
}

// ==================================================================== sheets

/// One piece of a sheet: where it is in the picture and where it rests on the stage.
class _Piece {
  Rect src = Rect.zero;
  final Rect rest;

  /// Letter box on the stage (without the padding of [rest]).
  final double x, advance;
  _Piece(this.rest, this.x, this.advance);
}

/// Collects drawings and packs them into one picture.
class _SheetBuilder {
  /// Real screen pixels per stage unit.
  final double k;
  _SheetBuilder(this.k);

  final _jobs = <(_Piece, void Function(Canvas))>[];

  _Piece add(Rect bounds, void Function(Canvas) draw, {double x = 0, double advance = 0}) {
    final rest = Rect.fromLTRB((bounds.left * k).floor() / k, (bounds.top * k).floor() / k,
        (bounds.right * k).ceil() / k, (bounds.bottom * k).ceil() / k);
    final piece = _Piece(rest, x, advance);
    _jobs.add((piece, draw));
    return piece;
  }

  Future<ui.Image> bake() async {
    const maxW = 2048.0;
    // Tallest first, so rows are packed tightly.
    final order = [..._jobs]..sort((a, b) => b.$1.rest.height.compareTo(a.$1.rest.height));
    var x = 0.0, y = 0.0, rowH = 0.0, width = 1.0;
    for (final (p, _) in order) {
      final w = (p.rest.width * k).roundToDouble(), h = (p.rest.height * k).roundToDouble();
      if (x > 0 && x + w > maxW) {
        x = 0;
        y += rowH + 2;
        rowH = 0;
      }
      p.src = Rect.fromLTWH(x, y, w, h);
      x += w + 2;
      rowH = math.max(rowH, h);
      width = math.max(width, x);
    }
    final rec = ui.PictureRecorder();
    final canvas = Canvas(rec);
    for (final (p, draw) in order) {
      canvas.save();
      canvas.clipRect(p.src, doAntiAlias: false);
      canvas.translate(p.src.left, p.src.top);
      canvas.scale(k);
      canvas.translate(-p.rest.left, -p.rest.top);
      draw(canvas);
      canvas.restore();
    }
    final picture = rec.endRecording();
    try {
      return await picture.toImage(width.ceil(), math.max(1, (y + rowH).ceil()));
    } finally {
      picture.dispose();
    }
  }
}

/// Pieces of one sheet to draw this frame, sent to the TV in a single go.
class _Batch {
  final double k;
  final _t = <RSTransform>[];
  final _r = <Rect>[];
  final _c = <Color>[];
  _Batch(this.k);

  // Everything added is then enlarged and moved by this.
  double _z = 1;
  Offset _o = Offset.zero;
  void place(double z, Offset o) {
    _z = z;
    _o = o;
  }

  /// Draws [p] moved by [move], and [scale] times its size and turned by [turn] (radians)
  /// around [pivot], a point on the stage where the piece rests.
  void add(_Piece p, {Offset move = Offset.zero, Offset pivot = Offset.zero, double scale = 1, double turn = 0, Color color = _kWhite}) {
    if (p.rest.isEmpty || color.a <= 0) return;
    final c = scale * math.cos(turn), s = scale * math.sin(turn);
    final dx = p.rest.left - pivot.dx, dy = p.rest.top - pivot.dy;
    _t.add(RSTransform(c * _z / k, s * _z / k, (pivot.dx + move.dx + c * dx - s * dy) * _z + _o.dx,
        (pivot.dy + move.dy + s * dx + c * dy) * _z + _o.dy));
    _r.add(p.src);
    _c.add(color);
  }

  static final _paint = Paint()
    ..filterQuality = FilterQuality.low
    ..isAntiAlias = false;

  void draw(Canvas canvas, ui.Image image) {
    if (_t.isEmpty) return;
    canvas.drawAtlas(image, _t, _r, _c, BlendMode.modulate, null, _paint);
  }
}

TextPainter _text(InlineSpan span) => TextPainter(text: span, textDirection: TextDirection.ltr)..layout();

TextStyle _style(String family, double size,
        {FontWeight weight = FontWeight.w400, bool italic = false, Color color = const Color(0xFFFFFFFF), double? spacing, List<Shadow>? shadows}) =>
    TextStyle(
        fontFamily: family,
        fontSize: size,
        fontWeight: weight,
        fontStyle: italic ? FontStyle.italic : FontStyle.normal,
        letterSpacing: spacing,
        color: color,
        shadows: shadows);

double _widthOf(String s, TextStyle style) {
  if (s.isEmpty) return 0;
  final tp = _text(TextSpan(text: s, style: style));
  final w = tp.maxIntrinsicWidth;
  tp.dispose();
  return w;
}

/// Splits [text] into one piece per letter, each exactly where it sits in the whole line.
/// ([x], [top]) is the line's box of height [lineHeight].
List<_Piece> _letters(_SheetBuilder b, String text, TextStyle style, double x, double top, double lineHeight, {double? pad}) {
  if (text.isEmpty) return const [];
  final whole = _text(TextSpan(text: text, style: style));
  final y = top + (lineHeight - whole.height) / 2, size = style.fontSize!;
  final out = <_Piece>[];
  var index = 0;
  double at(int i) => whole.getOffsetForCaret(TextPosition(offset: i), Rect.zero).dx;
  for (final rune in text.runes) {
    final ch = String.fromCharCode(rune), left = x + at(index);
    index += ch.length;
    final right = index < text.length ? x + at(index) : x + whole.maxIntrinsicWidth;
    if (ch == ' ') {
      // Nothing to draw, but it keeps its turn in the letter by letter timing.
      out.add(_Piece(Rect.zero, left, right - left));
      continue;
    }
    final side = pad ?? size * .3, over = pad ?? 0;
    out.add(b.add(Rect.fromLTRB(left - side, y - over, right + side, y + whole.height + over), (c) {
      final tp = _text(TextSpan(text: ch, style: style));
      tp.paint(c, Offset(left, y));
      tp.dispose();
    }, x: left, advance: right - left));
  }
  whole.dispose();
  return out;
}

_Piece _run(_SheetBuilder b, InlineSpan span, double x, double top, double lineHeight, {double pad = 6}) {
  final m = _text(span);
  final w = m.maxIntrinsicWidth, h = m.height, y = top + (lineHeight - h) / 2;
  m.dispose();
  return b.add(Rect.fromLTRB(x - pad, y - pad, x + w + pad, y + h + pad), (c) {
    final tp = _text(span);
    tp.paint(c, Offset(x, y));
    tp.dispose();
  }, x: x, advance: w);
}

/// Soft dark edge that keeps the text readable on bright photos.
const List<Shadow> _soften = [
  Shadow(color: Color(0xBF000000), blurRadius: 4),
  Shadow(color: Color(0x99000000), offset: Offset(0, 2), blurRadius: 10),
  Shadow(color: Color(0x80000000), offset: Offset(0, 2), blurRadius: 24),
];
const double _kShadowPad = 30;

/// A letter (or whole run of text, or icon) and the shadow that goes under it.
class _Glyph {
  final _Piece face, shadow;
  const _Glyph(this.face, this.shadow);

  /// Middle of the letter, on a line whose middle is at [y].
  Offset centre(double y) => Offset(face.x + face.advance / 2, y);

  void draw(_Batch faces, _Batch shadows,
      {Offset move = Offset.zero, Offset pivot = Offset.zero, double scale = 1, double turn = 0, double alpha = 1, double shadowAlpha = 1, Color color = _kWhite}) {
    if (alpha <= 0) return;
    faces.add(face, move: move, pivot: pivot, scale: scale, turn: turn, color: color.withValues(alpha: alpha));
    if (shadowAlpha > 0) {
      shadows.add(shadow, move: move, pivot: pivot, scale: scale, turn: turn, color: _kWhite.withValues(alpha: alpha * shadowAlpha));
    }
  }

  /// Blown in from the left to its place; [u] is the time since it set off.
  void arrive(_Batch faces, _Batch shadows, Offset centre, double u, {int i = 0, bool wide = false}) {
    if (u <= 0) return;
    final left = 1 - _spring(u, 6.4, 5);
    draw(faces, shadows,
        move: Offset(-250 * left, (wide ? 10 : 34) * left * math.sin(i + u * 5)),
        pivot: centre,
        turn: (wide ? -2 : -13) * _degree * left,
        alpha: _part(u, 0, .34));
  }
}

TextStyle _dark(TextStyle s) => s.copyWith(color: const Color(0x00000000), shadows: _soften);

List<_Glyph> _glyphs(_SheetBuilder b, String text, TextStyle style, double x, double top, double lineHeight) {
  final faces = _letters(b, text, style, x, top, lineHeight);
  final shadows = _letters(b, text, _dark(style), x, top, lineHeight, pad: _kShadowPad);
  return [for (var i = 0; i < faces.length; i++) _Glyph(faces[i], shadows[i])];
}

_Glyph _phrase(_SheetBuilder b, String text, TextStyle style, double x, double top, double lineHeight, {double pad = 6}) => _Glyph(
    _run(b, TextSpan(text: text, style: style), x, top, lineHeight, pad: pad),
    _run(b, TextSpan(text: text, style: _dark(style)), x, top, lineHeight, pad: math.max(pad, _kShadowPad)));

enum SceneIcon { wifi, wifiOff, ethernet, ethernetOff, key, bell, food }

/// Line icons on a 24x24 grid.
void _icon(Canvas c, SceneIcon icon, Offset at, double size, Color color, {bool shadow = false}) {
  final p = Path();
  var dot = false;
  switch (icon) {
    case SceneIcon.wifi || SceneIcon.wifiOff:
      void arc(double x0, double y, double r) => p
        ..moveTo(x0, y)
        ..arcToPoint(Offset(24 - x0, y), radius: Radius.circular(r));
      arc(2, 9, 15);
      arc(5, 12.5, 10.5);
      arc(8.5, 16, 5);
      dot = true;
    case SceneIcon.ethernet || SceneIcon.ethernetOff:
      for (final o in const [Offset(9, 2.5), Offset(2.5, 16), Offset(15.5, 16)]) {
        p.addRRect(RRect.fromRectAndRadius(o & const Size(6, 5.5), const Radius.circular(1)));
      }
      p
        ..moveTo(12, 8)
        ..lineTo(12, 12)
        ..moveTo(5.5, 16)
        ..lineTo(5.5, 12)
        ..lineTo(18.5, 12)
        ..lineTo(18.5, 16);
    case SceneIcon.key:
      p
        ..addOval(Rect.fromCircle(center: const Offset(7.5, 15.5), radius: 4.5))
        ..moveTo(10.8, 12.2)
        ..lineTo(20, 3)
        ..moveTo(16, 7)
        ..lineTo(19, 10);
    case SceneIcon.bell:
      p
        ..moveTo(3, 18)
        ..lineTo(21, 18)
        ..moveTo(5, 18)
        ..arcToPoint(const Offset(19, 18), radius: const Radius.circular(7))
        ..moveTo(12, 11)
        ..lineTo(12, 8)
        ..moveTo(10, 8)
        ..lineTo(14, 8);
    case SceneIcon.food:
      p
        ..moveTo(7, 3)
        ..lineTo(7, 21)
        ..moveTo(4, 3)
        ..lineTo(4, 8)
        ..arcToPoint(const Offset(10, 8), radius: const Radius.circular(3), clockwise: false)
        ..lineTo(10, 3)
        ..moveTo(17, 21)
        ..lineTo(17, 3)
        ..cubicTo(14, 4.5, 13, 8, 13, 12)
        ..lineTo(17, 12);
  }
  final off = icon == SceneIcon.wifiOff || icon == SceneIcon.ethernetOff;
  void draw(Color color, [double blur = 0]) {
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.7
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = color;
    if (blur > 0) paint.maskFilter = MaskFilter.blur(BlurStyle.normal, blur);
    c.drawPath(p, paint);
    if (dot) c.drawCircle(const Offset(12, 19.5), 1, paint);
    if (off) {
      // Red, so staff notice it from across the room.
      paint
        ..strokeWidth = 2.6
        ..color = blur > 0 ? color : const Color(0xFFFF4D42);
      c.drawLine(const Offset(3, 3), const Offset(21, 21), paint);
    }
  }

  c.save();
  c.translate(at.dx, at.dy);
  c.scale(size / 24);
  if (shadow) {
    draw(const Color(0xBF000000), 2 * 24 / size);
    draw(const Color(0x99000000), 6 * 24 / size);
  } else {
    draw(color);
  }
  c.restore();
}

// ==================================================================== greeting

/// What the greeting says. Equal words mean the same sheet.
class GreetingWords {
  /// As it is in the sheet, or empty when no guest is checked in.
  final String name;
  final String part; // morning, afternoon, evening
  const GreetingWords({required this.name, required this.part});
  @override
  bool operator ==(Object other) => other is GreetingWords && other.name == name && other.part == part;
  @override
  int get hashCode => Object.hash(name, part);
}

/// "Dear Maya," / "Welcome to ..." on the welcome, "Good evening, Maya" at home.
class GreetingSheet {
  static const double _dearTop = 352, _dearH = 142, _welTop = 532, _welH = 86, _hiTop = 346, _hiH = 124;
  final double k;
  late final ui.Image image;
  late final List<_Glyph> _dear, _welcome, _good;
  late final _Glyph _press;
  _Glyph? _name0, _name1;
  late final double _size0, _size1;

  /// How large each line was where it came from, compared with here.
  late final double _was0, _wasWelcome, _was1;
  late final Offset _centre0, _centre1;
  GreetingSheet._(this.k);

  void dispose() => image.dispose();

  static Future<GreetingSheet> make(GreetingWords words, double k, [ScenePlace place = ScenePlace.normal, ScenePlace? from]) async {
    final s = GreetingSheet._(k), b = _SheetBuilder(k);
    double fit(ScenePlace p, double w) => math.min(1, p.maxWidth / w);
    double was(double w) => fit(from ?? place, w) / fit(place, w);
    final hasName = words.name.isNotEmpty, good = 'Good ${words.part}${hasName ? ', ' : ''}';
    TextStyle roman(double size) => _style(_kSerif, size);
    TextStyle italic(double size) => _style(_kSerif, size, italic: true);

    // Long names shrink to fit.
    var w = _widthOf('Dear ', roman(109)) + _widthOf(words.name, italic(109)) + _widthOf(',', roman(109));
    s._was0 = was(w);
    final d = s._size0 = 109 * fit(place, w);
    w *= d / 109;
    var x = place.centre - w / 2;
    final x0 = x + _widthOf('Dear ', roman(d));
    s._centre0 = Offset(x0 + _widthOf(words.name, italic(d)) / 2, _dearTop + _dearH / 2);
    s._dear = !hasName
        ? const []
        : [
            ..._glyphs(b, 'Dear ', roman(d), x, _dearTop, _dearH),
            ..._glyphs(b, ',', roman(d), x0 + _widthOf(words.name, italic(d)), _dearTop, _dearH),
          ];
    w = _widthOf(good, roman(96)) + _widthOf(words.name, italic(96));
    s._was1 = was(w);
    final g = s._size1 = 96 * fit(place, w);
    x = place.centre - w * g / 96 / 2;
    final x1 = x + _widthOf(good, roman(g)), nameWidth = _widthOf(words.name, italic(g));
    s._centre1 = Offset(x1 + nameWidth / 2, _hiTop + _hiH / 2);
    s._good = _glyphs(b, good, roman(g), x, _hiTop, _hiH);
    if (hasName) {
      // Drawn for both sizes, so it is sharp at rest on either screen.
      s._name0 = _phrase(b, words.name, italic(d), x0, _dearTop, _dearH, pad: 24);
      s._name1 = _phrase(b, words.name, italic(g), x1, _hiTop, _hiH, pad: 24);
    }
    const welcome = 'Welcome to Amadi Beach Front Resort', press = 'Press any button to continue';
    final wide = _widthOf(welcome, roman(65)), wel = 65 * fit(place, wide);
    s._wasWelcome = was(wide);
    s._welcome = _glyphs(b, welcome, roman(wel), place.centre - _widthOf(welcome, roman(wel)) / 2, _welTop, _welH);
    final small = _style(_kSans, 28, color: const Color(0xD0FFFFFF));
    s._press = _phrase(b, press, small, place.centre - _widthOf(press, small) / 2, 951, 39);
    s.image = await b.bake();
    return s;
  }

  /// [enter]: how far a line of the welcome has come in (0..1), by its turn in seconds.
  void paint(Canvas canvas, double s, [double Function(double turn)? enter, SceneGlide? glide]) {
    final faces = _Batch(k), shadows = _Batch(k), both = [faces, shadows];
    final in0 = enter?.call(0) ?? 1, in1 = enter?.call(.12) ?? 1, in2 = enter?.call(.5) ?? 1;
    if (in0 <= 0) return _prime(canvas, image);
    Offset below(double part) => Offset(0, 22 * (1 - part));
    // The breeze takes the welcome away to the right, letter by letter.
    if (s < 1.2) {
      var i = 0;
      void leave(_Glyph g, double y, int row, double part) {
        final centre = g.centre(y), n = i++;
        final p = s <= 0 ? 0.0 : _part(s, (1 - centre.dx / kStageW) * .34 + _scatter(n) * .1, .74), far = _square(p);
        final lift = .7 * (.5 + .5 * math.sin(centre.dx * .0065 + row * 2)) + .3 * _scatter(n + 5);
        g.draw(faces, shadows,
            move: Offset(640 * far + 30 * p, (-130 * lift - 20) * math.sin(p * math.pi * .8) - 60 * far * (lift - .2)) + below(part),
            pivot: centre,
            scale: 1 - .15 * far,
            turn: (14 + 40 * lift) * _degree * far,
            alpha: part * (1 - math.pow(p, 1.7).toDouble()));
      }

      glide?.line(both, _dearTop + _dearH / 2, 0, _was0);
      for (final g in _dear) {
        leave(g, _dearTop + _dearH / 2, 2, in0);
      }
      glide?.line(both, _welTop + _welH / 2, .07, _wasWelcome);
      for (final g in _welcome) {
        leave(g, _welTop + _welH / 2, 3, in1);
      }
      final p = _part(s, 0, .3);
      glide?.line(both, 970.5, .14);
      _press.draw(faces, shadows, move: Offset(0, 24 * _cube(p)) + below(in2), alpha: in2 * (1 - p));
    }
    glide?.line(both, _hiTop + _hiH / 2, .1, _was1);
    for (var i = 0; i < _good.length; i++) {
      final centre = _good[i].centre(_hiTop + _hiH / 2);
      _good[i].arrive(faces, shadows, centre, s - _breezeAt(centre.dx, .1), i: i);
    }

    // The name rides the breeze in one piece, over a little arc, to its place at home.
    if (_name0 != null && _name1 != null) {
      if (s < .7) glide?.line(both, _dearTop + _dearH / 2, 0, _was0);
      final p = _part(s, .16, 1.15), way = _smooth(p), arc = math.sin(p * math.pi), z = _size0 / _size1;
      final at = Offset.lerp(_centre0, _centre1, way)! - Offset(0, 64 * arc) + below(in0), scale = _mix(z, 1, way) + .08 * arc;
      final turn = 7 * _degree * math.sin(2 * math.pi * p);
      if (way < .5) {
        _name0!.draw(faces, shadows, move: at - _centre0, pivot: _centre0, scale: scale / z, turn: turn, alpha: in0);
      } else {
        _name1!.draw(faces, shadows, move: at - _centre1, pivot: _centre1, scale: scale, turn: p >= 1 ? 0 : turn);
      }
    }
    shadows.draw(canvas, image);
    faces.draw(canvas, image);
  }
}

// ==================================================================== clock

/// Clock and the line under it. Redrawn when the minute, date, room or weather changes.
class ClockWords {
  final String time, half, date, room;
  const ClockWords({required this.time, required this.half, required this.date, required this.room});
  @override
  bool operator ==(Object other) =>
      other is ClockWords && other.time == time && other.half == half && other.date == date && other.room == room;
  @override
  int get hashCode => Object.hash(time, half, date, room);
}

class ClockSheet {
  static const double _top = 86, _h = 160;
  final double k;
  late final ui.Image image;
  late final List<_Glyph> _digits;
  late final _Glyph _date;
  ClockSheet._(this.k);

  void dispose() => image.dispose();

  static Future<ClockSheet> make(ClockWords words, double k, [ScenePlace place = ScenePlace.normal]) async {
    final s = ClockSheet._(k), b = _SheetBuilder(k);
    final big = _style(_kSans, 150, weight: FontWeight.w300, spacing: -3), half = _style(_kSans, 34), small = _style(_kSans, 28);
    final wTime = _widthOf(words.time, big), wHalf = _widthOf(words.half, half);
    final x = place.centre - (wTime + 18 + wHalf) / 2;
    // AM/PM sits on the clock's baseline.
    double ascent(String t, TextStyle st) {
      final tp = _text(TextSpan(text: t, style: st));
      final y = tp.computeDistanceToActualBaseline(TextBaseline.alphabetic) - tp.height / 2;
      tp.dispose();
      return y;
    }

    final down = ascent('0', big) - ascent('P', half);
    s._digits = [..._glyphs(b, words.time, big, x, _top, _h), _phrase(b, words.half, half, x + wTime + 18, _top + down, _h)];
    final date = '${words.room.isEmpty ? '' : 'Room ${words.room}  ·  '}${words.date}';
    s._date = _phrase(b, date, small, place.centre - _widthOf(date, small) / 2, 258, 39);
    s.image = await b.bake();
    return s;
  }

  void paint(Canvas canvas, double s, [SceneGlide? glide]) {
    if (s <= .68) return;
    final faces = _Batch(k), shadows = _Batch(k), both = [faces, shadows];
    glide?.line(both, _top + _h / 2, 0);
    for (var i = 0; i < _digits.length; i++) {
      final centre = _digits[i].centre(_top + _h / 2);
      _digits[i].arrive(faces, shadows, centre, s - _breezeAt(centre.dx), i: i);
    }
    glide?.line(both, 277.5, .05);
    final centre = _date.centre(277.5);
    _date.arrive(faces, shadows, centre, s - _breezeAt(centre.dx, .05), i: 8, wide: true);
    shadows.draw(canvas, image);
    faces.draw(canvas, image);
  }
}

// ==================================================================== Wi-Fi and phone details

class InfoWords {
  final String network, password, desk, restaurant;
  const InfoWords({required this.network, required this.password, required this.desk, required this.restaurant});
  @override
  bool operator ==(Object other) =>
      other is InfoWords &&
      other.network == network &&
      other.password == password &&
      other.desk == desk &&
      other.restaurant == restaurant;
  @override
  int get hashCode => Object.hash(network, password, desk, restaurant);
}

class _InfoItem {
  late final _Glyph icon, label;
  late final Offset iconCentre, centre;
  late final List<_Glyph> letters; // the wave runs through these
  _Glyph? value; // or a value that stays still
}

/// Wi-Fi name and password, front desk and restaurant: one icon each.
class InfoSheet {
  static const double _row1 = 552, _row2 = 622, _rowH = 60, _size = 36, _iconSize = 42, _space = 14, _between = 64;
  static const _starts = [0.0, .5, 1.15, 1.35];
  final double k;
  late final ui.Image image;
  final List<_InfoItem> _items = [];

  /// How large each row was where it came from, compared with here.
  final List<double> _was = [];

  /// Seconds the pulse takes.
  late final double pulseLength;
  InfoSheet._(this.k);

  void dispose() => image.dispose();

  static Future<InfoSheet> make(InfoWords words, double k, [ScenePlace place = ScenePlace.normal, ScenePlace? from]) async {
    final s = InfoSheet._(k), b = _SheetBuilder(k);
    s._row(b, _row1, [(SceneIcon.wifi, 'Wi-Fi', words.network), (SceneIcon.key, 'Password', words.password)], place, from ?? place, wave: true);
    s._row(b, _row2, [(SceneIcon.bell, 'Front desk', words.desk), (SceneIcon.food, 'Restaurant', words.restaurant)], place, from ?? place, wave: false);
    s.pulseLength = [
      _starts[3] + .6,
      for (var i = 0; i < 2; i++) _starts[i] + .1 + s._items[i].letters.length * .032 + .42,
    ].reduce(math.max);
    s.image = await b.bake();
    return s;
  }

  void _row(_SheetBuilder b, double top, List<(SceneIcon, String, String)> row, ScenePlace place, ScenePlace from, {required bool wave}) {
    var z = 1.0;
    double width(double z) {
      var w = _between * z * (row.length - 1);
      for (final (_, label, value) in row) {
        w += (_iconSize + 2 * _space) * z +
            _widthOf(label, _style(_kSans, _size * z)) +
            _widthOf(value, _style(_kSans, _size * z, weight: FontWeight.w500));
      }
      return w;
    }

    // A very long password makes the row smaller.
    double fit(ScenePlace p) => math.min(p.infoSize, p.maxWidth / width(1));
    z = fit(place);
    _was.add(fit(from) / z);
    var x = place.centre - width(z) / 2;
    final plain = _style(_kSans, _size * z, color: const Color(0xE6FFFFFF)), bold = _style(_kSans, _size * z, weight: FontWeight.w500);
    for (final (icon, label, value) in row) {
      final it = _InfoItem(), left = x, size = _iconSize * z, at = Offset(x, top + (_rowH - size) / 2);
      _Piece draw(bool shadow) {
        final pad = shadow ? 20.0 : 3.0;
        return b.add(Rect.fromLTWH(at.dx - pad, at.dy - pad, size + 2 * pad, size + 2 * pad),
            (c) => _icon(c, icon, at, size, _kYellow, shadow: shadow));
      }

      it.icon = _Glyph(draw(false), draw(true));
      it.iconCentre = at + Offset(size / 2, size / 2);
      x += size + _space * z;
      it.label = _phrase(b, label, plain, x, top, _rowH);
      x += _widthOf(label, plain) + _space * z;
      it.letters = wave ? _glyphs(b, value, bold, x, top, _rowH) : const [];
      if (!wave) it.value = _phrase(b, value, bold, x, top, _rowH);
      x += _widthOf(value, bold);
      it.centre = Offset((left + x) / 2, top + _rowH / 2);
      x += _between * z;
      _items.add(it);
    }
  }

  static double _swell(double u) => u <= 0 || u >= 1 ? 0 : math.pow(math.sin(math.pi * u), 2).toDouble();

  void paint(Canvas canvas, double s, [SceneGlide? glide]) {
    if (s <= 0) _prime(canvas, image);
    if (s <= .88) return;
    final faces = _Batch(k), shadows = _Batch(k), both = [faces, shadows];
    for (var i = 0; i < _items.length; i++) {
      final it = _items[i], u = s - _breezeAt(it.centre.dx, i < 2 ? .2 : .26);
      if (u <= 0) continue;
      glide?.line(both, it.centre.dy, i < 2 ? .15 : .19, _was[i ~/ 2]);
      final left = 1 - _spring(u, 6.4, 5), alpha = _part(u, 0, .34), pulse = s - kPulseAt - _starts[i];
      final move = Offset(-250 * left, 10 * left * math.sin(i + u * 5)), lean = -2 * _degree * left, c = math.cos(lean), d = math.sin(lean);
      // Its own pulse, inside the arrival of the whole item, which leans as one.
      void put(_Glyph g, Offset around, {double more = 1, double lift = 0, double turn = 0, Color color = _kWhite}) {
        final o = around - it.centre;
        g.draw(faces, shadows,
            move: move + Offset(o.dx * c - o.dy * d, o.dx * d + o.dy * c) - o - Offset(0, lift),
            pivot: around,
            scale: more,
            turn: lean + turn,
            alpha: alpha,
            color: color);
      }

      final ring = _swell(pulse / .6);
      put(it.icon, it.iconCentre, more: 1 + .36 * ring, turn: -math.pi / 18 * ring * math.sin(pulse * 12));
      put(it.label, it.centre);
      if (it.value != null) put(it.value!, it.centre, color: _kYellow);
      for (var j = 0; j < it.letters.length; j++) {
        final g = it.letters[j], t = pulse - .1 - j * .032, wave = _swell(t / .42);
        put(g, g.centre(it.centre.dy), more: 1 + .26 * wave, lift: 9 * wave, color: Color.lerp(_kWhite, _kYellow, _part(t, 0, .28))!);
      }
    }
    shadows.draw(canvas, image);
    faces.draw(canvas, image);
  }
}

// ==================================================================== painters

/// The photo: a blurred copy on the welcome; the breeze brings the sharp one in from the
/// left, with a wide soft edge.
class ScenePhotoPainter extends CustomPainter {
  final double Function() seconds;
  final Animation<double> wallFade;
  final ui.Image? sharp, blur, prevSharp, prevBlur;

  /// Size of the photo on the welcome; 1 fills the screen.
  final double Function()? zoom;
  ScenePhotoPainter({
    required Listenable repaint,
    required this.seconds,
    required this.wallFade,
    required this.sharp,
    required this.blur,
    this.prevSharp,
    this.prevBlur,
    this.zoom,
  }) : super(repaint: repaint);

  static final Paint _img = Paint()..filterQuality = FilterQuality.low;

  void _draw(Canvas canvas, ui.Image img, Rect dst, double alpha) {
    _img.color = Color.fromRGBO(0, 0, 0, alpha);
    canvas.drawImageRect(img, Offset.zero & Size(img.width.toDouble(), img.height.toDouble()), dst, _img);
  }

  void _pair(Canvas canvas, ui.Image? s, ui.Image? b, double alpha, double secs) {
    // Moved by a part of the screen's width, and enlarged.
    Rect at(double move, double z) =>
        Rect.fromCenter(center: Offset(kStageW * (.5 + move * z), kStageH / 2), width: kStageW * z, height: kStageH * z);
    final wind = _part(secs, .05, 1.3), left = _cube(1 - _part(secs, .05, 1.7));
    final front = wind * 2.1 - .35;
    // Only one of the two is drawn whenever it covers the other completely.
    if (b != null && (s == null || wind < 1)) {
      if (secs < .3) _draw(canvas, b, at(0, zoom?.call() ?? 1), alpha);
      if (secs > 0) _draw(canvas, b, at(left * .05 - .05, 1.12), alpha * _part(secs, 0, .3));
    }
    if (s == null || (b != null && secs <= 0)) return;
    final to = at(left * .05, 1 + .1 * left);
    if (b == null || wind >= 1) {
      _draw(canvas, s, to, alpha);
    } else {
      _drawUpTo(canvas, s, to, front, alpha);
    }
  }

  /// The photo up to a slanted, soft edge at [front] (0 = left side, 1 = right side of the
  /// screen). As a mesh with see-through corners: no extra layer, which slow TVs need.
  void _drawUpTo(Canvas canvas, ui.Image img, Rect dst, double front, double alpha) {
    const soft = .6, slant = .12, steps = 12;
    if (front <= 0) return;
    final sx = img.width / dst.width, sy = img.height / dst.height;
    final points = <Offset>[], places = <Offset>[], colors = <Color>[], order = <int>[];
    void column(double edge, double a) {
      final n = points.length;
      for (final y in const [0.0, kStageH]) {
        final p = Offset((edge - slant * y / kStageH) * kStageW, y);
        points.add(p);
        places.add(Offset((p.dx - dst.left) * sx, (p.dy - dst.top) * sy));
        colors.add(Color.fromRGBO(255, 255, 255, a * alpha));
      }
      if (n > 0) order.addAll([n - 2, n - 1, n, n - 1, n + 1, n]);
    }

    if (front > soft) column(0, 1);
    for (var i = 0; i <= steps; i++) {
      final p = i / steps;
      column(front - soft + soft * p, 1 - p * p * (3 - 2 * p));
    }
    final mesh = ui.Vertices(ui.VertexMode.triangles, points, textureCoordinates: places, colors: colors, indices: order);
    canvas.save();
    canvas.clipRect(const Rect.fromLTWH(0, 0, kStageW, kStageH), doAntiAlias: false);
    canvas.drawVertices(
        mesh,
        BlendMode.modulate,
        Paint()..shader = ImageShader(img, TileMode.clamp, TileMode.clamp, Matrix4.identity().storage, filterQuality: FilterQuality.low));
    canvas.restore();
    mesh.dispose();
  }

  @override
  void paint(Canvas canvas, Size size) {
    final secs = seconds(), changing = wallFade.value < 1 && (prevSharp != null || prevBlur != null);
    if (sharp == null && blur == null) canvas.drawColor(const Color(0xFF07121C), BlendMode.src);
    if (changing) _pair(canvas, prevSharp, prevBlur, 1, secs);
    _pair(canvas, sharp, blur, changing ? Curves.easeInOut.transform(wallFade.value) : 1, secs);
  }

  @override
  bool shouldRepaint(ScenePhotoPainter old) =>
      old.sharp != sharp || old.blur != blur || old.prevSharp != prevSharp || old.prevBlur != prevBlur;
}

/// Greeting and clock.
class SceneTextPainter extends CustomPainter {
  final double Function() seconds;
  final GreetingSheet? greeting;
  final ClockSheet? clock;

  /// How far a line of the welcome has come in, by its turn; null: all of it.
  final double Function(double turn)? enter;
  final SceneGlide? glide;
  SceneTextPainter(
      {required Listenable repaint, required this.seconds, required this.greeting, required this.clock, this.enter, this.glide})
      : super(repaint: repaint);

  @override
  void paint(Canvas canvas, Size size) {
    final s = seconds();
    // On the welcome, touch the pictures that come later (invisibly small and faint), so
    // the TV has them ready before the animation instead of during it.
    if (s <= 0 && clock != null) _prime(canvas, clock!.image);
    _streaks(canvas, s);
    clock?.paint(canvas, s, glide);
    greeting?.paint(canvas, s, enter, glide);
  }

  @override
  bool shouldRepaint(SceneTextPainter old) => old.greeting != greeting || old.clock != clock || old.glide != glide || (old.enter == null) != (enter == null);
}

/// Fine lines of wind and a few grains of sand, all in one drawing.
void _streaks(Canvas canvas, double s) {
  if (s <= 0 || s >= 1.65) return;
  const parts = 14;
  final points = <Offset>[], colors = <Color>[], order = <int>[], grains = <(Offset, double, double)>[];
  for (var i = 0; i < 15; i++) {
    final p = _part(s, _scatter(i + 2) * .62, .95);
    if (p <= 0 || p >= 1) continue;
    final top = 90 + i * 66 + _scatter(i) * 40, head = -300 + _smooth(p) * 2700, length = 380 + _scatter(i + 5) * 420;
    final half = .7 + _scatter(i + 8) * .7 + .6, bright = math.sin(p * math.pi);
    double y(double x) => top + 26 * math.sin(x * .0032 + i * 1.7) + 12 * math.sin(x * .0071 + i);
    for (var j = 0; j <= parts; j++) {
      final x = head - length * j / parts, n = points.length;
      final color = _kWhite.withValues(alpha: .42 * math.sin(j / parts * math.pi) * bright), none = _kWhite.withValues(alpha: 0);
      // Solid along the middle, fading to the sides.
      points.addAll([Offset(x, y(x) - half), Offset(x, y(x)), Offset(x, y(x) + half)]);
      colors.addAll([none, color, none]);
      if (j > 0) order.addAll([n - 3, n - 2, n, n - 2, n + 1, n, n - 2, n - 1, n + 1, n - 1, n + 2, n + 1]);
    }
    if (i.isOdd) grains.add((Offset(head + 30, y(head + 30) - 14), 2.4 + _scatter(i) * 1.6, .8 * bright));
  }
  if (points.isEmpty) return;
  final v = ui.Vertices(ui.VertexMode.triangles, points, colors: colors, indices: order);
  canvas.drawVertices(v, BlendMode.dst, Paint());
  v.dispose();
  for (final (at, size, alpha) in grains) {
    canvas.drawCircle(at, size, Paint()..color = const Color(0xFFF6E2B0).withValues(alpha: alpha));
  }
}

/// Wi-Fi and phone details.
class SceneInfoPainter extends CustomPainter {
  final double Function() seconds;
  final InfoSheet? info;
  final SceneGlide? glide;
  SceneInfoPainter({required Listenable repaint, required this.seconds, required this.info, this.glide}) : super(repaint: repaint);

  @override
  void paint(Canvas canvas, Size size) => info?.paint(canvas, seconds(), glide);

  @override
  bool shouldRepaint(SceneInfoPainter old) => old.info != info || old.glide != glide;
}

void _prime(Canvas canvas, ui.Image img) {
  canvas.drawAtlas(img, [RSTransform(1, 0, 0, 0)], [const Rect.fromLTWH(0, 0, 4, 4)], [const Color(0x03FFFFFF)], BlendMode.modulate,
      null, Paint()..filterQuality = FilterQuality.low);
}

/// Wi-Fi or ethernet symbol at the top right, on both screens; crossed out without internet.
class SceneNetworkPainter extends CustomPainter {
  final bool wired, online;
  const SceneNetworkPainter({required this.wired, required this.online});

  @override
  void paint(Canvas canvas, Size size) {
    final icon = wired ? (online ? SceneIcon.ethernet : SceneIcon.ethernetOff) : (online ? SceneIcon.wifi : SceneIcon.wifiOff);
    _icon(canvas, icon, Offset.zero, size.width, const Color(0xFFFFFFFF), shadow: true);
    _icon(canvas, icon, Offset.zero, size.width, const Color(0xFFFFFFFF));
  }

  @override
  bool shouldRepaint(SceneNetworkPainter old) => old.wired != wired || old.online != online;
}

// ==================================================================== dock

/// The app tiles, with rounded corners already cut, in both sizes.
class DockSheet {
  static const Size small = Size(300, 169), big = Size(368, 207);
  static const double gap = 30, ringGap = 11;
  final double k;
  final ScenePlace place;
  late final ui.Image image;
  late final List<_Piece> _small, _big;
  DockSheet._(this.k, this.place);

  void dispose() => image.dispose();

  static Future<DockSheet> make(List<ui.Image> art, double k, [ScenePlace place = ScenePlace.normal]) async {
    final s = DockSheet._(k, place), b = _SheetBuilder(k);
    List<_Piece> tiles(Size size) => [
          for (final img in art)
            b.add(Offset.zero & size, (c) {
              final r = Offset.zero & size;
              c.clipRRect(RRect.fromRectAndRadius(r, Radius.circular(size.width * .06)));
              c.drawColor(const Color(0xFF212121), BlendMode.src);
              final iw = img.width.toDouble(), ih = img.height.toDouble(), z = math.max(size.width / iw, size.height / ih);
              final src = Rect.fromCenter(center: Offset(iw / 2, ih / 2), width: size.width / z, height: size.height / z);
              c.drawImageRect(img, src, r, Paint()..filterQuality = FilterQuality.medium);
            })
        ];
    s._small = tiles(small * place.dockSize);
    s._big = tiles(big * place.dockSize);
    s.image = await b.bake();
    return s;
  }

  /// Where the tiles are when tile i is [weights][i] selected (0..1) and [pick] grown.
  static List<Rect> layout(List<double> weights, {double pick = 1, ScenePlace place = ScenePlace.normal}) {
    final out = <Rect>[], z = place.dockSize;
    var width = gap * (weights.length - 1);
    for (final w in weights) {
      width += small.width + (big.width - small.width + 2 * ringGap) * w * pick;
    }
    var x = place.centre - width * z / 2; // always centred
    for (var i = 0; i < weights.length; i++) {
      final f = weights[i] * pick;
      if (i > 0) x += ringGap * f * z;
      final w = (small.width + (big.width - small.width) * f) * z, h = (small.height + (big.height - small.height) * f) * z;
      out.add(Rect.fromLTWH(x, place.dockTop + (big.height * z - h) / 2, w, h));
      x += w + (gap + ringGap * f) * z;
    }
    return out;
  }

  void paint(Canvas canvas, double s, List<double> weights, [SceneGlide? glide]) {
    if (s <= 0) _prime(canvas, image);
    if (s <= 1.02) return;
    // All apps arrive the same size with equal gaps; then the selected one grows and
    // pushes the others along.
    final pick = _grow((s - 2.05) / .28), size = place.dockSize;
    final rects = layout(weights, pick: pick, place: place), batch = _Batch(k);
    if (glide != null) {
      final before = layout(weights, pick: pick, place: glide.from);
      for (var i = 0; i < rects.length; i++) {
        rects[i] = Rect.lerp(before[i], rects[i], glide.tile(i, rects.length))!;
      }
    }
    for (var i = 0; i < rects.length; i++) {
      final u = s - 1.02 - i * .05;
      if (u <= 0) continue;
      final left = 1 - _spring(u, 6.8, 4.6), turn = -7 * _degree * left;
      final r = rects[i].shift(Offset(-420 * left, 0)), w = r.width;
      final f = (weights[i] * pick).clamp(0.0, 1.0);
      if (f > 0) {
        // The outline comes out from behind the tile.
        final z = (.9 + .1 * f) * w / big.width;
        canvas.drawRRect(
            RRect.fromRectAndRadius(
                Rect.fromCenter(center: r.center, width: (big.width + 17) * z, height: (big.height + 17) * z), Radius.circular(29.5 * z)),
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 5 * z
              ..color = Color.fromRGBO(255, 255, 255, f));
      }
      final useSmall = (w - small.width * size).abs() < .01, scale = useSmall ? 1.0 : w / (big.width * size);
      // Tiles rest at (0, 0) in their sheet, and turn around their middle.
      final middle = Offset(r.width, r.height) / 2 / scale;
      batch.add((useSmall ? _small : _big)[i],
          move: r.center - middle, pivot: middle, scale: scale, turn: turn, color: _kWhite.withValues(alpha: _part(u, 0, .22)));
    }
    batch.draw(canvas, image);
  }
}

class SceneDockPainter extends CustomPainter {
  final double Function() seconds;
  final List<double> Function() weights;
  final DockSheet? dock;
  final SceneGlide? glide;
  SceneDockPainter({required Listenable repaint, required this.seconds, required this.weights, required this.dock, this.glide})
      : super(repaint: repaint);

  @override
  void paint(Canvas canvas, Size size) => dock?.paint(canvas, seconds(), weights(), glide);

  @override
  bool shouldRepaint(SceneDockPainter old) => old.dock != dock || old.glide != glide;
}
