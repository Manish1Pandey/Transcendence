import 'dart:math' as math;

import 'package:transcendence_dashboard/data/models.dart';
import 'package:transcendence_dashboard/features/radar/radar_layout.dart';
import 'package:flutter_test/flutter_test.dart';

RadarNode node(String path, {int lines = 100}) => RadarNode(path: path, lang: 'dart', lines: lines, symbols: 3, reads: 0, writes: 0, lastMs: null);

List<RadarNode> sample(int n) => [for (var i = 0; i < n; i++) node('lib/${['ui', 'data', 'core', 'util'][i % 4]}/f$i.dart', lines: 20 + i * 7 % 900)];

void main() {
  test('every file is placed once, inside the map bounds', () {
    final nodes = sample(300);
    final l = layoutRadar(nodes);
    expect(l.placed.length, 300);
    expect(l.placed.map((p) => p.node.path).toSet().length, 300);
    for (final p in l.placed) {
      expect(p.pos.dx - p.radius, greaterThanOrEqualTo(0));
      expect(p.pos.dy - p.radius, greaterThanOrEqualTo(0));
      expect(p.pos.dx + p.radius, lessThanOrEqualTo(l.size.width));
      expect(p.pos.dy + p.radius, lessThanOrEqualTo(l.size.height));
    }
  });

  test('no two files overlap', () {
    final l = layoutRadar(sample(250));
    for (var i = 0; i < l.placed.length; i++) {
      for (var j = i + 1; j < l.placed.length; j++) {
        final d = (l.placed[i].pos - l.placed[j].pos).distance;
        expect(d, greaterThan(l.placed[i].radius + l.placed[j].radius - 0.5), reason: '${l.placed[i].node.path} / ${l.placed[j].node.path}');
      }
    }
  });

  test('the same input always gives the same map, whatever order it arrives in', () {
    final nodes = sample(120);
    final a = layoutRadar(nodes);
    final b = layoutRadar(nodes.reversed.toList());
    expect(a.size, b.size);
    for (final p in a.placed) {
      expect(b.byPath[p.node.path]!.pos, p.pos);
    }
  });

  test('directories become clusters; when everything sits under one folder it splits by the next level', () {
    final l = layoutRadar(sample(40));
    expect(l.clusters.map((c) => c.name).toSet(), {'lib/ui', 'lib/data', 'lib/core', 'lib/util'});
    expect(l.clusters.fold<int>(0, (n, c) => n + c.count), 40);
    final flat = layoutRadar([node('a.dart'), node('b.dart'), node('lib/x.dart')]);
    expect(flat.clusters.map((c) => c.name).toSet(), {'·', 'lib'});
  });

  test('clusters do not overlap each other', () {
    final l = layoutRadar(sample(200));
    for (var i = 0; i < l.clusters.length; i++) {
      for (var j = i + 1; j < l.clusters.length; j++) {
        expect((l.clusters[i].center - l.clusters[j].center).distance, greaterThan(l.clusters[i].radius + l.clusters[j].radius));
      }
    }
  });

  test('hit finds the file under a point, prefers the nearest, and misses empty space', () {
    final l = layoutRadar(sample(60));
    final p = l.placed[17];
    expect(l.hit(p.pos)?.node.path, p.node.path);
    expect(l.hit(p.pos + Offset(p.radius + 2, 0), margin: 4) != null, isTrue);
    expect(l.hit(Offset(l.size.width + 500, -500)), isNull);
  });

  test('empty and single-file inputs are fine; bigger files draw bigger but capped', () {
    expect(layoutRadar([]).placed, isEmpty);
    final one = layoutRadar([node('main.dart')]);
    expect(one.placed.single.pos.dx, greaterThan(0));
    final r = layoutRadar([node('a/x', lines: 1), node('a/y', lines: 1000000)]);
    expect(r.placed.map((p) => p.radius).reduce(math.max), 10);
    expect(r.placed.map((p) => p.radius).reduce(math.min), greaterThanOrEqualTo(3));
  });
}
