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

Future<ProviderContainer> openBudgets(WidgetTester t, FakeCore core, {bool light = false, Size size = const Size(1500, 1000), MemMirror? mirror}) async {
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
  await goToSection(t, 'Budgets');
  await settle(t);
  return c;
}




void main() {
  setUpAll(loadAppFonts);
  const tall = Size(1500, 2600);

  testWidgets('day budgets show used against the limit and what state they are in', (t) async {
    await openBudgets(t, FakeCore(), size: tall);
    expect(find.text('Rules from /p/.transcendence/budget.toml'), findsOneWidget);
    expect(find.text('2.1M of 2.0M tokens'), findsOneWidget);
    expect(find.text('blocking'), findsWidgets);
    expect(find.text('430 of 500 tool calls'), findsOneWidget);
    expect(find.text('warning'), findsWidgets);
    expect(find.text('warns only'), findsOneWidget);
    expect(find.text('Tokens counted up to 11:20:00 (the last transcript import).'), findsOneWidget);
  });

  testWidgets('a per-request budget lists the heaviest requests and links to them', (t) async {
    final c = await openBudgets(t, FakeCore(), size: tall);
    expect(find.text('refactor the parser'), findsOneWidget);
    expect(find.text('61 of 50 tool calls'), findsOneWidget);
    expect(find.text('Showing the heaviest 2 of 14 requests'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('open-task-per request-0')));
    await settle(t);
    expect(c.read(selectedSectionProvider), 'requests');
    expect(c.read(selectedRequestProvider), 5);
  });

  testWidgets('warnings and refusals are on record, with what cannot be known', (t) async {
    await openBudgets(t, FakeCore(), size: tall);
    expect(find.byKey(const ValueKey('budget-event-0')), findsOneWidget);
    expect(find.text('blocked a call'), findsOneWidget);
    expect(find.textContaining("budget 'daily calls': 400 of 500"), findsOneWidget);
    expect(find.text('Showing the latest 2 of 6'), findsOneWidget);
    expect(find.textContaining('Not available: Money budgets'), findsOneWidget);
    expect(find.textContaining('Not available: Token counts are as of the last transcript import'), findsOneWidget);
  });

  testWidgets('with no budget file it says nothing is limited and shows how to add one', (t) async {
    await openBudgets(t, FakeCore()..budgetsMode = 'none', size: tall);
    expect(find.text('No budget is set, so nothing is limited.'), findsOneWidget);
    expect(find.textContaining('Add one to /p/.transcendence/budget.toml'), findsOneWidget);
    expect(find.byKey(const ValueKey('budget-example')), findsOneWidget);
    expect(find.text('No warning and no refusal in this range.'), findsOneWidget);
  });

  testWidgets('offline with a copy is labelled; offline with none says so', (t) async {
    final mirror = MemMirror();
    final core = FakeCore();
    await openBudgets(t, core, size: tall, mirror: mirror);
    core.offline = true;
    await openBudgets(t, core, size: tall, mirror: mirror);
    expect(find.textContaining('offline copy'), findsOneWidget);
    expect(find.byKey(const ValueKey('budget-daily tokens')), findsOneWidget);
    await openBudgets(t, FakeCore(offline: true));
    expect(find.textContaining('not in the offline copy'), findsOneWidget);
  });

  testWidgets('goldens: dark, light, narrow', (t) async {
    await openBudgets(t, FakeCore(), size: tall);
    await expectLater(find.byType(TranscendenceApp), matchesGoldenFile('goldens/budgets_dark.png'));
    await openBudgets(t, FakeCore(), size: tall, light: true);
    await expectLater(find.byType(TranscendenceApp), matchesGoldenFile('goldens/budgets_light.png'));
    await openBudgets(t, FakeCore(), size: const Size(480, 2400));
    await expectLater(find.byType(TranscendenceApp), matchesGoldenFile('goldens/budgets_narrow.png'));
  });
}
