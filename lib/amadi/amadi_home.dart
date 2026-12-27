/*
 * Amadi additions to Arc Launcher (GPL-3.0-or-later).
 * Power-on welcome, then the home screen: clock, greeting by time of day, the app dock
 * and the guest's Wi-Fi password and the phone numbers.
 *
 * What it looks like and how it moves is in amadi_scene.dart. When the intro has finished
 * nothing moves (apart from the photo change every minute), so the TV does almost no work.
 */
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flauncher/models/app.dart';
import 'package:flauncher/providers/apps_service.dart';
import 'package:flauncher/providers/network_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import 'amadi_bridge.dart';
import 'amadi_intro.dart';
import 'amadi_scene.dart';
import 'amadi_settings.dart';
import 'amadi_settings_page.dart';
import 'app_installer_page.dart';
import 'guest_service.dart';
import 'off_card.dart';
import 'promo_poster.dart';
import 'promo_service.dart';
import 'tv_list.dart';
import 'weather_service.dart';
import 'wifi_password.dart';

const _kWallpapers = [
  'assets/home/Wall_1.jpg',
  'assets/home/Wall_2.jpg',
  'assets/home/Wall_8.jpg',
  'assets/home/Wall_3.jpg',
  'assets/home/Wall_4.jpg',
  'assets/home/Wall_5.jpg',
  'assets/home/Wall_6.jpg',
  'assets/home/Wall_7.jpg',
];
const _kWallpaperInterval = Duration(seconds: 60);
String _blurOf(String p) => p.replaceFirst('.jpg', '_blur.jpg');
const _kTeal = Color(0xFF04342C);
const _kMint = Color(0xFF9FE1CB);
const _kText = Color(0xFFF1EFE8);

/// Own artwork for the dock (on a #212121 background), by slot.
const Map<String, String> _kDockArt = {
  'youtube': 'assets/dock/youtube.png',
  'prime': 'assets/dock/prime.png',
  'hotstar': 'assets/dock/jiohotstar.png',
  'appletv': 'assets/dock/appletv.png',
};

Future<ui.Image> _decodeAsset(String path, {int? width}) async {
  final data = await rootBundle.load(path);
  final codec = await ui.instantiateImageCodec(data.buffer.asUint8List(), targetWidth: width);
  final frame = await codec.getNextFrame();
  codec.dispose();
  return frame.image;
}

class AmadiHome extends StatefulWidget {
  const AmadiHome({super.key});

  @override
  State<AmadiHome> createState() => _AmadiHomeState();
}

class _AmadiHomeState extends State<AmadiHome> with TickerProviderStateMixin, WidgetsBindingObserver {
  /// 0 = welcome, 1 = home screen fully in.
  late final AnimationController _reveal;
  late final AnimationController _wallFade;

  // The finished pictures the screen is made of (see amadi_scene.dart).
  GreetingSheet? _greeting;
  ClockSheet? _clockSheet;
  InfoSheet? _info;
  DockSheet? _dock;
  GreetingWords? _greetingWords;
  ClockWords? _clockWords;
  InfoWords? _infoWords;
  double _sheetScale = 0;
  ScenePlace _place = ScenePlace.normal;
  bool _baking = false;

  // The promos on the right; with none, the home screen is in the middle.
  List<Promo> _promos = const [];
  late final AnimationController _homeFade;
  final GlobalKey<PromoPosterState> _poster = GlobalKey();
  final FocusNode _posterFocus = FocusNode(debugLabel: 'amadi-promo');
  bool _posterFull = false;

  /// False while an app is in front.
  bool _front = true;

  // Which app is selected (-1: the promo), and how far each tile has grown (0..1).
  late final AnimationController _select;
  int _selected = 0;
  List<double> _from = const [1, 0, 0, 0];

  // Background photos (decoded by us so we control size and memory).
  int _wallIndex = 0;
  ui.Image? _sharp, _blur, _prevSharp, _prevBlur;
  Timer? _wallTimer;

  bool _welcome = true;
  final FocusNode _rootFocus = FocusNode(debugLabel: 'amadi-root');
  late final List<FocusNode> _tileFocus = [for (var i = 0; i < kDockSlots.length; i++) FocusNode(debugLabel: 'amadi-dock-$i')];
  FocusNode get _firstTileFocus => _tileFocus.first;
  Timer? _clock;
  DateTime _now = DateTime.now();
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

