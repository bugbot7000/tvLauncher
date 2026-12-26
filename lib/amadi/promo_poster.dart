/*
 * Amadi additions to Arc Launcher (GPL-3.0-or-later).
 * The tall promo on the right of the home screen, and the same promo on the full screen.
 *
 * At most one video is open at any time, and none while an app is in front: these TVs
 * have few video decoders and little memory.
 */
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import 'amadi_scene.dart';
import 'promo_service.dart';

const _kYellow = Color(0xFFFFC225);
const _kBox = Rect.fromLTWH(1300, 54, 540, 960);
const _kPhotoTime = Duration(seconds: 6);

/// One promo on screen: its picture, and its video once that plays.
class _Slide {
  final Promo promo;
  final double aspect;
  final ImageProvider still, blurred;
  VideoPlayerController? video;
  bool playing = false;
  _Slide(this.promo, this.aspect, this.still, this.blurred);

  void stop() {
    playing = false;
    video?.dispose();
    video = null;
  }

  void dispose() {
    stop();
    still.evict();
    blurred.evict();
  }
}

class PromoPoster extends StatefulWidget {
  final List<Promo> promos;

  /// Whether it may play now: on the home screen, with nothing in front.
  final bool active;

  /// Selected with the remote.
  final bool selected;
  final bool full;

  /// The welcome to home animation, and the seconds since it started.
  final Animation<double> reveal;
  final double Function() seconds;
  final VoidCallback onTap;
  const PromoPoster(
      {super.key,
      required this.promos,
      required this.active,
      required this.selected,
      required this.full,
      required this.reveal,
      required this.seconds,
      required this.onTap});

  @override
  State<PromoPoster> createState() => PromoPosterState();
}

class PromoPosterState extends State<PromoPoster> with SingleTickerProviderStateMixin {
  late final AnimationController _fade =
      AnimationController(vsync: this, animationBehavior: AnimationBehavior.preserve, duration: const Duration(milliseconds: 600), value: 1);
  _Slide? _top, _under;
  Timer? _next, _watch;

  /// Counts what was asked for last, so that slow loading never overrides it.
  int _turn = 0;

  @override
  void initState() {
    super.initState();
    _show(widget.promos.first);
  }

  @override
  void didUpdateWidget(PromoPoster old) {
    super.didUpdateWidget(old);
    final top = _top;
    if (top != null && !widget.promos.any((p) => p.id == top.promo.id)) {
      _show(widget.promos.first);
    } else if (old.active != widget.active || old.promos.length != widget.promos.length) {
      widget.active ? _play() : _pause();
    }
  }

  @override
  void dispose() {
    _turn++;
    _pause();
    _top?.dispose();
    _under?.dispose();
    _fade.dispose();
    super.dispose();
  }

  /// To the next (1) or previous (-1) promo.
  void step(int by) {
    final n = widget.promos.length, top = _top;
    if (n < 2 || top == null) return;
    final at = widget.promos.indexWhere((p) => p.id == top.promo.id);
    _show(widget.promos[(at + by + n) % n]);
  }

  Future<double?> _aspect(ImageProvider image) {
    final done = Completer<double?>(), stream = image.resolve(ImageConfiguration.empty);
    late final ImageStreamListener listener;
    void finish(double? v) {
      if (!done.isCompleted) done.complete(v);
      stream.removeListener(listener);
    }

    listener = ImageStreamListener((info, _) {
      final v = info.image.width / info.image.height;
      info.dispose();
      finish(v);
    }, onError: (_, __) => finish(null));
    stream.addListener(listener);
    return done.future;
  }

