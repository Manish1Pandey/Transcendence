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

Future<ProviderContainer> openCore(WidgetTester t, FakeCore core, {bool light = false, Size size = const Size(1500, 1000), MemMirror? mirror}) async {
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
  await goToSection(t, 'Core');
  await settle(t);
  return c;
}




void main() {
  setUpAll(loadAppFonts);

  testWidgets('shows version, store sizes, index trust and the rules summary', (t) async {
    final core = FakeCore();
    await openCore(t, core, size: const Size(1500, 2600)); // tall, so the lazy list builds every panel
    expect(find.text('0.3.0'), findsOneWidget);
    expect(find.text('port 7676'), findsOneWidget);
    expect(find.text('2.3 MB'), findsNWidgets(2), reason: 'event log size: tile and panel');
    expect(find.text('848.0 KB'), findsNWidgets(2), reason: 'index size: tile and panel');
    expect(find.text('Linked to a definition'), findsOneWidget);
    expect(find.text('4.0k (75.0%)'), findsOneWidget);
    expect(find.text('270 (5.0%)'), findsOneWidget);
    expect(find.text('matches the working tree'), findsOneWidget);
    expect(find.text('dart'), findsOneWidget);
    expect(find.text('150 files · 21k lines'), findsOneWidget);
    expect(find.text('20'), findsOneWidget, reason: 'commit snapshots');
    expect(find.text('passing'), findsOneWidget);
    expect(find.text('ok'), findsOneWidget, reason: 'hook mapping');
    expect(find.textContaining('cache hit rate: the core keeps no hit counter'), findsOneWidget);
    expect(core.requests.any((r) => r.path == '/api/core'), isTrue);
  });

  testWidgets('an index behind the working tree is flagged with what to run', (t) async {
    await openCore(t, FakeCore()..coreMode = 'stale');
    expect(find.text('4 indexed files gone from disk'), findsOneWidget);
    expect(find.textContaining('Run `transcendence analyze` to refresh it'), findsOneWidget);
    expect(find.text('matches the working tree'), findsNothing);
  });

  testWidgets('nothing built yet is shown as absent, never as zero', (t) async {
    await openCore(t, FakeCore()..coreMode = 'noindex', size: const Size(1500, 2600));
    expect(find.textContaining('has not been built for this project'), findsOneWidget);
    expect(find.text('not built yet'), findsOneWidget);
    expect(find.text('not available'), findsNWidgets(2), reason: 'index size and rules tiles');
    expect(find.textContaining('No commit has been analysed yet'), findsOneWidget);
    expect(find.textContaining('No hook events have arrived yet'), findsOneWidget);
    expect(find.text('none yet'), findsNWidgets(2));
    expect(find.textContaining('No rules file at'), findsOneWidget);
  });

  testWidgets('a wrong hook mapping and blocking rules are called out', (t) async {
    await openCore(t, FakeCore()..coreMode = 'suspect');
    expect(find.text('mapping suspect'), findsOneWidget);
    expect(find.textContaining('empty payload.tool_id'), findsOneWidget);
    await openCore(t, FakeCore()..coreMode = 'blocking');
    expect(find.text('blocks a check'), findsOneWidget);
    expect(find.text('2 errors'), findsOneWidget);
  });

  testWidgets('refresh asks the core again', (t) async {
    final core = FakeCore();
    await openCore(t, core);
    final before = core.requests.where((r) => r.path == '/api/core').length;
    await t.tap(find.byKey(const Key('core-refresh')));
    await settle(t);
    expect(core.requests.where((r) => r.path == '/api/core').length, before + 1);
  });

  testWidgets('offline with a copy is labelled; offline with none says so', (t) async {
    final mirror = MemMirror();
    final core = FakeCore();
    await openCore(t, core, mirror: mirror);
    core.offline = true;
    await openCore(t, core, mirror: mirror);
    expect(find.textContaining('offline copy'), findsOneWidget);
    expect(find.text('0.3.0'), findsOneWidget);
    await openCore(t, FakeCore(offline: true));
    expect(find.textContaining('not in the offline copy'), findsOneWidget);
  });

  for (final (name, light, size) in [('dark', false, const Size(1500, 1000)), ('light', true, const Size(1500, 1000)), ('narrow', false, const Size(420, 900))]) {
    testWidgets('golden $name', (t) async {
      await openCore(t, FakeCore(), light: light, size: size);
      await expectLater(find.byType(TranscendenceApp), matchesGoldenFile('goldens/core_$name.png'));
    });
  }
}
