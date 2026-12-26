/*
 * Amadi additions to Arc Launcher (GPL-3.0-or-later).
 * Promos from the staff portal (TV promos): a tall photo or video on the welcome and home screens,
 * shown between two times.
 *
 * Everything the portal lists is downloaded straight away, also promos that start later,
 * so a promo is on screen the moment it starts and plays without internet.
 */
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'amadi_bridge.dart';

@immutable
class Promo {
  /// Name of the file on the portal; a changed photo or video always gets a new one.
  final String id;
  final bool video;
  final int size;
  final String title, line;

  /// Milliseconds since 1970. No end: until it is deleted.
  final int start;
  final int? end;

  /// The photo or video, and a small picture of it, on this TV.
  final File file, small;
  const Promo(
      {required this.id, required this.video, required this.size, required this.title, required this.line, required this.start, required this.end, required this.file, required this.small});

  static final _name = RegExp(r'^[0-9a-f]{32}$');

  static Promo? read(Object? json, Directory dir) {
    if (json is! Map) return null;
    final id = json['file'], size = json['size'], start = json['start'], end = json['end'];
    if (id is! String || !_name.hasMatch(id) || size is! int || start is! int || (end != null && end is! int)) return null;
    return Promo(
        id: id,
        video: json['kind'] == 'video',
        size: size,
        title: '${json['title'] ?? ''}'.trim(),
        line: '${json['line'] ?? ''}'.trim(),
        start: start,
        end: end as int?,
        file: File('${dir.path}/$id'),
        small: File('${dir.path}/$id.small'));
  }

  bool onAt(int now) => start <= now && (end == null || now < end!);

  @override
  bool operator ==(Object other) => other is Promo && other.id == id && other.title == title && other.line == line;
  @override
  int get hashCode => Object.hash(id, title, line);
}

class PromoService extends ChangeNotifier {
  static const _host = 'staff.amadi.in';
  static const _every = Duration(minutes: 5);

  /// Never fill up the TV: leave this much free.
  static const _keepFree = 300 * 1024 * 1024;

  final Future<Directory> Function() _folder;
  final DateTime Function() _clock;
  Directory? _dir;
  List<Promo> _all = const [], _current = const [];
  final _ready = <String>{};

  /// How far this TV's clock is behind the portal's.
  int _behind = 0;

  /// The TV's clock starts years back after power-on. Until the portal has answered, times
  /// count only when the clock is past the last answer.
  int? _notBefore;
  Timer? _poll, _edge;
  int _failures = 0;
  DateTime? _asked;
  bool _disposed = false;

  PromoService({Future<Directory> Function()? folder, DateTime Function()? clock, bool start = true})
      : _folder = folder ?? getApplicationSupportDirectory,
        _clock = clock ?? DateTime.now {
    if (start) _start();
  }

  /// What to show now. Only promos that are completely downloaded.
  List<Promo> get current => _current;

  Future<void> _start() async {
    await loadSaved();
    // Every TV asks at its own moment.
    if (!_disposed) _poll = Timer(Duration(seconds: 2 + Random().nextInt(20)), refresh);
  }

  // ---------- a sample promo, switched on in the hotel settings to see how it looks ----------
  static const testTime = Duration(minutes: 30);
  Promo? _test;
  Timer? _testEnd;
  bool get testing => _test != null;

  /// On this TV only, instead of the real promos. Goes off by itself after [testTime], or when
  /// the TV restarts, so it can't be left on for a guest.
  Future<void> setTest(bool on) async {
    _testEnd?.cancel();
    if (on) {
      try {
        final file = File('${(await _folder()).path}/promo-test.jpg');
        await file.writeAsBytes(Uint8List.sublistView(await rootBundle.load('assets/home/Test_promo.jpg')), flush: true);
        if (_disposed) return;
        _test = Promo(
            id: 'test', video: false, size: 0, title: 'Dinner by the sea', line: 'Restaurant, dial 77', start: 0, end: null, file: file, small: file);
        _testEnd?.cancel();
        _testEnd = Timer(testTime, () => setTest(false));
      } catch (_) {
        // No space: it stays off.
      }
    } else {
      _test = null;
    }
    _update();
    if (!_disposed) notifyListeners(); // the switch, also when the promo list is the same
  }

  @override
  void dispose() {
    _disposed = true;
    _testEnd?.cancel();
    _poll?.cancel();
    _edge?.cancel();
    super.dispose();
  }

  Future<Directory> _open() async {
    var dir = _dir;
    if (dir == null) {
      dir = Directory('${(await _folder()).path}/promos');
      await dir.create(recursive: true);
      _dir = dir;
    }
    return dir;
  }

  File _list(Directory dir) => File('${dir.path}/list.json');

