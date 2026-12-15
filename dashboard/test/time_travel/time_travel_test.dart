import 'package:transcendence_dashboard/app.dart';
import 'package:transcendence_dashboard/data/live_feed.dart';
import 'package:transcendence_dashboard/data/providers.dart';
import 'package:transcendence_dashboard/features/day/day_state.dart';
import 'package:transcendence_dashboard/features/time_travel/ring_layout.dart';
import 'package:transcendence_dashboard/features/time_travel/time_travel_screen.dart';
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

Future<ProviderContainer> openHistory(WidgetTester t, FakeCore core, {bool light = false, Size size = const Size(1500, 1000), MemMirror? mirror}) async {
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
  await goToSection(t, 'Time travel');
  await settle(t);
  return c;
}

void main() {
  setUpAll(loadAppFonts);

  test('ring layout keeps a group in the same place and handles one or none', () {
    final a = ringLayout(['b', 'a', 'c']);
    expect(a.keys.toList()..sort(), ['a', 'b', 'c']);
    expect(ringLayout(['c', 'a', 'b', 'a'])['b'], a['b']);
    expect(ringLayout(['solo'])['solo'], Offset.zero);
    expect(ringLayout([]), isEmpty);
    for (final o in a.values) {
      expect(o.distance, closeTo(1, 1e-9));
    }
  });

  testWidgets('opens on the newest commit and shows what drifted, with the facts', (t) async {
    final core = FakeCore();
    await openHistory(t, core);
    expect(find.text('Let the domain read the db directly'), findsOneWidget);
    expect(find.text('dependency cycle: lib/data <-> lib/domain'), findsOneWidget);
    expect(find.text('lib/domain now depends on lib/data (1 link)'), findsOneWidget);
    expect(find.textContaining('rule errors went from 0 to 2'), findsOneWidget);
    expect(find.text('2 rule errors'), findsOneWidget);
    expect(find.text('today’s rules, run on this commit'), findsOneWidget);
    expect(find.text('60'), findsOneWidget, reason: 'files: 30+20+10');
    expect(find.text('+3 since the previous commit'), findsOneWidget);
    expect(core.requests.any((r) => r.path == '/api/history'), isTrue);
  });

  testWidgets('selecting an earlier commit shows its own drift, a quiet one says so, the oldest is a baseline', (t) async {
    await openHistory(t, FakeCore());
    await t.tap(find.byKey(ValueKey('commit-${'c4' * 20}')));
    await settle(t);
    expect(find.text('Add the domain layer'), findsOneWidget);
    expect(find.text('lib/ui now depends on lib/domain (5 links)'), findsOneWidget);
    expect(find.text('new folder: lib/domain'), findsOneWidget);
    expect(find.textContaining('dependency cycle'), findsNothing);

    await t.tap(find.byKey(ValueKey('commit-${'c3' * 20}')));
    await settle(t);
    expect(find.textContaining('No drift'), findsOneWidget);

    await t.tap(find.byKey(ValueKey('commit-${'c2' * 20}')));
    await settle(t);
    expect(find.textContaining('oldest commit in the list'), findsOneWidget);
    expect(find.text('baseline'), findsWidgets);
  });

  testWidgets('play steps forward through the commits and stops at the newest', (t) async {
    final c = await openHistory(t, FakeCore());
    await t.tap(find.byKey(ValueKey('commit-${'c3' * 20}')));
    await settle(t);
    expect(find.text('Polish the tables'), findsOneWidget);
    await t.tap(find.byTooltip('Play through the commits'));
    await t.pump();
    expect(c.read(playingProvider), isTrue);
    await t.pump(const Duration(milliseconds: 950));
    expect(find.text('Add the domain layer'), findsOneWidget);
    await t.pump(const Duration(milliseconds: 950));
    expect(find.text('Let the domain read the db directly'), findsOneWidget);
    await t.pump(const Duration(milliseconds: 100));
    expect(c.read(playingProvider), isFalse, reason: 'it stops by itself at the newest commit');
    expect(find.byTooltip('Play through the commits'), findsOneWidget);
  });

  testWidgets('a commit that is not analysed yet says so and offers to analyse more; one that failed says why', (t) async {
    final core = FakeCore()..historyMode = 'pending';
    await openHistory(t, core);
    expect(find.text('Analyse 1 more'), findsOneWidget);
    await t.tap(find.byKey(ValueKey('commit-${'c1' * 20}')));
    await settle(t);
    expect(find.text('Not analysed yet'), findsOneWidget);
    expect(find.text('No map for this commit'), findsOneWidget);
    final before = core.requests.where((r) => r.path == '/api/history').length;
    await t.tap(find.text('Analyse 1 more'));
    await settle(t);
    expect(core.requests.where((r) => r.path == '/api/history').length, before + 1);
  });

  testWidgets('a failed commit shows the reason, not a guess', (t) async {
    await openHistory(t, FakeCore()..historyMode = 'error');
    await t.tap(find.byKey(ValueKey('commit-${'c1' * 20}')));
    await settle(t);
    expect(find.text('This commit could not be indexed'), findsOneWidget);
    expect(find.textContaining('fatal: bad object'), findsOneWidget);
  });

  testWidgets('not a git repository, a nested project and an empty repository each say so', (t) async {
    await openHistory(t, FakeCore()..historyMode = 'nongit');
    expect(find.text('This project is not a git repository'), findsOneWidget);
    await openHistory(t, FakeCore()..historyMode = 'nested');
    expect(find.text('Time travel cannot read this folder'), findsOneWidget);
    expect(find.textContaining('repository root'), findsOneWidget);
    await openHistory(t, FakeCore()..historyMode = 'empty');
    expect(find.text('No commits yet'), findsOneWidget);
  });

  testWidgets('offline with a copy shows it labelled; offline without one says it is missing', (t) async {
    final mirror = MemMirror();
    final core = FakeCore();
    await openHistory(t, core, mirror: mirror);
    core.offline = true;
    await openHistory(t, core, mirror: mirror);
    expect(find.textContaining('offline copy'), findsOneWidget);
    expect(find.text('Let the domain read the db directly'), findsOneWidget);
    await openHistory(t, FakeCore(offline: true));
    expect(find.textContaining('history is not in the offline copy'), findsOneWidget);
  });

  for (final (name, light, size) in [('dark', false, const Size(1500, 1000)), ('light', true, const Size(1500, 1000)), ('narrow', false, const Size(420, 900))]) {
    testWidgets('golden $name', (t) async {
      await openHistory(t, FakeCore(), light: light, size: size);
      await expectLater(find.byType(TranscendenceApp), matchesGoldenFile('goldens/time_travel_$name.png'));
    });
  }
}
