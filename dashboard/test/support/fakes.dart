import 'package:transcendence_dashboard/data/live_feed.dart';
import 'package:transcendence_dashboard/data/models.dart';
import 'package:hooks_riverpod/misc.dart' show Override;

/// A feed that holds a fixed state and never opens a socket.
class FakeFeed extends LiveFeedNotifier {
  FakeFeed(this.initial);
  final FeedState initial;
  int reconnects = 0;

  @override
  FeedState build() => initial;

  @override
  void reconnect() => reconnects++;
}

int _base = DateTime(2026, 12, 12, 10, 4, 12).millisecondsSinceEpoch;

EventItem event(int id, {String actor = 'agent', String kind = 'tool_call', String name = '', String input = '', String output = '', bool? ok, int? ms, bool done = true, bool abandoned = false, int tin = 0, int tout = 0, String model = '', String session = 'sess-1234567'}) => EventItem(
      id: id, uid: 'u$id', tsMs: _base + id * 2300, session: session, actor: actor, kind: kind, name: name, project: 'demo', input: input, output: output,
      ok: ok, ms: ms, tokensIn: tin, tokensOut: tout, tokensCache: 0, model: model, source: 'hook', done: done, abandoned: abandoned,
    );

List<EventItem> sampleEvents() => [
      event(1, actor: 'user', kind: 'prompt', input: 'Fix the failing payment test and explain what was wrong'),
      event(2, kind: 'thinking'),
      event(3, name: 'Grep', input: 'pattern: validateCharge  path: src/pay', ok: true, ms: 41),
      event(4, name: 'Read', input: 'src/pay/charge.dart', ok: true, ms: 12),
      event(5, name: 'Bash', input: 'flutter test test/pay/charge_test.dart', ok: false, ms: 3820),
      event(6, actor: 'subagent:a1b2c3d4', kind: 'agent_start', name: 'reviewer', input: 'Review the diff for the charge fix'),
      event(7, actor: 'subagent:a1b2c3d4', name: 'Edit', input: 'src/pay/charge.dart', ok: true, ms: 9),
      event(8, name: 'Bash', input: 'rm -rf build', done: false, abandoned: true),
      event(9, name: 'Bash', input: 'flutter test', ok: null, done: false),
      event(10, kind: 'assistant_text', output: 'The test failed because the amount was parsed as an int; fixed in charge.dart.', tin: 1200, tout: 85, model: 'model-x'),
    ];

List<Override> feedOverrides(FeedState s) => [liveFeedProvider.overrideWith(() => FakeFeed(s))];

List<RunningCall> sampleRunning() => const [
      RunningCall(session: 's', actor: 'agent', name: 'Bash', project: 'demo', input: 'flutter test --coverage', elapsedMs: 18400, stale: false),
      RunningCall(session: 's', actor: 'subagent:a1b2c3', name: 'Grep', project: 'demo', input: 'pattern: TODO path: .', elapsedMs: 421000, stale: true),
    ];
