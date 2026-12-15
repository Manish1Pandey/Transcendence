import 'dart:math' as math;

import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/theme/theme.dart';
import '../../core/theme/tokens.dart';
import '../../core/ui/ds_badge.dart';
import '../../core/ui/ds_metric.dart';
import '../../core/ui/ds_note.dart';
import '../../core/ui/ds_panel.dart';
import '../../data/api_client.dart';
import '../../data/models.dart';
import '../../data/providers.dart';
import '../day/day_header.dart';
import '../day/day_state.dart';
import 'radar_layout.dart';

/// The file whose neighbours are shown; null shows none.
final selectedNodeProvider = NotifierProvider<SelectedNode, String?>(
  SelectedNode.new,
);

class SelectedNode extends Notifier<String?> {
  @override
  String? build() => null;
  void select(String? path) => state = path == state ? null : path;
}

/// The code as a map: every indexed file a dot, grouped by folder, linked by calls between files.
/// Files the agents read or changed on the selected day light up.
class RadarScreen extends HookConsumerWidget {
  const RadarScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final day = ref.watch(selectedDayProvider);
    useDayAutoRefresh(ref, day);
    final radar = ref.watch(dayRadarProvider(day));

    Widget frame(Widget body, {Widget? trailing}) => Padding(
      padding: const EdgeInsets.all(DsSpace.x5),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DayHeader(day: day, trailing: trailing),
          const SizedBox(height: DsSpace.x3),
          Expanded(child: body),
        ],
      ),
    );

    return radar.when(
      loading: () => frame(const Center(child: CircularProgressIndicator())),
      error: (e, _) => frame(
        e is ApiUnreachable
            ? DsNote(
                icon: Icons.cloud_off,
                title: 'Core offline, and this map is not in the offline copy',
                body:
                    'Start the core to load the code map for ${prettyDay(day)}.',
              )
            : DsNote(
                icon: Icons.error_outline,
                title: 'Cannot load the map',
                body: '$e',
              ),
      ),
      data: (c) {
        final trailing = c.fromCache
            ? Padding(
                padding: const EdgeInsets.only(right: DsSpace.x2),
                child: DsBadge(
                  label:
                      'offline copy · ${fmtTime(c.syncedAt.millisecondsSinceEpoch)}',
                  tone: Tone.warn,
                  glyph: '!',
                ),
              )
            : null;
        if (c.value.nodes.isEmpty) {
          return frame(
            const DsNote(
              icon: Icons.hub_outlined,
              title: 'No code indexed',
              body: 'The code index is empty. Run `transcendence analyze` in the project, then reload.',
            ),
            trailing: trailing,
          );
        }
        return frame(_Body(map: c.value), trailing: trailing);
      },
    );
  }
}

class _Body extends HookConsumerWidget {
  const _Body({required this.map});
  final RadarMap map;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final layout = useMemoized(() => layoutRadar(map.nodes), [map]);
    final selected = ref.watch(selectedNodeProvider);
    final wide = MediaQuery.sizeOf(context).width >= 1000;
    final writes = map.nodes.where((n) => n.writes > 0).length;
    final t = Theme.of(context).textTheme;

    final tiles = LayoutBuilder(
      builder: (_, box) {
        final cards = [
          DsMetric(
            label: 'Files on the map',
            value: fmtCount(map.nodes.length),
            hint: map.truncated
                ? 'of ${fmtCount(map.filesIndexed)} indexed'
                : 'every indexed file',
          ),
          DsMetric(
            label: 'Touched that day',
            value: fmtCount(map.touched),
            hint: 'read or changed by an agent',
          ),
          DsMetric(
            label: 'Changed',
            value: fmtCount(writes),
            hint: 'files edited or written',
          ),
          DsMetric(
            label: 'Links',
            value: fmtCount(map.edges.length),
            hint: 'between files',
          ),
        ];
        if (box.maxWidth < 700) {
          return Wrap(
            spacing: DsSpace.x3,
            runSpacing: DsSpace.x3,
            children: [
              for (final c in cards)
                SizedBox(width: (box.maxWidth - DsSpace.x3) / 2, child: c),
            ],
          );
        }
        return Row(
          children: [
            for (var i = 0; i < cards.length; i++) ...[
              if (i > 0) const SizedBox(width: DsSpace.x3),
              Expanded(child: cards[i]),
            ],
          ],
        );
      },
    );

