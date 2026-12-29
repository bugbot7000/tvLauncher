/*
 * Amadi additions to Arc Launcher (GPL-3.0-or-later).
 * The tall promo on the right of the welcome and home screens. Only to look at: it can't be selected or opened.
 *
 * It comes, changes and leaves as the wooden shutters of a beach house: twelve slats that
 * turn one after another, with the promo painted on them.
 *
 * At most one video is open at any time, and none while an app is in front: these TVs
 * have few video decoders and little memory.
 */
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import 'promo_service.dart';

const _kYellow = Color(0xFFFFC225);
const _kBox = Rect.fromLTWH(1300, 54, 540, 960);
const _kPhotoTime = Duration(seconds: 6);
const _kRound = 30.0;
const _kEdge = Color(0x66F3D9A4);

// ==================================================================== shutters

enum ShutterMove { open, turn, close }

/// How the slats turn. Angles in degrees: 0 shows the promo there now, 180 the one that comes,
/// 90 is a slat seen from its edge.
class Shutters {
  static const int slats = 12;
  static const double _later = .055;

  /// Closing: from here on nothing is left where the app tiles come back.
  static const double wayFree = .98;

  static double length(ShutterMove move) => switch (move) { ShutterMove.open => 1.65, ShutterMove.turn => 1.75, ShutterMove.close => 1.25 };

  static double _spring(double t, double speed, double damping) => t <= 0 ? 0 : 1 - math.exp(-damping * t) * math.cos(speed * t);

  /// Null: this slat is not there (yet, or any more).
  static double? angle(ShutterMove move, int slat, double seconds) {
    final t = seconds - slat * _later;
    switch (move) {
      case ShutterMove.open:
        return t <= 0 ? null : 90 + 90 * _spring(t, 5.6, 4.6);
      case ShutterMove.turn:
        return 180 * _spring(t, 4.6, 4.7);
      case ShutterMove.close:
        if (t >= .55) return null;
        final p = (t / .55).clamp(0.0, 1.0);
        return 90 * p * p * p * (p * (p * 6 - 15) + 10);
    }
  }

  /// Where a slat of a box of [size] is when it is turned by [angle]: a slat that leans
  /// comes a little nearer.
  static Rect place(int slat, double angle, Size size) {
    final a = angle * math.pi / 180, h = size.height / slats;
    return Rect.fromCenter(
        center: Offset(size.width / 2, h * (slat + .5)), width: size.width * (1 + .035 * math.sin(a).abs()), height: h * math.cos(a).abs());
  }
}

/// The turning slats: finished pictures cut in twelve, then light and wood in one drawing.
class ShutterPainter extends CustomPainter {
  final ShutterMove move;
  final double Function() seconds;

  /// What is painted on the front and on the back of the slats.
  final ui.Image? front, back;
  ShutterPainter({required Listenable repaint, required this.move, required this.seconds, this.front, this.back}) : super(repaint: repaint);

  static final Paint _paint = Paint()
    ..filterQuality = FilterQuality.low
    ..isAntiAlias = false;

