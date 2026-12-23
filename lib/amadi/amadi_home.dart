/*
 * Amadi additions to Arc Launcher (GPL-3.0-or-later).
 * Power-on welcome, then the home screen ("C3" design: big clock, greeting by time of
 * day, centred dock with reflections).
 *
 * Built for slow TVs:
 *  - The screen is laid out once on a fixed 1920x1080 stage, scaled to fit the panel.
 *  - Animations move or scale finished pictures (cheap); almost nothing fades.
 *  - Each moving part sits between two repaint boundaries, so a frame only re-places
 *    cached pictures; static parts are never rebuilt or repainted while things move.
 *  - Background photo, its blurred copy and the dark shading are drawn by one painter
 *    with plain alpha (no extra layers). The blurred copy is decoded small.
 *  - Tile reflections are baked into small pictures once.
 *  - When the intro has finished nothing moves (apart from the clock colon twice a
 *    second and the photo change every minute), so the TV does almost no work.
 */
import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flauncher/models/app.dart';
import 'package:flauncher/providers/apps_service.dart';
import 'package:flauncher/providers/network_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import 'amadi_bridge.dart';
import 'amadi_settings.dart';
import 'dock_icon_cache.dart';
import 'amadi_settings_page.dart';
import 'app_installer_page.dart';
import 'guest_service.dart';
import 'ticker_service.dart';
import 'tv_list.dart';
import 'weather_service.dart';

const _kWallpapers = [
  'assets/wallpapers/Wall_1.jpg',
  'assets/wallpapers/Wall_2.jpg',
  'assets/wallpapers/Wall_8.jpg',
  'assets/wallpapers/Wall_3.jpg',
  'assets/wallpapers/Wall_4.jpg',
  'assets/wallpapers/Wall_5.jpg',
  'assets/wallpapers/Wall_6.jpg',
  'assets/wallpapers/Wall_7.jpg',
];
const _kWallpaperInterval = Duration(seconds: 60);
String _blurOf(String p) => p.replaceFirst('.jpg', '_blur.jpg');
const _kTeal = Color(0xFF04342C);
const _kMint = Color(0xFF9FE1CB);
const _kText = Color(0xFFF1EFE8);
const _kGold = Color(0xFFF3D9A4);
const _kResortName = 'Amadi Beach Front Resort';
const _kSerif = 'Playfair Display';

/// Stage size: everything is laid out in these units and scaled to the screen.
const double _kW = 1920, _kH = 1080;

/// Length of the welcome-to-home animation (the last part lands at 2.7 s).
const double _kRevealSecs = 2.7;

/// Own artwork for the dock (on a #212121 background); other apps use their banner.
const Map<String, String> _kDockArt = {
  'youtube': 'assets/dock/youtube.png',
  'prime': 'assets/dock/prime.png',
  'hotstar': 'assets/dock/jiohotstar.png',
  'appletv': 'assets/dock/appletv.png',
};

// Easing curves of the design (CSS cubic-bezier values).
const _cBg = Cubic(.16, 1, .3, 1);
const _cLine = Cubic(.45, 0, .15, 1);
const _cOut = Cubic(.55, 0, .8, .2);
const _cIn = Cubic(.2, .9, .25, 1);
const _cDrop = Cubic(.34, 1.55, .5, 1);
const _cPop = Cubic(.34, 1.8, .5, 1);
const _cSlide = Cubic(.2, 1.1, .3, 1);
const _cTip = Cubic(.2, 1.15, .3, 1);
const _cTile = Cubic(.34, 1.5, .5, 1);
const _cHint = Cubic(.5, 0, .75, 0);
const _cToastIn = Cubic(.2, 1.2, .3, 1);
const _cToastOut = Cubic(.5, 0, .75, 0);

/// Progress (0..1, eased) of a part that starts [delay] s after the welcome is
/// dismissed and lasts [dur] s. [s] = seconds since dismissal.
double _seg(double s, double delay, double dur, Curve c) {
  final t = ((s - delay) / dur).clamp(0.0, 1.0);
  if (t <= 0) return 0;
  if (t >= 1) return 1;
  return c.transform(t);
}

Future<ui.Image> _decodeAsset(String path, {int? width}) async {
  final data = await rootBundle.load(path);
  final codec = await ui.instantiateImageCodec(data.buffer.asUint8List(), targetWidth: width);
  final frame = await codec.getNextFrame();
  codec.dispose();
  return frame.image;
}

Future<ui.Image> _decodeBytes(Uint8List bytes, {int? width}) async {
  final codec = await ui.instantiateImageCodec(bytes, targetWidth: width);
  final frame = await codec.getNextFrame();
  codec.dispose();
  return frame.image;
}

/// The part of an image that covers [dst] (like CSS object-fit: cover).
Rect _coverSrc(ui.Image img, Size dst) {
  final iw = img.width.toDouble(), ih = img.height.toDouble();
  final s = math.max(dst.width / iw, dst.height / ih);
  final w = dst.width / s, h = dst.height / s;
  return Rect.fromLTWH((iw - w) / 2, (ih - h) / 2, w, h);
}

class AmadiHome extends StatefulWidget {
  const AmadiHome({super.key});

  @override
  State<AmadiHome> createState() => _AmadiHomeState();
}

class _AmadiHomeState extends State<AmadiHome> with TickerProviderStateMixin, WidgetsBindingObserver {
  /// 0 = welcome, 1 = home screen fully in. Runs over [_kRevealSecs].
  late final AnimationController _reveal;
  /// Welcome breathing and the bobbing "Press any button" (stops after 2 minutes).
  late final AnimationController _pulse;
  late final AnimationController _wallFade;
  /// Glow behind the selected tile: 3 pulses, then still.
  late final AnimationController _glow;
  /// Restaurant reminder card.
  late final AnimationController _toast;
  late final Animation<double> _toastIn;
  Timer? _pulseStop;
  Timer? _toastHide;
  int _toastDay = 0;

  // Background photos (decoded by us so we control size and memory).
  int _wallIndex = 0;
  int _prevWallIndex = 0;
  ui.Image? _sharp, _blur, _prevSharp, _prevBlur;
  Timer? _wallTimer;

  bool _welcome = true;
  /// Briefly draws every kind of home screen part, invisibly, so the TV prepares its
  /// drawing programs before the first animation (avoids a stutter on first play).
  bool _warm = true;
  final FocusNode _rootFocus = FocusNode(debugLabel: 'amadi-root');
  final FocusNode _firstTileFocus = FocusNode(debugLabel: 'amadi-dock-0');
  Timer? _clock;
  DateTime _now = DateTime.now();
  final ValueNotifier<bool> _colonOn = ValueNotifier<bool>(true);
  Timer? _colonTimer;
  // Turn off when idle: time of the last remote button press on the home screen.
  /// Idle time is measured with a clock that never jumps (the TV's wall clock starts at a
  /// wrong date after power-on and jumps forward once it is online).
  final Stopwatch _mono = Stopwatch()..start();
  Duration _lastInputAt = Duration.zero;
  void _touch() => _lastInputAt = _mono.elapsed;
  Timer? _idleCheck;
  Timer? _offTimer;
  bool _offWarning = false;
  int _offCountdown = 60;

