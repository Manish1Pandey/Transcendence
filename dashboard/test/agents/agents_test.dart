import 'package:transcendence_dashboard/app.dart';
import 'package:transcendence_dashboard/data/live_feed.dart';
import 'package:transcendence_dashboard/data/providers.dart';
import 'package:transcendence_dashboard/features/agents/agents_state.dart';
import 'package:transcendence_dashboard/features/day/day_state.dart';
import 'package:transcendence_dashboard/features/events/event_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_core.dart';
import '../support/fakes.dart';
import '../support/fonts.dart';
import '../support/nav.dart';

class _Mode extends ThemeModeNotifier {
  _Mode(this.m);
  final ThemeMode m;
  @override
  ThemeMode build() => m;
}

Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 6; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

Future<ProviderContainer> openAgents(WidgetTester t, FakeCore core, String day, {bool light = false, Size size = const Size(1500, 1000), MemMirror? mirror}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(ProviderScope(
    overrides: [
      themeModeProvider.overrideWith(() => _Mode(light ? ThemeMode.light : ThemeMode.dark)),
      todayProvider.overrideWithValue('2026-12-12'),
      ...feedOverrides(const FeedState(status: FeedStatus.live)),
      pollIntervalProvider.overrideWithValue(const Duration(hours: 1)),
      ...coreOverrides(core, mirror: mirror, now: () => DateTime(2026, 12, 12, 11, 30)),
    ],
    child: const TranscendenceApp(),
  ));
  await settle(t);
  final c = ProviderScope.containerOf(t.element(find.byType(TranscendenceApp)));
  c.read(selectedDayProvider.notifier).select(day);
  await goToSection(t, 'Agents');
  await settle(t);
  return c;
}

const _main = AgentKey(FakeCore.busyDay, 'sess-abcdef', 'agent');
const _sub = AgentKey(FakeCore.busyDay, 'sess-abcdef', 'subagent:a1b2c3d4e5');

void main() {
  setUpAll(loadAppFonts);

  testWidgets('shows each session with its main agent and subagents, and their state', (t) async {
    await openAgents(t, FakeCore(), FakeCore.busyDay);
    expect(find.text('payments-app'), findsOneWidget);
    expect(find.text('docs-site'), findsOneWidget);
    expect(find.text('Main agent'), findsNWidgets(2));
    expect(find.text('reviewer'), findsOneWidget);
    expect(find.text('tester'), findsOneWidget);
    expect(find.text('finished'), findsOneWidget);
    expect(find.text('running'), findsOneWidget);
    expect(find.text('no stop seen'), findsOneWidget);
    expect(find.textContaining('2 sessions · 3 subagents'), findsOneWidget);
  });

  testWidgets('guesses are marked as guesses, and a missing link is said to be missing', (t) async {
    await openAgents(t, FakeCore(), FakeCore.busyDay);
    expect(find.textContaining('(inferred from timing)'), findsOneWidget);
    expect(find.textContaining('? several calls fit'), findsOneWidget);
    expect(find.textContaining('was not captured'), findsOneWidget);
  });

  testWidgets('opening an agent lists only its own events', (t) async {
    final core = FakeCore();
    final c = await openAgents(t, core, FakeCore.busyDay);
    c.read(selectedAgentProvider.notifier).select(_sub);
    await settle(t);
    final q = core.requests.lastWhere((u) => u.path.endsWith('/events'));
    expect(q.queryParameters['session'], 'sess-abcdef');
    expect(q.queryParameters['actor'], 'subagent:a1b2c3d4e5');
    expect(find.byType(EventRow), findsWidgets);
    expect(find.textContaining('what it did'), findsOneWidget);
  });

  testWidgets('selecting the same agent closes it; a new day closes it', (t) async {
    final c = await openAgents(t, FakeCore(), FakeCore.busyDay);
    c.read(selectedAgentProvider.notifier).select(_main);
    await settle(t);
    expect(c.read(selectedAgentProvider), _main);
    c.read(selectedAgentProvider.notifier).select(_main);
    expect(c.read(selectedAgentProvider), isNull);
    c.read(selectedAgentProvider.notifier).select(_main);
    c.read(selectedDayProvider.notifier).select('2026-12-12');
    await settle(t);
    expect(c.read(selectedAgentProvider), isNull);
  });

  testWidgets('an agent with no events says so instead of an empty box', (t) async {
    final c = await openAgents(t, FakeCore(), FakeCore.busyDay);
    c.read(selectedAgentProvider.notifier).select(const AgentKey(FakeCore.busyDay, 'sess-abcdef', 'subagent:q9r8s7t6u5'));
    await settle(t);
    expect(find.text('No events'), findsOneWidget);
  });

  testWidgets('empty, removed and offline days are each said plainly', (t) async {
    final c = await openAgents(t, FakeCore(), '2026-12-03');
    expect(find.text('No agents recorded'), findsOneWidget);
    c.read(selectedDayProvider.notifier).select(FakeCore.removedDay);
    await settle(t);
    expect(find.text('This day was removed'), findsOneWidget);
  });

  testWidgets('core offline: a day opened before comes from the offline copy, labelled', (t) async {
    final mirror = MemMirror();
    await openAgents(t, FakeCore(), FakeCore.busyDay, mirror: mirror);
    await t.pumpWidget(const SizedBox());
    await openAgents(t, FakeCore(offline: true), FakeCore.busyDay, mirror: mirror);
    expect(find.textContaining('offline copy'), findsWidgets);
    expect(find.text('reviewer'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await openAgents(t, FakeCore(offline: true), '2026-12-11', mirror: MemMirror());
    expect(find.textContaining('not in the offline copy'), findsOneWidget);
  });

  for (final light in [false, true]) {
    final name = light ? 'light' : 'dark';
    testWidgets('golden: agents $name', (t) async {
      final c = await openAgents(t, FakeCore(), FakeCore.busyDay, light: light);
      c.read(selectedAgentProvider.notifier).select(_sub);
      await settle(t);
      await expectLater(find.byType(TranscendenceApp), matchesGoldenFile('goldens/agents_$name.png'));
    });
  }

  testWidgets('golden: agents narrow', (t) async {
    await openAgents(t, FakeCore(), FakeCore.busyDay, size: const Size(420, 900));
    await expectLater(find.byType(TranscendenceApp), matchesGoldenFile('goldens/agents_narrow.png'));
  });
}
