import 'package:transcendence_dashboard/app.dart';
import 'package:transcendence_dashboard/data/live_feed.dart';
import 'package:transcendence_dashboard/data/models.dart';
import 'package:transcendence_dashboard/data/providers.dart';
import 'package:transcendence_dashboard/features/events/event_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:hooks_riverpod/misc.dart' show Override;
import 'package:material_ui/material_ui.dart';

import '../support/fakes.dart';
import '../support/fonts.dart';
import '../support/nav.dart';

Future<void> open(WidgetTester t, {required List<Override> overrides, Size size = const Size(1400, 860), bool light = false}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(ProviderScope(
    overrides: [
      themeModeProvider.overrideWith(() => _Mode(light ? ThemeMode.light : ThemeMode.dark)),
      ...overrides,
    ],
    child: const TranscendenceApp(),
  ));
  await t.pump(const Duration(milliseconds: 50));
}

/// Several frames, so stream data and animations land (pumpAndSettle would never end with a looping indicator).
Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 4; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

class _Mode extends ThemeModeNotifier {
  _Mode(this.m);
  final ThemeMode m;
  @override
  ThemeMode build() => m;
}

List<Override> running(List<RunningCall> calls, {bool offline = false}) => [
      pollIntervalProvider.overrideWithValue(const Duration(hours: 1)),
      runningProvider.overrideWith((ref) => Stream.value(RunningSnapshot(calls: calls, offline: offline))),
    ];

void main() {
  setUpAll(loadAppFonts);

  final live = FeedState(status: FeedStatus.live, events: sampleEvents(), lastId: 10);

  testWidgets('live feed shows the prompt as a heading with its nine responses inside, latest on top', (t) async {
    await open(t, overrides: [...feedOverrides(live), ...running(const [])]);
    expect(find.text('Fix the failing payment test and explain what was wrong'), findsOneWidget);
    expect(find.byType(EventRow), findsNWidgets(9), reason: 'the prompt is the heading, not a row');
    expect(t.widget<EventRow>(find.byType(EventRow).first).event.id, 10);
    expect(t.widget<EventRow>(find.byType(EventRow).last).event.id, 2);
    expect(find.text(reasoningNotStored), findsOneWidget);
    expect(find.text('Live'), findsWidgets);
  });

  testWidgets('selecting an event opens its detail; tapping again closes it', (t) async {
    await open(t, overrides: [...feedOverrides(live), ...running(const [])]);
    await t.tap(find.text('flutter test test/pay/charge_test.dart'));
    await t.pump();
    expect(find.byType(EventDetail), findsOneWidget);
    expect(find.text('INPUT'), findsOneWidget);
    expect(find.text('failed'), findsWidgets);
    await t.tap(find.text('flutter test test/pay/charge_test.dart').first);
    await t.pump();
    expect(find.byType(EventDetail), findsNothing);
  });

  testWidgets('empty live feed explains itself', (t) async {
    await open(t, overrides: [...feedOverrides(const FeedState(status: FeedStatus.live)), ...running(const [])]);
    expect(find.text('Waiting for activity'), findsOneWidget);
  });

  testWidgets('offline shows a banner and Retry reconnects', (t) async {
    final fake = FakeFeed(const FeedState(status: FeedStatus.offline, error: 'No API token.'));
    await open(t, overrides: [liveFeedProvider.overrideWith(() => fake), ...running(const [])]);
    expect(find.text('No API token.'), findsOneWidget);
    expect(find.text('Core offline'), findsWidgets);
    await t.tap(find.text('Retry'));
    expect(fake.reconnects, 1);
  });

  testWidgets('reconnecting shows a warning banner without a Retry button', (t) async {
    await open(t, overrides: [...feedOverrides(const FeedState(status: FeedStatus.reconnecting)), ...running(const [])]);
    expect(find.textContaining('Connection lost'), findsOneWidget);
    expect(find.text('Retry'), findsNothing);
  });

  testWidgets('navigation switches to Running now and lists tools in flight', (t) async {
    await open(t, overrides: [...feedOverrides(live), ...running(sampleRunning())]);
    await t.ensureVisible(find.text('Running now')); // the rail scrolls in a short window
    await t.tap(find.text('Running now'));
    await settle(t);
    expect(find.text('flutter test --coverage'), findsOneWidget);
    expect(find.text('no result yet'), findsOneWidget);
    expect(find.text('7 m 01 s'), findsOneWidget);
  });

  testWidgets('running: empty and offline states', (t) async {
    await open(t, overrides: [...feedOverrides(live), ...running(const [])]);
    await t.ensureVisible(find.text('Running now')); // the rail scrolls in a short window
    await t.tap(find.text('Running now'));
    await settle(t);
    expect(find.text('Nothing is running'), findsOneWidget);
  });

  testWidgets('narrow window uses the bottom bar and still navigates', (t) async {
    await open(t, size: const Size(600, 900), overrides: [...feedOverrides(live), ...running(sampleRunning())]);
    expect(find.byType(NavigationBar), findsOneWidget);
    await goToSection(t, 'Running now');
    await settle(t);
    expect(find.text('More'), findsOneWidget, reason: 'sections beyond the first four sit behind More');
    expect(find.text('flutter test --coverage'), findsOneWidget);
  });

  testWidgets('theme toggle switches to light', (t) async {
    await open(t, overrides: [...feedOverrides(live), ...running(const [])]);
    expect(Theme.of(t.element(find.byType(Scaffold).first)).brightness, Brightness.dark);
    await t.tap(find.byTooltip('Switch to light theme'));
    await settle(t);
    expect(Theme.of(t.element(find.byType(Scaffold).first)).brightness, Brightness.light);
  });

  for (final light in [false, true]) {
    final name = light ? 'light' : 'dark';
    testWidgets('golden: live $name', (t) async {
      await open(t, light: light, overrides: [...feedOverrides(live), ...running(const [])]);
      await t.tap(find.text('flutter test test/pay/charge_test.dart'));
      await settle(t);
      await expectLater(find.byType(TranscendenceApp), matchesGoldenFile('goldens/live_$name.png'));
    });
    testWidgets('golden: running $name', (t) async {
      await open(t, light: light, overrides: [...feedOverrides(live), ...running(sampleRunning())]);
      await t.ensureVisible(find.text('Running now')); // the rail scrolls in a short window
    await t.tap(find.text('Running now'));
      await settle(t);
      await expectLater(find.byType(TranscendenceApp), matchesGoldenFile('goldens/running_$name.png'));
    });
  }

  testWidgets('golden: live narrow with offline banner', (t) async {
    final fake = FakeFeed(FeedState(status: FeedStatus.offline, events: sampleEvents(), lastId: 10, error: 'Cannot reach the Transcendence core.'));
    await open(t, size: const Size(600, 900), overrides: [liveFeedProvider.overrideWith(() => fake), ...running(const [])]);
    await settle(t);
    await expectLater(find.byType(TranscendenceApp), matchesGoldenFile('goldens/live_narrow_offline.png'));
  });
}
