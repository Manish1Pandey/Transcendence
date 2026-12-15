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

Future<ProviderContainer> openEnv(WidgetTester t, FakeCore core, {bool light = false, Size size = const Size(1500, 1000), MemMirror? mirror}) async {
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
  await goToSection(t, 'Environment');
  await settle(t);
  return c;
}




void main() {
  setUpAll(loadAppFonts);
  const tall = Size(1500, 2200);

  testWidgets('lists toolchains with versions, runs and the reason a version is missing', (t) async {
    await openEnv(t, FakeCore(), size: tall);
    expect(find.byKey(const ValueKey('toolchain-Rust')), findsOneWidget);
    expect(find.text('rustc 1.90.0 (abc 2026-01-01)'), findsOneWidget);
    expect(find.text('12 runs · last 11:20:00'), findsOneWidget);
    expect(find.text('version not available: no answer within 3 seconds'), findsOneWidget);
    expect(find.text('not run by agents'), findsOneWidget);
    expect(find.text('used by agents only'), findsNWidgets(2));
    expect(find.text('version not checked: no manifest in the project'), findsOneWidget);
    expect(find.text('1 run · last 09:40:00'), findsNothing);
    expect(find.text('2 runs · last 09:40:00'), findsOneWidget);
    expect(find.text('make · 4'), findsOneWidget);
    expect(find.text('Showing 2 of 20 programs'), findsOneWidget);
  });

  testWidgets('config files say changed, unchanged, removed or not present, with when it was noticed', (t) async {
    await openEnv(t, FakeCore(), size: tall);
    expect(find.text('changed 2×'), findsOneWidget);
    expect(find.text('unchanged'), findsOneWidget);
    expect(find.text('not present'), findsOneWidget);
    expect(find.text('removed since watched'), findsOneWidget);
    expect(find.textContaining('noticed changed 2026-12-12 10:01:00'), findsOneWidget);
    expect(find.textContaining('now 2.0 KB'), findsOneWidget);
    expect(find.textContaining('Not available: what changed inside a config file'), findsOneWidget);
  });

  testWidgets('agent edits are dated and link to their request only when one is known', (t) async {
    final c = await openEnv(t, FakeCore(), size: tall);
    expect(find.byKey(const ValueKey('edit-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('open-edit-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('open-edit-1')), findsNothing, reason: 'that edit has no request');
    expect(find.text('Showing the latest 2 of 5 edits'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('open-edit-0')));
    await settle(t);
    expect(c.read(selectedSectionProvider), 'requests');
    expect(c.read(selectedRequestProvider), 5);
  });

  testWidgets('a quiet range says nothing was edited and nothing changed', (t) async {
    await openEnv(t, FakeCore()..environmentMode = 'quiet', size: tall);
    expect(find.text('No agent edited a config file in this range.'), findsOneWidget);
    expect(find.text('changed 2×'), findsNothing);
    expect(find.text('Showing 2 of 20 programs'), findsNothing);
  });

  testWidgets('offline with a copy is labelled; offline with none says so', (t) async {
    final mirror = MemMirror();
    final core = FakeCore();
    await openEnv(t, core, size: tall, mirror: mirror);
    core.offline = true;
    await openEnv(t, core, size: tall, mirror: mirror);
    expect(find.textContaining('offline copy'), findsOneWidget);
    expect(find.byKey(const ValueKey('toolchain-Rust')), findsOneWidget);
    await openEnv(t, FakeCore(offline: true));
    expect(find.textContaining('not in the offline copy'), findsOneWidget);
  });

  testWidgets('goldens: dark, light, narrow', (t) async {
    await openEnv(t, FakeCore(), size: tall);
    await expectLater(find.byType(TranscendenceApp), matchesGoldenFile('goldens/environment_dark.png'));
    await openEnv(t, FakeCore(), size: tall, light: true);
    await expectLater(find.byType(TranscendenceApp), matchesGoldenFile('goldens/environment_light.png'));
    await openEnv(t, FakeCore(), size: const Size(480, 1800));
    await expectLater(find.byType(TranscendenceApp), matchesGoldenFile('goldens/environment_narrow.png'));
  });
}