  double get _secs => _reveal.value * _kRevealSecs;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _reveal = AnimationController(
        vsync: this, animationBehavior: AnimationBehavior.preserve, duration: Duration(milliseconds: (_kRevealSecs * 1000).round()));
    _pulse = AnimationController(vsync: this, animationBehavior: AnimationBehavior.preserve, duration: const Duration(milliseconds: 1600));
    _wallFade = AnimationController(vsync: this, animationBehavior: AnimationBehavior.preserve, duration: const Duration(milliseconds: 2000), value: 1);
    _glow = AnimationController(vsync: this, animationBehavior: AnimationBehavior.preserve, duration: const Duration(milliseconds: 7200));
    _toast = AnimationController(
        vsync: this,
        animationBehavior: AnimationBehavior.preserve,
        duration: const Duration(milliseconds: 700),
        reverseDuration: const Duration(milliseconds: 450));
    _toastIn = CurvedAnimation(parent: _toast, curve: _cToastIn, reverseCurve: _cToastOut);
    HardwareKeyboard.instance.addHandler(_onAnyKey);
    _idleCheck = Timer.periodic(const Duration(seconds: 20), (_) => _checkIdle());
    _loadWall(0);
    _wallTimer = Timer.periodic(_kWallpaperInterval, (_) => _nextWall());
    _clock = Timer.periodic(const Duration(seconds: 5), (t) {
      final n = DateTime.now();
      if (mounted && n.minute != _now.minute) setState(() => _now = n);
      if (t.tick % 180 == 0 && mounted) _syncRoom(); // every 15 minutes
      if (t.tick % 12 == 0 && mounted) _reportNetwork(); // every minute (sends only on change)
    });
    AmadiBridge.onScreenOn(() {
      _showWelcome();
    });
    AmadiBridge.onRoomChanged(() async {
      if (!mounted) return;
      await context.read<AmadiSettings>().reloadFromDisk();
      if (mounted) await _pushRoomFromMac();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final alreadyShown = await AmadiBridge.welcomeAlreadyShownThisBoot();
      if (!mounted) return;
      if (alreadyShown) {
        setState(() => _welcome = false);
        _reveal.value = 1;
        _firstTileFocus.requestFocus();
      } else {
        _startPulse();
      }
      _endWarmSoon();
      context.read<AmadiSettings>().setHomeVisible(true);
      final settings = context.read<AmadiSettings>();
      // After power-on, finish any app that a past setup could not install.
      var missing = false;
      if (!alreadyShown && !settings.runSetupPending) {
        for (final slot in kDockSlots) {
          if (await AmadiBridge.installedVersion(slot.package) == null) missing = true;
        }
      }
      if (settings.runSetupPending || missing) {
        // Started by the setup script, or an app is missing after power-on: install, then carry on.
        final fromScript = settings.runSetupPending;
        await settings.clearRunSetup();
        if (mounted) {
          Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (_) => AppInstallerPage(closeWhenDone: true, closeAlways: !fromScript)));
        }
      }
      if (!mounted) return;
      final room = context.read<AmadiSettings>().roomNumber;
      if (room.isNotEmpty) AmadiBridge.setDeviceName('$room TV');
      // Room set from the Mac while the launcher was off: send it to the TVs tab first.
      if (context.read<AmadiSettings>().roomPushPending) await _pushRoomFromMac();
      if (!mounted) return;
      // Once per TV: add its model, MAC addresses and room to the sheet's TVs tab.
      await TvList.sendIfNeeded(context.read<AmadiSettings>());
      if (mounted) _syncRoom();
    });
  }

  /// Room number changed in the sheet's TVs tab: take it and load that room's guest.
  Future<void> _syncRoom() async {
    final settings = context.read<AmadiSettings>();
    if (settings.roomPushPending) {
      // The Mac set a room that the sheet doesn't have yet: retry sending it, never read.
      await _pushRoomFromMac();
      return;
    }
    final room = await TvList.syncRoom(settings);
    if (room != null && mounted) context.read<GuestService>().refresh();
    _reportNetwork();
  }

  bool _pushingRoom = false;

  /// The room number was set from the Mac (find-tvs / set-room): rename the TV, show the
  /// new room and its guest, and write it to the sheet's TVs tab (row found by MAC).
  Future<void> _pushRoomFromMac() async {
    if (_pushingRoom) return;
    _pushingRoom = true;
    try {
      final settings = context.read<AmadiSettings>();
      final room = settings.roomNumber.trim();
      if (room.isEmpty) {
        await settings.clearRoomPush();
        return;
      }
      await settings.setRoomNumber(room); // also renames the TV, e.g. "212 TV"
      if (!mounted) return;
      context.read<GuestService>().refresh();
      AmadiBridge.publishRoom(room);
      if (await TvList.send(settings)) await settings.clearRoomPush();
      if (mounted) TvList.reportIp(settings);
    } finally {
      _pushingRoom = false;
    }
  }

  /// Staff tools: room number readable over ADB (find-tvs) and this TV's address in the
  /// sheet (staff "All TVs" page). Both do nothing when nothing changed.
  void _reportNetwork() {
    final settings = context.read<AmadiSettings>();
    AmadiBridge.publishRoom(settings.roomNumber);
    TvList.reportIp(settings);
  }

  // ------------------------------------------------------------------ photos

  Future<void> _loadWall(int i) async {
    try {
      final sharp = await _decodeAsset(_kWallpapers[i], width: 1920);
      // Blurred copy: low resolution looks the same and saves memory and drawing time.
      final blur = await _decodeAsset(_blurOf(_kWallpapers[i]), width: 480);
      if (!mounted) {
        sharp.dispose();
        blur.dispose();
        return;
      }
      setState(() {
        _sharp?.dispose();
        _blur?.dispose();
        _sharp = sharp;
        _blur = blur;
        _wallIndex = i;
      });
    } catch (_) {}
  }

  Future<void> _nextWall() async {
    if (!mounted) return;
    // Don't decode photos while an app is playing in front.
    if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) return;
    if (_sharp == null) return;
    final next = (_wallIndex + 1) % _kWallpapers.length;
    try {
      final sharp = await _decodeAsset(_kWallpapers[next], width: 1920);
      final blur = await _decodeAsset(_blurOf(_kWallpapers[next]), width: 480);
      if (!mounted) {
        sharp.dispose();
        blur.dispose();
        return;
      }
      setState(() {
        _prevSharp?.dispose();
        _prevBlur?.dispose();
        _prevSharp = _sharp;
        _prevBlur = _blur;
        _prevWallIndex = _wallIndex;
        _sharp = sharp;
        _blur = blur;
        _wallIndex = next;
      });
      await _wallFade.forward(from: 0);
      if (!mounted) return;
      // The old photo is no longer drawn: give its memory back.
      setState(() {
        _prevSharp?.dispose();
        _prevBlur?.dispose();
        _prevSharp = null;
        _prevBlur = null;
      });
    } catch (_) {}
  }

  void _dropPhotos() {
    setState(() {
      for (final im in [_sharp, _blur, _prevSharp, _prevBlur]) {
        im?.dispose();
      }
      _sharp = _blur = _prevSharp = _prevBlur = null;
    });
  }

  // ------------------------------------------------------------------ welcome / home

  void _startPulse() {
    _pulse.repeat(reverse: true);
    _pulseStop?.cancel();
    // Nobody pressed a button for 2 minutes: stop the gentle motion (saves the TV's work).
    _pulseStop = Timer(const Duration(minutes: 2), () => _pulse.stop());
  }

  void _endWarmSoon() {
    setState(() => _warm = true);
    Future<void>.delayed(const Duration(milliseconds: 1500), () {
      if (mounted) setState(() => _warm = false);
    });
  }

  void _showWelcome() {
    if (!mounted) return;
    context.read<GuestService>().refresh();
    context.read<WeatherService>().refresh();
    Navigator.of(context).popUntil((r) => r.isFirst);
    setState(() => _welcome = true);
    _touch();
    _reveal.value = 0;
    _glow.value = 0;
    _startPulse();
    _endWarmSoon();
    _rootFocus.requestFocus();
  }

  void _dismissWelcome() {
    if (!_welcome) return;
    AmadiBridge.markWelcomeShown();
    setState(() {
      _welcome = false;
      _now = DateTime.now();
      _warm = false;
    });
    _pulse.stop();
    _pulseStop?.cancel();
    _reveal.forward(from: 0);
    Future<void>.delayed(const Duration(milliseconds: 2000), () {
      if (mounted && !_welcome) _glow.forward(from: 0);
    });
    Future<void>.delayed(const Duration(milliseconds: 400), () {
      if (mounted) _firstTileFocus.requestFocus();
    });
  }

  /// The button that dismissed the welcome, ignored until released (so OK doesn't also
  /// open the app under focus), and a short pause after it.
  LogicalKeyboardKey? _heldKey;
  DateTime _armedAfter = DateTime.fromMillisecondsSinceEpoch(0);

  /// Every remote button comes here first, before any tile sees it.
  bool _onAnyKey(KeyEvent event) {
    _touch();
    if (_offWarning) {
      _cancelOffWarning();
      return true; // this press only keeps the TV on
    }
    if (_welcome && mounted && ModalRoute.of(context)?.isCurrent != false) {
      if (event is KeyDownEvent) {
        _heldKey = event.logicalKey;
        _armedAfter = DateTime.now().add(const Duration(milliseconds: 700));
        _dismissWelcome();
      }
      return true; // the welcome takes every key; nothing reaches the dock
    }
    if (_heldKey != null && event.logicalKey == _heldKey) {
      if (event is KeyUpEvent) _heldKey = null;
      return true;
    }
    if (event is! KeyUpEvent && DateTime.now().isBefore(_armedAfter)) return true;
    return false;
  }

  /// After the set minutes on the home screen with no button pressed, warn for a
  /// minute, then put the TV in standby. Time spent in other apps doesn't count.
  Future<void> _checkIdle() async {
    if (!mounted || _offWarning) return;
    if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      _touch();
      return;
    }
    final minutes = int.tryParse(context.read<AmadiSettings>().autoOffMinutes);
    if (minutes == null || minutes <= 0) return;
    final warnSeconds = minutes * 60 - 60;
    final warnAt = Duration(seconds: warnSeconds < 0 ? 0 : warnSeconds);
    // Volume presses go to the remote-volume service, not to us: they count as use too.
    final sinceVolume = await AmadiBridge.msSinceVolumeKey();
    if (sinceVolume >= 0 && sinceVolume < (_mono.elapsed - _lastInputAt).inMilliseconds) {
      _lastInputAt = _mono.elapsed - Duration(milliseconds: sinceVolume);
    }
    if (!mounted || _offWarning) return;
    if (_mono.elapsed - _lastInputAt < warnAt) return;
    setState(() {
      _offWarning = true;
      _offCountdown = 60;
    });
    _offTimer?.cancel();
    _offTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      if (_offCountdown <= 1) {
        t.cancel();
        setState(() => _offWarning = false);
        _touch();
        AmadiBridge.sleepNow();
        return;
      }
      setState(() => _offCountdown--);
    });
  }

  void _cancelOffWarning() {
    _offTimer?.cancel();
    if (mounted && _offWarning) setState(() => _offWarning = false);
  }

  /// Daily restaurant reminder on the home screen. (Over other apps, the Android side
  /// shows a plain message instead.)
  void _checkDinner(DateTime n) {
    if (!mounted || _welcome) return;
    if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) return;
    if (n.year < 2026) return; // TV clock not set yet
    final t = context.read<AmadiSettings>().dinnerTime.trim();
    final p = t.split(':');
    if (p.length != 2) return;
    final h = int.tryParse(p[0]), m = int.tryParse(p[1]);
    if (h == null || m == null || n.hour != h || n.minute != m) return;
    final day = n.year * 1000 + n.month * 40 + n.day;
    if (_toastDay == day) return;
    _toastDay = day;
    _toast.forward(from: 0);
    _toastHide?.cancel();
    _toastHide = Timer(const Duration(seconds: 10), () {
      if (mounted) _toast.reverse();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final settings = context.read<AmadiSettings>();
    // While an app (YouTube etc.) is in front, give its memory back: these TVs have little RAM.
    if (state == AppLifecycleState.paused) {
      _cancelOffWarning();
      settings.setHomeVisible(false);
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
      _dropPhotos();
    }
    // Back on the home screen (e.g. after closing an app): re-check the guest name.
    if (state == AppLifecycleState.resumed && mounted) {
      settings.setHomeVisible(true);
      _touch();
      if (_sharp == null) _loadWall(_wallIndex);
      _syncRoom();
      context.read<GuestService>().refresh();
      context.read<TickerService>().refresh();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    HardwareKeyboard.instance.removeHandler(_onAnyKey);
    _idleCheck?.cancel();
    _offTimer?.cancel();
    _clock?.cancel();
    _colonTimer?.cancel();
    _pulseStop?.cancel();
    _toastHide?.cancel();
    _wallTimer?.cancel();
    _reveal.dispose();
    _pulse.dispose();
    _wallFade.dispose();
    _glow.dispose();
    _toast.dispose();
    _colonOn.dispose();
    for (final im in [_sharp, _blur, _prevSharp, _prevBlur]) {
      im?.dispose();
    }
    _rootFocus.dispose();
    _firstTileFocus.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------------ build

  /// A part that moves: [matrix] is recomputed each frame of [anim]; [child] is built
  /// once and kept as a finished picture between the two repaint boundaries.
  Widget _moving(Listenable anim, Matrix4 Function() matrix, Widget child, {Alignment alignment = Alignment.topLeft}) {
    final still = RepaintBoundary(child: child);
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: anim,
        child: still,
        builder: (_, c) => Transform(transform: matrix(), alignment: alignment, child: c),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final guest = context.watch<GuestService>().guest;
    final settings = context.watch<AmadiSettings>();
    final network = context.watch<NetworkService>();
    final online = network.hasInternetAccess;
    final wired = network.networkType == NetworkType.Wired;
    final weather = context.watch<WeatherService>();
    final h = _now.hour;
    // Morning 5 AM to noon, afternoon to 5 PM, evening the rest (also after midnight).
    final part = h >= 5 && h < 12 ? 'morning' : (h >= 12 && h < 17 ? 'afternoon' : 'evening');
    final name = guest?.name.trim() ?? '';
    return PopScope(
      canPop: false,
      child: Focus(
        focusNode: _rootFocus,
        autofocus: true,
        onKeyEvent: (node, event) {
          if (_welcome && event is KeyDownEvent) {
            _dismissWelcome();
            return KeyEventResult.handled;
          }
          if (_handleDigit(event)) return KeyEventResult.handled;
          return KeyEventResult.ignored;
        },
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: _welcome ? _dismissWelcome : null,
          child: Scaffold(
            backgroundColor: Colors.black,
            body: Stack(fit: StackFit.expand, children: [
              // The whole design on a fixed 1920x1080 stage, scaled to the screen.
              FittedBox(
                fit: BoxFit.cover,
                child: SizedBox(
                  width: _kW,
                  height: _kH,
                  child: DefaultTextStyle(
                    style: const TextStyle(fontFamily: 'Roboto', color: Colors.white, fontSize: 26),
                    child: Stack(clipBehavior: Clip.hardEdge, children: [
                      Positioned.fill(
                        child: RepaintBoundary(
                          child: CustomPaint(
                            painter: _BackgroundPainter(
                              repaint: Listenable.merge([_reveal, _wallFade]),
                              reveal: _reveal,
                              wallFade: _wallFade,
                              sharp: _sharp,
                              blur: _blur,
                              prevSharp: _prevSharp,
                              prevBlur: _prevBlur,
                            ),
                          ),
                        ),
                      ),
                      Positioned.fill(
                        child: RepaintBoundary(
                          child: CustomPaint(
                            painter: _GreetingPainter(
                              repaint: Listenable.merge([_reveal, _pulse]),
                              reveal: _reveal,
                              pulse: _pulse,
                              welcome: _welcome,
                              dear: name.isEmpty ? '' : 'Dear $name,',
                              greeting: 'Good $part${name.isEmpty ? '' : ', '}',
                              name: name,
                            ),
                          ),
                        ),
                      ),
                      if (_welcome || _secs < 0.5) _hint(),
                      Positioned(right: 96, top: 64, child: _wifi(online, wired)),
                      Positioned(left: 112, top: 110, child: _clockBlock(weather)),
                      if (settings.roomNumber.isNotEmpty) Positioned(left: 112, top: 440, child: _roomTag(settings.roomNumber)),
                      Positioned(left: 112, top: 612, child: _tip()),
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 44,
                        child: IgnorePointer(
                          ignoring: _welcome,
                          child: _Dock(
                            firstFocus: _firstTileFocus,
                            reveal: _reveal,
                            glow: _glow,
                          ),
                        ),
                      ),
                      if (_warm) const Positioned(left: 0, top: 0, child: _WarmUp()),
                    ]),
                  ),
                ),
              ),
              if (_offWarning) _offWarningPanel(),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _hint() {
    return Positioned(
      left: 0,
      right: 0,
      bottom: 90,
      child: _moving(Listenable.merge([_reveal, _pulse]), () {
        final bob = _welcome ? -10 * Curves.easeInOut.transform(_pulse.value) : 0.0;
        final drop = 240 * _seg(_secs, 0, .45, _cHint);
        return Matrix4.translationValues(0, bob + drop, 0);
      },
          const Text('Press any button to continue',
              textAlign: TextAlign.center, style: TextStyle(fontSize: 26, color: Color(0x99FFFFFF)))),
    );
  }

  Widget _wifi(bool online, bool wired) {
    return RepaintBoundary(
      child: CustomPaint(
        size: const Size(34, 34),
        painter: _WifiPainter(repaint: _reveal, reveal: _reveal, online: online, wired: wired),
      ),
    );
  }

  Widget _clockBlock(WeatherService weather) {
    final h12 = _now.hour % 12 == 0 ? 12 : _now.hour % 12;
    final chars = '$h12:${_now.minute.toString().padLeft(2, '0')}'.split('');
    const digitStyle = TextStyle(
        fontFamily: 'Roboto',
        fontWeight: FontWeight.w300,
        fontSize: 120,
        height: 1,
        letterSpacing: -3,
        color: Colors.white,
        fontFeatures: [ui.FontFeature.tabularFigures()]);
    final temp = weather.tempC;
    final date = '${DateFormat('EEEE, d MMMM').format(_now)}${temp == null ? '' : '  ·  $temp°C'}';
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          for (var i = 0; i < chars.length; i++)
            _moving(_reveal, () {
              final p = _seg(_secs, .6 + i * .08, .9, _cDrop);
              return Matrix4.translationValues(0, -360 * (1 - p), 0)..rotateZ(-12 * math.pi / 180 * (1 - p));
            },
                chars[i] == ':'
                    ? ValueListenableBuilder<bool>(
                        valueListenable: _colonOn,
                        builder: (_, on, __) => Text(':', style: digitStyle.copyWith(color: on ? Colors.white : const Color(0x26FFFFFF))),
                      )
                    : Text(chars[i], style: digitStyle),
                alignment: Alignment.center),
          const SizedBox(width: 14),
          _moving(_reveal, () {
            final p = _seg(_secs, 1.15, .6, _cPop);
            return Matrix4.diagonal3Values(p, p, 1);
          }, Text(DateFormat('a').format(_now), style: const TextStyle(fontSize: 34, color: Color(0xD9FFFFFF))),
              alignment: Alignment.center),
        ],
      ),
      const SizedBox(height: 14),
      _moving(_reveal, () => Matrix4.translationValues(-900 * (1 - _seg(_secs, .95, 1, _cSlide)), 0, 0),
          Text(date, style: const TextStyle(fontSize: 28, color: Color(0xE6FFFFFF)))),
    ]);
  }

  Widget _roomTag(String room) {
    return _moving(
      _reveal,
      () => Matrix4.translationValues(-700 * (1 - _seg(_secs, .85, .9, _cSlide)), 0, 0),
      Row(mainAxisSize: MainAxisSize.min, children: [
        Text('ROOM $room', style: const TextStyle(fontSize: 34, letterSpacing: 4, fontWeight: FontWeight.w500, color: _kGold)),
        const SizedBox(width: 22),
        _moving(
          _reveal,
          () => Matrix4.diagonal3Values(_seg(_secs, 1.25, .9, _cBg), 1, 1),
          const SizedBox(width: 170, height: 3, child: ColoredBox(color: _kGold)),
          alignment: Alignment.centerLeft,
        ),
      ]),
    );
  }

  Widget _tip() {
    return _moving(_reveal, () => Matrix4.translationValues(-1800 * (1 - _seg(_secs, 1.7, 1, _cTip)), 0, 0), const _Ticker());
  }

  Widget _toastCard(AmadiSettings s) {
    final t = s.dinnerTime.split(':');
    var last = '';
    if (t.length == 2) {
      final h = int.tryParse(t[0]), m = int.tryParse(t[1]);
      if (h != null && m != null) {
        last = DateFormat('h:mm a').format(DateTime(2000, 1, 1, h, m).add(const Duration(minutes: 15)));
      }
    }
    final dial = s.restaurant.trim();
    final sub = ['Last orders $last', if (dial.isNotEmpty) '$dial for dinner'].join('  ·  ');
    return _moving(
      _toast,
      () => Matrix4.translationValues(620 * (1 - _toastIn.value), 0, 0),
      Container(
        width: 470,
        padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 22),
        decoration: BoxDecoration(
          color: const Color(0x9E140A04),
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: const Color(0x59F3D9A4)),
        ),
        child: Row(children: [
          const Icon(Icons.restaurant, color: _kGold, size: 44),
          const SizedBox(width: 22),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              const Text('Kitchen closes in 15 minutes', style: TextStyle(fontSize: 28, fontWeight: FontWeight.w500)),
              const SizedBox(height: 6),
              Text(sub, style: const TextStyle(fontSize: 22, color: Color(0xD9FFFFFF))),
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _offWarningPanel() {
    return Container(
      color: Colors.black, // fully black: nothing of the home screen shows
      alignment: Alignment.center,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        const Icon(Icons.power_settings_new, color: Colors.white, size: 56),
        const SizedBox(height: 18),
        Text('This TV will turn off in $_offCountdown seconds',
            style: const TextStyle(color: Colors.white, fontSize: 30, fontWeight: FontWeight.w500)),
        const SizedBox(height: 10),
        const Text('Press any button to keep it on', style: TextStyle(color: _kMint, fontSize: 20)),
      ]),
    );
  }

  Future<void> _openSettings() async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => AmadiSettingsPage(onShowWelcome: _showWelcome)));
    if (mounted) _firstTileFocus.requestFocus();
  }

  /// Staff type the passcode on the remote's number keys while on the home screen.
  String _typed = '';
  DateTime _lastDigit = DateTime.fromMillisecondsSinceEpoch(0);

  bool _handleDigit(KeyEvent event) {
    if (event is! KeyDownEvent) return false;
    final label = event.logicalKey.keyLabel;
    final digit = label.length == 1 && '0123456789'.contains(label)
        ? label
        : (label.startsWith('Numpad ') && label.length == 8 ? label.substring(7) : null);
    if (digit == null) return false;
    final now = DateTime.now();
    if (now.difference(_lastDigit) > const Duration(seconds: 4)) _typed = '';
    _lastDigit = now;
    _typed = (_typed + digit);
    if (_typed.length > kSettingsPasscode.length) _typed = _typed.substring(_typed.length - kSettingsPasscode.length);
    if (_typed == kSettingsPasscode) {
      _typed = '';
      _openSettings();
    }
    return true;
  }
}

/// Finds the installed app for a dock slot: staff choice first, then by name.
App? resolveDockApp(DockSlot slot, List<App> apps, AmadiSettings settings) {
  final chosen = settings.dockPackage(slot.id);
  if (chosen != null) {
    for (final a in apps) {
      if (a.packageName == chosen) return a;
    }
  }
  for (final a in apps) {
    if (a.packageName == slot.package) return a;
  }
  for (final a in apps) {
    final n = a.name.toLowerCase();
    if (slot.nameMatches.any(n.contains)) return a;
  }
  return null;
}

// ==================================================================== painters

/// Photo (sharp, with its blurred copy on top during the welcome) and the dark shading.
/// One painter, plain alpha: no extra layers for the TV to blend.
class _BackgroundPainter extends CustomPainter {
  final Animation<double> reveal, wallFade;
  final ui.Image? sharp, blur, prevSharp, prevBlur;
  _BackgroundPainter({
    required Listenable repaint,
    required this.reveal,
    required this.wallFade,
    required this.sharp,
    required this.blur,
    required this.prevSharp,
    required this.prevBlur,
  }) : super(repaint: repaint);

  static final Paint _img = Paint()..filterQuality = FilterQuality.low;

  void _photo(Canvas canvas, Size size, ui.Image? s, ui.Image? b, double alpha, double secs) {
    final scale = 1.12 - 0.12 * _seg(secs, 0, 1.8, _cBg);
    final blurA = 1 - _seg(secs, 0, 1.2, Curves.ease);
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(scale);
    canvas.translate(-size.width / 2, -size.height / 2);
    final dst = Offset.zero & size;
    // While the blurred copy covers it completely, skip the sharp photo.
    if (s != null && blurA < 1) {
      _img.color = Color.fromRGBO(0, 0, 0, alpha);
      canvas.drawImageRect(s, _coverSrc(s, size), dst, _img);
    }
    if (b != null && blurA > 0) {
      _img.color = Color.fromRGBO(0, 0, 0, alpha * blurA);
      canvas.drawImageRect(b, _coverSrc(b, size), dst, _img);
    }
    canvas.restore();
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFF0F2A2C));
    final secs = reveal.value * _kRevealSecs;
    final f = Curves.easeInOut.transform(wallFade.value);
    if (f < 1 && (prevSharp != null || prevBlur != null)) _photo(canvas, size, prevSharp, prevBlur, 1, secs);
    _photo(canvas, size, sharp, blur, f < 1 && (prevSharp != null || prevBlur != null) ? f : 1, secs);
    // Shading: left side and bottom, fading in with the home screen.
    final a = _seg(secs, 0, 1.2, Curves.ease);
    if (a > 0) {
      // Each gradient is drawn only where it isn't fully clear (less for the TV to fill).
      canvas.drawRect(
          Rect.fromLTWH(0, 0, size.width * .55, size.height),
          Paint()
            ..shader = ui.Gradient.linear(Offset.zero, Offset(size.width * .55, 0),
                [Color.fromRGBO(20, 10, 4, .6 * a), const Color.fromRGBO(20, 10, 4, 0)]));
      canvas.drawRect(
          Rect.fromLTWH(0, size.height * .45, size.width, size.height * .55),
          Paint()
            ..shader = ui.Gradient.linear(Offset(0, size.height * .45), Offset(0, size.height),
                [const Color.fromRGBO(0, 0, 0, 0), Color.fromRGBO(0, 0, 0, .85 * a)]));
    }
  }

  @override
  bool shouldRepaint(_BackgroundPainter old) =>
      old.sharp != sharp || old.blur != blur || old.prevSharp != prevSharp || old.prevBlur != prevBlur;
}

