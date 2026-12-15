import 'package:transcendence_dashboard/app.dart';
import 'package:transcendence_dashboard/data/live_feed.dart';
import 'package:transcendence_dashboard/data/providers.dart';
import 'package:transcendence_dashboard/features/day/day_state.dart';
import 'package:transcendence_dashboard/features/radar/radar_screen.dart';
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

Future<ProviderContainer> openRadar(WidgetTester t, FakeCore core, String day, {bool light = false, Size size = const Size(1500, 1000), MemMirror? mirror}) async {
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
  await goToSection(t, 'Radar');
  await settle(t);
  return c;
}

const _day = FakeCore.busyDay;

void main() {
  setUpAll(loadAppFonts);

  testWidgets('shows the map with what was touched that day, and says what could not be placed', (t) async {
    await openRadar(t, FakeCore(), _day);
    expect(find.text('42'), findsOneWidget, reason: 'every indexed file is on the map');
    expect(find.text('Files on the map'.toUpperCase()), findsOneWidget);
    expect(find.text('Touched that day'.toUpperCase()), findsOneWidget);
    expect(find.text('4'), findsOneWidget, reason: 'four files touched');
    expect(find.textContaining('2 touched outside this project'), findsOneWidget);
    expect(find.textContaining('1 touched in the project but not indexed'), findsOneWidget);
    expect(find.textContaining('link ~ = some links inferred'), findsOneWidget);
    expect(find.textContaining('Tap a file'), findsOneWidget);
  });

  testWidgets('tapping a file lists what it calls and who calls it; tapping a neighbour moves there; tapping empty space clears', (t) async {
    final c = await openRadar(t, FakeCore(), _day);
    c.read(selectedNodeProvider.notifier).select('lib/data/repo1.dart');
    await settle(t);
    expect(find.text('lib/data/repo1.dart'), findsOneWidget);
    expect(find.text('changed ×3'), findsOneWidget);
    expect(find.textContaining('lib/core/util1.dart'), findsOneWidget, reason: 'repo1 calls util1');
    expect(find.textContaining('lib/ui/screen1.dart'), findsOneWidget, reason: 'screen1 calls repo1');
    await t.tap(find.textContaining('lib/ui/screen1.dart'));
    await settle(t);
    expect(c.read(selectedNodeProvider), 'lib/ui/screen1.dart');
    expect(find.text('not touched that day'), findsOneWidget);
    c.read(selectedNodeProvider.notifier).select('lib/ui/screen1.dart');
    await settle(t);
    expect(c.read(selectedNodeProvider), isNull);
  });

  testWidgets('inferred links are marked ~ in the panel', (t) async {
    final c = await openRadar(t, FakeCore(), _day);
    c.read(selectedNodeProvider.notifier).select('lib/ui/screen0.dart');
    await settle(t);
    expect(find.textContaining('~ lib/data/repo0.dart'), findsOneWidget, reason: 'screen0 -> repo0 is the inferred link');
    expect(find.textContaining('main.dart'), findsWidgets);
  });

  testWidgets('a quiet day still shows the map, with nothing lit', (t) async {
    await openRadar(t, FakeCore(), '2026-12-12');
    expect(find.text('0'), findsWidgets);
    expect(find.textContaining('touched outside'), findsNothing);
  });

  testWidgets('empty index says to run analyze', (t) async {
    await openRadar(t, FakeCore()..emptyCodeIndex = true, _day);
    expect(find.text('No code indexed'), findsOneWidget);
    expect(find.textContaining('transcendence analyze'), findsOneWidget);
  });

  testWidgets('core offline: never opened says so; opened before shows the offline copy', (t) async {
    await openRadar(t, FakeCore(offline: true), _day, mirror: MemMirror());
    expect(find.textContaining('not in the offline copy'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    final mirror = MemMirror();
    await openRadar(t, FakeCore(), _day, mirror: mirror);
    await t.pumpWidget(const SizedBox());
    await openRadar(t, FakeCore(offline: true), _day, mirror: mirror);
    expect(find.textContaining('offline copy'), findsWidgets);
    expect(find.text('Files on the map'.toUpperCase()), findsOneWidget);
  });

  for (final (name, light, size) in [('dark', false, const Size(1500, 1000)), ('light', true, const Size(1500, 1000)), ('narrow', false, const Size(420, 900))]) {
    testWidgets('golden: radar $name', (t) async {
      final c = await openRadar(t, FakeCore(), _day, light: light, size: size);
      c.read(selectedNodeProvider.notifier).select('lib/data/repo1.dart');
      await settle(t);
      await expectLater(find.byType(TranscendenceApp), matchesGoldenFile('goldens/radar_$name.png'));
    });
  }
}