  @override
  void paint(Canvas canvas, Size size) {
    final points = <Offset>[], colors = <Color>[], order = <int>[], s = seconds();
    void band(Rect r, Color top, Color bottom) {
      final n = points.length;
      points.addAll([r.topLeft, r.topRight, r.bottomLeft, r.bottomRight]);
      colors.addAll([top, top, bottom, bottom]);
      order.addAll([n, n + 1, n + 2, n + 1, n + 3, n + 2]);
    }

    for (var i = 0; i < Shutters.slats; i++) {
      final angle = Shutters.angle(move, i, s);
      if (angle == null) continue;
      final a = angle * math.pi / 180, picture = math.cos(a) > 0 ? front : back;
      if (picture == null) continue;
      final r = Shutters.place(i, angle, size), h = picture.height / Shutters.slats;
      // Reaches a hair under its neighbour, so no line shows between slats at rest.
      canvas.drawImageRect(picture, Rect.fromLTWH(0, h * i, picture.width.toDouble(), h), Rect.fromLTRB(r.left, r.top, r.right, r.bottom + .4), _paint);
      final tilt = math.sin(a), d = tilt.abs();
      if (d < .02) continue;
      // Clear of the round corners.
      final inset = i == 0 || i == Shutters.slats - 1 ? 14.0 : 0.0, left = r.left + inset, right = r.right - inset;
      Color light(double p) => Color.lerp(Color.fromRGBO(255, 226, 160, .55 * d), Color.fromRGBO(20, 10, 0, .25 * d), p)!;
      final knee = r.top + r.height * .25;
      band(Rect.fromLTRB(left, r.top, right, knee), light(0), light(1));
      band(Rect.fromLTRB(left, knee, right, r.bottom), light(1), Color.fromRGBO(0, 0, 0, .72 * d));
      // The edge of the wood.
      final wood = Color.fromRGBO(196, 150, 92, math.min(1, d * 1.4)), y = tilt > 0 ? r.bottom : r.top;
      band(Rect.fromLTRB(left, y - 3 * d, right, y + 3 * d), wood, wood);
    }
    if (points.isEmpty) return;
    final mesh = ui.Vertices(ui.VertexMode.triangles, points, colors: colors, indices: order);
    canvas.drawVertices(mesh, BlendMode.dst, Paint());
    mesh.dispose();
  }

  @override
  bool shouldRepaint(ShutterPainter old) => old.move != move || old.front != front || old.back != back;
}

/// A video on the front of the slats, cut in twelve live pieces: it can't be copied into a picture.
class _VideoSlats extends FlowDelegate {
  final ShutterMove move;
  final double Function() seconds;
  _VideoSlats({required Listenable repaint, required this.move, required this.seconds}) : super(repaint: repaint);

  @override
  BoxConstraints getConstraintsForChild(int i, BoxConstraints c) => BoxConstraints.tight(Size(c.maxWidth, c.maxHeight / Shutters.slats));

  @override
  void paintChildren(FlowPaintingContext context) {
    for (var i = 0; i < context.childCount; i++) {
      final angle = Shutters.angle(move, i, seconds());
      if (angle == null || angle >= 90) continue;
      final r = Shutters.place(i, angle, context.size), whole = context.getChildSize(i)!;
      context.paintChild(i,
          transform: Matrix4.translationValues(r.left, r.top, 0)..scaleByDouble(r.width / whole.width, r.height / whole.height, 1, 1));
    }
  }

  @override
  bool shouldRepaint(_VideoSlats old) => old.move != move;
}

// ==================================================================== poster

/// One promo on screen: its picture, and its video once that plays.
class _Slide {
  final Promo promo;
  final ui.Image still;
  final ui.Image? blurred;

  /// All of it as the slats show it; and without the picture, to go over a video.
  final ui.Image card, words;
  VideoPlayerController? video;
  bool playing = false;
  _Slide(this.promo, this.still, this.blurred, this.card, this.words);

  void stop() {
    playing = false;
    video?.dispose();
    video = null;
  }

  void dispose() {
    stop();
    still.dispose();
    blurred?.dispose();
    card.dispose();
    words.dispose();
  }
}

class PromoPoster extends StatefulWidget {
  final List<Promo> promos;

  /// False while an app is in front: then nothing is kept in memory.
  final bool front;

  /// Whether it should be on screen. Until then the first promo is made ready, unseen.
  final bool open;

  /// Whether it may play now: on the welcome or home screen, with nothing in front.
  final bool active;

  /// After [PromoPosterState.leave]: the last slat has closed.
  final VoidCallback? onGone;
  const PromoPoster({super.key, required this.promos, required this.active, this.front = true, this.open = true, this.onGone});

  @override
  State<PromoPoster> createState() => PromoPosterState();
}

class PromoPosterState extends State<PromoPoster> with SingleTickerProviderStateMixin {
  late final AnimationController _time = AnimationController(vsync: this, animationBehavior: AnimationBehavior.preserve);

  /// What the slats are doing; null: at rest.
  ShutterMove? _move;
  double get _seconds => _time.value * Shutters.length(_move ?? ShutterMove.open);

