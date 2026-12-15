import 'package:flutter_test/flutter_test.dart';
import 'package:transcendence_dashboard/data/live_feed.dart';
import 'package:transcendence_dashboard/features/events/event_view.dart';
import 'package:transcendence_dashboard/features/live/live_groups.dart';

import '../shell/shell_test.dart' show open, settle, running;
import '../support/fakes.dart';
import '../support/fonts.dart';

void main() {
  setUpAll(loadAppFonts);

  group('groupByPrompt', () {
    test('every response belongs to the prompt it followed, and groups come newest first', () {
      final g = groupByPrompt([
        event(1, actor: 'user', kind: 'prompt', input: 'first'),
        event(2, name: 'Read', ok: true),
        event(3, name: 'Edit', ok: true),
        event(4, actor: 'user', kind: 'prompt', input: 'second'),
        event(5, name: 'Bash', ok: false),
        event(6, kind: 'assistant_text', output: 'done'),
      ]);
      expect(g.map((x) => x.prompt?.input), ['second', 'first']);
      expect(g[0].events.map((e) => e.id), [5, 6]);
      expect(g[1].events.map((e) => e.id), [2, 3]);
      expect((g[0].actions, g[0].errors, g[1].actions, g[1].errors), (1, 1, 2, 0));
    });

    test('subagent work stays with the prompt that started it', () {
      final g = groupByPrompt([
        event(1, actor: 'user', kind: 'prompt', input: 'review'),
        event(2, actor: 'subagent:ab12', kind: 'agent_start', name: 'reviewer'),
        event(3, actor: 'subagent:ab12', name: 'Read', ok: true),
      ]);
      expect(g, hasLength(1));
      expect(g.single.events.map((e) => e.id), [2, 3]);
    });

    test('two sessions interleaved do not mix: each keeps its own prompt', () {
      final g = groupByPrompt([
        event(1, actor: 'user', kind: 'prompt', input: 'in A', session: 'A'),
        event(2, actor: 'user', kind: 'prompt', input: 'in B', session: 'B'),
        event(3, name: 'Read', session: 'A', ok: true),
        event(4, name: 'Edit', session: 'B', ok: true),
        event(5, name: 'Bash', session: 'A', ok: true),
      ]);
      final a = g.firstWhere((x) => x.prompt!.input == 'in A');
      final b = g.firstWhere((x) => x.prompt!.input == 'in B');
      expect(a.events.map((e) => e.id), [3, 5]);
      expect(b.events.map((e) => e.id), [4]);
    });

    test('responses whose prompt was sent before the feed opened get an honest "earlier" group', () {
      final g = groupByPrompt([
        event(1, name: 'Read', ok: true),
        event(2, name: 'Edit', ok: true),
        event(3, actor: 'user', kind: 'prompt', input: 'later'),
      ]);
      final early = g.firstWhere((x) => !x.promptSeen);
      expect(early.key, startsWith('earlier:'));
      expect(early.events.map((e) => e.id), [1, 2]);
      expect(g.first.prompt!.input, 'later');
    });

    test('a prompt that just arrived is the top group with no responses yet', () {
      final g = groupByPrompt([event(1, actor: 'user', kind: 'prompt', input: 'old'), event(2, name: 'Read'), event(3, actor: 'user', kind: 'prompt', input: 'Third')]);
      expect(g.first.prompt!.input, 'Third');
      expect(g.first.events, isEmpty);
    });

    test('a prompt with nothing yet is a group with no responses, and running is reported', () {
      final g = groupByPrompt([event(1, actor: 'user', kind: 'prompt', input: 'x'), event(2, name: 'Bash', done: false)]);
      expect(g.single.running, isTrue);
      expect(groupByPrompt([event(1, actor: 'user', kind: 'prompt', input: 'x')]).single.events, isEmpty);
      expect(groupByPrompt(const []), isEmpty);
    });
  });

  group('Live screen', () {
    FeedState two() => FeedState(status: FeedStatus.live, lastId: 9, events: [
          event(1, actor: 'user', kind: 'prompt', input: 'Older question'),
          event(2, name: 'Read', input: 'old/file.dart', ok: true),
          event(3, kind: 'assistant_text', output: 'old answer'),
          event(4, actor: 'user', kind: 'prompt', input: 'Are you totally satisfied with this?'),
          event(5, name: 'Bash', input: 'git status', ok: true),
          event(6, name: 'Edit', input: 'lib/a.dart', ok: false),
          event(7, kind: 'assistant_text', output: 'new answer'),
        ]);

    testWidgets('the newest prompt is open, the older one is closed, and nothing from it is shown until opened', (t) async {
      await open(t, overrides: [...feedOverrides(two()), ...running(const [])]);
      expect(find.text('Are you totally satisfied with this?'), findsOneWidget);
      expect(find.text('Older question'), findsOneWidget);
      expect(find.byType(EventRow), findsNWidgets(3), reason: 'only the newest prompt shows its responses');
      expect(find.text('git status'), findsOneWidget);
      expect(find.text('old/file.dart'), findsNothing);
      // The newest prompt sits above the older one.
      expect(t.getTopLeft(find.text('Are you totally satisfied with this?')).dy, lessThan(t.getTopLeft(find.text('Older question')).dy));
    });

    testWidgets('clicking a heading opens and closes it; clicking a response opens only that response\'s detail', (t) async {
      await open(t, overrides: [...feedOverrides(two()), ...running(const [])]);
      await t.tap(find.text('Older question'));
      await settle(t);
      expect(find.text('old/file.dart'), findsOneWidget);
      expect(find.byType(EventRow), findsNWidgets(5));
      await t.tap(find.text('Are you totally satisfied with this?'));
      await settle(t);
      expect(find.text('git status'), findsNothing, reason: 'the newest one can be closed by hand and stays closed');
      expect(find.byType(EventRow), findsNWidgets(2));
      await t.tap(find.text('old/file.dart'));
      await settle(t);
      expect(find.byType(EventDetail), findsOneWidget);
      expect(find.text('INPUT'), findsOneWidget);
    });

    testWidgets('inside a prompt the latest response is on top', (t) async {
      await open(t, overrides: [...feedOverrides(two()), ...running(const [])]);
      final ids = [for (final r in t.widgetList<EventRow>(find.byType(EventRow))) r.event.id];
      expect(ids, [7, 6, 5]);
    });

    testWidgets('the heading says how many responses, actions and failures are inside', (t) async {
      await open(t, overrides: [...feedOverrides(two()), ...running(const [])]);
      expect(find.text('3 responses'), findsOneWidget);
      expect(find.text('2 actions'), findsOneWidget);
      expect(find.text('1 failed'), findsOneWidget);
      expect(find.text('2 responses'), findsOneWidget);
    });
  });
}