/// The greeting: "Dear Name," big in the centre on the welcome; its letters rise out and
/// "Good afternoon, Name" rises in, letter by letter, as both lines move to the left.
/// One painter draws every letter (no widget per letter).
class _GreetingPainter extends CustomPainter {
  final Animation<double> reveal, pulse;
  final bool welcome;
  final String dear, greeting, name;
  _GreetingPainter({
    required Listenable repaint,
    required this.reveal,
    required this.pulse,
    required this.welcome,
    required this.dear,
    required this.greeting,
    required this.name,
  }) : super(repaint: repaint) {
    _layout();
  }

  static const double _x = 112, _y1 = 490, _y2 = 614;
  late double _fs, _lineH, _w1, _w3, _s1;
  late List<(TextPainter, double)> _dearGlyphs, _greetGlyphs;
  late TextPainter _line2;

  TextStyle _style(double fs, {bool italic = false}) => TextStyle(
      fontFamily: _kSerif, fontSize: fs, color: Colors.white, fontStyle: italic ? FontStyle.italic : FontStyle.normal, height: 1);

  /// Each letter with its x position (taken from the whole line, so spacing stays right).
  List<(TextPainter, double)> _glyphs(List<(String, bool)> runs, double fs) {
    final spans = [for (final r in runs) TextSpan(text: r.$1, style: _style(fs, italic: r.$2))];
    final whole = TextPainter(text: TextSpan(children: spans), textDirection: ui.TextDirection.ltr)..layout();
    final out = <(TextPainter, double)>[];
    var index = 0;
    for (final r in runs) {
      for (final ch in r.$1.split('')) {
        final x = whole.getOffsetForCaret(TextPosition(offset: index), Rect.zero).dx;
        final tp = TextPainter(text: TextSpan(text: ch, style: _style(fs, italic: r.$2)), textDirection: ui.TextDirection.ltr)
          ..layout();
        out.add((tp, x));
        index += ch.length;
      }
    }
    whole.dispose();
    return out;
  }