    final canvas = _Canvas(map: map, layout: layout, selected: selected);
    final panel = _NodePanel(map: map, layout: layout, selected: selected);
    final notes = [
      if (map.outsideRoot > 0)
        '${map.outsideRoot} touched outside this project',
      if (map.notIndexed > 0)
        '${map.notIndexed} touched in the project but not indexed',
      if (map.truncated) 'map shows the most connected and touched files',
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        tiles,
        const SizedBox(height: DsSpace.x3),
        Expanded(
          child: wide
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: canvas),
                    const SizedBox(width: DsSpace.x3),
                    SizedBox(width: 320, child: panel),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(flex: 3, child: canvas),
                    const SizedBox(height: DsSpace.x3),
                    Expanded(flex: 2, child: panel),
                  ],
                ),
        ),
        const SizedBox(height: DsSpace.x2),
        Row(
          children: [
            const _Key(color: Color(0xFF2DD4BF), label: 'read'),
            const SizedBox(width: DsSpace.x3),
            const _Key(color: Color(0xFFF59E0B), label: 'changed'),
            const SizedBox(width: DsSpace.x3),
            Expanded(
              child: Text(
                ['link ~ = some links inferred', ...notes].join(' · '),
                style: t.bodySmall,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _Key extends StatelessWidget {
  const _Key({required this.color, required this.label});
  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 10,
        height: 10,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      ),
      const SizedBox(width: DsSpace.x1),
      Text(label, style: Theme.of(context).textTheme.bodySmall),
    ],
  );
}

class _Canvas extends HookConsumerWidget {
  const _Canvas({
    required this.map,
    required this.layout,
    required this.selected,
  });
  final RadarMap map;
  final RadarLayout layout;
  final String? selected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = DsTheme.of(context).p;
    final controller = useMemoized(TransformationController.new);
    useEffect(() => controller.dispose, [controller]);

    return DsPanel(
      padding: EdgeInsets.zero,
      child: ClipRRect(
        borderRadius: DsRadius.lgAll,
        child: LayoutBuilder(
          builder: (_, box) {
            return _Fit(
              controller: controller,
              layout: layout,
              view: box.biggest,
              child: Semantics(
                label:
                    'Code map: ${map.nodes.length} files, ${map.touched} touched',
                child: InteractiveViewer(
                  transformationController: controller,
                  constrained: false,
                  minScale: 0.05,
                  maxScale: 8,
                  boundaryMargin: const EdgeInsets.all(2000),
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapUp: (d) {
                      final hit = layout.hit(d.localPosition);
                      ref
                          .read(selectedNodeProvider.notifier)
                          .select(hit?.node.path);
                    },
                    child: CustomPaint(
                      size: layout.size,
                      painter: _RadarPainter(
                        map: map,
                        layout: layout,
                        selected: selected,
                        p: p,
                        textStyle: Theme.of(context).textTheme.labelSmall!,
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Fits the whole map into the view whenever the map or the view size changes; pan and zoom are then free.
class _Fit extends HookWidget {
  const _Fit({
    required this.controller,
    required this.layout,
    required this.view,
    required this.child,
  });
  final TransformationController controller;
  final RadarLayout layout;
  final Size view;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    useEffect(() {
      final fit = math
          .min(view.width / layout.size.width, view.height / layout.size.height)
          .clamp(0.05, 2.0);
      controller.value = Matrix4.identity()
        ..translateByDouble(
          (view.width - layout.size.width * fit) / 2,
          (view.height - layout.size.height * fit) / 2,
          0,
          1,
        )
        ..scaleByDouble(fit, fit, 1, 1);
      return null;
    }, [layout, view]);
    return child;
  }
}

const _readColor = Color(0xFF2DD4BF);
const _writeColor = Color(0xFFF59E0B);

class _RadarPainter extends CustomPainter {
  _RadarPainter({
    required this.map,
    required this.layout,
    required this.selected,
    required this.p,
    required this.textStyle,
  });
  final RadarMap map;
  final RadarLayout layout;
  final String? selected;
  final DsPalette p;
  final TextStyle textStyle;

  @override
  void paint(Canvas canvas, Size size) {
    // Radar rings around the middle of the map.
    final c = Offset(size.width / 2, size.height / 2);
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = p.border.withValues(alpha: 0.5);
    final reach =
        math.sqrt(size.width * size.width + size.height * size.height) / 2;
    for (var r = reach / 5; r <= reach; r += reach / 5) {
      canvas.drawCircle(c, r, ring);
    }
    canvas.drawLine(Offset(0, c.dy), Offset(size.width, c.dy), ring);
    canvas.drawLine(Offset(c.dx, 0), Offset(c.dx, size.height), ring);

    final related = <String>{};
    if (selected != null) {
      for (final e in map.edges) {
        if (e.from == selected) related.add(e.to);
        if (e.to == selected) related.add(e.from);
      }
    }

    // Links: faint by default, bright when they touch a lit or selected file.
    for (final e in map.edges) {
      final a = layout.byPath[e.from], b = layout.byPath[e.to];
      if (a == null || b == null) continue;
      final onSel =
          selected != null && (e.from == selected || e.to == selected);
      final lit = a.node.touched || b.node.touched;
      final paint = Paint()
        ..strokeWidth = onSel ? 1.8 : (lit ? 1.1 : 0.6)
        ..color = (onSel ? p.accent : (lit ? p.info : p.faint)).withValues(
          alpha: onSel ? 0.95 : (lit ? 0.45 : 0.18),
        );
      if (e.inferred) {
        // Dashed: inferred links are drawn differently from parsed ones.
        final len = (b.pos - a.pos).distance;
        final dir = len == 0 ? Offset.zero : (b.pos - a.pos) / len;
        for (var s = 0.0; s < len; s += 8) {
          canvas.drawLine(
            a.pos + dir * s,
            a.pos + dir * math.min(s + 4, len),
            paint,
          );
        }
      } else {
        canvas.drawLine(a.pos, b.pos, paint);
      }
    }

    for (final cl in layout.clusters) {
      final tp = TextPainter(
        text: TextSpan(
          text: cl.name,
          style: textStyle.copyWith(color: p.faint, fontSize: 10),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: math.max(40, cl.radius * 2));
      tp.paint(
        canvas,
        Offset(cl.center.dx - tp.width / 2, cl.center.dy - cl.radius - 12),
      );
    }

    for (final n in layout.placed) {
      final node = n.node;
      final isSel = node.path == selected;
      final dim = selected != null && !isSel && !related.contains(node.path);
      if (node.touched) {
        final color = node.writes > 0 ? _writeColor : _readColor;
        canvas.drawCircle(
          n.pos,
          n.radius + 5,
          Paint()
            ..color = color.withValues(alpha: 0.18)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
        );
        canvas.drawCircle(n.pos, n.radius, Paint()..color = color);
      } else {
        canvas.drawCircle(
          n.pos,
          n.radius,
          Paint()
            ..color = (dim
                ? p.faint.withValues(alpha: 0.25)
                : p.muted.withValues(alpha: 0.55)),
        );
      }
      if (isSel || related.contains(node.path)) {
        canvas.drawCircle(
          n.pos,
          n.radius + 2.5,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = isSel ? 2 : 1.2
            ..color = isSel ? p.text : p.accent,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_RadarPainter old) =>
      old.map != map ||
      old.layout != layout ||
      old.selected != selected ||
      old.p != p;
}

class _NodePanel extends ConsumerWidget {
  const _NodePanel({
    required this.map,
    required this.layout,
    required this.selected,
  });
  final RadarMap map;
  final RadarLayout layout;
  final String? selected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = DsTheme.of(context).p;
    final t = Theme.of(context).textTheme;
    final node = selected == null ? null : layout.byPath[selected]?.node;
    if (node == null) {
      return DsPanel(
        child: Center(
          child: Text(
            'Tap a file to see what it links to and whether an agent touched it. Drag to pan, pinch or scroll to zoom.',
            textAlign: TextAlign.center,
            style: t.bodyMedium?.copyWith(color: p.muted),
          ),
        ),
      );
    }
    final out = map.edges.where((e) => e.from == node.path).toList();
    final inn = map.edges.where((e) => e.to == node.path).toList();

    Widget links(
      String title,
      List<RadarEdge> es,
      String Function(RadarEdge) other,
    ) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title.toUpperCase(), style: t.labelSmall),
        const SizedBox(height: DsSpace.x1),
        if (es.isEmpty) Text('none', style: t.bodySmall),
        for (final e in es.take(30))
          InkWell(
            onTap: () =>
                ref.read(selectedNodeProvider.notifier).select(other(e)),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Text(
                '${e.inferred ? '~ ' : ''}${other(e)}  ×${e.weight}',
                style: TextStyle(
                  fontFamily: DsFont.mono,
                  fontSize: 11,
                  color: p.muted,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
        if (es.length > 30)
          Text('and ${es.length - 30} more', style: t.bodySmall),
        const SizedBox(height: DsSpace.x3),
      ],
    );

    return DsPanel(
      child: ListView(
        children: [
          SelectableText(
            node.path,
            style: TextStyle(
              fontFamily: DsFont.mono,
              fontSize: 13,
              color: p.text,
            ),
          ),
          const SizedBox(height: DsSpace.x2),
          Wrap(
            spacing: DsSpace.x2,
            runSpacing: DsSpace.x2,
            children: [
              DsBadge(label: node.lang),
              DsBadge(label: '${fmtCount(node.lines)} lines'),
              DsBadge(label: '${node.symbols} symbols'),
              if (node.reads > 0)
                DsBadge(label: 'read ×${node.reads}', tone: Tone.accent),
              if (node.writes > 0)
                DsBadge(label: 'changed ×${node.writes}', tone: Tone.warn),
              if (!node.touched) const DsBadge(label: 'not touched that day'),
            ],
          ),
          if (node.lastMs != null)
            Padding(
              padding: const EdgeInsets.only(top: DsSpace.x2),
              child: Text(
                'last touched ${fmtTime(node.lastMs!)}',
                style: t.bodySmall,
              ),
            ),
          const SizedBox(height: DsSpace.x3),
          links('Calls into', out, (e) => e.to),
          links('Called from', inn, (e) => e.from),
        ],
      ),
    );
  }
}
