import 'package:transcendence_dashboard/app.dart';
import 'package:transcendence_dashboard/data/live_feed.dart';
import 'package:transcendence_dashboard/data/providers.dart';
import 'package:transcendence_dashboard/features/day/day_state.dart';
import 'package:transcendence_dashboard/features/requests/requests_screen.dart';
import 'package:transcendence_dashboard/features/requests/requests_state.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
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

Future<ProviderContainer> openRequests(WidgetTester t, FakeCore core, String day, {bool light = false, Size size = const Size(1500, 1000), MemMirror? mirror}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(ProviderScope(
    overrides: [
      themeModeProvider.overrideWith(() => _Mode(light ? ThemeMode.light : ThemeMode.dark)),
      todayProvider.overrideWithValue('2026-12-12'),
      replayStepProvider.overrideWithValue(const Duration(milliseconds: 50)),
      ...feedOverrides(const FeedState(status: FeedStatus.live)),
      pollIntervalProvider.overrideWithValue(const Duration(hours: 1)),
      ...coreOverrides(core, mirror: mirror, now: () => DateTime(2026, 12, 12, 11, 30)),
    ],
    child: const TranscendenceApp(),
  ));
  await settle(t);
  final c = ProviderScope.containerOf(t.element(find.byType(TranscendenceApp)));
  c.read(selectedDayProvider.notifier).select(day);
  await t.tap(find.text('Requests').first);
  await settle(t);
  return c;
}

const _first = 8000;
const _second = 8008;

Future<void> open(WidgetTester t, ProviderContainer c, int id) async {
  c.read(selectedRequestProvider.notifier).select(id);
  await settle(t);
}

