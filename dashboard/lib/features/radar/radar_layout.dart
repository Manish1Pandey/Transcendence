import 'dart:math' as math;
import 'dart:ui';

import '../../data/models.dart';

/// A file placed on the map.
class Placed {
  const Placed(this.node, this.pos, this.radius);
  final RadarNode node;
  final Offset pos;
  final double radius;
}

/// A directory cluster: where it sits and how big it is, for its label.
class Cluster {
  const Cluster(this.name, this.center, this.radius, this.count);
  final String name;
  final Offset center;
  final double radius;
  final int count;
}

class RadarLayout {
  RadarLayout(this.placed, this.clusters, this.size)
    : byPath = {for (final p in placed) p.node.path: p};
  final List<Placed> placed;
  final List<Cluster> clusters;
  final Size size;
  final Map<String, Placed> byPath;

  /// The file under a point, or null. A small margin makes tiny dots easy to hit.
  Placed? hit(Offset at, {double margin = 4}) {
    Placed? best;
    var bestD = double.infinity;
    for (final p in placed) {
      final d = (p.pos - at).distance;
      if (d <= p.radius + margin && d < bestD) {
        best = p;
        bestD = d;
      }
    }
    return best;
  }
}

const _golden = 2.399963229728653;
const _spacing = 13.0;
const _pad = 48.0;

String _groupOf(String path, int depth) {
  final parts = path.split('/');
  if (parts.length <= depth) return '·';
  return parts.take(depth).join('/');
}

/// Deterministic layout: directories become clusters packed on an outward spiral, files fill each cluster
/// in a sunflower pattern. The same input always gives the same map, and no two files overlap.
RadarLayout layoutRadar(List<RadarNode> nodes) {
  if (nodes.isEmpty) return RadarLayout(const [], const [], const Size(1, 1));
  // Start by top-level folder; while one group holds most of the files, split that group by its next folder.
  var keyOf = {for (final n in nodes) n.path: _groupOf(n.path, 1)};
  for (var round = 0; round < 3; round++) {
    final counts = <String, int>{};
    keyOf.forEach((_, k) => counts[k] = (counts[k] ?? 0) + 1);
    final big = counts.entries.where((e) => e.value > nodes.length * 0.6 && e.value > 12).map((e) => e.key).toSet();
    if (big.isEmpty) break;
    final next = <String, String>{};
    for (final n in nodes) {
      final k = keyOf[n.path]!;
      final parts = n.path.split('/');
      final d = k == '·' ? 0 : k.split('/').length;
      next[n.path] = big.contains(k) && parts.length > d + 1 ? parts.take(d + 1).join('/') : k;
    }
    if (next.values.toSet().length == keyOf.values.toSet().length) break;
    keyOf = next;
  }
  final groups = <String, List<RadarNode>>{};
  for (final n in [...nodes]..sort((a, b) => a.path.compareTo(b.path))) {
    groups.putIfAbsent(keyOf[n.path]!, () => []).add(n);
  }
  double rOf(RadarNode n) =>
      (3 + math.sqrt(n.lines.toDouble()) / 4).clamp(3.0, 10.0);

  final built = <(String, List<Placed>, double)>[];
  final order = groups.entries.toList()
    ..sort(
      (a, b) => b.value.length.compareTo(a.value.length) != 0
          ? b.value.length.compareTo(a.value.length)
          : a.key.compareTo(b.key),
    );
  for (final g in order) {
    final list = <Placed>[];
    var radius = 0.0;
    for (var i = 0; i < g.value.length; i++) {
      final r = rOf(g.value[i]);
      final d = _spacing * math.sqrt(i + 0.5) + (r > 6 ? r - 6 : 0);
      list.add(
        Placed(
          g.value[i],
          Offset(d * math.cos(i * _golden), d * math.sin(i * _golden)),
          r,
        ),
      );
      radius = math.max(radius, d + r);
    }
    built.add((g.key, list, radius + 10));
  }

  // Pack the clusters: each goes at the first free spot along an outward spiral.
  final centers = <Offset>[];
  for (var i = 0; i < built.length; i++) {
    final r = built[i].$3;
    if (i == 0) {
      centers.add(Offset.zero);
      continue;
    }
    var t = 0.0;
    while (true) {
      final dist = 6.0 * t;
      final c = Offset(dist * math.cos(t), dist * math.sin(t));
      var free = true;
      for (var j = 0; j < i; j++) {
        if ((c - centers[j]).distance < r + built[j].$3 + 14) {
          free = false;
          break;
        }
      }
      if (free) {
        centers.add(c);
        break;
      }
      t += 0.12;
    }
  }

  var minX = double.infinity,
      minY = double.infinity,
      maxX = -double.infinity,
      maxY = -double.infinity;
  for (var i = 0; i < built.length; i++) {
    final r = built[i].$3;
    minX = math.min(minX, centers[i].dx - r);
    minY = math.min(minY, centers[i].dy - r);
    maxX = math.max(maxX, centers[i].dx + r);
    maxY = math.max(maxY, centers[i].dy + r);
  }
  final shift = Offset(_pad - minX, _pad - minY);
  final placed = <Placed>[];
  final clusters = <Cluster>[];
  for (var i = 0; i < built.length; i++) {
    final c = centers[i] + shift;
    clusters.add(Cluster(built[i].$1, c, built[i].$3, built[i].$2.length));
    for (final p in built[i].$2) {
      placed.add(Placed(p.node, p.pos + c, p.radius));
    }
  }
  return RadarLayout(
    placed,
    clusters,
    Size(maxX - minX + 2 * _pad, maxY - minY + 2 * _pad),
  );
}
