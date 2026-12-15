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
    expect(find.byType(EventRow), findsWidgets);
    expect(find.text('40 of 40 events'), findsOneWidget);
  });

  testWidgets('prev/next day moves the date; next is disabled on today', (t) async {
    final core = FakeCore();
    final c = await openDay(t, core);
    final next = t.widget<IconButton>(find.widgetWithIcon(IconButton, Icons.chevron_right).last);
    expect(next.onPressed, isNull);
    await t.tap(find.byTooltip('Previous day'));
    await settle(t);
    expect(c.read(selectedDayProvider), '2026-12-11');
    expect(find.text('Friday 11 Dec 2026'), findsOneWidget);
    await t.tap(find.byTooltip('Next day'));
    await settle(t);
    expect(c.read(selectedDayProvider), '2026-12-12');
  });

  testWidgets('picking a calendar day opens it', (t) async {
    final core = FakeCore();
    final c = await openDay(t, core);
    await t.tap(find.bySemanticsLabel(RegExp('^2026-12-11, 450 events')));
    await settle(t);
    expect(c.read(selectedDayProvider), '2026-12-11');
    expect(core.requests.any((u) => u.path == '/api/day/2026-12-11'), isTrue);
  });

  testWidgets('removed day is said to be removed, not empty', (t) async {
    final core = FakeCore();
    await openDay(t, core);
    await t.tap(find.bySemanticsLabel(RegExp('^2026-12-10, removed by the retention policy')));
    await settle(t);
    expect(find.text('This day was removed'), findsOneWidget);
    expect(find.text('No data captured'), findsNothing);
  });

  testWidgets('a day with nothing recorded says no data captured, not quiet', (t) async {
    final core = FakeCore();
    await openDay(t, core);
    await t.tap(find.bySemanticsLabel(RegExp('^2026-12-09, no data captured')));
    await settle(t);
    expect(find.text('No data captured'), findsOneWidget);
    expect(find.textContaining('cannot tell which'), findsOneWidget);
  });

  testWidgets('hour click filters the timeline by that local hour; clearing restores', (t) async {
    final core = FakeCore();
    await openDay(t, core);
    await t.tap(find.bySemanticsLabel(RegExp('^09:00, ')));
    await settle(t);
    final q = core.requests.lastWhere((u) => u.path.endsWith('/events')).queryParameters;
    expect(q['from_ms'], '${DateTime(2026, 12, 12, 9).millisecondsSinceEpoch}');
    expect(q['to_ms'], '${DateTime(2026, 12, 12, 10).millisecondsSinceEpoch}');
    expect(find.textContaining('Showing 09:00'), findsOneWidget);
    await t.tap(find.textContaining('Showing 09:00'));
    await settle(t);
    expect(find.textContaining('Showing 09:00'), findsNothing);
  });

  testWidgets('role chip filters by actor prefix', (t) async {
    final core = FakeCore();
    await openDay(t, core);
    await t.tap(find.text('Subagents'));
    await settle(t);
    expect(core.requests.lastWhere((u) => u.path.endsWith('/events')).queryParameters['actor'], 'subagent');
    expect(find.byType(EventRow), findsWidgets);
    expect(find.text('Clear filters'), findsOneWidget);
  });

  testWidgets('a busy day pages: load more appends without repeats, then the button goes away', (t) async {
    final core = FakeCore();
    await openDay(t, core);
    await t.tap(find.bySemanticsLabel(RegExp('^2026-12-11, 450 events')));
    await settle(t);
    expect(find.text('200 of 450 events'), findsOneWidget);
    final c = ProviderScope.containerOf(t.element(find.byType(TranscendenceApp)));
    final key = TimelineKey('2026-12-11', const DayFilter());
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