  /// The list from last time, for a TV that starts without internet.
  @visibleForTesting
  Future<void> loadSaved() async {
    try {
      final dir = await _open(), json = jsonDecode(await _list(dir).readAsString()) as Map;
      _notBefore = json['now'] as int;
      _take(json, dir);
      await _check();
      _update();
    } catch (_) {
      // Nothing saved yet.
    }
  }

  /// Back on the home screen: look again, unless that just happened.
  void refreshSoon() {
    final asked = _asked;
    if (asked == null || _clock().difference(asked).abs() > const Duration(minutes: 1)) refresh();
  }

  bool _busy = false;

  Future<void> refresh() async {
    if (_busy || _disposed) return;
    _busy = true;
    _asked = _clock();
    var ok = false;
    final client = http.Client();
    try {
      final res = await client.get(Uri.https(_host, '/api/tv/promos')).timeout(const Duration(seconds: 20));
      final json = res.statusCode == 200 ? jsonDecode(res.body) : null;
      if (json is Map && json['ok'] == true && json['now'] is int && json['promos'] is List) {
        final dir = await _open();
        _behind = (json['now'] as int) - _clock().millisecondsSinceEpoch;
        _notBefore = null;
        _take(json, dir);
        await _check();
        _update();
        await _list(dir).writeAsString(res.body, flush: true);
        await _clean(dir);
        ok = await _download(client);
      }
    } catch (_) {
      // Offline, or the clock isn't set yet: what is on the TV stays.
    } finally {
      client.close();
      _busy = false;
    }
    if (_disposed) return;
    _failures = ok ? 0 : _failures + 1;
    final wait = ok ? _every : Duration(seconds: min(_every.inSeconds, 20 << min(_failures - 1, 5)));
    _poll?.cancel();
    _poll = Timer(wait, refresh);
  }

  void _take(Map json, Directory dir) => _all = [
        for (final p in json['promos'] as List)
          if (Promo.read(p, dir) case final promo?) promo
      ];

  /// Which promos are completely on this TV.
  Future<void> _check() async {
    _ready.clear();
    for (final p in _all) {
      if (await p.small.exists() && await p.file.exists() && await p.file.length() == p.size) _ready.add(p.id);
    }
  }

  /// Deleted or finished promos leave the TV.
  Future<void> _clean(Directory dir) async {
    final keep = {'list.json', for (final p in _all) ...[p.id, '${p.id}.small']};
    await for (final f in dir.list()) {
      if (f is File && !keep.contains(f.uri.pathSegments.last)) {
        try {
          await f.delete();
        } catch (_) {}
      }
    }
  }

  /// All that is missing, the first to start first. False when something is still missing.
  Future<bool> _download(http.Client client) async {
    var ok = true;
    for (final p in [..._all]..sort((a, b) => a.start.compareTo(b.start))) {
      if (_ready.contains(p.id)) continue;
      final free = await AmadiBridge.freeBytes();
      if (free != null && free - p.size < _keepFree) continue;
      try {
        await _fetch(client, '/api/tv/promo/${p.id}/small', p.small);
        await _fetch(client, '/api/tv/promo/${p.id}', p.file, p.size);
        if (_disposed) return false;
        _ready.add(p.id);
        _update();
      } catch (_) {
        ok = false;
      }
    }
    return ok;
  }

  Future<void> _fetch(http.Client client, String path, File to, [int? size]) async {
    final res = await client.send(http.Request('GET', Uri.https(_host, path))).timeout(const Duration(seconds: 30));
    if (res.statusCode != 200) throw HttpException('${res.statusCode}');
    final part = File('${to.path}.part'), out = part.openWrite();
    try {
      await out.addStream(res.stream.timeout(const Duration(seconds: 30)));
    } finally {
      await out.close();
    }
    if (size != null && await part.length() != size) throw const HttpException('cut off');
    await part.rename(to.path);
  }

  /// What is on now, and a timer for the next start or end.
  void _update() {
    if (_disposed) return;
    final now = _clock().millisecondsSinceEpoch + _behind, sure = _notBefore == null || now >= _notBefore!;
    final test = _test, next = [
      if (test != null) test,
      for (final p in _all)
        if (test == null && sure && _ready.contains(p.id) && p.onAt(now)) p
    ];
    _edge?.cancel();
    final edges = [
      for (final p in _all) ...[p.start, if (p.end != null) p.end!]
    ].where((t) => t > now);
    // Looks again at least every minute, in case the TV's clock was set.
    final wait = edges.isEmpty ? 60000 : min(60000, edges.reduce(min) - now + 50);
    if (_all.isNotEmpty) _edge = Timer(Duration(milliseconds: wait), _update);
    if (listEquals(next, _current)) return;
    _current = next;
    notifyListeners();
  }
}
