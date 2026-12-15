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

Future<ProviderContainer> openBackground(WidgetTester t, FakeCore core, {bool light = false, Size size = const Size(1500, 1000), MemMirror? mirror}) async {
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
  await goToSection(t, 'Background');
  await settle(t);
  return c;
}




void main() {
  setUpAll(loadAppFonts);

  testWidgets('counts started tasks by outcome and shows each with what the notice reported', (t) async {
    final core = FakeCore();
    await openBackground(t, core, size: const Size(1500, 1800));
    expect(find.text('4'), findsOneWidget, reason: 'started');
    expect(find.text('2 Agent · 2 Bash'), findsOneWidget);
    expect(find.text('completed'), findsWidgets);
    expect(find.text('failed'), findsWidgets);
    expect(find.text('1 ended another way (e.g. stopped)'), findsOneWidget);
    expect(find.text('Reply with done'), findsOneWidget);
    expect(find.textContaining('notice 1 m 00 s later'), findsOneWidget);
    expect(find.textContaining('agent reports 907 ms of work'), findsOneWidget);
    expect(find.textContaining('21k tokens'), findsOneWidget);
    expect(find.text('Agent "Reply with done" finished'), findsOneWidget);
    expect(core.requests.any((r) => r.path == '/api/background'), isTrue);
  });

  testWidgets('a task with no notice is not called running or failed', (t) async {
    await openBackground(t, FakeCore(), size: const Size(1500, 1800));
    expect(find.text('no completion notice'), findsOneWidget);
    expect(find.text('running'), findsNothing);
    expect(find.textContaining('Transcendence cannot tell which'), findsOneWidget);
    expect(find.text('running or never reported'), findsOneWidget);
  });

  testWidgets('reports whose start is not in the log are listed apart', (t) async {
    await openBackground(t, FakeCore(), size: const Size(1500, 1800));
    expect(find.text('REPORTS WITH NO START IN THE LOG'), findsOneWidget);
    expect(find.textContaining('Agent "audit" finished'), findsOneWidget);
  });

  testWidgets('a task opens the request that started it; one without a request has no button', (t) async {
    final c = await openBackground(t, FakeCore(), size: const Size(1500, 1800));
    expect(find.byKey(const ValueKey('open-task-9002')), findsNothing);
    await t.ensureVisible(find.byKey(const ValueKey('open-task-9001')));
    await t.tap(find.byKey(const ValueKey('open-task-9001')));
    await settle(t);
    expect(c.read(selectedSectionProvider), 'requests');
    expect(c.read(selectedDayProvider), FakeCore.requestsDay);
    expect(c.read(selectedRequestProvider), 8000);
  });

  testWidgets('an empty range and an unconfigured agent are told apart', (t) async {
    await openBackground(t, FakeCore()..backgroundMode = 'empty');
    expect(find.text('No background work'), findsOneWidget);
    await openBackground(t, FakeCore()..backgroundMode = 'unconfigured');
    expect(find.text('No agent profile describes background work'), findsOneWidget);
  });

  testWidgets('offline with a copy is labelled; offline with none says so', (t) async {
    final mirror = MemMirror();
    final core = FakeCore();
    await openBackground(t, core, mirror: mirror);
    core.offline = true;
    await openBackground(t, core, mirror: mirror);
    expect(find.textContaining('offline copy'), findsOneWidget);
    await openBackground(t, FakeCore(offline: true));
    expect(find.textContaining('not in the offline copy'), findsOneWidget);
  });

  for (final (name, light, size) in [('dark', false, const Size(1500, 1000)), ('light', true, const Size(1500, 1000)), ('narrow', false, const Size(420, 900))]) {
    testWidgets('golden $name', (t) async {
      await openBackground(t, FakeCore(), light: light, size: size);
      await expectLater(find.byType(TranscendenceApp), matchesGoldenFile('goldens/background_$name.png'));
    });
  }
}
