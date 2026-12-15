import 'package:transcendence_dashboard/app.dart';
import 'package:transcendence_dashboard/data/live_feed.dart';
import 'package:transcendence_dashboard/data/providers.dart';
import 'package:transcendence_dashboard/features/day/day_state.dart';
import 'package:transcendence_dashboard/features/requests/requests_state.dart';
import 'package:transcendence_dashboard/shell/sections.dart';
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

Future<ProviderContainer> openTools(WidgetTester t, FakeCore core, {bool light = false, Size size = const Size(1500, 1000), MemMirror? mirror}) async {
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
  await goToSection(t, 'Tools');
  await settle(t);
  return c;
}



void main() {
  setUpAll(loadAppFonts);

  testWidgets('lists each tool with calls, failures and timing; built-in and server tools are told apart', (t) async {
    final core = FakeCore();
    await openTools(t, core);
    expect(core.requests.where((r) => r.path == '/api/tools').first.queryParameters['days'], '7');
    expect(find.text('Read'), findsOneWidget);
    expect(find.text('built in · 120 ms avg'), findsOneWidget);
    expect(find.text('built in · no timing'), findsOneWidget, reason: 'no duration recorded: never shown as 0');
    expect(find.text('server figma · 1.5 s avg'), findsOneWidget);
    expect(find.text('2 failed'), findsOneWidget);
    expect(find.text('figma · 7 calls · 1 failed'), findsOneWidget);
  });

  testWidgets('a server chip narrows the list to that server and toggles off', (t) async {
    await openTools(t, FakeCore());
    await t.tap(find.byKey(const ValueKey('server-figma')));
    await settle(t);
    expect(find.text('Read'), findsNothing);
    expect(find.text('mcp__figma__whoami'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('server-figma')));
    await settle(t);
    expect(find.text('Read'), findsOneWidget);
  });

  testWidgets('a tool shows its stats and calls, and says when timing or a request is missing', (t) async {
    final core = FakeCore();
    await openTools(t, core);
    expect(find.text('Select a tool to see its calls'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('tool-Bash')));
    await settle(t);
    expect(find.text('not available'), findsNWidgets(2), reason: 'Bash has no timing, so average and slowest are not available');
    expect(find.text('no call recorded a duration'), findsOneWidget);
    expect(core.requests.any((r) => r.path == '/api/tool-calls' && r.queryParameters['name'] == 'Bash'), isTrue);
    expect(find.text('Showing the latest 3 of 9 calls'), findsOneWidget);
    expect(find.text('ok'), findsOneWidget);
    expect(find.text('failed'), findsOneWidget);
    expect(find.text('never reported'), findsOneWidget);
    expect(find.text('no request recorded before this call'), findsNWidgets(2));
    await t.tap(find.byKey(const ValueKey('tool-Read')));
    await settle(t);
    expect(find.text('timed on 30 of 30 calls'), findsOneWidget);
    expect(find.text('max 900 ms'), findsOneWidget);
  });

  testWidgets('"Open the request" goes to that request, on its own day, in the Requests section', (t) async {
    final core = FakeCore();
    final c = await openTools(t, core);
    await t.tap(find.byKey(const ValueKey('tool-Read')));
    await settle(t);
    await t.tap(find.byKey(const ValueKey('open-request-9001')));
    await settle(t);
    expect(c.read(selectedSectionProvider), 'requests');
    expect(c.read(selectedDayProvider), FakeCore.requestsDay);
    expect(c.read(selectedRequestProvider), 8000);
    expect(core.requests.any((r) => r.path == '/api/request/8000'), isTrue, reason: 'its detail is loaded');
  });

  testWidgets('no tool calls, offline with and without a copy', (t) async {
    await openTools(t, FakeCore()..toolsMode = 'empty');
    expect(find.text('No tool calls'), findsOneWidget);
    final mirror = MemMirror();
    final core = FakeCore();
    await openTools(t, core, mirror: mirror);
    core.offline = true;
    await openTools(t, core, mirror: mirror);
    expect(find.textContaining('offline copy'), findsOneWidget);
    expect(find.text('Read'), findsOneWidget);
    await openTools(t, FakeCore(offline: true));
    expect(find.textContaining('not in the offline copy'), findsOneWidget);
  });

  for (final (name, light, size) in [('dark', false, const Size(1500, 1000)), ('light', true, const Size(1500, 1000)), ('narrow', false, const Size(420, 900))]) {
    testWidgets('golden $name', (t) async {
      await openTools(t, FakeCore(), light: light, size: size);
      await t.tap(find.byKey(const ValueKey('tool-Read')));
      await settle(t);
      await expectLater(find.byType(TranscendenceApp), matchesGoldenFile('goldens/tools_$name.png'));
    });
  }
}