  // At power-on the palm of the start-up logo opens the welcome screen (see amadi_intro.dart).
  late final AnimationController _intro;
  late final Animation<double> _introLate;
  bool _introOn = AmadiIntro.due;
  IntroSheet? _introSheet;
  Timer? _introWait;

  /// Seconds since the palm started to move.
  double get _introSecs => _intro.value * AmadiIntro.length;

  /// Seconds since the welcome was dismissed.
  double get _secs => _reveal.value * _sceneLength;
  double get _sceneLength => kPulseAt + (_info?.pulseLength ?? 2.5);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _reveal = AnimationController(vsync: this, animationBehavior: AnimationBehavior.preserve, duration: const Duration(seconds: 3))
      ..addStatusListener((status) {
        // Words that changed during the animation are drawn now.
        if (status == AnimationStatus.completed && mounted) setState(() {});
      });
    _select = AnimationController(vsync: this, animationBehavior: AnimationBehavior.preserve, duration: const Duration(milliseconds: 260), value: 1);
    _wallFade = AnimationController(vsync: this, animationBehavior: AnimationBehavior.preserve, duration: const Duration(milliseconds: 2000), value: 1);
    _homeFade = AnimationController(vsync: this, animationBehavior: AnimationBehavior.preserve, duration: const Duration(milliseconds: 300), value: 1);
    _intro = AnimationController(
        vsync: this,
        animationBehavior: AnimationBehavior.preserve,
        duration: Duration(milliseconds: (AmadiIntro.length * 1000).round()),
        value: _introOn ? 0 : 1);
    _introLate = CurvedAnimation(parent: _intro, curve: const Interval(AmadiIntro.textAt / AmadiIntro.length, 1, curve: Curves.easeInOut));
    if (_introOn) {
      AmadiIntro.due = false;
      AmadiBridge.introSound();
      _introWait = Timer.periodic(const Duration(milliseconds: 100), (_) => _tryIntro());
    }
    HardwareKeyboard.instance.addHandler(_onAnyKey);
    _idleCheck = Timer.periodic(const Duration(seconds: 20), (_) {
      _checkIdle();
      _checkApps();
    });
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
      }
      context.read<AmadiSettings>().setHomeVisible(true);
      final settings = context.read<AmadiSettings>();
      if (settings.runSetupPending) {
        // Started by the setup script: install the apps on screen, then carry on. (An app that
        // is missing without that is put back unseen: see _checkApps.)
        await settings.clearRunSetup();
        if (mounted) {
          Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const AppInstallerPage(closeWhenDone: true)));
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
      final sharp = await _decodeAsset(_kWallpapers[i]);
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
      final sharp = await _decodeAsset(_kWallpapers[next]);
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

  /// Screen pixels per stage unit (the stage covers the screen).
  double get _pixelScale {
    final size = View.of(context).physicalSize;
    return math.max(size.width / kStageW, size.height / kStageH).clamp(.5, 2.0);
  }

  Future<DockSheet> _makeDock(double k, ScenePlace place) async {
    final art = <ui.Image>[];
    try {
      for (final slot in kDockSlots) {
        art.add(await _decodeAsset(_kDockArt[slot.id]!));
      }
      return await DockSheet.make(art, k, place);
    } finally {
      for (final img in art) {
        img.dispose();
      }
    }
  }

  /// Redraws the word pictures when what they say has changed. Never during the
  /// animation: it would stutter. The first promo, or the end of the last one, moves
  /// everything: then the home screen fades to its new layout.
  Future<void> _updateWords(GreetingWords greeting, ClockWords clock, InfoWords info, ScenePlace place) async {
    if (!mounted || _baking || _reveal.isAnimating || _intro.isAnimating) return;
    final k = _pixelScale, moves = place != _place, all = moves || k != _sheetScale;
    final newGreeting = all || greeting != _greetingWords, newClock = all || clock != _clockWords;
    final newInfo = all || info != _infoWords;
    final newDock = all || _dock == null;
    if (!newGreeting && !newClock && !newInfo && !newDock) return;
    _baking = true;
    try {
      final g = newGreeting ? await GreetingSheet.make(greeting, k, place) : null;
      final c = newClock ? await ClockSheet.make(clock, k, place) : null;
      final n = newInfo ? await InfoSheet.make(info, k, place) : null;
      final d = newDock ? await _makeDock(k, place) : null;
      final fade = moves && _dock != null;
      if (fade && mounted) await _homeFade.reverse();
      if (!mounted) {
        g?.dispose();
        c?.dispose();
        n?.dispose();
        d?.dispose();
        return;
      }
      setState(() {
        if (g != null) {
          _greeting?.dispose();
          _greeting = g;
          _greetingWords = greeting;
        }
        if (c != null) {
          _clockSheet?.dispose();
          _clockSheet = c;
          _clockWords = clock;
        }
        if (n != null) {
          final at = _secs;
          _info?.dispose();
          _info = n;
          _infoWords = info;
          _reveal.duration = Duration(milliseconds: (_sceneLength * 1000).round());
          // Pressed while this was being drawn: carry on from the same moment.
          if (_reveal.isAnimating) _reveal.forward(from: (at / _sceneLength).clamp(0.0, 1.0));
        }
        if (d != null) {
          _dock?.dispose();
          _dock = d;
        }
        _sheetScale = k;
        _place = place;
        if (moves && place == ScenePlace.normal) {
          _posterFull = false;
          // The promo under focus is gone.
          if (!_welcome && _selected < 0) _firstTileFocus.requestFocus();
        }
      });
      if (fade) _homeFade.forward();
    } finally {
      _baking = false;
    }
  }

  /// The palm stands still until everything behind it is drawn: only then does it run smoothly.
  Future<void> _tryIntro() async {
    if (!mounted) return;
    final pixels = _pixelScale;
    if (_introSheet == null && !_baking) {
      _baking = true;
      final sheet = await IntroSheet.make(pixels);
      _baking = false;
      if (!mounted) return sheet.dispose();
      setState(() => _introSheet = sheet);
      return;
    }
    final here = _front && (ModalRoute.of(context)?.isCurrent ?? true);
    final ready = !_baking && _introSheet != null && _blur != null && _greeting != null && _info != null && _dock != null;
    if (!ready || !here) {
      if (_mono.elapsed > const Duration(seconds: 20)) _endIntro();
      return;
    }
    _introWait?.cancel();
    // Two pictures with everything in it, so the TV has it all at hand.
    setState(() {});
    await Future<void>.delayed(const Duration(milliseconds: 250));
    if (!mounted) return;
    if (await AmadiBridge.introStart() && mounted) {
      try {
        await _intro.forward(from: 0).orCancel;
      } on TickerCanceled {
        return;
      }
    }
    if (mounted) _endIntro();
  }

  void _endIntro() {
    _introWait?.cancel();
    _intro.value = 1;
    setState(() {
      _introOn = false;
      _introSheet?.dispose();
      _introSheet = null;
    });
  }

  void _showWelcome() {
    if (!mounted) return;
    context.read<GuestService>().refresh();
    context.read<WeatherService>().refresh();
    Navigator.of(context).popUntil((r) => r.isFirst);
    setState(() {
      _welcome = true;
      _posterFull = false;
      _now = DateTime.now();
    });
    _touch();
    _reveal.value = 0;
    _rootFocus.requestFocus();
  }

  void _dismissWelcome() {
    if (!_welcome || _introOn) return;
    AmadiBridge.markWelcomeShown();
    setState(() => _welcome = false);
    _reveal.forward(from: 0);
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

  /// A streaming app that has gone missing is put back, unseen, while the home screen is in
  /// front. Guests never see the installer: after power-on there may be no internet yet.
  bool _appsBusy = false;
  int _appsTries = 0;
  Duration _appsNext = Duration.zero;
  static const _appsWait = [Duration(minutes: 1), Duration(minutes: 2), Duration(minutes: 5), Duration(minutes: 15), Duration(hours: 1)];

  Future<void> _checkApps() async {
    bool free() =>
        mounted &&
        !_offWarning &&
        !_appsBusy &&
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
        (ModalRoute.of(context)?.isCurrent ?? true) &&
        _mono.elapsed >= _appsNext;
    if (!free()) return;
    var missing = false;
    for (final slot in kDockSlots) {
      if (await AmadiBridge.installedVersion(slot.package) == null) missing = true;
    }
    if (!free()) return;
    if (!missing) {
      _appsTries = 0;
      _appsNext = _mono.elapsed + const Duration(minutes: 15);
      return;
    }
    setState(() => _appsBusy = true);
  }

  /// Finished, failed, or an app was opened. The next look tells whether something is still missing.
  void _appsDone() {
    _appsNext = _mono.elapsed + _appsWait[math.min(_appsTries++, _appsWait.length - 1)];
    setState(() => _appsBusy = false);
  }

  void _cancelOffWarning() {
    _offTimer?.cancel();
    if (mounted && _offWarning) setState(() => _offWarning = false);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final settings = context.read<AmadiSettings>();
    // While an app (YouTube etc.) is in front, give its memory back: these TVs have little RAM.
    if (state == AppLifecycleState.paused) {
      _cancelOffWarning();
      _front = false;
      if (_appsBusy) _appsDone();
      _tellPromo(false);
      settings.setHomeVisible(false);
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
      _dropPhotos();
    }
    // Back on the home screen (e.g. after closing an app): re-check the guest name.
    if (state == AppLifecycleState.resumed && mounted) {
      settings.setHomeVisible(true);
      setState(() => _front = true);
      _touch();
      if (_sharp == null) _loadWall(_wallIndex);
      _syncRoom();
      context.read<GuestService>().refresh();
      context.read<PromoService>().refreshSoon();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    HardwareKeyboard.instance.removeHandler(_onAnyKey);
    _idleCheck?.cancel();
    _offTimer?.cancel();
    _clock?.cancel();
    _wallTimer?.cancel();
    _introWait?.cancel();
    _introSheet?.dispose();
    _intro.dispose();
    _reveal.dispose();
    _wallFade.dispose();
    _select.dispose();
    _homeFade.dispose();
    _greeting?.dispose();
    _clockSheet?.dispose();
    _info?.dispose();
    _dock?.dispose();
    for (final im in [_sharp, _blur, _prevSharp, _prevBlur]) {
      im?.dispose();
    }
    _rootFocus.dispose();
    _posterFocus.dispose();
    for (final n in _tileFocus) {
      n.dispose();
    }
    super.dispose();
  }

  // ------------------------------------------------------------------ build

  /// An app of the dock, or -1 for the promo.
  void _onTileFocused(int i) {
    if (_selected == i) return;
    _from = _weights();
    _selected = i;
    _select.forward(from: 0);
  }

  static const _kSelectCurve = Bez(.3, 1.35, .5, 1);

  double _grown(int i) => i < _from.length ? _from[i] : 0;

  /// How far each tile has grown: 1 = selected.
  List<double> _weights() {
    final p = _kSelectCurve(_select.value);
    return [for (var i = 0; i < kDockSlots.length; i++) math.max(0, _grown(i) + ((i == _selected ? 1 : 0) - _grown(i)) * p)];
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
    final h12 = h % 12 == 0 ? 12 : h % 12;
    final temp = weather.tempC;
    String digits(String s, String otherwise) => RegExp(r'\d+').firstMatch(s)?.group(0) ?? otherwise;
    final greetingWords = GreetingWords(name: name, part: part);
    final clockWords = ClockWords(
        time: '$h12:${_now.minute.toString().padLeft(2, '0')}',
        half: h < 12 ? 'AM' : 'PM',
        date: '${DateFormat('EEEE, d MMMM').format(_now)}${temp == null ? '' : '  ·  $temp°C'}',
        room: settings.roomNumber);
    final promos = context.watch<PromoService>().current;
    final place = promos.isEmpty ? ScenePlace.normal : ScenePlace.besidePromo;
    final infoWords = InfoWords(
        network: 'Amadi_Guest',
        password: wifiPassword(name) ?? 'your first name + 1234',
        desk: digits(settings.frontDesk, '99'),
        restaurant: digits(settings.restaurant, '77'));
    WidgetsBinding.instance.addPostFrameCallback((_) => _updateWords(greetingWords, clockWords, infoWords, place));
    // Kept until the poster has faded away.
    if (promos.isNotEmpty) _promos = promos;
    final besidePromo = _place == ScenePlace.besidePromo;
    final promoOn = besidePromo && promos.isNotEmpty && _front && !_posterFull && !_offWarning && (ModalRoute.isCurrentOf(context) ?? true);
    WidgetsBinding.instance.addPostFrameCallback((_) => _tellPromo(promoOn));
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (_, __) {
        if (_posterFull) setState(() => _posterFull = false);
      },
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
                  width: kStageW,
                  height: kStageH,
                  child: DefaultTextStyle(
                    style: const TextStyle(fontFamily: 'Roboto', color: Colors.white, fontSize: 26),
                    child: Stack(clipBehavior: Clip.hardEdge, children: [
                      Positioned.fill(
                        child: RepaintBoundary(
                          child: CustomPaint(
                            painter: ScenePhotoPainter(
                              repaint: Listenable.merge([_reveal, _wallFade, if (_introOn) _intro]),
                              seconds: () => _secs,
                              wallFade: _wallFade,
                              sharp: _sharp,
                              blur: _blur,
                              prevSharp: _prevSharp,
                              prevBlur: _prevBlur,
                              zoom: _introOn ? () => AmadiIntro.photo(_introSecs) : null,
                            ),
                          ),
                        ),
                      ),
                      Positioned.fill(
                        child: FadeTransition(
                          opacity: _homeFade,
                          child: Stack(children: [
                          Positioned.fill(
                            child: RepaintBoundary(
                              child: CustomPaint(
                                painter: SceneTextPainter(
                                    repaint: _introOn ? Listenable.merge([_reveal, _intro]) : _reveal,
                                    seconds: () => _secs,
                                    greeting: _greeting,
                                    clock: _clockSheet,
                                    enter: _introOn ? (turn) => AmadiIntro.text(_introSecs, turn) : null),
                              ),
                            ),
                          ),
                          Positioned.fill(
                            child: RepaintBoundary(
                              child: CustomPaint(
                                painter: SceneInfoPainter(
                                    repaint: _reveal,
                                    seconds: () => _secs,
                                    info: _info),
                              ),
                            ),
                          ),
                          Positioned(
                            // Out of the promo's way.
                            left: besidePromo ? 80 : kStageW - 96 - 40,
                            top: 62,
                            width: 40,
                            height: 40,
                            child: FadeTransition(
                              opacity: _introLate,
                              child: RepaintBoundary(child: CustomPaint(painter: SceneNetworkPainter(wired: wired, online: online))),
                            ),
                          ),
                          Positioned.fill(
                            child: RepaintBoundary(
                              child: CustomPaint(
                                painter: SceneDockPainter(
                                    repaint: Listenable.merge([_reveal, _select]),
                                    seconds: () => _secs,
                                    weights: _weights,
                                    dock: _dock),
                              ),
                            ),
                          ),
                            if (besidePromo && _promos.isNotEmpty)
                              Positioned.fill(
                                child: FadeTransition(
                                  opacity: _introLate,
                                  child: RepaintBoundary(
                                  child: PromoPoster(
                                    key: _poster,
                                    promos: _promos,
                                    active: _front && !_introOn && !_offWarning && (ModalRoute.isCurrentOf(context) ?? true),
                                    selected: _posterSelected,
                                    full: _posterFull,
                                    onTap: _togglePoster,
                                  ),
                                  ),
                                ),
                              ),
                          ]),
                        ),
                      ),
                      Positioned.fill(child: IgnorePointer(ignoring: _welcome, child: _dockButtons(settings))),
                      if (_introOn)
                        Positioned.fill(
                          child: RepaintBoundary(
                            child: CustomPaint(painter: AmadiIntroPainter(repaint: _intro, seconds: () => _introSecs, sheet: _introSheet)),
                          ),
                        ),
                    ]),
                  ),
                ),
              ),
              if (_offWarning) _offWarningPanel(),
              if (_appsBusy) AppInstallerPage(unseen: _appsDone),
            ]),
          ),
        ),
      ),
    );
  }

  /// The invisible, focusable part of the dock: the tiles themselves are painted.
  Widget _dockButtons(AmadiSettings settings) {
    final apps = context.watch<AppsService>().applications;
    final places = DockSheet.layout([for (var i = 0; i < kDockSlots.length; i++) i == 0 ? 1 : 0], place: _place);
    return Stack(children: [
      if (_place == ScenePlace.besidePromo)
        Focus(
          focusNode: _posterFocus,
          onFocusChange: (f) {
            if (f) _onTileFocused(-1);
            setState(() => _posterSelected = f);
          },
          onKeyEvent: (_, event) => _onPosterKey(event),
          child: const SizedBox(),
        ),
      for (var i = 0; i < kDockSlots.length; i++)
        Positioned.fromRect(
          rect: places[i],
          child: Focus(
            focusNode: _tileFocus[i],
            onFocusChange: (f) {
              if (f) _onTileFocused(i);
            },
            onKeyEvent: (_, event) => _onTileKey(i, event, apps, settings),
            child: Semantics(
              button: true,
              label: kDockSlots[i].label,
              child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: () => _open(kDockSlots[i], apps, settings)),
            ),
          ),
        ),
    ]);
  }

  KeyEventResult _onTileKey(int i, KeyEvent event, List<App> apps, AmadiSettings settings) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowRight) {
      if (i < kDockSlots.length - 1) {
        _tileFocus[i + 1].requestFocus();
      } else if (_place == ScenePlace.besidePromo) {
        _posterFocus.requestFocus();
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      if (i > 0) _tileFocus[i - 1].requestFocus();
      return KeyEventResult.handled;
    }
    // Nothing else on screen takes focus.
    if (key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.arrowDown) return KeyEventResult.handled;
    if (event is KeyDownEvent &&
        _okKeys.contains(key)) {
      _open(kDockSlots[i], apps, settings);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  static final _okKeys = {LogicalKeyboardKey.select, LogicalKeyboardKey.enter, LogicalKeyboardKey.numpadEnter, LogicalKeyboardKey.gameButtonA};
  static final _backKeys = {LogicalKeyboardKey.goBack, LogicalKeyboardKey.escape, LogicalKeyboardKey.browserBack};

  /// The promo: left goes back to the apps, OK shows it on the full screen.
  bool _posterSelected = false;

  /// Message cards (sunset, restaurant, quiet hours) take the promo's place while it shows.
  bool? _toldPromo;
  void _tellPromo(bool on) {
    on = on && _front; // an app may have come to the front since
    if (on == _toldPromo) return;
    _toldPromo = on;
    AmadiBridge.besidePromo(on);
  }

  void _togglePoster() => setState(() => _posterFull = !_posterFull);

  KeyEventResult _onPosterKey(KeyEvent event) {
    final key = event.logicalKey;
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    if (event is KeyDownEvent && (_okKeys.contains(key) || (_posterFull && _backKeys.contains(key)))) {
      _togglePoster();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft || key == LogicalKeyboardKey.arrowRight) {
      if (_posterFull) {
        _poster.currentState?.step(key == LogicalKeyboardKey.arrowRight ? 1 : -1);
      } else if (key == LogicalKeyboardKey.arrowLeft) {
        _tileFocus[kDockSlots.length - 1].requestFocus();
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.arrowDown) return KeyEventResult.handled;
    return KeyEventResult.ignored;
  }

  void _open(DockSlot slot, List<App> apps, AmadiSettings settings) {
    final app = resolveDockApp(slot, apps, settings);
    if (app == null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(_appsBusy
            ? '${slot.label} is being installed on this TV. Please try again in a few minutes.'
            : '${slot.label} is not installed on this TV. Please contact the front desk.'),
      ));
      return;
    }
    final appsService = context.read<AppsService>();
    Navigator.of(context).push(PageRouteBuilder<void>(
      opaque: true,
      transitionDuration: const Duration(milliseconds: 250),
      pageBuilder: (_, __, ___) => _PrivacySplash(appName: slot.label, onDone: () => appsService.launchApp(app)),
      transitionsBuilder: (_, a, __, child) => FadeTransition(opacity: a, child: child),
    ));
  }

  Widget _offWarningPanel() {
    return Container(
      color: Colors.black, // fully black: nothing of the home screen shows
      // On the same 1920x1080 stage as the home screen.
      child: FittedBox(
        fit: BoxFit.cover,
        child: SizedBox(width: kStageW, height: kStageH, child: Center(child: OffCard(seconds: _offCountdown))),
      ),
    );
  }

  Future<void> _openSettings() async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => AmadiSettingsPage(onShowWelcome: _showWelcome)));
    if (mounted) _firstTileFocus.requestFocus();
  }

  /// Codes typed on the remote's number keys while on the home screen: the settings
  /// passcode, or [kWelcomeCode] to show the welcome again. Only the last 4 numbers count.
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
    if (_typed.length > 4) _typed = _typed.substring(_typed.length - 4);
    if (_typed.endsWith(kSettingsPasscode)) {
      _typed = '';
      _openSettings();
    } else if (_typed == kWelcomeCode) {
      _typed = '';
      _showWelcome();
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