  double _width(List<(String, bool)> runs, double fs) {
    final tp = TextPainter(
        text: TextSpan(children: [for (final r in runs) TextSpan(text: r.$1, style: _style(fs, italic: r.$2))]),
        textDirection: ui.TextDirection.ltr)
      ..layout();
    final w = tp.width;
    tp.dispose();
    return w;
  }

  void _layout() {
    final greetRuns = [(greeting, false), if (name.isNotEmpty) (name, true)];
    // Long names: the home greeting shrinks to fit (at most 1700 px wide).
    final w2at84 = _width(greetRuns, 84);
    _fs = 84 * math.min(1.0, 1700 / (w2at84 * 1.04));
    _lineH = _fs * 1.3;
    _dearGlyphs = _glyphs([(dear, false)], _fs);
    _greetGlyphs = _glyphs(greetRuns, _fs);
    _w1 = dear.isEmpty ? 0 : _width([(dear, false)], _fs);
    // The welcome line is scaled up less for long names, so it stays on screen.
    _s1 = dear.isEmpty ? 1 : math.min(1.3, 1720 / _w1);
    _line2 = TextPainter(
        text: TextSpan(text: 'Welcome to $_kResortName', style: _style(34).copyWith(color: const Color(0xF2FFFFFF))),
        textDirection: ui.TextDirection.ltr)
      ..layout();
    _w3 = _line2.width;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final s = reveal.value * _kRevealSecs;
    // Line 1: from big and centred to its place on the left.
    // No guest: there is no "Dear ..." line; the greeting simply rises in at its place.
    final hasDear = dear.isNotEmpty;
    final p1 = hasDear ? _seg(s, 0, 1.6, _cLine) : 1.0;
    final tx1 = ((_kW - _w1 * _s1) / 2 - _x) * (1 - p1);
    final ty1 = -110 * (1 - p1);
    final sc1 = _s1 + (1 - _s1) * p1;
    canvas.save();
    canvas.translate(_x + tx1, _y1 + ty1);
    canvas.scale(sc1);
    if (hasDear && welcome && pulse.value > 0) {
      // Gentle breathing on the welcome.
      final b = 1 + .02 * Curves.easeInOut.transform(pulse.value);
      final ox = _w1 * .3, oy = _lineH / 2;
      canvas.translate(ox, oy);
      canvas.scale(b);
      canvas.translate(-ox, -oy);
    }
    final width = math.max(_w1, _greetGlyphs.isEmpty ? 0.0 : _greetGlyphs.last.$2 + _greetGlyphs.last.$1.width);
    canvas.clipRect(Rect.fromLTWH(-4, 0, width + _fs * .4, _lineH));
    for (var i = 0; i < _dearGlyphs.length; i++) {
      final g = _dearGlyphs[i];
      final p = _seg(s, .35 + i * .03, .5, _cOut);
      if (p >= 1) continue;
      g.$1.paint(canvas, Offset(g.$2, (_lineH - g.$1.height) / 2 - _lineH * p));
    }
    for (var i = 0; i < _greetGlyphs.length; i++) {
      final g = _greetGlyphs[i];
      final p = _seg(s, .6 + i * .04, .75, _cIn);
      if (p <= 0) continue;
      g.$1.paint(canvas, Offset(g.$2, (_lineH - g.$1.height) / 2 + _lineH * (1 - p)));
    }
    canvas.restore();
    // Line 2: "Welcome to Amadi Beach Front Resort", from big and centred to the left.
    // With no guest it is the only line on the welcome: larger and in the middle of the screen.
    final p2 = _seg(s, .06, 1.6, _cLine);
    final s2 = hasDear ? 1.9 : math.min(2.8, 1720 / _w3);
    final ty2 = hasDear ? -66.0 : (_kH - _line2.height * s2) / 2 - _y2;
    canvas.save();
    canvas.translate(_x + ((_kW - _w3 * s2) / 2 - _x) * (1 - p2), _y2 + ty2 * (1 - p2));
    if (!hasDear && welcome && pulse.value > 0) {
      // Gentle breathing on the welcome, around the line's centre.
      final b = 1 + .015 * Curves.easeInOut.transform(pulse.value);
      final ox = _w3 * s2 / 2, oy = _line2.height * s2 / 2;
      canvas.translate(ox, oy);
      canvas.scale(b);
      canvas.translate(-ox, -oy);
    }
    canvas.scale(s2 + (1 - s2) * p2);
    // Not on the home screen: it fades away as the home screen comes in (the tip uses the space).
    final fade = 1 - _seg(s, .2, .6, Curves.easeOut);
    if (fade >= 1) {
      _line2.paint(canvas, Offset.zero);
    } else if (fade > 0) {
      canvas.saveLayer(Rect.fromLTWH(-10, -10, _w3 + 20, _line2.height + 20), Paint()..color = Color.fromRGBO(0, 0, 0, fade));
      _line2.paint(canvas, Offset.zero);
      canvas.restore();
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_GreetingPainter old) =>
      old.dear != dear || old.greeting != greeting || old.name != name || old.welcome != welcome;
}

/// Wi-Fi symbol whose arcs pop in one after another (crossed out when offline). On a
/// network cable it is the ethernet symbol instead.
class _WifiPainter extends CustomPainter {
  final Animation<double> reveal;
  final bool online;
  final bool wired;
  _WifiPainter({required Listenable repaint, required this.reveal, required this.online, required this.wired}) : super(repaint: repaint);

