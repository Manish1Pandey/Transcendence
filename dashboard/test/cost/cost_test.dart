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

Future<ProviderContainer> openCost(WidgetTester t, FakeCore core, {bool light = false, Size size = const Size(1500, 1000), MemMirror? mirror}) async {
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
  await goToSection(t, 'Cost');
  await settle(t);
  return c;
}




void main() {
  setUpAll(loadAppFonts);
  const tall = Size(1500, 2200);

  testWidgets('splits tokens by agent, request and week', (t) async {
    final core = FakeCore();
    await openCost(t, core, size: tall);
    expect(find.text('120k'), findsWidgets);
    expect(find.text('400k'), findsOneWidget, reason: 'cache tokens are their own tile');
    expect(find.text('main'), findsOneWidget);
    expect(find.text('subagent:explore'), findsOneWidget);
    expect(find.text('Refactor the payment client'), findsOneWidget);
    expect(find.text('2026-11-30'), findsOneWidget);
    expect(find.textContaining('90k in · 20k out · 300k cache · USD 0.9000'), findsOneWidget);
    expect(core.requests.any((r) => r.path == '/api/cost'), isTrue);
  });

  testWidgets('a partly priced range says "at least" and names what could not be priced', (t) async {
    await openCost(t, FakeCore(), size: tall);
    expect(find.text('USD 1.23'), findsOneWidget);
    expect(find.text('at least: 3 events not priced'), findsOneWidget);
    expect(find.textContaining('No price matches model-y (3)'), findsOneWidget);
  });

  testWidgets('a fully priced range shows the plain total and no warning', (t) async {
    await openCost(t, FakeCore()..costMode = 'full', size: tall);
    expect(find.text('USD 1.23'), findsOneWidget);
    expect(find.textContaining('could not be priced'), findsNothing);
    expect(find.textContaining('at least'), findsNothing);
  });

  testWidgets('without prices spend is not available, tokens still show, and the note says where to put prices', (t) async {
    await openCost(t, FakeCore()..costMode = 'noprices', size: tall);
    expect(find.text('not available'), findsOneWidget);
    expect(find.text('no prices file'), findsOneWidget);
    expect(find.text('Spend needs prices'), findsOneWidget);
    expect(find.textContaining('/home/dev/shop/.transcendence/prices.toml'), findsOneWidget);
    expect(find.textContaining('USD'), findsNothing);
    expect(find.text('120k'), findsWidgets);
  });

  testWidgets('savings versus raw reads and the weekly cap are stated as not available', (t) async {
    await openCost(t, FakeCore(), size: tall);
    expect(find.textContaining('Not available: savings versus raw reads'), findsOneWidget);
    expect(find.textContaining('Not available: usage against a weekly cap'), findsOneWidget);
  });

  testWidgets('a request opens in the Requests section; a quiet range says why', (t) async {
    final c = await openCost(t, FakeCore(), size: tall);
    await t.ensureVisible(find.byKey(const ValueKey('open-cost-8000')));
    await t.tap(find.byKey(const ValueKey('open-cost-8000')));
    await settle(t);
    expect(c.read(selectedSectionProvider), 'requests');
    expect(c.read(selectedRequestProvider), 8000);
    await openCost(t, FakeCore()..costMode = 'empty');
    expect(find.text('No tokens recorded'), findsOneWidget);
  });

  testWidgets('offline with a copy is labelled; offline with none says so', (t) async {
    final mirror = MemMirror();
    final core = FakeCore();
    await openCost(t, core, mirror: mirror);
    core.offline = true;
    await openCost(t, core, mirror: mirror);
    expect(find.textContaining('offline copy'), findsOneWidget);
    await openCost(t, FakeCore(offline: true));
    expect(find.textContaining('not in the offline copy'), findsOneWidget);
  });

  for (final (name, light, size) in [('dark', false, const Size(1500, 1000)), ('light', true, const Size(1500, 1000)), ('narrow', false, const Size(420, 900))]) {
    testWidgets('golden $name', (t) async {
      await openCost(t, FakeCore(), light: light, size: size);
      await expectLater(find.byType(TranscendenceApp), matchesGoldenFile('goldens/cost_$name.png'));
    });
  }
}
