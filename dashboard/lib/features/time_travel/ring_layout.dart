import 'dart:math' as math;
import 'dart:ui';

/// Stable positions for architecture groups on a ring, in unit coordinates (-1..1).
/// Positions depend only on the sorted names, so a group keeps its place from commit to commit
/// and the map reads as one thing changing, not as different pictures.
Map<String, Offset> ringLayout(Iterable<String> names) {
  final sorted = names.toSet().toList()..sort();
  final n = sorted.length;
  return {
    for (var i = 0; i < n; i++)
      sorted[i]: n == 1 ? Offset.zero : Offset(math.cos(-math.pi / 2 + 2 * math.pi * i / n), math.sin(-math.pi / 2 + 2 * math.pi * i / n)),
  };
}
