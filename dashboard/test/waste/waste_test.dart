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

Future<ProviderContainer> openWaste(WidgetTester t, FakeCore core, {bool light = false, Size size = const Size(1500, 1000), MemMirror? mirror}) async {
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
  await goToSection(t, 'Waste');
  await settle(t);
  return c;
}




void main() {
  setUpAll(loadAppFonts);
  const tall = Size(1500, 2600);

  testWidgets('counts per kind and findings with what was repeated', (t) async {
    await openWaste(t, FakeCore(), size: tall);
    expect(find.byKey(const ValueKey('kind-repeated_read')), findsOneWidget);
    expect(find.text('12 repeat calls · flagged at 3+'), findsOneWidget);
    expect(find.text('6 repeat calls · flagged at 5+'), findsOneWidget);
    expect(find.text('6× searches in a row'), findsOneWidget);
    expect(find.text('3× same call failed'), findsOneWidget);
    expect(find.text('4× same read'), findsOneWidget);
    expect(find.text('Bash: cargo test'), findsOneWidget);
    expect(find.text('Grep: foo0'), findsOneWidget);
    expect(find.text('Showing the latest 3 of 7'), findsOneWidget);
  });

  testWidgets('a finding links to its request only when one is known', (t) async {
    final c = await openWaste(t, FakeCore(), size: tall);
    expect(find.byKey(const ValueKey('open-finding-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('open-finding-1')), findsNothing, reason: 'that finding has no request');
    await t.tap(find.byKey(const ValueKey('open-finding-0')));
    await settle(t);
    expect(c.read(selectedSectionProvider), 'requests');
    expect(c.read(selectedRequestProvider), 5);
  });

  testWidgets('says what cannot be known: cost of a repeat and stopping', (t) async {
    await openWaste(t, FakeCore(), size: tall);
    expect(find.textContaining('Not available: Tokens or time lost to a repeat'), findsOneWidget);
    expect(find.textContaining('Not available: Stopping an agent: this only reports'), findsOneWidget);
  });

  testWidgets('a quiet range says nothing was flagged and what the limits are', (t) async {
    await openWaste(t, FakeCore()..wasteMode = 'quiet', size: tall);
    expect(find.textContaining('Nothing flagged in this range. The limits are 3 identical reads, 3 identical failures or 5 searches in a row.'), findsOneWidget);
    expect(find.text('none at 3+'), findsNWidgets(2));
    expect(find.byKey(const ValueKey('finding-0')), findsNothing);
  });

  testWidgets('offline with a copy is labelled; offline with none says so', (t) async {
    final mirror = MemMirror();
    final core = FakeCore();
    await openWaste(t, core, size: tall, mirror: mirror);
    core.offline = true;
    await openWaste(t, core, size: tall, mirror: mirror);
    expect(find.textContaining('offline copy'), findsOneWidget);
    expect(find.byKey(const ValueKey('finding-0')), findsOneWidget);
    await openWaste(t, FakeCore(offline: true));
    expect(find.textContaining('not in the offline copy'), findsOneWidget);
  });

  testWidgets('goldens: dark, light, narrow', (t) async {
    await openWaste(t, FakeCore(), size: tall);
    await expectLater(find.byType(TranscendenceApp), matchesGoldenFile('goldens/waste_dark.png'));
    await openWaste(t, FakeCore(), size: tall, light: true);
    await expectLater(find.byType(TranscendenceApp), matchesGoldenFile('goldens/waste_light.png'));
    await openWaste(t, FakeCore(), size: const Size(480, 2400));
    await expectLater(find.byType(TranscendenceApp), matchesGoldenFile('goldens/waste_narrow.png'));
  });
}
