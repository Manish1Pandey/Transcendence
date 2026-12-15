import 'package:transcendence_dashboard/app.dart';
import 'package:transcendence_dashboard/data/live_feed.dart';
import 'package:transcendence_dashboard/data/providers.dart';
import 'package:transcendence_dashboard/features/day/day_state.dart';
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

Future<ProviderContainer> openAgents(WidgetTester t, FakeCore core, {bool light = false, Size size = const Size(1500, 1000), MemMirror? mirror}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(const SizedBox()); // drop any earlier app so each open starts clean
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
  await goToSection(t, 'Agent profile');
  await settle(t);
  return c;
}




void main() {
  setUpAll(loadAppFonts);
  const tall = Size(1500, 2600);

  testWidgets('models and agents show requests, context size and what each one hit', (t) async {
    await openAgents(t, FakeCore(), size: tall);
    expect(find.byKey(const ValueKey('model-model-a')), findsOneWidget);
    expect(find.textContaining('40 requests · 120k in · 30k out · 4.0M cache'), findsOneWidget);
    expect(find.text('Explore'), findsOneWidget);
    expect(find.textContaining('model-a, model-b · 45 requests · context now 120k, largest 367k, average 200k tokens'), findsOneWidget);
    expect(find.text('2 compactions'), findsOneWidget);
    expect(find.text('3 retries'), findsOneWidget);
    expect(find.text('4 of 60 tool calls failed'), findsOneWidget);
    expect(find.text('no request with token counts, so no model or context size'), findsOneWidget);
    expect(find.text('skills: run ×2'), findsOneWidget);
    expect(find.text('Showing 3 of 3 agents'), findsNothing);
  });

  testWidgets('compactions show before and after, and say so when the size is unknown', (t) async {
    await openAgents(t, FakeCore(), size: tall);
    expect(find.text('239k → 19k tokens · 470 ms'), findsOneWidget);
    expect(find.text('? → ? tokens'), findsOneWidget);
    expect(find.text('Showing the latest 2 of 5'), findsOneWidget);
  });

  testWidgets('retries, model switches, skills and permission modes are listed', (t) async {
    await openAgents(t, FakeCore(), size: tall);
    expect(find.text('connection_retry · 7'), findsOneWidget);
    expect(find.text('attempt 2 of 10'), findsOneWidget);
    expect(find.text('(no message)'), findsOneWidget);
    expect(find.text('Showing the latest 2 of 7 retries'), findsOneWidget);
    expect(find.text('model switched'), findsOneWidget);
    expect(find.text('model-b → model-a · refusal · session'), findsOneWidget);
    expect(find.text('2 refusals with no fallback'), findsOneWidget);
    expect(find.byKey(const ValueKey('skill-run')), findsOneWidget);
    expect(find.text('2 uses · last 2026-12-12 10:00:00'), findsOneWidget);
    expect(find.text('1 use · last 2026-12-12 09:00:00'), findsOneWidget);
    expect(find.text('default · 30 events'), findsOneWidget);
    expect(find.text('bypassPermissions · 2 events'), findsOneWidget);
  });

  testWidgets('instruction and memory files say whether they exist; unknowns are stated', (t) async {
    await openAgents(t, FakeCore(), size: tall);
    expect(find.byKey(const ValueKey('instr-/home/u/.claude/CLAUDE.md')), findsOneWidget);
    expect(find.text('not present'), findsOneWidget);
    expect(find.byKey(const ValueKey('memory-/home/u/.claude/projects/-p/memory/note.md')), findsOneWidget);
    expect(find.textContaining('Not available: which instruction files an agent actually loaded'), findsOneWidget);
  });

  testWidgets('a quiet range says what is missing instead of showing zeros as facts', (t) async {
    await openAgents(t, FakeCore()..agentsMode = 'quiet', size: tall);
    expect(find.textContaining('no model is known'), findsOneWidget);
    expect(find.text('No agent activity in this range.'), findsOneWidget);
    expect(find.text('No compaction in this range.'), findsOneWidget);
    expect(find.text('No API retry and no model switch in this range.'), findsOneWidget);
    expect(find.text('No skill was loaded in this range.'), findsOneWidget);
    expect(find.textContaining('reported a permission mode'), findsOneWidget);
    expect(find.textContaining('No memory file matches /home/u/.claude/projects/-p/memory/*.md'), findsOneWidget);
  });

  testWidgets('offline with a copy is labelled; offline with none says so', (t) async {
    final mirror = MemMirror();
    final core = FakeCore();
    await openAgents(t, core, size: tall, mirror: mirror);
    core.offline = true;
    await openAgents(t, core, size: tall, mirror: mirror);
    expect(find.textContaining('offline copy'), findsOneWidget);
    expect(find.byKey(const ValueKey('model-model-a')), findsOneWidget);
    await openAgents(t, FakeCore(offline: true));
    expect(find.textContaining('not in the offline copy'), findsOneWidget);
  });

  testWidgets('goldens: dark, light, narrow', (t) async {
    await openAgents(t, FakeCore(), size: tall);
    await expectLater(find.byType(TranscendenceApp), matchesGoldenFile('goldens/agent_profile_dark.png'));
    await openAgents(t, FakeCore(), size: tall, light: true);
    await expectLater(find.byType(TranscendenceApp), matchesGoldenFile('goldens/agent_profile_light.png'));
    await openAgents(t, FakeCore(), size: const Size(480, 2400));
    await expectLater(find.byType(TranscendenceApp), matchesGoldenFile('goldens/agent_profile_narrow.png'));
  });
}