  @override
  void paint(Canvas canvas, Size size) {
    final s = reveal.value * _kRevealSecs;
    canvas.scale(size.width / 24);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round
      ..color = online ? Colors.white : const Color(0x80FFFFFF);
    // a1 = dot ... a4 = outer arc; each pops in from its bottom centre.
    void pop(double delay, Offset origin, void Function() draw) {
      final p = _seg(s, delay, .5, _cPop);
      if (p <= 0) return;
      canvas.save();
      canvas.translate(origin.dx, origin.dy);
      canvas.scale(p);
      canvas.translate(-origin.dx, -origin.dy);
      draw();
      canvas.restore();
    }

    if (wired) {
      RRect box(double x, double y) => RRect.fromRectAndRadius(Rect.fromLTWH(x, y, 6, 5.5), const Radius.circular(1));
      pop(1.7, const Offset(12, 5), () => canvas.drawRRect(box(9, 2.5), paint));
      pop(1.8, const Offset(12, 8), () {
        canvas.drawLine(const Offset(12, 8), const Offset(12, 12), paint);
        canvas.drawPath(
            Path()
              ..moveTo(5.5, 16)
              ..lineTo(5.5, 12)
              ..lineTo(18.5, 12)
              ..lineTo(18.5, 16),
            paint);
      });
      pop(1.9, const Offset(5.5, 19), () => canvas.drawRRect(box(2.5, 16), paint));
      pop(2.0, const Offset(18.5, 19), () => canvas.drawRRect(box(15.5, 16), paint));
      if (!online && s > 2.2) canvas.drawLine(const Offset(3, 3), const Offset(21, 21), paint..color = Colors.white);
      return;
    }

    pop(1.7, const Offset(12, 20.5), () => canvas.drawCircle(const Offset(12, 19.5), 1, paint..style = PaintingStyle.fill));
    paint.style = PaintingStyle.stroke;
    pop(1.8, const Offset(12, 16), () => canvas.drawPath(_arc(8.5, 16, 15.5), paint));
    pop(1.9, const Offset(12, 12.5), () => canvas.drawPath(_arc(5, 12.5, 19), paint));
    pop(2.0, const Offset(12, 9), () => canvas.drawPath(_arc(2, 9, 22), paint));
    if (!online && s > 2.2) canvas.drawLine(const Offset(3, 3), const Offset(21, 21), paint..color = Colors.white);
  }

