import 'package:transcendence_dashboard/app.dart';
import 'package:transcendence_dashboard/data/live_feed.dart';
import 'package:transcendence_dashboard/data/providers.dart';
import 'package:transcendence_dashboard/features/day/day_state.dart';
import 'package:transcendence_dashboard/features/compare/compare_screen.dart';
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

Future<ProviderContainer> openCompare(WidgetTester t, FakeCore core, {bool light = false, Size size = const Size(1500, 1000), MemMirror? mirror}) async {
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
  await goToSection(t, 'Compare');
  await settle(t);
  return c;
}


Future<void> pick(WidgetTester t, String key, String text) async {
  await t.tap(find.byKey(ValueKey(key)));
  await settle(t);
  await t.tap(find.textContaining(text).last);
  await settle(t);
}

void main() {
  setUpAll(loadAppFonts);

  testWidgets('asks for two sessions first, then shows them side by side with differences', (t) async {
    final core = FakeCore();
    await openCompare(t, core);
    expect(find.text('Pick two sessions'), findsOneWidget);
    expect(core.requests.any((r) => r.path == '/api/compare'), isFalse, reason: 'nothing is fetched until both are chosen');
    await pick(t, 'pick-a', 'Fix the payment bug');
    expect(find.text('Pick two sessions'), findsOneWidget, reason: 'one is not enough');
    await pick(t, 'pick-b', 'Add the refund screen');
    expect(find.text('Pick two sessions'), findsNothing);
    expect(core.requests.where((r) => r.path == '/api/compare').single.queryParameters, {'a': 's-alpha', 'b': 's-beta'});
    expect(find.text('Failed calls'), findsOneWidget);
    expect(find.text('+10'), findsWidgets, reason: 'edit calls 5 -> 15');
    expect(find.text('−40'), findsOneWidget, reason: 'events 120 -> 80');
    expect(find.text('Bash'), findsOneWidget);
    expect(find.text('15 (3 failed)'), findsOneWidget);
    expect(find.text('model-x, model-y'), findsOneWidget);
    expect(find.text('lib/pay.dart'), findsOneWidget);
    expect(find.text('Showing the first 2 of 8'), findsOneWidget);
    expect(find.text('Only in B · 1'), findsOneWidget);
  });

  testWidgets('a session with no token counts says not available, never 0', (t) async {
    await openCompare(t, FakeCore());
    await pick(t, 'pick-a', 'Fix the payment bug');
    await pick(t, 'pick-b', 's-gamma');
    expect(find.text('not available'), findsNWidgets(3));
    expect(find.text('90.0k').evaluate().length + find.text('90k').evaluate().length, greaterThan(0));
  });

  testWidgets('the same session twice, an unknown session, too few sessions, and offline each say so', (t) async {
    await openCompare(t, FakeCore());
    await pick(t, 'pick-a', 'Fix the payment bug');
    await pick(t, 'pick-b', 'Fix the payment bug');
    expect(find.text('Same session twice'), findsOneWidget);

    await openCompare(t, FakeCore()..sessionsMode = 'one');
    expect(find.text('Only one session recorded'), findsOneWidget);
    await openCompare(t, FakeCore()..sessionsMode = 'none');
    expect(find.text('No sessions recorded yet'), findsOneWidget);
    await openCompare(t, FakeCore(offline: true));
    expect(find.textContaining('sessions are not in the offline copy'), findsOneWidget);
  });

  testWidgets('a session the core has no events for is reported, not shown as zeros', (t) async {
    final c = await openCompare(t, FakeCore());
    c.read(compareSelectionProvider.notifier)
      ..setA('s-alpha')
      ..setB('s-vanished');
    await settle(t);
    expect(find.text('Session not found'), findsOneWidget);
    expect(find.textContaining('s-vanished'), findsOneWidget);
  });

  for (final (name, light, size) in [('dark', false, const Size(1500, 1000)), ('light', true, const Size(1500, 1000)), ('narrow', false, const Size(420, 900))]) {
    testWidgets('golden $name', (t) async {
      await openCompare(t, FakeCore(), light: light, size: size);
      await pick(t, 'pick-a', 'Fix the payment bug');
      await pick(t, 'pick-b', 'Add the refund screen');
      await expectLater(find.byType(TranscendenceApp), matchesGoldenFile('goldens/compare_$name.png'));
    });
  }
}
