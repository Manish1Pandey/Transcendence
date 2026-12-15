import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../core/config/api_settings.dart';
import 'api_client.dart';
import 'models.dart';
import 'providers.dart';

enum FeedStatus { connecting, live, reconnecting, offline }

class FeedState {
  const FeedState({this.status = FeedStatus.connecting, this.events = const [], this.lastId = -1, this.error});

  final FeedStatus status;

  /// Newest last, bounded to [LiveFeedNotifier.maxEvents].
  final List<EventItem> events;

  /// Highest event id seen; reconnects resume after it, so nothing is missed and nothing repeats.
  final int lastId;
  final String? error;

  FeedState copyWith({FeedStatus? status, List<EventItem>? events, int? lastId, String? error, bool clearError = false}) =>
      FeedState(status: status ?? this.status, events: events ?? this.events, lastId: lastId ?? this.lastId, error: clearError ? null : (error ?? this.error));
}

typedef WsConnector = WebSocketChannel Function(Uri uri);

final wsConnectorProvider = Provider<WsConnector>((ref) => WebSocketChannel.connect);

final feedBackoffProvider = Provider<List<Duration>>((ref) => const [
      Duration(seconds: 1),
      Duration(seconds: 2),
      Duration(seconds: 4),
      Duration(seconds: 8),
      Duration(seconds: 15),
    ]);

final liveFeedProvider = NotifierProvider<LiveFeedNotifier, FeedState>(LiveFeedNotifier.new);

class LiveFeedNotifier extends Notifier<FeedState> {
  static const maxEvents = 500;

  bool _disposed = false;
  bool _running = false;
  WebSocketChannel? _channel;
  int _attempt = 0;

  @override
  FeedState build() {
    _disposed = false;
    ref.onDispose(() {
      _disposed = true;
      _channel?.sink.close();
    });
    // A token pasted after start-up should connect without a restart.
    ref.listen(apiSettingsProvider, (prev, next) {
      if (next.value?.hasToken == true && state.status == FeedStatus.offline) reconnect();
    });
    Future.microtask(_run);
    return const FeedState();
  }

  void reconnect() {
    if (_disposed || _running) return;
    state = state.copyWith(status: FeedStatus.connecting, clearError: true);
    _attempt = 0;
    _run();
  }

  void _set(FeedState s) {
    if (!_disposed) state = s;
  }

  Future<void> _run() async {
    if (_running) return;
    _running = true;
    try {
      while (!_disposed) {
        try {
          final settings = await ref.read(apiSettingsProvider.future);
          if (!settings.hasToken) {
            _set(state.copyWith(status: FeedStatus.offline, error: 'No API token. Start `transcendence serve` or paste the token in Settings.'));
            return;
          }
          if (state.lastId < 0) {
            // Start exactly "now": ask the core where its log ends, so a quiet start cannot lose events later.
            final h = await (await ref.read(apiClientProvider.future)).health();
            _set(state.copyWith(lastId: (h['last_event_id'] as num?)?.toInt() ?? 0));
          }
          final channel = ref.read(wsConnectorProvider)(settings.wsUri('/api/stream', {'after': '${state.lastId}'}));
          _channel = channel;
          await channel.ready;
          if (_disposed) {
            await channel.sink.close();
            return;
          }
          _attempt = 0;
          _set(state.copyWith(status: FeedStatus.live, clearError: true));
          await for (final msg in channel.stream) {
            _onMessage(msg);
          }
          throw const ApiUnreachable('The live connection closed.');
        } on ApiUnauthorized catch (e) {
          _set(state.copyWith(status: FeedStatus.offline, error: e.message));
          return; // a wrong token will not fix itself
        } catch (e) {
          if (_disposed) return;
          _set(state.copyWith(status: FeedStatus.reconnecting, error: '$e'));
        }
        final delays = ref.read(feedBackoffProvider);
        await Future<void>.delayed(delays[math.min(_attempt, delays.length - 1)]);
        _attempt++;
      }
    } finally {
      _running = false;
    }
  }

  void _onMessage(dynamic msg) {
    if (_disposed || msg is! String) return;
    final Object? j;
    try {
      j = jsonDecode(msg);
    } on FormatException {
      return; // a malformed frame must not kill the feed
    }
    if (j is! Map<String, dynamic>) return;
    final e = EventItem.fromJson(j);
    if (e.id <= state.lastId) return; // already shown (catch-up overlap)
    final next = [...state.events, e];
    _set(state.copyWith(events: next.length > maxEvents ? next.sublist(next.length - maxEvents) : next, lastId: e.id));
  }
}
