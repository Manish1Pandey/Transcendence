import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:transcendence_dashboard/core/theme/tokens.dart';

double _lin(double c) => c <= 0.03928 ? c / 12.92 : math.pow((c + 0.055) / 1.055, 2.4).toDouble();
double _lum(Color c) => 0.2126 * _lin(c.r) + 0.7152 * _lin(c.g) + 0.0722 * _lin(c.b);
double contrast(Color a, Color b) {
  final (hi, lo) = _lum(a) >= _lum(b) ? (_lum(a), _lum(b)) : (_lum(b), _lum(a));
  return (hi + 0.05) / (lo + 0.05);
}

void main() {
  test('the checker can fail: known ratios', () {
    expect(contrast(Colors.black, Colors.white), closeTo(21, 0.01));
    expect(contrast(DsPalette.dark.faint, DsPalette.dark.surface), lessThan(4.5), reason: 'faint is decorative only, and is the one role that must NOT be used for text');
    expect(contrast(const Color(0xFF777777), Colors.white), lessThan(4.5));
  });

  for (final entry in {'dark': DsPalette.dark, 'light': DsPalette.light}.entries) {
    final p = entry.value;
    group('${entry.key} palette meets WCAG AA (4.5:1) for readable text', () {
      final backgrounds = {'bg': p.bg, 'surface': p.surface, 'raised': p.raised};
      for (final b in backgrounds.entries) {
        for (final fg in {'text': p.text, 'muted': p.muted, 'accent': p.accent, 'ok': p.ok, 'warn': p.warn, 'error': p.error, 'info': p.info, 'violet': p.violet}.entries) {
          test('${fg.key} on ${b.key}', () {
            expect(contrast(fg.value, b.value), greaterThanOrEqualTo(4.5), reason: '${fg.key} on ${b.key}');
          });
        }
      }
      test('text on accent fill', () => expect(contrast(p.onAccent, p.accent), greaterThanOrEqualTo(4.5)));
    });
  }
}