  Future<void> _show(Promo promo) async {
    final turn = ++_turn;
    _next?.cancel();
    final File picture = promo.video ? promo.small : promo.file;
    final still = ResizeImage(FileImage(picture), height: 1080, policy: ResizeImagePolicy.fit);
    // So small that enlarging it makes a soft blur, at no cost for the TV.
    final blurred = ResizeImage(FileImage(promo.small), width: 24, policy: ResizeImagePolicy.fit);
    final aspect = await _aspect(still);
    await _aspect(blurred);
    if (!mounted || turn != _turn) return;
    if (aspect == null) {
      // Can't be read: the next one, after a pause.
      _next = Timer(_kPhotoTime, () => _after(promo));
      return;
    }
    _pause();
    setState(() {
      _under?.dispose();
      _under = _top;
      _top = _Slide(promo, aspect, still, blurred);
    });
    await _fade.forward(from: 0).orCancel.catchError((_) {});
    if (!mounted || turn != _turn) return;
    setState(() {
      // Unless it is the same picture again, its memory is free now.
      if (_under?.promo.id == promo.id) {
        _under?.stop();
      } else {
        _under?.dispose();
      }
      _under = null;
    });
    if (widget.active) _play();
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
    if (top == null || !widget.active) return;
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

  Widget _slide(_Slide s, Size box) {
    // Nearly the same shape fills the box, anything else is shown whole.
    final shape = box.width / box.height, fill = (s.aspect / shape - 1).abs() < .15;
    final fit = fill ? BoxFit.cover : BoxFit.contain, video = s.video;
    return Stack(fit: StackFit.expand, children: [
      if (!fill) ...[
        Image(image: s.blurred, fit: BoxFit.cover, filterQuality: FilterQuality.medium, gaplessPlayback: true),
        const ColoredBox(color: Color(0x73000000)),
      ],
      if (!s.playing) Image(image: s.still, fit: fit, filterQuality: FilterQuality.medium, gaplessPlayback: true),
      if (video != null && s.playing)
        FittedBox(
            fit: fit,
            clipBehavior: Clip.hardEdge,
            child: SizedBox(width: video.value.size.width, height: video.value.size.height, child: VideoPlayer(video))),
    ]);
  }

  Widget _caption(Promo p, bool full) {
    // On the full screen it stays within the tall picture in the middle.
    return Align(
      alignment: Alignment.bottomCenter,
      child: Container(
        width: full ? 608 : double.infinity,
        padding: const EdgeInsets.fromLTRB(40, 190, 40, 40),
        decoration: const BoxDecoration(
            gradient: LinearGradient(
                begin: Alignment.bottomCenter,
                end: Alignment.topCenter,
                colors: [Color(0xD9000000), Color(0x80000000), Color(0x00000000)],
                stops: [0, .5, 1])),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (p.title.isNotEmpty)
            Text(p.title,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontFamily: 'Playfair Display', fontSize: 60, height: 1.1, color: Colors.white)),
          if (p.title.isNotEmpty && p.line.isNotEmpty) const SizedBox(height: 12),
          if (p.line.isNotEmpty)
            Text(p.line,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 32, height: 1.3, color: _kYellow, fontWeight: FontWeight.w500)),
        ]),
      ),
    );
  }

  Widget _layer(_Slide s) {
    // The words as they are now, also when they were changed on the portal just now.
    final promo = widget.promos.firstWhere((p) => p.id == s.promo.id, orElse: () => s.promo);
    return Stack(fit: StackFit.expand, children: [
      LayoutBuilder(builder: (_, c) => _slide(s, c.biggest)),
      if (promo.title.isNotEmpty || promo.line.isNotEmpty) _caption(promo, widget.full),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final top = _top, under = _under, full = widget.full;
    if (top == null) return const SizedBox();
    const time = Duration(milliseconds: 320), curve = Curves.easeInOutCubic;
    return AnimatedBuilder(
      animation: widget.reveal,
      builder: (_, child) {
        final p = posterBreeze(widget.seconds());
        return Opacity(
          opacity: p.alpha,
          child: Transform.translate(
              offset: p.move,
              child: Transform.rotate(angle: p.turn, origin: _kBox.center - const Offset(kStageW / 2, kStageH / 2), child: child)),
        );
      },
      child: Stack(children: [
        if (widget.promos.length > 1 && !full)
          Positioned(
            left: _kBox.left,
            width: _kBox.width,
            top: 1040,
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              for (final p in widget.promos)
                Container(
                  width: p.id == top.promo.id ? 30 : 10,
                  height: 10,
                  margin: const EdgeInsets.symmetric(horizontal: 5),
                  decoration:
                      BoxDecoration(color: p.id == top.promo.id ? _kYellow : const Color(0x80FFFFFF), borderRadius: BorderRadius.circular(5)),
                ),
            ]),
          ),
        if (widget.selected && !full)
          Positioned.fromRect(
            rect: _kBox.inflate(11),
            child: DecoratedBox(
                decoration: BoxDecoration(border: Border.all(color: Colors.white, width: 5), borderRadius: BorderRadius.circular(40))),
          ),
        AnimatedPositioned.fromRect(
          rect: full ? const Rect.fromLTWH(0, 0, kStageW, kStageH) : _kBox,
          duration: time,
          curve: curve,
          child: GestureDetector(
            onTap: widget.onTap,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(full ? 0 : 30),
              child: ColoredBox(
                color: Colors.black,
                child: Stack(fit: StackFit.expand, children: [
                  if (under != null) _layer(under),
                  FadeTransition(opacity: _fade, child: _layer(top)),
                  // The thin gold edge of the message cards.
                  if (!full)
                    DecoratedBox(
                        decoration: BoxDecoration(
                            border: Border.all(color: const Color(0x66F3D9A4), width: 2), borderRadius: BorderRadius.circular(30))),
                ]),
              ),
            ),
          ),
        ),
      ]),
    );
  }
}