  /// The promo there now (or waiting unseen), and the one it takes the place of.
  _Slide? _top, _under;

  /// False: closed, nothing to see.
  bool _shown = false;
  bool _leaving = false, _away = false;
  final Stopwatch _sinceOpened = Stopwatch();
  Timer? _next, _watch;
  Completer<void>? _free;
  final Completer<void> _ready = Completer();

  /// The first promo can be shown (or will not come soon).
  Future<void> get ready => _ready.future.timeout(const Duration(seconds: 4), onTimeout: () {});

  /// Counts what was asked for last, so that slow loading never overrides it.
  int _turn = 0;
  String? _lastId;

  @override
  void initState() {
    super.initState();
    _time.addListener(() {
      if (_move == ShutterMove.close && _seconds >= Shutters.wayFree) _setFree();
    });
    _away = !widget.front;
    if (!_away) _show(widget.promos.first);
  }

  void _setFree() {
    if (_free?.isCompleted == false) _free!.complete();
    _free = null;
  }

  Promo get _first => widget.promos.firstWhere((p) => p.id == _lastId, orElse: () => widget.promos.first);

  @override
  void didUpdateWidget(PromoPoster old) {
    super.didUpdateWidget(old);
    if (!widget.front) {
      if (!_away) goAway();
      return;
    }
    final top = _top;
    if (_away || (widget.open && _leaving && !old.open)) {
      _away = _leaving = false;
      _show(_first);
    } else if (_leaving) {
      return;
    } else if (top != null && !widget.promos.contains(top.promo)) {
      // Over, or its words were changed on the portal: the shutters turn to what is there now.
      _show(widget.promos.firstWhere((p) => p.id == top.promo.id, orElse: () => widget.promos.first));
    } else if (widget.open && !old.open) {
      _enter();
    } else if (old.active != widget.active || old.promos.length != widget.promos.length) {
      widget.active ? _play() : _pause();
    }
  }

  @override
  void dispose() {
    _clear();
    _time.dispose();
    super.dispose();
  }

  /// Nothing on screen, nothing in memory.
  void _clear() {
    _turn++;
    _pause();
    _time.stop();
    _move = null;
    _shown = false;
    _top?.dispose();
    _under?.dispose();
    _top = _under = null;
    _setFree();
    if (!_ready.isCompleted) _ready.complete();
  }

  void _hide() => setState(_clear);

  /// An app comes in front. Told directly: nothing is built any more by then.
  void goAway() {
    _away = true;
    _hide();
  }

  Future<ui.Image?> _load(ImageProvider image) {
    final done = Completer<ui.Image?>(), stream = image.resolve(ImageConfiguration.empty);
    late final ImageStreamListener listener;
    void finish(ui.Image? v) {
      done.isCompleted ? v?.dispose() : done.complete(v);
      stream.removeListener(listener);
      image.evict(); // we keep our own
    }

    listener = ImageStreamListener((info, _) {
      final v = info.image.clone();
      info.dispose();
      finish(v);
    }, onError: (_, __) => finish(null));
    stream.addListener(listener);
    return done.future;
  }

