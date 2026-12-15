import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:transcendence_dashboard/core/theme/theme.dart';
import 'package:transcendence_dashboard/core/theme/tokens.dart';
import 'package:transcendence_dashboard/core/ui/ds_badge.dart';
import 'package:transcendence_dashboard/core/ui/ds_metric.dart';
import 'package:transcendence_dashboard/core/ui/ds_panel.dart';

import '../support/fonts.dart';

Widget sheet(ThemeData theme) => MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: theme,
      home: Builder(builder: (context) {
        final t = Theme.of(context).textTheme;
        return Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(DsSpace.x5),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Transcendence', style: t.displaySmall),
              const SizedBox(height: DsSpace.x1),
              Text('Every input, process and output of every component.', style: t.bodyMedium),
              const SizedBox(height: DsSpace.x5),
              IntrinsicHeight(
                child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: const [
                  Expanded(child: DsMetric(label: 'Events today', value: '3,549', hint: '14 sessions')),
                  SizedBox(width: DsSpace.x3),
                  Expanded(child: DsMetric(label: 'Tool calls', value: '1,630', hint: '19 errors')),
                  SizedBox(width: DsSpace.x3),
                  Expanded(child: DsMetric(label: 'Token spend', value: '', unavailable: true, hint: 'no usage source connected')),
                ]),
              ),
              const SizedBox(height: DsSpace.x4),
              DsPanel(
                glow: true,
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Live', style: t.titleLarge),
                  const SizedBox(height: DsSpace.x3),
                  Wrap(spacing: DsSpace.x2, runSpacing: DsSpace.x2, children: [
                    for (final tr in Trust.values) TrustBadge(tr),
                    const DsBadge(label: 'agent', tone: Tone.accent),
                    const DsBadge(label: 'subagent', tone: Tone.violet),
                    const DsBadge(label: 'blocked', tone: Tone.error),
                  ]),
                  const SizedBox(height: DsSpace.x3),
                  Text('impact(validate) → 2 affected', style: TextStyle(fontFamily: DsFont.mono, fontSize: 13, color: DsTheme.of(context).p.text)),
                  Text('src/pay/charge.dart:42-77', style: t.bodySmall),
                ]),
              ),
            ]),
          ),
        );
      }),
    );

void main() {
  setUpAll(loadAppFonts);

  for (final entry in {'dark': darkTheme, 'light': lightTheme}.entries) {
    testWidgets('design system sheet renders (${entry.key})', (tester) async {
      tester.view.physicalSize = const Size(900, 520);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(sheet(entry.value));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/design_system_${entry.key}.png'));
    });
  }

  testWidgets('trust badges carry a text label and a glyph, never colour alone', (tester) async {
    await tester.pumpWidget(sheet(darkTheme));
    for (final label in ['parsed', 'inferred', 'ambiguous', 'external']) {
      expect(find.text(label), findsOneWidget);
    }
    for (final glyph in ['✓', '≈', '?', '↗']) {
      expect(find.text(glyph), findsOneWidget);
    }
  });

  testWidgets('unavailable metric says so instead of showing a number', (tester) async {
    await tester.pumpWidget(sheet(darkTheme));
    expect(find.text('not available'), findsOneWidget);
  });
}
