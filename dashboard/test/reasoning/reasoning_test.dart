import 'package:transcendence_dashboard/app.dart';
import 'package:transcendence_dashboard/core/format.dart';
import 'package:transcendence_dashboard/data/live_feed.dart';
import 'package:transcendence_dashboard/data/providers.dart';
import 'package:transcendence_dashboard/features/day/day_state.dart';
import 'package:transcendence_dashboard/features/events/event_view.dart';
import 'package:transcendence_dashboard/features/reasoning/reasoning_screen.dart';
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

Future<ProviderContainer> openReasoning(WidgetTester t, FakeCore core, String day, {bool light = false, Size size = const Size(1500, 1000), MemMirror? mirror}) async {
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
  await goToSection(t, 'Reasoning');
  await settle(t);
  return c;
}

Future<void> openBlock(WidgetTester t, ProviderContainer c, int id) async {
  c.read(selectedReasoningProvider.notifier).select(id);
  await settle(t);
}

Finder inDetail(String text) => find.descendant(of: find.byType(ReasoningDetail), matching: find.textContaining(text));

void main() {
  setUpAll(loadAppFonts);

  testWidgets('lists every reasoning block of the day and counts stored vs not stored', (t) async {
    final core = FakeCore();
    await openReasoning(t, core, FakeCore.reasoningDay);
    expect(find.text('Reasoning blocks'.toUpperCase()), findsOneWidget);
    expect(find.text('5'), findsWidgets); // 5 blocks
    expect(find.text('3'), findsWidgets); // 3 with text
    expect(find.text('2'), findsWidgets); // 2 without
    expect(find.byType(ReasoningRow), findsNWidgets(3), reason: 'text exists, so the blocks that carry it are listed first');
    expect(find.text('Text stored (3)'), findsOneWidget);
    expect(find.text('All (5)'), findsOneWidget);
    await t.tap(find.text('All (5)'));
    await settle(t);
    expect(find.byType(ReasoningRow), findsNWidgets(5), reason: 'only reasoning events, not the prompt');
    expect(find.textContaining('did not write any reasoning text'), findsNothing, reason: 'text exists, so no "nothing stored" banner');
    expect(core.requests.any((u) => u.queryParameters['kind'] == 'thinking'), isTrue);
  });

  testWidgets('the latest reasoning is on top, and a stored thought is readable right in its row', (t) async {
    final core = FakeCore();
    await openReasoning(t, core, FakeCore.reasoningDay);
    final ids = [for (final r in t.widgetList<ReasoningRow>(find.byType(ReasoningRow))) r.event.id];
    expect(ids, [for (final i in ids) i]..sort((a, b) => b.compareTo(a)), reason: 'latest first: $ids');
    expect(ids.first, greaterThan(ids.last));
    expect(core.requests.lastWhere((u) => u.path.endsWith('/events')).queryParameters['order'], 'desc');
    expect(core.requests.lastWhere((u) => u.path.endsWith('/events')).queryParameters['has_text'], '1');
    expect(find.textContaining('The amount arrives as a string'), findsOneWidget, reason: 'the thought itself, without clicking');
  });

  testWidgets('opening a long block fetches and shows the complete text and how long it took', (t) async {
    final core = FakeCore();
    final c = await openReasoning(t, core, FakeCore.reasoningDay);
    await openBlock(t, c, 7004);
    expect(core.requests.any((u) => u.path == '/api/event/7004'), isTrue);
    expect(inDetail('step 59 weighs'), findsOneWidget, reason: 'the part past 300 chars is shown');
    expect(find.text('took 18.3 s'), findsOneWidget);
    expect(find.text('text stored'), findsOneWidget);
    expect(find.textContaining('${fmtCount(FakeCore.longThought.length)} characters'), findsOneWidget);
  });

  testWidgets('a block without stored text says so and never invents a thought', (t) async {
    final core = FakeCore();
    final c = await openReasoning(t, core, FakeCore.reasoningDay);
    await t.tap(find.text('All (5)'));
    await settle(t);
    await openBlock(t, c, 7003);
    expect(find.text('text not stored'), findsOneWidget);
    expect(find.textContaining(reasoningNotStored), findsWidgets);
    expect(find.text('took 900 ms'), findsOneWidget);
    expect(find.text('text stored'), findsNothing);
  });

  testWidgets('selecting the same block again closes it; changing day closes it', (t) async {
    final core = FakeCore();
    final c = await openReasoning(t, core, FakeCore.reasoningDay);
    await openBlock(t, c, 7002);
    expect(c.read(selectedReasoningProvider), 7002);
    await openBlock(t, c, 7002);
    expect(c.read(selectedReasoningProvider), isNull);
    await openBlock(t, c, 7002);
    c.read(selectedDayProvider.notifier).select(FakeCore.unstoredDay);
    await settle(t);
    expect(c.read(selectedReasoningProvider), isNull);
  });

  testWidgets('when the agent never stored reasoning, the day says why and shows only counts', (t) async {
    final core = FakeCore();
    await openReasoning(t, core, FakeCore.unstoredDay);
    expect(find.textContaining('did not write any reasoning text'), findsOneWidget);
    expect(find.byType(ReasoningRow), findsNWidgets(2), reason: 'nothing has text, so everything is listed');
    expect(find.textContaining(reasoningNotStored), findsWidgets);
  });

  testWidgets('a day with no data and a removed day are not shown as "no reasoning"', (t) async {
    final core = FakeCore();
    await openReasoning(t, core, '2026-12-03');
    expect(find.text('No data captured'), findsOneWidget);
    final c2 = ProviderScope.containerOf(t.element(find.byType(TranscendenceApp)));
    c2.read(selectedDayProvider.notifier).select(FakeCore.removedDay);
    await settle(t);
    expect(find.text('This day was removed'), findsOneWidget);
  });

  testWidgets('if the full text cannot be loaded, the preview stays and the failure is said', (t) async {
    final core = FakeCore()..failEventDetail = true;
    final c = await openReasoning(t, core, FakeCore.reasoningDay);
    await openBlock(t, c, 7004);
    expect(find.textContaining('could not be loaded'), findsOneWidget);
    expect(inDetail('step 0 weighs'), findsOneWidget, reason: 'the first 300 characters still show');
    expect(inDetail('step 59 weighs'), findsNothing);
  });

  testWidgets('core offline: a day opened before is read from the offline copy, labelled', (t) async {
    final mirror = MemMirror();
    final online = FakeCore();
    await openReasoning(t, online, FakeCore.reasoningDay, mirror: mirror);
    expect(find.text('5'), findsWidgets);
    await t.pumpWidget(const SizedBox());
    final offline = FakeCore(offline: true);
    await openReasoning(t, offline, FakeCore.reasoningDay, mirror: mirror);
    expect(find.textContaining('offline copy'), findsWidgets);
    expect(find.byType(ReasoningRow), findsNWidgets(3), reason: 'the offline copy keeps the same view: the blocks with text');
  });

  for (final light in [false, true]) {
    final name = light ? 'light' : 'dark';
    testWidgets('golden: reasoning $name', (t) async {
      final core = FakeCore();
      final c = await openReasoning(t, core, FakeCore.reasoningDay, light: light);
      await openBlock(t, c, 7004);
      await expectLater(find.byType(TranscendenceApp), matchesGoldenFile('goldens/reasoning_$name.png'));
    });
  }

  testWidgets('golden: reasoning not stored', (t) async {
    final core = FakeCore();
    await openReasoning(t, core, FakeCore.unstoredDay);
    await expectLater(find.byType(TranscendenceApp), matchesGoldenFile('goldens/reasoning_unstored.png'));
  });

  testWidgets('golden: reasoning narrow', (t) async {
    final core = FakeCore();
    final c = await openReasoning(t, core, FakeCore.reasoningDay, size: const Size(420, 900));
    await openBlock(t, c, 7002);
    await expectLater(find.byType(TranscendenceApp), matchesGoldenFile('goldens/reasoning_narrow.png'));
  });
}