  /// Makes a promo ready, and shows it if the poster is open.
  Future<void> _show(Promo promo) async {
    final turn = ++_turn;
    _next?.cancel();
    final File picture = promo.video ? promo.small : promo.file;
    final still = ResizeImage(FileImage(picture), height: 1080, policy: ResizeImagePolicy.fit);
    // So small that enlarging it makes a soft blur, at no cost for the TV.
    final blurred = ResizeImage(FileImage(promo.small), width: 24, policy: ResizeImagePolicy.fit);
    final a = await _load(still), b = await _load(blurred);
    if (!mounted || turn != _turn || a == null) {
      a?.dispose();
      b?.dispose();
      if (!mounted || turn != _turn) return;
      // Can't be read: the next one, after a pause.
      if (!_ready.isCompleted) _ready.complete();
      _next = Timer(_kPhotoTime, () => _after(promo));
      return;
    }
    final k = (View.of(context).physicalSize.width / 1920).clamp(.5, 1.0);
    final words = await _paintCard(promo, k), card = await _paintCard(promo, k, a, b), slide = _Slide(promo, a, b, card, words);
    if (!mounted || turn != _turn) return slide.dispose();
    // A move that is still running gives way.
    _time.stop();
    _next?.cancel();
    _watch?.cancel();
    _under?.dispose();
    _under = null;
    final old = _top;
    // Its last picture stays on the slats.
    old?.video?.pause().ignore();
    _top = slide;
    if (!_ready.isCompleted) _ready.complete();
    if (_shown && old != null) {
      _under = old;
      await _run(ShutterMove.turn);
      if (!mounted || turn != _turn) return;
      setState(() {
        _under?.dispose();
        _under = null;
      });
      if (widget.active) _play();
    } else {
      old?.dispose();
      if (widget.open) {
        await _enter();
      } else {
        setState(() {});
      }
    }
  }

  /// Turns the slats. Does not come back when something else took over.
  Future<void> _run(ShutterMove move) async {
    setState(() {
      _move = move;
      _shown = true;
    });
    _time.duration = Duration(milliseconds: (Shutters.length(move) * 1000).round());
    final turn = _turn;
    await _time.forward(from: 0).orCancel.catchError((_) {});
    if (mounted && turn == _turn) setState(() => _move = null);
  }

  Future<void> _enter() async {
    if (_top == null || _leaving) return;
    final turn = ++_turn;
    _pause();
    _under?.dispose();
    _under = null;
    _lastId = _top!.promo.id;
    _sinceOpened
      ..reset()
      ..start();
    await _run(ShutterMove.open);
    if (mounted && turn == _turn && widget.active) _play();
  }

  /// The TV was switched on again: the shutters open once more.
  void reopen() {
    if (_shown && widget.open && _sinceOpened.elapsed > const Duration(seconds: 4)) _enter();
  }