void main() {
  setUpAll(loadAppFonts);

  testWidgets('lists the day\'s requests with what each did', (t) async {
    await openRequests(t, FakeCore(), FakeCore.requestsDay);
    expect(find.text('2 requests'), findsOneWidget);
    expect(find.textContaining('Now run the whole suite'), findsOneWidget);
    expect(find.textContaining('requirement 0 must hold'), findsOneWidget);
    expect(find.text('running'), findsOneWidget, reason: 'the second request has a call that never finished');
    expect(find.text('1 errors'), findsOneWidget);
  });

  testWidgets('the latest request is on top of the list', (t) async {
    await openRequests(t, FakeCore(), FakeCore.requestsDay);
    expect(t.getTopLeft(find.textContaining('Now run the whole suite')).dy, lessThan(t.getTopLeft(find.textContaining('requirement 0 must hold')).dy));
  });

  testWidgets('a request shows its complete input and output, not the 300-character preview', (t) async {
    final core = FakeCore();
    final c = await openRequests(t, core, FakeCore.requestsDay);
    await open(t, c, _first);
    expect(core.requests.any((u) => u.path == '/api/request/$_first'), isTrue);
    expect(core.requests.any((u) => u.path == '/api/event/$_first'), isTrue, reason: 'long input is fetched whole');
    expect(find.textContaining('requirement 44 must hold'), findsOneWidget);
    expect(find.textContaining('finding 39 is explained here'), findsOneWidget);
    expect(find.text('INPUT'), findsOneWidget);
    expect(find.text('OUTPUT'), findsOneWidget);
  });

  testWidgets('replay: stepping shows that step and what had happened by then', (t) async {
    final c = await openRequests(t, FakeCore(), FakeCore.requestsDay);
    await open(t, c, _first);
    expect(find.text('step 8 of 8'), findsOneWidget, reason: 'untouched replay shows the finished request');
    expect(find.textContaining('so far: +20.0 s · 4 tool calls · 1 errors · 1.6k tokens'), findsOneWidget);
    await t.tap(find.byTooltip('First step'));
    await settle(t);
    expect(find.text('step 1 of 8'), findsOneWidget);
    expect(find.textContaining('so far: +0 ms · 0 tool calls · 0 errors · 0 tokens'), findsOneWidget);
    await t.tap(find.byTooltip('Next step'));
    await t.tap(find.byTooltip('Next step'));
    await t.tap(find.byTooltip('Next step'));
    await settle(t);
    expect(find.text('step 4 of 8'), findsOneWidget);
    expect(find.textContaining('so far: +6.0 s · 2 tool calls · 1 errors'), findsOneWidget, reason: 'Grep ok, Bash failed');
    await t.tap(find.byTooltip('Previous step'));
    await settle(t);
    expect(find.text('step 3 of 8'), findsOneWidget);
    await t.tap(find.byTooltip('Last step'));
    await settle(t);
    expect(find.text('step 8 of 8'), findsOneWidget);
    expect(find.byTooltip('Next step').evaluate().isNotEmpty, isTrue);
  });

  testWidgets('play runs through the steps by itself and stops at the end; pause keeps the place', (t) async {
    final c = await openRequests(t, FakeCore(), FakeCore.requestsDay);
    await open(t, c, _first);
    await t.tap(find.byTooltip('Play'));
    await t.pump(const Duration(milliseconds: 120));
    expect(c.read(replayProvider(_first)).playing, isTrue);
    await t.tap(find.byTooltip('Pause'));
    await settle(t);
    final paused = c.read(replayProvider(_first)).cursor;
    expect(c.read(replayProvider(_first)).playing, isFalse);
    expect(paused, isNotNull);
    await t.pump(const Duration(milliseconds: 400));
    expect(c.read(replayProvider(_first)).cursor, paused, reason: 'paused means it stays put');
    await t.tap(find.byTooltip('Play'));
    await t.pump(const Duration(milliseconds: 1000));
    await settle(t);
    expect(c.read(replayProvider(_first)).playing, isFalse, reason: 'it stops by itself at the last step');
    expect(find.text('step 8 of 8'), findsOneWidget);
  });

  testWidgets('subagent steps are part of the replay and marked as the subagent\'s', (t) async {
    final c = await openRequests(t, FakeCore(), FakeCore.requestsDay);
    await open(t, c, _first);
    await t.tap(find.byTooltip('First step'));
    await settle(t);
    for (var i = 0; i < 5; i++) {
      await t.tap(find.byTooltip('Next step'));
      await settle(t);
    }
    expect(find.text('step 6 of 8'), findsOneWidget);
    expect(find.text('sub a1b2c3'), findsOneWidget, reason: 'the open step says who did it');
  });

  testWidgets('a request still running says it has no reply yet', (t) async {
    final c = await openRequests(t, FakeCore(), FakeCore.requestsDay);
    await open(t, c, _second);
    expect(find.text('Still running: no reply yet.'), findsOneWidget);
    expect(find.text('step 2 of 2'), findsOneWidget);
  });

  testWidgets('selecting the same request closes it; a new day closes it', (t) async {
    final c = await openRequests(t, FakeCore(), FakeCore.requestsDay);
    await open(t, c, _first);
    expect(c.read(selectedRequestProvider), _first);
    await open(t, c, _first);
    expect(c.read(selectedRequestProvider), isNull);
    await open(t, c, _first);
    c.read(selectedDayProvider.notifier).select('2026-12-12');
    await settle(t);
    expect(c.read(selectedRequestProvider), isNull);
  });

  testWidgets('empty, removed and offline days are each said plainly', (t) async {
    final c = await openRequests(t, FakeCore(), '2026-12-03');
    expect(find.text('No requests'), findsOneWidget);
    c.read(selectedDayProvider.notifier).select(FakeCore.removedDay);
    await settle(t);
    expect(find.text('This day was removed'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await openRequests(t, FakeCore(offline: true), FakeCore.requestsDay, mirror: MemMirror());
    expect(find.textContaining('not in the offline copy'), findsOneWidget);
  });

  testWidgets('core offline: a request opened before is replayable from the offline copy', (t) async {
    final mirror = MemMirror();
    final c1 = await openRequests(t, FakeCore(), FakeCore.requestsDay, mirror: mirror);
    await open(t, c1, _first);
    await t.pumpWidget(const SizedBox());
    final c2 = await openRequests(t, FakeCore(offline: true), FakeCore.requestsDay, mirror: mirror);
    expect(find.textContaining('offline copy'), findsWidgets);
    await open(t, c2, _first);
    expect(find.textContaining('Offline copy: this request'), findsOneWidget);
    expect(find.text('step 8 of 8'), findsOneWidget);
  });

  testWidgets('narrow: the list first, a request replaces it, Back returns', (t) async {
    final c = await openRequests(t, FakeCore(), FakeCore.requestsDay, size: const Size(420, 900));
    expect(find.byType(RequestDetailView), findsNothing);
    await open(t, c, _first);
    expect(find.byType(RequestDetailView), findsOneWidget);
    await t.tap(find.byTooltip('Back to requests'));
    await settle(t);
    expect(find.byType(RequestDetailView), findsNothing);
    expect(find.text('2 requests'), findsOneWidget);
  });

  for (final light in [false, true]) {
    final name = light ? 'light' : 'dark';
    testWidgets('golden: requests $name', (t) async {
      final c = await openRequests(t, FakeCore(), FakeCore.requestsDay, light: light);
      await open(t, c, _first);
      c.read(replayProvider(_first).notifier).seek(3);
      await settle(t);
      await expectLater(find.byType(TranscendenceApp), matchesGoldenFile('goldens/requests_$name.png'));
    });
  }

  testWidgets('golden: requests narrow detail', (t) async {
    final c = await openRequests(t, FakeCore(), FakeCore.requestsDay, size: const Size(420, 900));
    await open(t, c, _first);
    c.read(replayProvider(_first).notifier).seek(5);
    await settle(t);
    await expectLater(find.byType(TranscendenceApp), matchesGoldenFile('goldens/requests_narrow.png'));
  });
}
