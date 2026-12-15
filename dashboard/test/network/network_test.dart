import 'package:transcendence_dashboard/app.dart';
import 'package:transcendence_dashboard/data/live_feed.dart';
import 'package:transcendence_dashboard/data/providers.dart';
import 'package:transcendence_dashboard/features/day/day_state.dart';
import 'package:transcendence_dashboard/features/network/network_state.dart';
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

Future<ProviderContainer> openNetwork(WidgetTester t, FakeCore core, String day, {bool light = false, Size size = const Size(1500, 1000)}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(ProviderScope(
    overrides: [
      themeModeProvider.overrideWith(() => _Mode(light ? ThemeMode.light : ThemeMode.dark)),
      todayProvider.overrideWithValue('2026-12-12'),
      ...feedOverrides(const FeedState(status: FeedStatus.live)),
      pollIntervalProvider.overrideWithValue(const Duration(hours: 1)),
      ...coreOverrides(core, now: () => DateTime(2026, 12, 12, 11, 30)),
    ],
    child: const TranscendenceApp(),
  ));
  await settle(t);
  final c = ProviderScope.containerOf(t.element(find.byType(TranscendenceApp)));
  c.read(selectedDayProvider.notifier).select(day);
  await goToSection(t, 'Network');
  await settle(t);
  return c;
}

void main() {
  setUpAll(loadAppFonts);

  testWidgets('lists every call latest first, with its kind, status and size', (t) async {
    await openNetwork(t, FakeCore(), FakeCore.requestsDay);
    expect(find.text('4 of 4 calls'), findsOneWidget);
    expect(find.text('/api/health'), findsOneWidget);
    expect(find.text('404'), findsOneWidget);
    expect(find.text('SEND'), findsOneWidget);
    expect(find.text('UserPromptSubmit'), findsOneWidget);
    expect(t.getTopLeft(find.text('SEND')).dy, lessThan(t.getTopLeft(find.text('UserPromptSubmit')).dy), reason: 'the newest call is on top');
  });

  testWidgets('a call opens with its headers and bodies, nothing masked', (t) async {
    final core = FakeCore();
    final c = await openNetwork(t, core, FakeCore.requestsDay);
    c.read(selectedNetCallProvider.notifier).select(2);
    await settle(t);
    expect(core.requests.any((u) => u.path == '/api/network/2'), isTrue);
    expect(find.textContaining('"authorization": "Bearer abc123"'), findsOneWidget);
    expect(find.textContaining('"last_event_id": 12'), findsOneWidget, reason: 'the JSON body is shown pretty-printed');
    expect(find.textContaining('exactly as it was sent'), findsOneWidget);
  });

  testWidgets('filters by kind and to failed calls', (t) async {
    final core = FakeCore();
    final c = await openNetwork(t, core, FakeCore.requestsDay);
    await t.tap(find.widgetWithText(ChoiceChip, 'WebSocket'));
    await settle(t);
    expect(find.text('1 of 4 calls'), findsOneWidget);
    expect(find.text('/api/health'), findsNothing);
    c.read(netFilterProvider.notifier).kind(null);
    await t.tap(find.text('Failed only'));
    await settle(t);
    expect(find.text('1 of 4 calls'), findsOneWidget);
    expect(find.textContaining('/api/nothing'), findsOneWidget);
    expect(core.requests.any((u) => u.queryParameters['failed'] == '1'), isTrue);
  });

  testWidgets('searching asks the core', (t) async {
    final core = FakeCore();
    await openNetwork(t, core, FakeCore.requestsDay);
    await t.enterText(find.byType(TextField), 'health');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await settle(t);
    expect(find.text('1 of 4 calls'), findsOneWidget);
    expect(core.requests.any((u) => u.queryParameters['q'] == 'health'), isTrue);
  });

  testWidgets('a day with no calls says so', (t) async {
    await openNetwork(t, FakeCore(), '2026-12-03');
    expect(find.text('No calls recorded'), findsOneWidget);
  });

  testWidgets('narrow screens show the list, then the detail with a back button', (t) async {
    final c = await openNetwork(t, FakeCore(), FakeCore.requestsDay, size: const Size(500, 900));
    expect(find.text('/api/health'), findsOneWidget);
    c.read(selectedNetCallProvider.notifier).select(2);
    await settle(t);
    expect(find.text('Back to calls'), findsOneWidget);
  });

  for (final (name, light, size) in [('dark', false, const Size(1500, 1000)), ('light', true, const Size(1500, 1000)), ('narrow', false, const Size(500, 900))]) {
    testWidgets('golden $name', (t) async {
      final c = await openNetwork(t, FakeCore(), FakeCore.requestsDay, light: light, size: size);
      if (size.width > 1000) {
        c.read(selectedNetCallProvider.notifier).select(2);
        await settle(t);
      }
      await expectLater(find.byType(TranscendenceApp), matchesGoldenFile('goldens/network_$name.png'));
    });
  }
}
