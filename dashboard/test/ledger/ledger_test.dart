import 'package:transcendence_dashboard/app.dart';
import 'package:transcendence_dashboard/data/live_feed.dart';
import 'package:transcendence_dashboard/data/providers.dart';
import 'package:transcendence_dashboard/features/day/day_state.dart';
import 'package:transcendence_dashboard/features/ledger/ledger_screen.dart';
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

Future<ProviderContainer> openLedger(WidgetTester t, FakeCore core, String day, {bool light = false, Size size = const Size(1500, 1000), MemMirror? mirror}) async {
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
  await goToSection(t, 'Tokens');
  await settle(t);
  return c;
}

void main() {
  setUpAll(loadAppFonts);

  testWidgets('totals, cache share and the per-day bars add up what the core sent', (t) async {
    await openLedger(t, FakeCore(), FakeCore.busyDay);
    // 12-05..12-11 holds the busy day (90k in, 30k out) and 12-08 (20k in, 5k out): 110k in, 35k out, 500k cached.
    expect(find.text('110k'), findsWidgets);
    expect(find.text('35k'), findsWidgets);
    expect(find.text('500k'), findsWidgets);
    expect(find.text('82%'), findsOneWidget, reason: '500k / (110k + 500k)');
    expect(find.text('TOKENS PER DAY'), findsOneWidget);
    expect(find.text('BY MODEL'), findsOneWidget);
    expect(find.text('BY AGENT ROLE'), findsOneWidget);
    expect(find.text('BIGGEST SESSIONS'), findsOneWidget);
    expect(find.text('model-x'), findsOneWidget);
    expect(find.text('subagent'), findsOneWidget);
    expect(find.text('/work/payments-app'), findsOneWidget);
    expect(find.textContaining('No prices are recorded, so no cost is shown'), findsOneWidget);
    expect(find.textContaining('320 of 500 events carried a count'), findsOneWidget);
  });

  testWidgets('the range switch asks the core for the new range', (t) async {
    final core = FakeCore();
    final c = await openLedger(t, core, '2026-12-12');
    expect(core.requests.any((u) => u.path == '/api/ledger' && u.queryParameters['days'] == '7' && u.queryParameters['to'] == '2026-12-12'), isTrue);
    await t.tap(find.text('Last 30 days'));
    await settle(t);
    expect(c.read(ledgerDaysProvider), 30);
    expect(core.requests.any((u) => u.path == '/api/ledger' && u.queryParameters['days'] == '30'), isTrue);
  });

  testWidgets('a day with no token counts says so instead of showing zeros', (t) async {
    await openLedger(t, FakeCore(), FakeCore.requestsDay);
    expect(find.text('No token counts recorded'), findsOneWidget);
    expect(find.text('Input tokens'.toUpperCase()), findsNothing);
  });

  testWidgets('a range with nothing captured says so plainly', (t) async {
    await openLedger(t, FakeCore(), '2026-11-20');
    expect(find.text('No data captured'), findsOneWidget);
  });

  testWidgets('core offline and never opened: says it is not in the offline copy', (t) async {
    await openLedger(t, FakeCore(offline: true), FakeCore.busyDay, mirror: MemMirror());
    expect(find.textContaining('not in the offline copy'), findsOneWidget);
  });

  testWidgets('core offline after a visit: the ledger comes from the offline copy', (t) async {
    final mirror = MemMirror();
    await openLedger(t, FakeCore(), FakeCore.busyDay, mirror: mirror);
    await t.pumpWidget(const SizedBox());
    await openLedger(t, FakeCore(offline: true), FakeCore.busyDay, mirror: mirror);
    expect(find.textContaining('offline copy'), findsWidgets);
    expect(find.text('500k'), findsWidgets);
  });

  for (final (name, light, size) in [('dark', false, const Size(1500, 1000)), ('light', true, const Size(1500, 1000)), ('narrow', false, const Size(420, 900))]) {
    testWidgets('golden: tokens $name', (t) async {
      await openLedger(t, FakeCore(), '2026-12-12', light: light, size: size);
      await expectLater(find.byType(TranscendenceApp), matchesGoldenFile('goldens/tokens_$name.png'));
    });
  }
}
