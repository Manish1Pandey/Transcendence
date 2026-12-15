import 'package:transcendence_dashboard/app.dart';
import 'package:transcendence_dashboard/data/live_feed.dart';
import 'package:transcendence_dashboard/data/providers.dart';
import 'package:transcendence_dashboard/features/day/day_state.dart';
import 'package:transcendence_dashboard/features/code/code_screen.dart';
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

Future<ProviderContainer> openCode(WidgetTester t, FakeCore core, {bool light = false, Size size = const Size(1500, 1000), MemMirror? mirror}) async {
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
  await goToSection(t, 'Code');
  await settle(t);
  return c;
}




void main() {
  setUpAll(loadAppFonts);

  testWidgets('lists the commits of the day, the uncommitted diff and each agent\'s files with what git shows', (t) async {
    final core = FakeCore();
    await openCode(t, core, size: const Size(1500, 2200));
    expect(find.text('COMMITS THIS DAY · main @ c0ffee1'), findsOneWidget);
    expect(find.text('Add retry to the payment client'), findsOneWidget);
    expect(find.textContaining('2 files · +31 −4'), findsOneWidget);
    expect(find.textContaining('UNCOMMITTED NOW · 2 files · +9 −1'), findsOneWidget);
    expect(find.text('modified'), findsOneWidget);
    expect(find.text('untracked'), findsOneWidget);
    expect(find.text('lines not counted'), findsOneWidget, reason: 'git gives an untracked file no line counts, and it is not binary');
    expect(find.text('binary'), findsNothing);
    expect(find.text('agent changed it'), findsOneWidget, reason: 'only lib/auth.dart was changed by an agent');
    expect(find.text('main'), findsWidgets);
    expect(find.text('subagent:explore'), findsOneWidget);
    expect(find.text('uncommitted'), findsOneWidget);
    expect(find.text('committed this day'), findsOneWidget);
    expect(find.text('no difference in git'), findsOneWidget);
    expect(find.text('outside project'), findsOneWidget);
    expect(find.text('2 read · 3 changed'), findsOneWidget);
    expect(find.text('1 read · 0 changed'), findsOneWidget);
    expect(core.requests.any((r) => r.path.endsWith('/code')), isTrue);
  });

  testWidgets('a commit opens to its files; a binary file has no line counts', (t) async {
    final c = await openCode(t, FakeCore(), size: const Size(1500, 2200));
    expect(find.text('assets/logo.png'), findsNothing);
    await t.tap(find.byKey(const Key('commit-c0ffee1')));
    await settle(t);
    expect(c.read(openCommitProvider), startsWith('c0ffee1'));
    expect(find.text('assets/logo.png'), findsOneWidget);
    expect(find.text('binary'), findsOneWidget);
    await t.tap(find.byKey(const Key('commit-c0ffee1')));
    await settle(t);
    expect(find.text('assets/logo.png'), findsNothing);
  });

  testWidgets('not a repository: git says why and no file state is claimed', (t) async {
    await openCode(t, FakeCore()..codeMode = 'nogit', size: const Size(1500, 2200));
    expect(find.text('Git is not read for this project'), findsOneWidget);
    expect(find.textContaining('not a git repository'), findsOneWidget);
    expect(find.text('uncommitted'), findsNothing);
    expect(find.text('no difference in git'), findsNothing);
    expect(find.text('not available'), findsNWidgets(2), reason: 'commits and uncommitted tiles');
    expect(find.text('lib/auth.dart'), findsOneWidget, reason: 'agent activity is still listed');
  });

  testWidgets('a quiet day with a clean tree says so', (t) async {
    await openCode(t, FakeCore()..codeMode = 'empty', size: const Size(1500, 2200));
    expect(find.text('No commit was made on this day.'), findsOneWidget);
    expect(find.text('The working tree matches the last commit.'), findsOneWidget);
    expect(find.text('No file activity'), findsOneWidget);
  });

  testWidgets('offline with a copy is labelled; offline with none says so', (t) async {
    final mirror = MemMirror();
    final core = FakeCore();
    await openCode(t, core, mirror: mirror);
    core.offline = true;
    await openCode(t, core, mirror: mirror);
    expect(find.textContaining('offline copy'), findsOneWidget);
    await openCode(t, FakeCore(offline: true));
    expect(find.textContaining('not in the offline copy'), findsOneWidget);
  });

  for (final (name, light, size) in [('dark', false, const Size(1500, 1000)), ('light', true, const Size(1500, 1000)), ('narrow', false, const Size(420, 900))]) {
    testWidgets('golden $name', (t) async {
      await openCode(t, FakeCore(), light: light, size: size);
      await expectLater(find.byType(TranscendenceApp), matchesGoldenFile('goldens/code_$name.png'));
    });
  }
}
