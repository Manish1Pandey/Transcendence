import 'package:transcendence_dashboard/app.dart';
import 'package:transcendence_dashboard/data/live_feed.dart';
import 'package:transcendence_dashboard/data/providers.dart';
import 'package:transcendence_dashboard/features/day/day_state.dart';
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

Future<ProviderContainer> openPlugins(WidgetTester t, FakeCore core, {bool light = false, Size size = const Size(1500, 1000), MemMirror? mirror}) async {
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
  await goToSection(t, 'Plugins');
  await settle(t);
  return c;
}




void main() {
  setUpAll(loadAppFonts);
  const tall = Size(1500, 2600);

  testWidgets('every plugin shows its status, where it lives and what it provides', (t) async {
    await openPlugins(t, FakeCore(), size: tall);
    expect(find.text('language-mix'), findsOneWidget);
    expect(find.text('enabled'), findsOneWidget);
    expect(find.text('not enabled'), findsOneWidget);
    expect(find.text('changed, not running'), findsOneWidget);
    expect(find.text('invalid'), findsOneWidget);
    expect(find.text('Provides 1 check'), findsOneWidget);
    expect(find.text('Provides language packs, agent profiles'), findsOneWidget);
    expect(find.text('Provides 2 panels'), findsOneWidget);
    expect(find.text('/priv/more'), findsOneWidget);
  });

  testWidgets('a plugin that is not enabled never runs: it shows the command to enable it, and no table', (t) async {
    await openPlugins(t, FakeCore(), size: tall);
    expect(find.text('To allow it, read it, then run: transcendence plugin enable stale-backups'), findsOneWidget);
    expect(find.textContaining('Its files changed since you enabled it, so it is not running. Read it again, then run: transcendence plugin enable more'), findsOneWidget);
    expect(find.textContaining('Cannot be used: it was written for plugin api 2'), findsOneWidget);
    expect(find.textContaining('lets it run programs with your rights'), findsOneWidget);
    expect(find.byType(Table), findsOneWidget, reason: 'only the enabled plugin has a table');
  });

  testWidgets('an enabled plugin panel is a table, with its totals and note, and a failing panel says why', (t) async {
    await openPlugins(t, FakeCore(), size: tall);
    expect(find.text('LANGUAGE MIX'), findsOneWidget);
    expect(find.text('Language'), findsOneWidget);
    expect(find.text('python'), findsOneWidget);
    expect(find.text('900'), findsOneWidget);
    expect(find.text('Showing 2 of 5 rows'), findsOneWidget);
    expect(find.text('Counted from the index.'), findsOneWidget);
    expect(find.textContaining('This panel failed: sh exited with 3: disk on fire'), findsOneWidget);
  });

  testWidgets('with no plugin it says where they go and how to start one', (t) async {
    await openPlugins(t, FakeCore()..pluginsMode = 'none', size: tall);
    expect(find.text('No plugin found.'), findsOneWidget);
    expect(find.textContaining('/home/u/.transcendence/plugins (all projects) or /p/.transcendence/plugins (this project)'), findsOneWidget);
    expect(find.byKey(const ValueKey('plugin-new-cmd')), findsOneWidget);
  });

  testWidgets('offline with a copy is labelled; offline with none says so', (t) async {
    final mirror = MemMirror();
    final core = FakeCore();
    await openPlugins(t, core, size: tall, mirror: mirror);
    core.offline = true;
    await openPlugins(t, core, size: tall, mirror: mirror);
    expect(find.textContaining('offline copy ·'), findsOneWidget);
    expect(find.text('language-mix'), findsOneWidget);
    await openPlugins(t, FakeCore(offline: true));
    expect(find.textContaining('not in the offline copy'), findsOneWidget);
  });

  testWidgets('goldens: dark, light, narrow', (t) async {
    await openPlugins(t, FakeCore(), size: tall);
    await expectLater(find.byType(TranscendenceApp), matchesGoldenFile('goldens/plugins_dark.png'));
    await openPlugins(t, FakeCore(), size: tall, light: true);
    await expectLater(find.byType(TranscendenceApp), matchesGoldenFile('goldens/plugins_light.png'));
    await openPlugins(t, FakeCore(), size: const Size(480, 2400));
    await expectLater(find.byType(TranscendenceApp), matchesGoldenFile('goldens/plugins_narrow.png'));
  });
}
