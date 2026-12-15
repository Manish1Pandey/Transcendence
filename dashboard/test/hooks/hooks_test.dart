import 'package:transcendence_dashboard/app.dart';
import 'package:transcendence_dashboard/core/ui/ds_badge.dart';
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

Future<ProviderContainer> openHooks(WidgetTester t, FakeCore core, {bool light = false, Size size = const Size(1500, 1000), MemMirror? mirror}) async {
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
  await goToSection(t, 'Hooks');
  await settle(t);
  return c;
}




void main() {
  setUpAll(loadAppFonts);

  testWidgets('shows the configured hooks, marks which is Transcendence and which events it is not connected to', (t) async {
    final core = FakeCore();
    await openHooks(t, core);
    expect(find.text('PreToolUse'), findsWidgets);
    expect(find.text('python3 guard.py'), findsOneWidget);
    expect(find.text('Bash'), findsOneWidget);
    expect(find.widgetWithText(DsBadge, 'Transcendence'), findsNothing, reason: 'none of its hooks are installed in this scenario');
    expect(find.textContaining('Transcendence is not hooked into: UserPromptSubmit, PreToolUse, PostToolUse'), findsOneWidget);
    expect(find.textContaining('transcendence connect claude-code --apply'), findsOneWidget);
    expect(core.requests.any((r) => r.path == '/api/hooks/config'), isTrue);
  });

  testWidgets('once connected, its own entries are badged and nothing is reported missing', (t) async {
    await openHooks(t, FakeCore()..hooksMode = 'connected');
    expect(find.widgetWithText(DsBadge, 'Transcendence'), findsNWidgets(2));
    expect(find.text('Transcendence is hooked into every event it listens to'), findsOneWidget);
    expect(find.textContaining('not hooked into'), findsNothing);
  });

  testWidgets('a missing or unreadable settings file says so', (t) async {
    await openHooks(t, FakeCore()..hooksMode = 'notfound');
    expect(find.textContaining('settings file does not exist'), findsOneWidget);
    await openHooks(t, FakeCore()..hooksMode = 'invalid');
    expect(find.textContaining('cannot be read: expected value'), findsOneWidget);
    expect(find.textContaining('not hooked into'), findsNothing, reason: 'an unreadable file is not "not connected"');
  });

  testWidgets('the firing log counts each hook event, explains never-reported calls and what is invisible', (t) async {
    await openHooks(t, FakeCore());
    expect(find.text('120'), findsOneWidget);
    expect(find.text('log began 2026-12-01'), findsOneWidget);
    expect(find.text('of 40 tool calls'), findsOneWidget);
    expect(find.textContaining('2 tool calls started and never reported back'), findsOneWidget);
    expect(find.textContaining('Transcendence cannot tell which'), findsOneWidget);
    expect(find.textContaining('What Transcendence cannot see: the exit status of any hook'), findsOneWidget);
    expect(find.text('UserPromptSubmit'), findsWidgets);
    expect(find.text('18'), findsOneWidget);
    expect(find.text('no request'), findsOneWidget);
    expect(find.text('Showing the latest 2 of 120 firings'), findsOneWidget);
  });

  testWidgets('a firing opens its request on its day; a hook that never fired says so', (t) async {
    final c = await openHooks(t, FakeCore());
    await t.ensureVisible(find.byKey(const ValueKey('open-firing-3')));
    await t.tap(find.byKey(const ValueKey('open-firing-3')));
    await settle(t);
    expect(c.read(selectedSectionProvider), 'requests');
    expect(c.read(selectedDayProvider), FakeCore.requestsDay);
    expect(c.read(selectedRequestProvider), 8000);
    await openHooks(t, FakeCore()..firingsMode = 'empty');
    expect(find.textContaining('has not fired yet'), findsOneWidget);
  });

  testWidgets('offline with a copy is labelled; offline with none says so', (t) async {
    final mirror = MemMirror();
    final core = FakeCore();
    await openHooks(t, core, mirror: mirror);
    core.offline = true;
    await openHooks(t, core, mirror: mirror);
    expect(find.textContaining('offline copy'), findsOneWidget);
    expect(find.text('python3 guard.py'), findsOneWidget);
    await openHooks(t, FakeCore(offline: true));
    expect(find.textContaining('not in the offline copy'), findsOneWidget);
  });

  for (final (name, light, size) in [('dark', false, const Size(1500, 1000)), ('light', true, const Size(1500, 1000)), ('narrow', false, const Size(420, 900))]) {
    testWidgets('golden $name', (t) async {
      await openHooks(t, FakeCore(), light: light, size: size);
      await expectLater(find.byType(TranscendenceApp), matchesGoldenFile('goldens/hooks_$name.png'));
    });
  }
}
