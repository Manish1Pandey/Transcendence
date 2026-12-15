import 'dart:async';
import 'dart:convert';

import 'package:transcendence_dashboard/core/config/api_settings.dart';
import 'package:transcendence_dashboard/data/live_feed.dart';
import 'package:transcendence_dashboard/data/mirror.dart';
import 'package:transcendence_dashboard/data/providers.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

/// A scripted in-memory socket.
class FakeChannel extends StreamChannelMixin<dynamic> implements WebSocketChannel {
  FakeChannel(this.uri);
  final Uri uri;
  final _in = StreamController<dynamic>();
  bool closed = false;

  void push(Map<String, dynamic> e) => _in.add(jsonEncode(e));
  void pushRaw(String s) => _in.add(s);
  void drop() => _in.close();

  @override
  Future<void> get ready async {}
  @override
  Stream<dynamic> get stream => _in.stream;
  @override
  WebSocketSink get sink => _Sink(this);
  @override
  int? get closeCode => null;
  @override
  String? get closeReason => null;
  @override
  String? get protocol => null;
}

class _Sink implements WebSocketSink {
  _Sink(this.c);
  final FakeChannel c;
  @override
  Future<void> close([int? code, String? reason]) async {
    c.closed = true;
    if (!c._in.isClosed) await c._in.close();
  }

  @override
  void add(dynamic data) {}
  @override
  void addError(Object error, [StackTrace? st]) {}
  @override
  Future<void> addStream(Stream<dynamic> stream) async {}
  @override
  Future<void> get done async {}
}

Map<String, dynamic> ev(int id) => {'id': id, 'uid': 'u$id', 'ts_ms': id, 'kind': 'prompt', 'name': 'p'};

Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 40));