  /// Arc through (x0,y) and (x1,y) bulging upwards, like the design's SVG paths.
  Path _arc(double x0, double y, double x1) {
    final r = (x1 - x0) * .75;
    return Path()
      ..moveTo(x0, y)
      ..arcToPoint(Offset(x1, y), radius: Radius.circular(r));
  }

  @override
  bool shouldRepaint(_WifiPainter old) => old.online != online || old.wired != wired;
}

// ==================================================================== dock

class _Dock extends StatefulWidget {
  final FocusNode firstFocus;
  final Animation<double> reveal;
  final Animation<double> glow;
  const _Dock({required this.firstFocus, required this.reveal, required this.glow});

  @override
  State<_Dock> createState() => _DockState();
}

class _DockState extends State<_Dock> {
  late final List<FocusNode> _nodes = [
    widget.firstFocus,
    for (var i = 1; i < kDockSlots.length; i++) FocusNode(debugLabel: 'amadi-dock-$i'),
  ];
  int _selected = 0;

  @override
  void dispose() {
    for (final n in _nodes.skip(1)) {
      n.dispose();
    }
    super.dispose();
  }

  KeyEventResult _move(int index, int count, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
      if (index < count - 1) _nodes[index + 1].requestFocus();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
      if (index > 0) _nodes[index - 1].requestFocus();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowUp || event.logicalKey == LogicalKeyboardKey.arrowDown) {
      return KeyEventResult.handled; // nothing else on screen takes focus
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final apps = context.watch<AppsService>().applications;
    final settings = context.watch<AmadiSettings>();
    final slots = settings.youtubeOnly ? kDockSlots.where((s) => s.id == 'youtube').toList() : kDockSlots;
    // Where each tile starts along the row (for the glint that crosses the whole dock).
    final xs = <double>[];
    var x = 0.0;
    for (var i = 0; i < slots.length; i++) {
      xs.add(x);
      x += (i == _selected ? 368 : 300) + 30;
    }
    final rowWidth = x - 30;
    return FocusTraversalGroup(
      policy: ReadingOrderTraversalPolicy(),
      child: Row(
        mainAxisSize: MainAxisSize.max,
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < slots.length; i++) ...[
            if (i > 0) const SizedBox(width: 30),
            _Tile(
              key: ValueKey(slots[i].id),
              index: i,
              slot: slots[i],
              app: resolveDockApp(slots[i], apps, settings),
              focusNode: _nodes[i],
              reveal: widget.reveal,
              glow: widget.glow,
              glintX: xs[i],
              glintDistance: rowWidth + 240,
              onFocused: () {
                if (_selected != i) setState(() => _selected = i);
              },
              onArrow: (e) => _move(i, slots.length, e),
            ),
          ],
        ],
      ),
    );
  }
}

class _Tile extends StatefulWidget {
  final int index;
  final DockSlot slot;
  final App? app;
  final FocusNode focusNode;
  final Animation<double> reveal, glow;
  final double glintX, glintDistance;
  final VoidCallback onFocused;
  final KeyEventResult Function(KeyEvent) onArrow;
  const _Tile({
    super.key,
    required this.index,
    required this.slot,
    required this.app,
    required this.focusNode,
    required this.reveal,
    required this.glow,
    required this.glintX,
    required this.glintDistance,
    required this.onFocused,
    required this.onArrow,
  });

  @override
  State<_Tile> createState() => _TileState();
}

class _TileState extends State<_Tile> with SingleTickerProviderStateMixin {
  /// 0 = small tile with reflection, 1 = selected (big, outline, name, glow).
  late final AnimationController _sel =
      AnimationController(vsync: this, animationBehavior: AnimationBehavior.preserve, duration: const Duration(milliseconds: 220));
  ui.Image? _art;
  ui.Image? _reflection;
  String? _artKey;
  String? _refreshedPkg;

  @override
  void initState() {
    super.initState();
    _sel.value = widget.focusNode.hasFocus || widget.index == 0 ? 1 : 0;
  }

  @override
  void dispose() {
    _sel.dispose();
    _art?.dispose();
    _reflection?.dispose();
    super.dispose();
  }

  /// Own artwork from the launcher, else the app's banner (saved on disk by DockIconCache).
  void _ensureArt(AppsService apps) {
    final own = _kDockArt[widget.slot.id];
    final pkg = widget.app?.packageName ?? DockIconCache.lastPackage[widget.slot.id];
    if (widget.app != null) DockIconCache.rememberSlot(widget.slot.id, widget.app!.packageName);
    final key = own ?? (pkg == null ? null : 'pkg:$pkg:${DockIconCache.mem[pkg]?.$1.length}');
    if (key == null || key == _artKey) {
      if (own == null && pkg != null) _refreshBanner(apps, pkg);
      return;
    }
    _artKey = key;
    () async {
      try {
        ui.Image img;
        if (own != null) {
          img = await _decodeAsset(own, width: 512);
        } else {
          final cached = DockIconCache.mem[pkg];
          if (cached == null) return;
          img = await _decodeBytes(cached.$1);
        }
        final refl = await _bakeReflection(img);
        if (!mounted) {
          img.dispose();
          refl.dispose();
          return;
        }
        setState(() {
          _art?.dispose();
          _reflection?.dispose();
          _art = img;
          _reflection = refl;
        });
      } catch (_) {}
    }();
    if (own == null && pkg != null) _refreshBanner(apps, pkg);
  }

  /// Asks Android once per launcher start for fresh artwork (picks up app updates).
  void _refreshBanner(AppsService apps, String pkg) {
    if (_refreshedPkg == pkg) return;
    _refreshedPkg = pkg;
    () async {
      try {
        final banner = await apps.getAppBanner(pkg);
        if (banner.isNotEmpty) {
          await DockIconCache.store(pkg, banner, true);
        } else {
          final icon = await apps.getAppIcon(pkg);
          if (icon.isNotEmpty) await DockIconCache.store(pkg, icon, false);
        }
      } catch (_) {}
      if (mounted) setState(() {});
    }();
  }

  /// The tile's mirror image under it, made once: the bottom of the artwork, flipped,
  /// fading out downwards, at 18% strength. Drawn later as a plain picture.
  static Future<ui.Image> _bakeReflection(ui.Image art) async {
    const w = 300.0, h = 60.0;
    final rec = ui.PictureRecorder();
    final c = Canvas(rec);
    c.save();
    c.translate(0, h);
    c.scale(1, -1);
    // The artwork as shown on a 300x169 tile; its bottom 60 px end up flipped here.
    c.drawImageRect(art, _coverSrc(art, const Size(300, 169)), const Rect.fromLTWH(0, h - 169, w, 169),
        Paint()..filterQuality = FilterQuality.medium);
    c.restore();
    c.drawRect(
        const Rect.fromLTWH(0, 0, w, h),
        Paint()
          ..blendMode = BlendMode.dstIn
          ..shader = ui.Gradient.linear(Offset.zero, const Offset(0, h), [const Color.fromRGBO(0, 0, 0, .18), const Color.fromRGBO(0, 0, 0, 0)]));
    final pic = rec.endRecording();
    final img = await pic.toImage(w.toInt(), h.toInt());
    pic.dispose();
    return img;
  }

