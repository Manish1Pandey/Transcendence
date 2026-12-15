import 'package:transcendence_dashboard/app.dart';
import 'package:transcendence_dashboard/data/live_feed.dart';
import 'package:transcendence_dashboard/data/providers.dart';
import 'package:transcendence_dashboard/features/day/day_state.dart';
import 'package:transcendence_dashboard/features/rules/rules_screen.dart';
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

Future<ProviderContainer> openRules(WidgetTester t, FakeCore core, {bool light = false, Size size = const Size(1500, 1000), MemMirror? mirror}) async {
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
  await goToSection(t, 'Rules');
  await settle(t);
  return c;
}

void main() {
  setUpAll(loadAppFonts);

  testWidgets('shows each rule, what breaks it, and a rule that could not run is not called passing', (t) async {
    await openRules(t, FakeCore());
    expect(find.text('ui-not-data'), findsWidgets);
    expect(find.text('2 violations'), findsOneWidget);
    expect(find.text('1 violation'), findsOneWidget);
    expect(find.text('cannot run'), findsOneWidget);
    expect(find.text('passing'), findsNothing, reason: 'nothing here passes: one rule is broken, the others have violations');
    expect(find.textContaining("unknown rule kind 'telepathy'"), findsOneWidget);
    expect(find.text('lib/ui/home.dart'), findsOneWidget);
    expect(find.text('lib/util/x.dart:7'), findsOneWidget);
    expect(find.text('1 could not run'), findsOneWidget);
  });

  testWidgets('selecting a rule filters the violations; selecting it again clears', (t) async {
    final c = await openRules(t, FakeCore());
    await t.tap(find.text('class-names').first);
    await settle(t);
    expect(c.read(selectedRuleProvider), 'class-names');
    expect(find.text('lib/util/x.dart:7'), findsOneWidget);
    expect(find.text('lib/ui/home.dart'), findsNothing);
    await t.tap(find.text('class-names').first);
    await settle(t);
    expect(c.read(selectedRuleProvider), isNull);
    expect(find.text('lib/ui/home.dart'), findsOneWidget);
  });

  testWidgets('a clean project says every rule ran and passed', (t) async {
    await openRules(t, FakeCore()..rulesMode = 'clean');
    expect(find.text('passing'), findsNWidgets(2));
    expect(find.textContaining('every rule ran and the code passes'), findsOneWidget);
  });

  testWidgets('no policy file: explains where to create it, with an example', (t) async {
    await openRules(t, FakeCore()..rulesMode = 'none');
    expect(find.text('No rules defined for this project'), findsOneWidget);
    expect(find.textContaining('.transcendence/rules.toml'), findsWidgets);
    expect(find.textContaining('forbidden_import'), findsWidgets);
    expect(find.textContaining('transcendence git-hook --apply'), findsOneWidget);
  });

  testWidgets('an unreadable policy file and an empty one are each said plainly', (t) async {
    await openRules(t, FakeCore()..rulesMode = 'invalid');
    expect(find.text('The rules file cannot be read'), findsOneWidget);
    expect(find.textContaining('rules.toml is not valid'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await openRules(t, FakeCore()..rulesMode = 'empty');
    expect(find.text('The rules file has no rules'), findsOneWidget);
  });

  testWidgets('check again asks the core again', (t) async {
    final core = FakeCore();
    await openRules(t, core);
    final n = core.requests.where((u) => u.path == '/api/rules').length;
    await t.tap(find.byTooltip('Check again'));
    await settle(t);
    expect(core.requests.where((u) => u.path == '/api/rules').length, n + 1);
  });

  testWidgets('core offline: never opened says so; opened before shows the offline copy', (t) async {
    await openRules(t, FakeCore(offline: true), mirror: MemMirror());
    expect(find.textContaining('not in the offline copy'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    final mirror = MemMirror();
    await openRules(t, FakeCore(), mirror: mirror);
    await t.pumpWidget(const SizedBox());
    await openRules(t, FakeCore(offline: true), mirror: mirror);
    expect(find.textContaining('offline copy'), findsWidgets);
    expect(find.text('lib/ui/home.dart'), findsOneWidget);
  });

  for (final (name, light, size) in [('dark', false, const Size(1500, 1000)), ('light', true, const Size(1500, 1000)), ('narrow', false, const Size(420, 900))]) {
    testWidgets('golden: rules $name', (t) async {
      await openRules(t, FakeCore(), light: light, size: size);
      await expectLater(find.byType(TranscendenceApp), matchesGoldenFile('goldens/rules_$name.png'));
    });
  }
}