void main() {
  late List<FakeChannel> channels;
  late int lastEventId;

  ProviderContainer make({String token = 'tok', http.Client? client}) {
    channels = [];
    lastEventId = 10;
    final c = ProviderContainer(overrides: [
      apiSettingsLoaderProvider.overrideWithValue(() async => ApiSettings(baseUrl: 'http://127.0.0.1:7878', token: token)),
      httpClientProvider.overrideWithValue(client ?? MockClient((r) async => http.Response(jsonEncode({'ok': true, 'last_event_id': lastEventId}), 200))),
      wsConnectorProvider.overrideWithValue((uri) {
        final ch = FakeChannel(uri);
        channels.add(ch);
        return ch;
      }),
      feedBackoffProvider.overrideWithValue(const [Duration(milliseconds: 10)]),
    ]);
    addTearDown(c.dispose);
    return c;
  }

  test('starts at the core\'s last event id, goes live, appends pushed events', () async {
    final c = make();
    c.listen(liveFeedProvider, (_, _) {});
    await settle();
    expect(c.read(liveFeedProvider).status, FeedStatus.live);
    expect(channels.single.uri.queryParameters['after'], '10');
    expect(channels.single.uri.queryParameters['token'], 'tok');
    channels.single.push(ev(11));
    channels.single.push(ev(12));
    await settle();
    final s = c.read(liveFeedProvider);
    expect(s.events.map((e) => e.id), [11, 12]);
    expect(s.lastId, 12);
  });

  test('ignores duplicates, older ids, malformed and non-object frames', () async {
    final c = make();
    c.listen(liveFeedProvider, (_, _) {});
    await settle();
    final ch = channels.single;
    ch.push(ev(11));
    ch.push(ev(11));
    ch.push(ev(5));
    ch.pushRaw('not json');
    ch.pushRaw('[1,2]');
    ch.push(ev(12));
    await settle();
    expect(c.read(liveFeedProvider).events.map((e) => e.id), [11, 12]);
    expect(c.read(liveFeedProvider).status, FeedStatus.live);
  });

  test('a dropped connection reconnects and resumes after the last id: no gap, no repeat', () async {
    final c = make();
    c.listen(liveFeedProvider, (_, _) {});
    await settle();
    channels.first.push(ev(11));
    await settle();
    channels.first.drop();
    await settle();
    await settle();
    expect(channels.length, 2);
    expect(channels.last.uri.queryParameters['after'], '11');
    expect(c.read(liveFeedProvider).status, FeedStatus.live);
    channels.last.push(ev(11)); // overlap from the server must not repeat
    channels.last.push(ev(12));
    await settle();
    expect(c.read(liveFeedProvider).events.map((e) => e.id), [11, 12]);
  });

  test('buffer is bounded and keeps the newest', () async {
    final c = make();
    c.listen(liveFeedProvider, (_, _) {});
    await settle();
    for (var i = 11; i < 11 + LiveFeedNotifier.maxEvents + 25; i++) {
      channels.single.push(ev(i));
    }
    await Future<void>.delayed(const Duration(milliseconds: 200));
    final s = c.read(liveFeedProvider);
    expect(s.events.length, LiveFeedNotifier.maxEvents);
    expect(s.events.last.id, 11 + LiveFeedNotifier.maxEvents + 24);
  });

  test('no token: offline with a clear message, no connection attempted', () async {
    final c = make(token: '');
    c.listen(liveFeedProvider, (_, _) {});
    await settle();
    final s = c.read(liveFeedProvider);
    expect(s.status, FeedStatus.offline);
    expect(s.error, contains('token'));
    expect(channels, isEmpty);
  });

  test('refused token stops retrying (offline), core down keeps retrying (reconnecting)', () async {
    final denied = make(client: MockClient((_) async => http.Response('no', 401)));
    denied.listen(liveFeedProvider, (_, _) {});
    await settle();
    await settle();
    expect(denied.read(liveFeedProvider).status, FeedStatus.offline);
    expect(channels, isEmpty);

    var attempts = 0;
    final down = make(client: MockClient((_) async {
      attempts++;
      throw http.ClientException('refused');
    }));
    down.listen(liveFeedProvider, (_, _) {});
    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect(down.read(liveFeedProvider).status, FeedStatus.reconnecting);
    expect(attempts, greaterThan(2));
  });

  test('disposing the container closes the socket and stops retries', () async {
    final c = make();
    final sub = c.listen(liveFeedProvider, (_, _) {});
    await settle();
    final ch = channels.single;
    sub.close();
    c.dispose();
    await settle();
    expect(ch.closed, isTrue);
    await settle();
    expect(channels.length, 1);
  });

  test('running poll reports offline but keeps the last list, and recovers', () async {
    var down = false;
    final c = ProviderContainer(overrides: [
      apiSettingsLoaderProvider.overrideWithValue(() async => const ApiSettings(baseUrl: 'http://127.0.0.1:7878', token: 't')),
      httpClientProvider.overrideWithValue(MockClient((r) async {
        if (down) throw http.ClientException('refused');
        return http.Response(jsonEncode({'items': [{'name': 'Bash', 'elapsed_ms': 5, 'state': 'running'}]}), 200);
      })),
      pollIntervalProvider.overrideWithValue(const Duration(milliseconds: 20)),
      mirrorProvider.overrideWith((ref) async => _MemMirror()),
    ]);
    addTearDown(c.dispose);
    RunningSnapshot? last;
    c.listen(runningProvider, (_, n) => last = n.value, fireImmediately: true);
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(last!.offline, isFalse);
    expect(last!.calls.single.name, 'Bash');
    down = true;
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(last!.offline, isTrue);
    expect(last!.calls.single.name, 'Bash');
    down = false;
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(last!.offline, isFalse);
  });
}

class _MemMirror implements Mirror {
  final _m = <String, MirrorEntry>{};
  @override
  Future<MirrorEntry?> read(String key) async => _m[key];
  @override
  Future<void> write(String key, String json, int atMs) async => _m[key] = MirrorEntry(json, atMs);
}