  /// The last promo is over: closes the shutters. Done as soon as there is room again for the
  /// home screen; [PromoPoster.onGone] follows at the very end.
  Future<void> leave() async {
    if (!_shown || _top == null) {
      _leaving = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => widget.onGone?.call());
      return;
    }
    _leaving = true;
    final turn = ++_turn, free = _free = Completer<void>();
    _next?.cancel();
    _watch?.cancel();
    _under?.dispose();
    _under = null;
    _top!.video?.pause().ignore();
    _run(ShutterMove.close).then((_) {
      if (!mounted || turn != _turn) return;
      _hide();
      widget.onGone?.call();
    });
    return free.future;
  }

  void _after(Promo promo) {
    if (!mounted) return;
    final at = widget.promos.indexWhere((p) => p.id == promo.id);
    final next = widget.promos[(at + 1) % widget.promos.length];
    if (next.id != promo.id) {
      _show(next);
    } else if (_top == null) {
      _show(promo);
    }
  }

  void _pause() {
    _next?.cancel();
    _watch?.cancel();
    _top?.stop();
  }

  /// Starts the promo on top: a photo's time, or its video from the beginning.
  Future<void> _play() async {
    _pause();
    final top = _top, single = widget.promos.length < 2;
    if (top == null || !widget.active || !_shown || _move != null || _leaving) return;
    _lastId = top.promo.id;
    if (!top.promo.video) {
      if (!single) _next = Timer(_kPhotoTime, () => _after(top.promo));
      return;
    }
    final video = top.video = VideoPlayerController.file(top.promo.file, videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true));
    bool current() => mounted && identical(_top?.video, video);
    try {
      await video.initialize().timeout(const Duration(seconds: 15));
      if (!current()) return;
      await video.setVolume(0);
      await video.setLooping(single);
      if (!current()) return;
      video.addListener(() {
        if (!current()) return;
        if (!top.playing && video.value.position > Duration.zero) setState(() => top.playing = true);
        if (!single && video.value.isCompleted) _after(top.promo);
      });
      await video.play();
    } catch (_) {
      // The picture stays; with more promos, on to the next.
      if (!current()) return;
      setState(top.stop);
      if (!single) _next = Timer(_kPhotoTime, () => _after(top.promo));
      return;
    }
    if (!current()) return;
    // Some TVs' decoders hang now and then: start again when nothing moved for 10 seconds.
    var last = Duration.zero;
    _watch = Timer.periodic(const Duration(seconds: 10), (_) {
      if (!current() || video.value.isCompleted) return;
      final now = video.value.position;
      if (now == last) {
        single ? _play() : _after(top.promo);
      }
      last = now;
    });
  }

  static bool _fills(double aspect, Size box) => (aspect * box.height / box.width - 1).abs() < .15;

  Widget _slide(_Slide s, Size box) {
    // Nearly the same shape fills the box, anything else is shown whole.
    final fill = _fills(s.still.width / s.still.height, box);
    final fit = fill ? BoxFit.cover : BoxFit.contain, video = s.video;
    return Stack(fit: StackFit.expand, children: [
      if (!fill) ...[
        RawImage(image: s.blurred, fit: BoxFit.cover, filterQuality: FilterQuality.medium),
        const ColoredBox(color: Color(0x73000000)),
      ],
      if (!s.playing) RawImage(image: s.still, fit: fit, filterQuality: FilterQuality.medium),
      if (video != null && s.playing)
        FittedBox(
            fit: fit,
            clipBehavior: Clip.hardEdge,
            child: SizedBox(width: video.value.size.width, height: video.value.size.height, child: VideoPlayer(video))),
    ]);
  }

  static const _titleStyle = TextStyle(fontFamily: 'Playfair Display', fontSize: 60, height: 1.1, color: Colors.white);
  static const _lineStyle = TextStyle(fontFamily: 'Roboto', fontSize: 32, height: 1.3, color: _kYellow, fontWeight: FontWeight.w500);
  static const _shade = LinearGradient(
      begin: Alignment.bottomCenter,
      end: Alignment.topCenter,
      colors: [Color(0xD9000000), Color(0x80000000), Color(0x00000000)],
      stops: [0, .5, 1]);

  Widget _caption(Promo p) {
    return Align(
      alignment: Alignment.bottomCenter,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(40, 190, 40, 40),
        decoration: const BoxDecoration(gradient: _shade),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (p.title.isNotEmpty)
            Text(p.title,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: _titleStyle, textScaler: TextScaler.noScaling),
          if (p.title.isNotEmpty && p.line.isNotEmpty) const SizedBox(height: 12),
          if (p.line.isNotEmpty)
            Text(p.line,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: _lineStyle, textScaler: TextScaler.noScaling),
        ]),
      ),
    );
  }

  /// The same as [_slide], [_caption] and the edge, as one finished picture. Without [still]:
  /// only what goes over the picture.
  static Future<ui.Image> _paintCard(Promo promo, double k, [ui.Image? still, ui.Image? blurred]) async {
    final box = Offset.zero & _kBox.size, round = RRect.fromRectAndRadius(box, const Radius.circular(_kRound));
    final rec = ui.PictureRecorder(), c = Canvas(rec)..scale(k);
    c.save();
    c.clipRRect(round);
    if (still != null) {
      void put(ui.Image image, BoxFit fit) => paintImage(canvas: c, rect: box, image: image, fit: fit, filterQuality: FilterQuality.medium);
      final fill = _fills(still.width / still.height, box.size);
      c.drawColor(Colors.black, BlendMode.src);
      if (!fill) {
        if (blurred != null) put(blurred, BoxFit.cover);
        c.drawRect(box, Paint()..color = const Color(0x73000000));
      }
      put(still, fill ? BoxFit.cover : BoxFit.contain);
    }
    if (promo.title.isNotEmpty || promo.line.isNotEmpty) {
      TextPainter? text(String s, TextStyle style, int lines) => s.isEmpty
          ? null
          : (TextPainter(text: TextSpan(text: s, style: style), textDirection: TextDirection.ltr, maxLines: lines, ellipsis: '\u2026')
            ..layout(maxWidth: box.width - 80));
      final title = text(promo.title, _titleStyle, 3), line = text(promo.line, _lineStyle, 2);
      final gap = title != null && line != null ? 12.0 : 0.0, high = (title?.height ?? 0) + gap + (line?.height ?? 0);
      final band = Rect.fromLTRB(0, box.height - high - 230, box.width, box.height);
      c.drawRect(band, Paint()..shader = _shade.createShader(band));
      title?.paint(c, Offset(40, band.top + 190));
      line?.paint(c, Offset(40, band.top + 190 + high - line.height));
      title?.dispose();
      line?.dispose();
    }
    c.restore();
    c.drawRRect(
        round.deflate(1),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = _kEdge);
    final picture = rec.endRecording();
    try {
      return await picture.toImage((box.width * k).round(), (box.height * k).round());
    } finally {
      picture.dispose();
    }
  }

  Widget _layer(_Slide s) {
    final promo = s.promo;
    return ClipRRect(
      borderRadius: BorderRadius.circular(_kRound),
      child: ColoredBox(
        color: Colors.black,
        child: Stack(fit: StackFit.expand, children: [
          _slide(s, _kBox.size),
          if (promo.title.isNotEmpty || promo.line.isNotEmpty) _caption(promo),
          // The thin gold edge of the message cards.
          DecoratedBox(
              decoration: BoxDecoration(border: Border.all(color: _kEdge, width: 2), borderRadius: BorderRadius.circular(_kRound))),
        ]),
      ),
    );
  }

  Widget _videoSlats(_Slide s, ShutterMove move) {
    final h = _kBox.height / Shutters.slats;
    const round = Radius.circular(_kRound);
    return Flow(
      clipBehavior: Clip.none,
      delegate: _VideoSlats(repaint: _time, move: move, seconds: () => _seconds),
      children: [
        for (var i = 0; i < Shutters.slats; i++)
          ClipRRect(
            clipBehavior: i == 0 || i == Shutters.slats - 1 ? Clip.antiAlias : Clip.hardEdge,
            borderRadius: BorderRadius.vertical(top: i == 0 ? round : Radius.zero, bottom: i == Shutters.slats - 1 ? round : Radius.zero),
            child: Stack(clipBehavior: Clip.none, children: [
              Positioned(left: 0, top: -h * i, width: _kBox.width, height: _kBox.height, child: _slide(s, _kBox.size)),
            ]),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final top = _top, move = _move;
    if (top == null || !_shown) return const SizedBox();
    // The one there now is on the front of the slats, the one that comes on the back.
    final front = switch (move) { ShutterMove.close => top, ShutterMove.turn => _under, _ => null };
    final film = front != null && front.playing;
    return Stack(children: [
      if (widget.promos.length > 1)
        Positioned(
          left: _kBox.left,
          width: _kBox.width,
          top: 1040,
          child: AnimatedOpacity(
            opacity: move == ShutterMove.open || move == ShutterMove.close ? 0 : 1,
            duration: const Duration(milliseconds: 250),
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              for (final p in widget.promos)
                AnimatedContainer(
                  duration: const Duration(milliseconds: 400),
                  width: p.id == top.promo.id ? 30 : 10,
                  height: 10,
                  margin: const EdgeInsets.symmetric(horizontal: 5),
                  decoration: BoxDecoration(
                      color: p.id == top.promo.id ? _kYellow : const Color(0x80FFFFFF), borderRadius: BorderRadius.circular(5)),
                ),
            ]),
          ),
        ),
      if (move == null) Positioned.fromRect(rect: _kBox, child: _layer(top)),
      if (move != null) ...[
        if (film) Positioned.fromRect(rect: _kBox, child: _videoSlats(front, move)),
        Positioned.fromRect(
          rect: _kBox,
          child: CustomPaint(
            painter: ShutterPainter(
                repaint: _time,
                move: move,
                seconds: () => _seconds,
                front: film ? front.words : front?.card,
                back: move == ShutterMove.close ? null : top.card),
          ),
        ),
      ],
    ]);
  }
}
