import 'package:transcendence_dashboard/app.dart';
import 'package:transcendence_dashboard/data/live_feed.dart';
import 'package:transcendence_dashboard/data/providers.dart';
import 'package:transcendence_dashboard/features/day/calendar_heatmap.dart';
import 'package:transcendence_dashboard/features/day/day_state.dart';
import 'package:transcendence_dashboard/features/events/event_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:hooks_riverpod/misc.dart' show Override;
import 'package:material_ui/material_ui.dart';

import '../support/fake_core.dart';
import '../support/fakes.dart';
import '../support/fonts.dart';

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

Future<ProviderContainer> openDay(WidgetTester t, FakeCore core, {bool light = false, Size size = const Size(1500, 1000), MemMirror? mirror, List<Override> extra = const []}) async {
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
      ...extra,
    ],
    child: const TranscendenceApp(),
  ));
  await settle(t);
  await t.tap(find.text('Day').first);
  await settle(t);
  return ProviderScope.containerOf(t.element(find.byType(TranscendenceApp)));
}

void main() {
  setUpAll(loadAppFonts);

  test('heat levels are relative to the busiest day and zero stays zero', () {
    expect(heatLevel(0, 100), 0);
    expect(heatLevel(5, 100), 1);
    expect(heatLevel(30, 100), 2);
    expect(heatLevel(60, 100), 3);
    expect(heatLevel(100, 100), 4);
    expect(heatLevel(5, 0), 0);
  });

  testWidgets('opens on today with totals, hours, and the timeline', (t) async {
    final core = FakeCore();
    await openDay(t, core);
    expect(find.text('Saturday 12 Dec 2026'), findsOneWidget);
    expect(find.text('EVENTS'), findsOneWidget);
    expect(find.text('40'), findsWidgets);
    expect(find.text('ACTIVITY BY HOUR'), findsOneWidget);
    expect(find.text('40 of 40 events'), findsOneWidget);
  });

  testWidgets('the timeline is one closed heading per prompt, latest first, each saying what is inside', (t) async {
    await openDay(t, FakeCore());
    for (final q in ['question 0', 'question 10', 'question 20', 'question 30']) {
      expect(find.text(q), findsOneWidget);
    }
    expect(find.byType(EventRow), findsNothing, reason: 'nothing is expanded until you open a prompt');
    expect(find.text('9 responses'), findsNWidgets(4));
    expect(t.getTopLeft(find.text('question 30')).dy, lessThan(t.getTopLeft(find.text('question 20')).dy));
    expect(t.getTopLeft(find.text('question 10')).dy, lessThan(t.getTopLeft(find.text('question 0')).dy));
  });

  testWidgets('opening a prompt shows only its own responses, latest first; clicking one opens its detail; the heading closes it again', (t) async {
    await openDay(t, FakeCore());
    await t.tap(find.text('question 10'));
    await settle(t);
    expect(find.byType(EventRow), findsNWidgets(9));
    final ids = [for (final r in t.widgetList<EventRow>(find.byType(EventRow))) r.event.id];
    expect(ids, [for (var i = 19; i >= 11; i--) 5000 + i], reason: 'responses 11-19 belong to the prompt at 10, latest on top');
    await t.tap(find.text('command 19'));
    await settle(t);
    expect(find.byType(EventDetail), findsOneWidget);
    await t.tap(find.text('question 10'));
    await settle(t);
    expect(find.byType(EventRow), findsNothing);
  });

  testWidgets('with a filter on, the timeline is a flat list and says so', (t) async {
    await openDay(t, FakeCore());
    await t.tap(find.text('Subagents'));
    await settle(t);
    expect(find.textContaining('shown as a flat list'), findsOneWidget);
    expect(find.byType(EventRow), findsWidgets);
    await t.tap(find.text('Clear filters'));
    await settle(t);
    expect(find.textContaining('shown as a flat list'), findsNothing);
    expect(find.byType(EventRow), findsNothing);
  });

  testWidgets('a busy day loads from its end: the latest events come first, and older ones are added below', (t) async {
    await openDay(t, FakeCore());
    await t.tap(find.bySemanticsLabel(RegExp('^2026-12-11, 450 events')));
    await settle(t);
    final c = ProviderScope.containerOf(t.element(find.byType(TranscendenceApp)));
    final key = TimelineKey('2026-12-11', const DayFilter(), newestFirst: true);
    var tl = c.read(timelineProvider(key)).value!;
    expect(tl.items.length, 200);
    expect(tl.items.first.id, 1449, reason: 'the very latest event of the day is first');
    expect(tl.items.last.id, 1250);
    await c.read(timelineProvider(key).notifier).loadMore();
    tl = c.read(timelineProvider(key)).value!;
    expect(tl.items.length, 400);
    expect(tl.items[200].id, 1249, reason: 'the next page continues straight on, further back');
    expect(tl.items.map((e) => e.id).toSet().length, 400, reason: 'no repeats');
  });

  testWidgets('responses whose prompt is on an older page sit under an honest "further back" heading until it loads', (t) async {
    await openDay(t, FakeCore()..withSplitDay = true);
    final c = ProviderScope.containerOf(t.element(find.byType(TranscendenceApp)));
    c.read(selectedDayProvider.notifier).select(FakeCore.splitDay);
    await settle(t);
    await settle(t);
    final scroller = find.descendant(of: find.byType(ListView).last, matching: find.byType(Scrollable)).first;
    await t.scrollUntilVisible(find.textContaining('further back'), 400, scrollable: scroller);
    expect(find.textContaining('load more'), findsOneWidget);
    final key = TimelineKey(FakeCore.splitDay, const DayFilter(), newestFirst: true);
    await c.read(timelineProvider(key).notifier).loadMore();
    await settle(t);
    await t.scrollUntilVisible(find.text('question 0'), 400, scrollable: scroller);
    expect(find.textContaining('further back'), findsNothing, reason: 'once the older page is in, the prompt is found and the heading becomes its own');
  });

  testWidgets('role chip filters by actor prefix', (t) async {
    final core = FakeCore();
    await openDay(t, core);
    await t.tap(find.text('Subagents'));
    await settle(t);
    expect(core.requests.lastWhere((u) => u.path.endsWith('/events')).queryParameters['actor'], 'subagent');
    expect(find.byType(EventRow), findsWidgets, reason: 'a filtered timeline is flat');
    expect(find.text('Clear filters'), findsOneWidget);
  });

  testWidgets('a busy day pages: load more appends without repeats, then the button goes away', (t) async {
    final core = FakeCore();
    await openDay(t, core);
    await t.tap(find.bySemanticsLabel(RegExp('^2026-12-11, 450 events')));
    await settle(t);
    expect(find.text('200 of 450 events'), findsOneWidget);
    final c = ProviderScope.containerOf(t.element(find.byType(TranscendenceApp)));
    final key = TimelineKey('2026-12-11', const DayFilter(), newestFirst: true);
    await c.read(timelineProvider(key).notifier).loadMore();
    await c.read(timelineProvider(key).notifier).loadMore();
    await settle(t);
    final tl = c.read(timelineProvider(key)).value!;
    expect(tl.items.length, 450);
    expect({for (final e in tl.items) e.id}.length, 450);
    expect(tl.next, isNull);
  });

  testWidgets('tools and actors tabs show the day breakdown', (t) async {
    final core = FakeCore();
    await openDay(t, core);
    await t.tap(find.descendant(of: find.byType(SegmentedButton<DayTab>), matching: find.text('Tools')));
    await settle(t);
    expect(find.text('Bash'), findsOneWidget);
    expect(find.text('480 ms'), findsOneWidget);
    await t.tap(find.text('Actors'));
    await settle(t);
    expect(find.text('agent'), findsWidgets);
    expect(find.textContaining('sub a1b2c3'), findsOneWidget);
  });

  testWidgets('core offline with nothing cached: explicit message', (t) async {
    final core = FakeCore(offline: true);
    await openDay(t, core);
    expect(find.textContaining('Core offline, and this day is not in the offline copy'), findsOneWidget);
  });

  testWidgets('core goes offline after a day was opened: offline copy is shown and labelled', (t) async {
    final mirror = MemMirror();
    final core = FakeCore();
    final c = await openDay(t, core, mirror: mirror);
    expect(find.textContaining('offline copy'), findsNothing);
    core.offline = true;
    await t.tap(find.byTooltip('Refresh'));
    await settle(t);
    expect(find.textContaining('offline copy'), findsWidgets);
    expect(find.text('EVENTS'), findsOneWidget);
    expect(c.read(selectedDayProvider), '2026-12-12');
  });

  for (final light in [false, true]) {
    final name = light ? 'light' : 'dark';
    testWidgets('golden: day $name', (t) async {
      final core = FakeCore();
      final c = await openDay(t, core, light: light);
      c.read(selectedDayEventProvider.notifier).select(5003); // a failed Bash call
      await settle(t);
      await expectLater(find.byType(TranscendenceApp), matchesGoldenFile('goldens/day_$name.png'));
    });
  }

  testWidgets('golden: removed day', (t) async {
    final core = FakeCore();
    await openDay(t, core);
    await t.tap(find.bySemanticsLabel(RegExp('^2026-12-10, removed')));
    await settle(t);
    await expectLater(find.byType(TranscendenceApp), matchesGoldenFile('goldens/day_removed.png'));
  });

  testWidgets('golden: day narrow', (t) async {
    final core = FakeCore();
    await openDay(t, core, size: const Size(700, 1400));
    await expectLater(find.byType(TranscendenceApp), matchesGoldenFile('goldens/day_narrow.png'));
  });
}
