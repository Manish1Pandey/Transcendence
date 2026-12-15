import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

/// Opens a section the way a person would: from the rail, or on a narrow screen from the bottom bar or its More sheet.
Future<void> goToSection(WidgetTester t, String label) async {
  final bar = find.byType(NavigationBar);
  if (bar.evaluate().isNotEmpty) {
    final inBar = find.descendant(of: bar, matching: find.text(label));
    if (inBar.evaluate().isEmpty) {
      await t.tap(find.descendant(of: bar, matching: find.text('More')));
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      final tile = find.widgetWithText(ListTile, label);
      await t.ensureVisible(tile);
      await t.pump();
      await t.tap(tile);
    } else {
      await t.tap(inBar);
    }
  } else {
    // The rail scrolls: bring a far-down item into view the way a person would.
    await t.ensureVisible(find.text(label).first);
    await t.pump();
    await t.tap(find.text(label).first);
  }
}