  void _activate() {
    final app = widget.app;
    final appsService = context.read<AppsService>();
    if (app != null) {
      Navigator.of(context).push(PageRouteBuilder<void>(
        opaque: true,
        transitionDuration: const Duration(milliseconds: 250),
        pageBuilder: (_, __, ___) => _PrivacySplash(appName: widget.slot.label, onDone: () => appsService.launchApp(app)),
        transitionsBuilder: (_, a, __, child) => FadeTransition(opacity: a, child: child),
      ));
    } else {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('${widget.slot.label} is not installed on this TV. Please contact the front desk.'),
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    final appsService = context.read<AppsService>();
    _ensureArt(appsService);
    final loading = !appsService.initialized;
    final i = widget.index;
    final content = Focus(
      focusNode: widget.focusNode,
      onFocusChange: (f) {
        if (f) {
          widget.onFocused();
          _sel.forward();
        } else {
          _sel.reverse();
        }
      },
      onKeyEvent: (node, event) {
        if (event is KeyDownEvent &&
            (event.logicalKey == LogicalKeyboardKey.select ||
                event.logicalKey == LogicalKeyboardKey.enter ||
                event.logicalKey == LogicalKeyboardKey.numpadEnter ||
                event.logicalKey == LogicalKeyboardKey.gameButtonA)) {
          _activate();
          return KeyEventResult.handled;
        }
        return widget.onArrow(event);
      },
      child: GestureDetector(
        onTap: _activate,
        child: AnimatedBuilder(
          animation: _sel,
          builder: (context, _) {
            final f = Curves.easeOut.transform(_sel.value);
            final w = 300 + 68 * f, h = 169 + 38 * f;
            return Column(mainAxisSize: MainAxisSize.min, children: [
              SizedBox(height: 38 * (1 - f)),
              Stack(clipBehavior: Clip.none, children: [
                if (f > 0)
                  Positioned(
                    left: -40,
                    top: -40,
                    width: w + 80,
                    height: h + 80,
                    child: RepaintBoundary(
                      child: CustomPaint(painter: _GlowPainter(repaint: widget.glow, glow: widget.glow, strength: f)),
                    ),
                  ),
                SizedBox(
                  width: w,
                  height: h,
                  child: RepaintBoundary(
                    child: CustomPaint(
                      painter: _TileArtPainter(
                        repaint: widget.reveal,
                        reveal: widget.reveal,
                        art: _art,
                        selected: f,
                        glintX: widget.glintX,
                        glintDistance: widget.glintDistance,
                      ),
                      child: _art == null
                          ? Center(
                              child: Column(mainAxisSize: MainAxisSize.min, children: [
                                Text(widget.slot.label, style: const TextStyle(fontSize: 30, color: _kText)),
                                if (widget.app == null && !loading)
                                  const Text('Not installed', style: TextStyle(fontSize: 20, color: Color(0xFF888780))),
                              ]),
                            )
                          : null,
                    ),
                  ),
                ),
                if (f > 0)
                  Positioned(
                    left: -10,
                    top: -10,
                    width: w + 20,
                    height: h + 20,
                    child: CustomPaint(painter: _OutlinePainter(f)),
                  ),
              ]),
              SizedBox(
                width: w,
                height: 68,
                child: Stack(clipBehavior: Clip.none, children: [
                  if (f < 1 && _reflection != null)
                    Positioned(
                      left: (w - 300) / 2,
                      top: 8,
                      child: Opacity(opacity: 1 - f, child: RawImage(image: _reflection, width: 300, height: 60)),
                    ),
                  if (f > 0)
                    Positioned(
                      left: -40,
                      right: -40,
                      top: 18,
                      child: Opacity(
                        opacity: f,
                        child: Text(widget.slot.label,
                            textAlign: TextAlign.center, style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w500)),
                      ),
                    ),
                ]),
              ),
            ]);
          },
        ),
      ),
    );
    // Rise in with a slight tilt, one after another.
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: widget.reveal,
        child: content,
        builder: (_, c) {
          final s = widget.reveal.value * _kRevealSecs;
          final p = _seg(s, 1.0 + i * .09, .8, _cTile);
          if (p >= 1) return c!;
          final m = Matrix4.identity()
            ..setEntry(3, 2, 1 / 1200)
            ..translate(0.0, 460 * (1 - p))
            ..rotateX(40 * math.pi / 180 * (1 - p))
            ..scale(.85 + .15 * p, .85 + .15 * p);
          return Transform(transform: m, alignment: Alignment.bottomCenter, child: c);
        },
      ),
    );
  }
}

/// Artwork on a rounded tile, plus the glint that crosses the dock once (0.5 s).
class _TileArtPainter extends CustomPainter {
  final Animation<double> reveal;
  final ui.Image? art;
  final double selected, glintX, glintDistance;
  _TileArtPainter({
    required Listenable repaint,
    required this.reveal,
    required this.art,
    required this.selected,
    required this.glintX,
    required this.glintDistance,
  }) : super(repaint: repaint);

  static final Paint _img = Paint()..filterQuality = FilterQuality.medium;

  @override
  void paint(Canvas canvas, Size size) {
    final r = RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(16 + 2 * selected));
    canvas.save();
    canvas.clipRRect(r);
    canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFF212121));
    final a = art;
    if (a != null) {
      _img.color = Color.fromRGBO(0, 0, 0, .9 + .1 * selected);
      canvas.drawImageRect(a, _coverSrc(a, size), Offset.zero & size, _img);
    }
    // Glint: one band moving along the whole row at constant speed; each tile shows it
    // while it passes over that tile.
    final s = reveal.value * _kRevealSecs;
    if (s > 2.1 && s < 2.65) {
      final g = -200 + glintDistance * ((s - 2.1) / .5) - glintX;
      if (g > -200 && g < size.width + 40) {
        const bw = 160.0;
        final skew = size.height * math.tan(18 * math.pi / 180);
        final path = Path()
          ..moveTo(g + skew / 2, 0)
          ..lineTo(g + bw + skew / 2, 0)
          ..lineTo(g + bw - skew / 2, size.height)
          ..lineTo(g - skew / 2, size.height)
          ..close();
        canvas.drawPath(
            path,
            Paint()
              ..shader = ui.Gradient.linear(Offset(g, 0), Offset(g + bw, 0),
                  [const Color(0x00FFFFFF), const Color(0x73FFFFFF), const Color(0x00FFFFFF)], [0, .5, 1]));
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_TileArtPainter old) =>
      old.art != art || old.selected != selected || old.glintX != glintX || old.glintDistance != glintDistance;
}

/// White outline around the selected tile, 5 px away from it.
class _OutlinePainter extends CustomPainter {
  final double strength;
  _OutlinePainter(this.strength);

  @override
  void paint(Canvas canvas, Size size) {
    // The tile sits 10 px inside this box: outline 5 px wide, 5 px from the tile.
    final r = RRect.fromRectAndRadius(const Offset(2.5, 2.5) & Size(size.width - 5, size.height - 5), const Radius.circular(25.5));
    canvas.drawRRect(
        r,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 5
          ..color = Color.fromRGBO(255, 255, 255, strength));
  }

  @override
  bool shouldRepaint(_OutlinePainter old) => old.strength != strength;
}

/// Warm golden glow behind the selected tile: 3 slow pulses after the dock lands, then still.
class _GlowPainter extends CustomPainter {
  final Animation<double> glow;
  final double strength;
  _GlowPainter({required Listenable repaint, required this.glow, required this.strength}) : super(repaint: repaint);

  @override
  void paint(Canvas canvas, Size size) {
    // 3 cycles over the controller's 7.2 s: 0 -> 1 -> 0 each.
    final cycle = (glow.value * 3) % 1.0;
    final w = glow.value >= 1 ? 0.0 : Curves.easeInOut.transform(cycle < .5 ? cycle * 2 : 2 - cycle * 2);
    final scale = .9 + .18 * w;
    final alpha = (.6 + .4 * w) * strength;
    final c = size.center(Offset.zero);
    canvas.translate(c.dx, c.dy);
    canvas.scale(scale);
    canvas.translate(-c.dx, -c.dy);
    final rect = Offset.zero & size;
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(60)),
      Paint()
        ..shader = ui.Gradient.radial(c, math.min(size.width, size.height) / 2,
            [Color.fromRGBO(243, 217, 164, .55 * alpha), const Color.fromRGBO(243, 217, 164, 0)], [0, 1], TileMode.clamp,
            Matrix4.diagonal3Values(size.width / size.height, 1, 1).storage..[12] = c.dx * (1 - size.width / size.height)),
    );
  }

  @override
  bool shouldRepaint(_GlowPainter old) => old.strength != strength;
}

