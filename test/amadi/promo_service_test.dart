import 'dart:convert';
import 'dart:io';

import 'package:flauncher/amadi/promo_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late DateTime tv; // the TV's own clock
  var portalAhead = Duration.zero, online = true;
  var promos = <Map<String, Object?>>[];
  final asked = <String>[];
  int? free;

  String id(String c) => c * 32;
  int at(int minute) => DateTime.utc(2026, 12, 31, 19, minute).millisecondsSinceEpoch;
  Map<String, Object?> promo(String c, int start, int? end, {String kind = 'photo'}) =>
      {'file': id(c), 'kind': kind, 'size': 1000, 'title': 'Promo $c', 'line': '', 'start': at(start), 'end': end == null ? null : at(end)};

  final client = MockClient((r) async {
    if (!online) throw const SocketException('offline');
    asked.add(r.url.path);
    if (r.url.path == '/api/tv/promos') {
      return http.Response(jsonEncode({'ok': true, 'now': tv.add(portalAhead).millisecondsSinceEpoch, 'promos': promos}), 200);
    }
    return http.Response.bytes(List.filled(r.url.path.endsWith('/small') ? 10 : 1000, 7), 200);
  });

  PromoService make() => PromoService(folder: () async => dir, clock: () => tv, start: false);
  Future<void> run(Future<void> Function() body) => http.runWithClient(body, () => client);
  List<String> shown(PromoService s) => [for (final p in s.current) p.title];
  Set<String> files() => {for (final f in Directory('${dir.path}/promos').listSync()) f.uri.pathSegments.last};

  setUp(() {
    dir = Directory.systemTemp.createTempSync('promos');
    tv = DateTime.utc(2026, 12, 31, 19);
    portalAhead = Duration.zero;
    online = true;
    free = null;
    asked.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('amadi/bridge'), (c) async => c.method == 'freeBytes' ? free : null);
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('the test promo takes the place of the real ones until it is switched off', () async {
    promos = [promo('a', -10, null)];
    await run(() async {
      final s = make();
      await s.refresh();
      await s.setTest(true);
      expect(s.testing, isTrue);
      expect(shown(s), ['Dinner by the sea']);
      expect(s.current.single.file.lengthSync(), greaterThan(1000));
      await s.refresh(); // the portal's list doesn't take it away
      expect(shown(s), ['Dinner by the sea']);
      await s.setTest(false);
      expect(s.testing, isFalse);
      expect(shown(s), ['Promo a']);
      s.dispose();
    });
  });

  test('downloads future promos too, and shows each only inside its times', () async {
    promos = [promo('a', -10, 5), promo('b', 10, null, kind: 'video')];
    await run(() async {
      final s = make();
      await s.refresh();
      expect(shown(s), ['Promo a']);
      expect(files(), {'list.json', id('a'), '${id('a')}.small', id('b'), '${id('b')}.small'});
      online = false; // it needs no internet any more
      tv = tv.add(const Duration(minutes: 6));
      final again = make();
      await again.loadSaved();
      expect(shown(again), isEmpty);
      tv = tv.add(const Duration(minutes: 5));
      final later = make();
      await later.loadSaved();
      expect(shown(later), ['Promo b']);
      for (final x in [s, again, later]) {
        x.dispose();
      }
    });
  });

  test('a deleted promo goes away, and nothing is downloaded twice', () async {
    promos = [promo('a', -10, null), promo('b', -10, null)];
    await run(() async {
      final s = make();
      await s.refresh();
      expect(shown(s), ['Promo a', 'Promo b']);
      asked.clear();
      promos.removeAt(0);
      await s.refresh();
      expect(shown(s), ['Promo b']);
      expect(asked, ['/api/tv/promos']);
      expect(files(), {'list.json', id('b'), '${id('b')}.small'});
      s.dispose();
    });
  });

  test("uses the portal's clock, and no promo while the TV's clock is wrong", () async {
    promos = [promo('a', 10, null)];
    await run(() async {
      final s = make();
      portalAhead = const Duration(minutes: 12);
      await s.refresh();
      expect(shown(s), ['Promo a']);
      s.dispose();
      online = false;
      promos = [promo('a', -10, null)];
      tv = DateTime.utc(2021);
      final booted = make();
      await booted.loadSaved();
      expect(shown(booted), isEmpty);
      booted.dispose();
    });
  });

  test('keeps space free on the TV', () async {
    promos = [promo('a', -10, null)];
    free = 200 * 1024 * 1024;
    await run(() async {
      final s = make();
      await s.refresh();
      expect(shown(s), isEmpty);
      expect(asked, ['/api/tv/promos']);
      s.dispose();
    });
  });
}
