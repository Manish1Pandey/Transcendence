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

Future<ProviderContainer> openSecurity(WidgetTester t, FakeCore core, String day, {bool light = false, Size size = const Size(1500, 1000), MemMirror? mirror}) async {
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
  await goToSection(t, 'Security');
  await settle(t);
  return c;
}

const _day = FakeCore.busyDay;

void main() {
  setUpAll(loadAppFonts);

  testWidgets('shows what was recorded: redactions, sensitive names, outside paths, calls that never reported', (t) async {
    await openSecurity(t, FakeCore(), _day, size: const Size(1500, 2400));
    expect(find.text('4'), findsWidgets, reason: 'four secrets redacted');
    expect(find.text('assignment-secret · 3'), findsOneWidget);
    expect(find.text('jwt · 1'), findsOneWidget);
    expect(find.textContaining('/work/payments-app/.env'), findsOneWidget);
    expect(find.text('env-file'), findsOneWidget);
    expect(find.text('private-key-file'), findsOneWidget);
    expect(find.text('/etc/hosts'), findsOneWidget);
    expect(find.textContaining('rm -rf build'), findsOneWidget);
    expect(find.text('Showing the first 2 of 250.'), findsOneWidget, reason: 'the list is capped and says so');
    expect(find.textContaining('not that it was read'), findsOneWidget, reason: 'a mention is not claimed to be a read');
  });

  testWidgets('code tags are marked inferred, list examples, and say when a tag matches nothing', (t) async {
    await openSecurity(t, FakeCore(), _day, size: const Size(1500, 2400));
    expect(find.text('~ inferred from names'), findsOneWidget);
    expect(find.textContaining('6 symbols in 3 files'), findsOneWidget);
    expect(find.textContaining('lib/pay/card.dart:12'), findsOneWidget);
    expect(find.text('no matching symbols'), findsOneWidget);
    expect(find.textContaining('Data-flow tracing is not available'), findsOneWidget);
  });

  testWidgets('a quiet day says each check found nothing instead of showing blanks', (t) async {
    await openSecurity(t, FakeCore(), '2026-12-12', size: const Size(1500, 2400));
    expect(find.text('Nothing was redacted on this day.'), findsOneWidget);
    expect(find.text('No tool call mentioned a sensitive name.'), findsOneWidget);
    expect(find.text('No file tool left the project.'), findsOneWidget);
    expect(find.text('Every call that started also reported back.'), findsOneWidget);
  });

  testWidgets('empty index, empty day and removed day are each said plainly', (t) async {
    await openSecurity(t, FakeCore()..emptyCodeIndex = true, _day, size: const Size(1500, 2400));
    expect(find.text('The code index is empty, so nothing was tagged.'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await openSecurity(t, FakeCore(), '2026-12-09');
    expect(find.text('No data captured'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await openSecurity(t, FakeCore(), FakeCore.removedDay);
    expect(find.text('This day was removed'), findsOneWidget);
  });

  testWidgets('core offline: never opened says so; opened before shows the offline copy', (t) async {
    await openSecurity(t, FakeCore(offline: true), _day, mirror: MemMirror());
    expect(find.textContaining('not in the offline copy'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    final mirror = MemMirror();
    await openSecurity(t, FakeCore(), _day, mirror: mirror);
    await t.pumpWidget(const SizedBox());
    await openSecurity(t, FakeCore(offline: true), _day, mirror: mirror);
    expect(find.textContaining('offline copy'), findsWidgets);
    expect(find.text('/etc/hosts'), findsOneWidget);
  });

  for (final (name, light, size) in [('dark', false, const Size(1500, 1000)), ('light', true, const Size(1500, 1000)), ('narrow', false, const Size(420, 900))]) {
    testWidgets('golden: security $name', (t) async {
      await openSecurity(t, FakeCore(), _day, light: light, size: size);
      await expectLater(find.byType(TranscendenceApp), matchesGoldenFile('goldens/security_$name.png'));
    });
  }
}
