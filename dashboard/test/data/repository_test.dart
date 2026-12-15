import 'dart:convert';
import 'dart:io';

import 'package:transcendence_dashboard/core/config/api_settings.dart';
import 'package:transcendence_dashboard/data/api_client.dart';
import 'package:transcendence_dashboard/data/mirror.dart';
import 'package:transcendence_dashboard/data/repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive_ce.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _s = ApiSettings(baseUrl: 'http://127.0.0.1:7878', token: 'tok');

void main() {
  late Directory dir;
  late Box<String> box;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('cr_hive');
    Hive.init(dir.path);
    box = await Hive.openBox<String>('m${DateTime.now().microsecondsSinceEpoch}');
  });
  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  test('online answers are fresh and mirrored; offline serves the mirror flagged with its time', () async {
    var online = true;
    final client = ApiClient(_s, MockClient((r) async {
      if (!online) throw http.ClientException('refused');
      return http.Response(jsonEncode({'items': [{'day': '2026-12-12', 'events': 4}]}), 200);
    }));
    final t0 = DateTime(2026, 12, 12, 10);
    final repo = Repository(client, HiveMirror(box), now: () => t0);
    final fresh = await repo.calendar();
    expect(fresh.fromCache, isFalse);
    expect(fresh.value.days.single.events, 4);

    online = false;
    final cached = await repo.calendar();
    expect(cached.fromCache, isTrue);
    expect(cached.syncedAt, t0);
    expect(cached.value.days.single.events, 4);
  });

  test('offline with nothing cached rethrows unreachable instead of inventing data', () async {
    final client = ApiClient(_s, MockClient((_) async => throw http.ClientException('refused')));
    await expectLater(Repository(client, HiveMirror(box)).day('2026-12-12'), throwsA(isA<ApiUnreachable>()));
  });

  test('auth errors never fall back to the mirror', () async {
    final m = HiveMirror(box);
    await m.write('calendar', jsonEncode({'items': []}), 1);
    final client = ApiClient(_s, MockClient((_) async => http.Response('no', 401)));
    await expectLater(Repository(client, m).calendar(), throwsA(isA<ApiUnauthorized>()));
  });

  test('running is never served from the mirror', () async {
    final client = ApiClient(_s, MockClient((_) async => throw http.ClientException('refused')));
    await expectLater(Repository(client, HiveMirror(box)).running(), throwsA(isA<ApiUnreachable>()));
  });

  test('mirror evicts oldest beyond maxEntries and treats corrupt values as absent', () async {
    final m = HiveMirror(box, maxEntries: 3);
    for (var i = 1; i <= 5; i++) {
      await m.write('k$i', '{}', i);
    }
    expect(box.length, 3);
    expect(await m.read('k1'), isNull);
    expect((await m.read('k5'))!.atMs, 5);
    await box.put('bad', 'no-newline');
    expect(await m.read('bad'), isNull);
  });

  test('mirror survives reopening the box (data present after restart)', () async {
    final name = box.name;
    await HiveMirror(box).write('x', '{"a":1}', 42);
    await box.close();
    final again = await Hive.openBox<String>(name);
    final e = await HiveMirror(again).read('x');
    expect(e!.json, '{"a":1}');
    expect(e.atMs, 42);
  });

  test('events query key separates filters', () {
    expect(const DayEventsQuery('d', session: 's').key, isNot(const DayEventsQuery('d').key));
    expect(const DayEventsQuery('d'), const DayEventsQuery('d'));
  });
}
