import 'package:transcendence_dashboard/app.dart';
import 'package:transcendence_dashboard/data/live_feed.dart';
import 'package:transcendence_dashboard/data/providers.dart';
import 'package:transcendence_dashboard/features/day/day_state.dart';
import 'package:flutter/services.dart';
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

Future<ProviderContainer> openDocs(WidgetTester t, FakeCore core, {bool light = false, Size size = const Size(1500, 1000), MemMirror? mirror}) async {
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
  await goToSection(t, 'Documents');
  await settle(t);
  return c;
}




void main() {
  setUpAll(loadAppFonts);
  const tall = Size(1500, 2600);

  testWidgets('the requirements document opens first and is shown as headings, a table and a list, not as raw markdown', (t) async {
    await openDocs(t, FakeCore(), size: tall);
    expect(find.text('Demo: Software Requirements Specification'), findsOneWidget);
    expect(find.text('1. Scope'), findsOneWidget);
    expect(find.text('Component'), findsOneWidget, reason: 'table header');
    expect(find.text('app/billing'), findsOneWidget, reason: 'code spans lose their backticks');
    expect(find.text('pays | refunds'), findsOneWidget, reason: 'an escaped pipe stays inside its cell');
    expect(find.textContaining('•  Business purpose.', findRichText: true), findsOneWidget);
    expect(find.textContaining('# Demo', findRichText: true), findsNothing);
    expect(find.textContaining('|---|', findRichText: true), findsNothing);
  });

  testWidgets('each document kind is its own request; the day report is for the selected day', (t) async {
    final core = FakeCore();
    await openDocs(t, core, size: tall);
    await t.tap(find.byKey(const ValueKey('doc-frd')));
    await settle(t);
    expect(find.text('Demo: Functional Requirements Document'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('doc-day')));
    await settle(t);
    expect(find.text('Demo: Agent activity report, 2026-12-12'), findsOneWidget);
  });

  testWidgets('copy puts the markdown on the clipboard', (t) async {
    String? copied;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String;
      return null;
    });
    addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await openDocs(t, FakeCore(), size: tall);
    await t.tap(find.byKey(const ValueKey('copy-doc')));
    await settle(t);
    expect(copied, startsWith('# Demo: Software Requirements Specification'));
  });

  testWidgets('save asks the core to write the file and says where it went; the drawing is offered only for the DFD', (t) async {
    final core = FakeCore();
    await openDocs(t, core, size: tall);
    expect(find.byKey(const ValueKey('save-svg')), findsNothing);
    await t.tap(find.byKey(const ValueKey('save-html')));
    await settle(t);
    expect(core.saved, ['srs:html:']);
    expect(find.text('Saved to /p/.transcendence/docs/srs.html'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('doc-dfd')));
    await settle(t);
    expect(find.text('Saved to /p/.transcendence/docs/srs.html'), findsNothing, reason: 'a new document clears the old result');
    await t.tap(find.byKey(const ValueKey('save-svg')));
    await settle(t);
    expect(core.saved.last, 'dfd:svg:');
    await t.tap(find.byKey(const ValueKey('doc-day')));
    await settle(t);
    await t.tap(find.byKey(const ValueKey('save-md')));
    await settle(t);
    expect(core.saved.last, 'day:md:2026-12-12');
    expect(find.text('Saved to /p/.transcendence/docs/day-2026-12-12.md'), findsOneWidget);
  });

  testWidgets('a refusal from the core is shown in words', (t) async {
    await openDocs(t, FakeCore()..docsMode = 'empty', size: tall);
    expect(find.textContaining('the code index is empty: run `transcendence analyze` first'), findsOneWidget);
    expect(find.text('Cannot generate this document'), findsOneWidget);
  });

  testWidgets('a day with nothing recorded says so', (t) async {
    final c = await openDocs(t, FakeCore(), size: tall);
    c.read(selectedDayProvider.notifier).select('2026-12-01');
    await t.tap(find.byKey(const ValueKey('doc-day')));
    await settle(t);
    expect(find.text('No report for 2026-12-01'), findsOneWidget);
    expect(find.textContaining('nothing was recorded on 2026-12-01'), findsOneWidget);
  });

  testWidgets('offline with a copy is labelled and cannot save; offline with none says so', (t) async {
    final mirror = MemMirror();
    final core = FakeCore();
    await openDocs(t, core, size: tall, mirror: mirror);
    core.offline = true;
    await openDocs(t, core, size: tall, mirror: mirror);
    expect(find.textContaining('offline copy ·'), findsOneWidget);
    expect(find.text('Demo: Software Requirements Specification'), findsOneWidget);
    expect(find.byKey(const ValueKey('save-offline')), findsOneWidget);
    expect(t.widget<OutlinedButton>(find.byKey(const ValueKey('save-md'))).onPressed, isNull);
    await openDocs(t, FakeCore(offline: true));
    expect(find.textContaining('not in the offline copy'), findsOneWidget);
  });

  testWidgets('goldens: dark, light, narrow', (t) async {
    await openDocs(t, FakeCore(), size: tall);
    await expectLater(find.byType(TranscendenceApp), matchesGoldenFile('goldens/docs_dark.png'));
    await openDocs(t, FakeCore(), size: tall, light: true);
    await expectLater(find.byType(TranscendenceApp), matchesGoldenFile('goldens/docs_light.png'));
    await openDocs(t, FakeCore(), size: const Size(480, 2400));
    await expectLater(find.byType(TranscendenceApp), matchesGoldenFile('goldens/docs_narrow.png'));
  });
}