/// Drawn invisibly for 1.5 s when the welcome appears: one of each kind of thing the
/// home screen draws (text sizes and fonts, rounded clip, gradients, outline, glow),
/// so the TV prepares them before the animation instead of during it.
class _WarmUp extends StatelessWidget {
  const _WarmUp();

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Opacity(
        opacity: .01,
        child: SizedBox(
          width: 400,
          height: 300,
          child: Stack(children: [
            const Text('0123456789:AMPM', style: TextStyle(fontWeight: FontWeight.w300, fontSize: 120, letterSpacing: -3)),
            const Positioned(
                top: 120,
                child: Text('Good afternoon, ROOM Friday', style: TextStyle(fontFamily: _kSerif, fontSize: 84))),
            const Positioned(
                top: 220,
                child: Text('Netflix YouTube', style: TextStyle(fontFamily: _kSerif, fontSize: 84, fontStyle: FontStyle.italic))),
            Positioned(
              left: 20,
              top: 20,
              width: 368,
              height: 207,
              child: CustomPaint(
                painter: _TileArtPainter(
                    repaint: const AlwaysStoppedAnimation<double>(0),
                    reveal: const AlwaysStoppedAnimation<double>(2.3 / _kRevealSecs),
                    art: null,
                    selected: 1,
                    glintX: 0,
                    glintDistance: 600),
              ),
            ),
            Positioned(left: 10, top: 10, width: 388, height: 227, child: CustomPaint(painter: _OutlinePainter(1))),
            Positioned(
              left: 0,
              top: 0,
              width: 448,
              height: 287,
              child: CustomPaint(
                  painter: _GlowPainter(
                      repaint: const AlwaysStoppedAnimation<double>(.1),
                      glow: const AlwaysStoppedAnimation<double>(.1),
                      strength: 1)),
            ),
          ]),
        ),
      ),
    );
  }
}

// ==================================================================== other screens

/// Shown for 5 seconds before a streaming app opens.
class _PrivacySplash extends StatefulWidget {
  final String appName;
  final VoidCallback onDone;
  const _PrivacySplash({required this.appName, required this.onDone});

  @override
  State<_PrivacySplash> createState() => _PrivacySplashState();
}

class _PrivacySplashState extends State<_PrivacySplash> with SingleTickerProviderStateMixin {
  late final AnimationController _progress =
      AnimationController(vsync: this, animationBehavior: AnimationBehavior.preserve, duration: const Duration(seconds: 5))..forward();

  @override
  void initState() {
    super.initState();
    _progress.addStatusListener((status) {
      if (status != AnimationStatus.completed || !mounted) return;
      widget.onDone();
      Future<void>.delayed(const Duration(milliseconds: 800), () {
        if (mounted) Navigator.of(context).pop();
      });
    });
  }

  @override
  void dispose() {
    _progress.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      autofocus: true,
      onKeyEvent: (_, __) => KeyEventResult.handled,
      child: Scaffold(
        backgroundColor: _kTeal,
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              SizedBox(
                width: 84,
                height: 84,
                child: AnimatedBuilder(
                  animation: _progress,
                  builder: (_, __) => CircularProgressIndicator(
                    value: _progress.value,
                    strokeWidth: 6,
                    color: _kMint,
                    backgroundColor: Colors.white12,
                  ),
                ),
              ),
              const SizedBox(height: 30),
              // Large enough to read from the bed.
              Text('Opening ${widget.appName}',
                  style: const TextStyle(color: _kText, fontSize: 44, fontWeight: FontWeight.w600)),
              const SizedBox(height: 22),
              const Text(
                "Watch your favourite content by signing in to your account. For your privacy, you'll be signed out automatically on your checkout date.",
                textAlign: TextAlign.center,
                style: TextStyle(color: _kMint, fontSize: 28, height: 1.45),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// One tip at a time from the TV Tickr sheet, changing every 8 seconds, with a ring and dots that fill until the next one.
class _Ticker extends StatefulWidget {
  const _Ticker();
  @override
  State<_Ticker> createState() => _TickerState();
}

class _TickerState extends State<_Ticker> with TickerProviderStateMixin {
  late final AnimationController _fade = AnimationController(
      vsync: this, animationBehavior: AnimationBehavior.preserve, duration: const Duration(milliseconds: 600), value: 1);
  // Fills the ring around the icon and the current dot; when full, the next tip comes in.
  late final AnimationController _prog = AnimationController(
      vsync: this, animationBehavior: AnimationBehavior.preserve, duration: const Duration(seconds: 8))
    ..addStatusListener((st) {
      if (st == AnimationStatus.completed) _next();
    });
  int _index = 0;

  @override
  void initState() {
    super.initState();
    _prog.forward();
  }

  Future<void> _next() async {
    if (!mounted) return;
    final n = context.read<TickerService>().messages.length;
    if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed || n < 2) {
      _prog.forward(from: 0);
      return;
    }
    await _fade.reverse();
    if (!mounted) return;
    setState(() => _index = (_index + 1) % n);
    _prog.value = 0;
    _fade.forward();
    _prog.forward(from: 0);
  }

  @override
  void dispose() {
    _prog.dispose();
    _fade.dispose();
    super.dispose();
  }

  static IconData _iconFor(String m) {
    final t = m.toLowerCase();
    if (t.contains('breakfast') || t.contains('lunch') || t.contains('dinner') || t.contains('restaurant menu')) {
      return Icons.free_breakfast_outlined;
    }
    if (t.contains('housekeeping') || t.contains('clean')) return Icons.cleaning_services_outlined;
    if (t.contains('checkout') || t.contains('check-out') || t.contains('check out')) return Icons.logout;
    if (t.contains('dial') || t.contains('call') || t.contains('phone')) return Icons.phone_outlined;
    if (t.contains('wifi') || t.contains('wi-fi')) return Icons.wifi;
    if (t.contains('pool') || t.contains('beach')) return Icons.beach_access_outlined;
    return Icons.info_outline;
  }

  @override
  Widget build(BuildContext context) {
    final msgs = context.watch<TickerService>().messages;
    if (msgs.isEmpty) return const SizedBox(height: 72);
    final n = msgs.length;
    final i = _index % n;
    final msg = msgs[i];
    final many = n > 1;
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      SizedBox(
        height: 72,
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          SizedBox(
            width: 72,
            height: 72,
            child: Stack(alignment: Alignment.center, children: [
              if (many)
                RepaintBoundary(
                  child: CustomPaint(size: const Size(72, 72), painter: _RingPainter(_prog)),
                ),
              FadeTransition(opacity: _fade, child: Icon(_iconFor(msg), color: _kGold, size: 40)),
            ]),
          ),
          const SizedBox(width: 20),
          FadeTransition(
            opacity: _fade,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1500),
              child: Text(msg,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 48, color: Colors.white)),
            ),
          ),
        ]),
      ),
      if (many)
        Padding(
          padding: const EdgeInsets.only(left: 92, top: 12),
          child: RepaintBoundary(
            child: CustomPaint(size: _DotsPainter.sizeFor(n), painter: _DotsPainter(_prog, n, i)),
          ),
        ),
    ]);
  }
}

/// Gold ring around the tip icon, filling clockwise over the tip's 8 seconds.
class _RingPainter extends CustomPainter {
  final Animation<double> progress;
  _RingPainter(this.progress) : super(repaint: progress);
  static final _track = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 4
    ..color = const Color(0x26FFFFFF);
  static final _fill = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 4
    ..strokeCap = StrokeCap.round
    ..color = _kGold;
  @override
  void paint(Canvas canvas, Size size) {
    final r = Rect.fromCircle(center: size.center(Offset.zero), radius: size.width / 2 - 3);
    canvas.drawOval(r, _track);
    final p = progress.value;
    if (p > 0) canvas.drawArc(r, -math.pi / 2, 2 * math.pi * p, false, _fill);
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.progress != progress;
}

/// One dot per tip; the current one is stretched and fills with gold.
class _DotsPainter extends CustomPainter {
  final Animation<double> progress;
  final int count, current;
  _DotsPainter(this.progress, this.count, this.current) : super(repaint: progress);
  static const _d = 10.0, _on = 44.0, _gap = 12.0;
  static Size sizeFor(int n) => Size((n - 1) * (_d + _gap) + _on, _d);
  static final _dim = Paint()..color = const Color(0x40FFFFFF);
  static final _gold = Paint()..color = _kGold;
  @override
  void paint(Canvas canvas, Size size) {
    var x = 0.0;
    for (var k = 0; k < count; k++) {
      final w = k == current ? _on : _d;
      final rr = RRect.fromLTRBR(x, 0, x + w, _d, const Radius.circular(_d / 2));
      canvas.drawRRect(rr, _dim);
      if (k == current) {
        final p = progress.value;
        if (p > 0) {
          canvas.save();
          canvas.clipRRect(rr);
          canvas.drawRect(Rect.fromLTWH(x, 0, w * p, _d), _gold);
          canvas.restore();
        }
      }
      x += w + _gap;
    }
  }

  @override
  bool shouldRepaint(_DotsPainter old) => old.progress != progress || old.count != count || old.current != current;
}
