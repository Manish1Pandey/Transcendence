import 'dart:async';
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
import 'ring_layout.dart';

/// The commit being looked at (its sha); null means the newest one.
final selectedCommitProvider = NotifierProvider<SelectedCommit, String?>(SelectedCommit.new);

class SelectedCommit extends Notifier<String?> {
  @override
  String? build() => null;
  void select(String sha) => state = sha;
}

/// Whether the timeline is stepping forward by itself.
final playingProvider = NotifierProvider<Playing, bool>(Playing.new);

class Playing extends Notifier<bool> {
  @override
  bool build() => false;
  void toggle() => state = !state;
  void stop() => state = false;
}

const _stepEvery = Duration(milliseconds: 900);

/// How the code looked at each commit, and what drifted between neighbours.
class TimeTravelScreen extends HookConsumerWidget {
  const TimeTravelScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final history = ref.watch(historyProvider);
    final playing = ref.watch(playingProvider);
    final chosen = ref.watch(selectedCommitProvider);
    final t = Theme.of(context).textTheme;

    final commits = history.value?.value.commits ?? const <CommitSnap>[];
    final oldestFirst = commits.reversed.toList();
    final at = chosen == null ? -1 : oldestFirst.indexWhere((c) => c.sha == chosen);
    final index = at < 0 ? oldestFirst.length - 1 : at;

    // Playback walks from the selected commit to the newest, then stops.
    useEffect(() {
      if (!playing || oldestFirst.isEmpty) return null;
      var i = index;
      if (i >= oldestFirst.length - 1) i = -1; // at the end: start over from the oldest
      final timer = Timer.periodic(_stepEvery, (tm) {
        i++;
        if (i >= oldestFirst.length) {
          tm.cancel();
          ref.read(playingProvider.notifier).stop();
          return;
        }
        ref.read(selectedCommitProvider.notifier).select(oldestFirst[i].sha);
        if (i == oldestFirst.length - 1) {
          tm.cancel();
          ref.read(playingProvider.notifier).stop();
        }
      });
      return timer.cancel;
    }, [playing, oldestFirst.length]);

    Widget frame(Widget body, {bool cached = false, DateTime? syncedAt, HistoryReport? r}) => Padding(
          padding: const EdgeInsets.all(DsSpace.x5),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Wrap(spacing: DsSpace.x2, runSpacing: DsSpace.x2, crossAxisAlignment: WrapCrossAlignment.center, children: [
              Text('Each commit, indexed as it was then · bar height = lines of code', style: t.bodySmall),
              if (cached && syncedAt != null) DsBadge(label: 'offline copy · ${fmtTime(syncedAt.millisecondsSinceEpoch)}', tone: Tone.warn, glyph: '!'),
              if (r != null && r.pending > 0)
                OutlinedButton.icon(
                  onPressed: () => ref.invalidate(historyProvider),
                  icon: const Icon(Icons.download_for_offline_outlined, size: 18),
                  label: Text('Analyse ${r.pending} more'),
                ),
              if (r != null && r.commits.any((c) => c.snapshot != null))
                IconButton(
                  tooltip: playing ? 'Pause' : 'Play through the commits',
                  onPressed: () => ref.read(playingProvider.notifier).toggle(),
                  icon: Icon(playing ? Icons.pause_circle_outline : Icons.play_circle_outline),
                ),
              IconButton(tooltip: 'Reload', onPressed: () => ref.invalidate(historyProvider), icon: const Icon(Icons.refresh)),
            ]),
            const SizedBox(height: DsSpace.x3),
            Expanded(child: body),
          ]),
        );

    return history.when(
      loading: () => frame(const Center(child: CircularProgressIndicator())),
      error: (e, _) => frame(e is ApiUnreachable
          ? const DsNote(icon: Icons.cloud_off, title: 'Core offline, and history is not in the offline copy', body: 'Start the core to look back through the commits.')
          : DsNote(icon: Icons.error_outline, title: 'Cannot read the history', body: '$e')),
      data: (c) {
        final r = c.value;
        Widget body;
        if (!r.git) {
          body = const DsNote(icon: Icons.history_toggle_off, title: 'This project is not a git repository', body: 'Time travel reads the commits. Put the project under git and the history appears here.');
        } else if (!r.supported) {
          body = DsNote(icon: Icons.account_tree_outlined, title: 'Time travel cannot read this folder', body: r.reason ?? 'The project is not the repository root.');
        } else if (r.commits.isEmpty) {
          body = const DsNote(icon: Icons.history_toggle_off, title: 'No commits yet', body: 'Make a commit and its snapshot will appear here.');
        } else {
          body = _Body(report: r, selected: r.commits.firstWhere((x) => x.sha == oldestFirst[index].sha));
        }
        return frame(body, cached: c.fromCache, syncedAt: c.syncedAt, r: r);
      },
    );
  }
}

class _Body extends ConsumerWidget {
  const _Body({required this.report, required this.selected});
  final HistoryReport report;
  final CommitSnap selected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final oldestFirst = report.commits.reversed.toList();
    final names = <String>{for (final c in report.commits) ...?c.snapshot?.groups.map((g) => g.name)};
    final maxLines = report.commits.fold<int>(1, (m, c) => math.max(m, c.snapshot?.groups.fold<int>(0, (a, g) => math.max(a, g.lines)) ?? 0));
    final maxTotal = report.commits.fold<int>(1, (m, c) => math.max(m, c.snapshot?.lines ?? 0));

    final timeline = DsPanel(
      padding: const EdgeInsets.all(DsSpace.x3),
      child: SizedBox(
        height: 96,
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          for (final c in oldestFirst)
            Expanded(
              child: _Bar(
                commit: c,
                share: (c.snapshot?.lines ?? 0) / maxTotal,
                selected: c.sha == selected.sha,
                onTap: () {
                  ref.read(playingProvider.notifier).stop();
                  ref.read(selectedCommitProvider.notifier).select(c.sha);
                },
              ),
            ),
        ]),
      ),
    );

    final map = DsPanel(padding: EdgeInsets.zero, child: _ArchMap(commit: selected, names: names, maxLines: maxLines));
    final detail = _Detail(commit: selected, total: report.commits.length);

    return LayoutBuilder(builder: (context, box) {
      final wide = box.maxWidth >= 900;
      if (wide) {
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          timeline,
          const SizedBox(height: DsSpace.x3),
          Expanded(
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Expanded(flex: 3, child: map),
              const SizedBox(width: DsSpace.x3),
              Expanded(flex: 2, child: detail),
            ]),
          ),
        ]);
      }
      return ListView(children: [
        timeline,
        const SizedBox(height: DsSpace.x3),
        SizedBox(height: 340, child: map),
        const SizedBox(height: DsSpace.x3),
        detail,
      ]);
    });
  }
}

class _Bar extends StatelessWidget {
  const _Bar({required this.commit, required this.share, required this.selected, required this.onTap});
  final CommitSnap commit;
  final double share;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = DsTheme.of(context).p;
    final alerts = commit.drift?.alerts.length ?? 0;
    final done = commit.snapshot != null;
    final h = done ? math.max(6.0, 60 * share) : 6.0;
    return Tooltip(
      message: '${commit.shortSha} · ${commit.subject}',
      child: InkWell(
        key: ValueKey('commit-${commit.sha}'),
        borderRadius: DsRadius.mdAll,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 1.5),
          child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
            Container(width: 6, height: 6, margin: const EdgeInsets.only(bottom: 4), decoration: BoxDecoration(shape: BoxShape.circle, color: alerts > 0 ? p.warn : Colors.transparent)),
            Container(
              height: h,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(3),
                color: !done ? null : (selected ? p.accent : p.accent.withValues(alpha: 0.35)),
                border: Border.all(color: selected ? p.accent : (done ? Colors.transparent : p.faint), width: selected ? 2 : 1),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

class _Detail extends StatelessWidget {
  const _Detail({required this.commit, required this.total});
  final CommitSnap commit;
  final int total;

  @override
  Widget build(BuildContext context) {
    final p = DsTheme.of(context).p;
    final t = Theme.of(context).textTheme;
    final s = commit.snapshot;
    final d = commit.drift;
    final when = DateTime.fromMillisecondsSinceEpoch(commit.tsMs);

    String delta(int? v) => v == null ? 'baseline' : (v == 0 ? 'no change' : '${v > 0 ? '+' : ''}${fmtCount(v)} since the previous commit');

    final children = <Widget>[
      Text(commit.subject.isEmpty ? '(no message)' : commit.subject, style: t.titleMedium),
      const SizedBox(height: 4),
      Text('${commit.shortSha} · ${commit.author} · ${fmtDay(when)} ${fmtTime(commit.tsMs)}', style: TextStyle(fontFamily: DsFont.mono, fontSize: 11, color: p.muted)),
      const SizedBox(height: DsSpace.x3),
    ];

    if (s == null) {
      children.add(commit.error != null
          ? DsNote(icon: Icons.error_outline, title: 'This commit could not be indexed', body: commit.error!)
          : const DsNote(icon: Icons.hourglass_empty, title: 'Not analysed yet', body: 'Use “Analyse more” above to index the older commits.'));
    } else {
      children.addAll([
        Wrap(spacing: DsSpace.x2, runSpacing: DsSpace.x2, children: [
          SizedBox(width: 170, child: DsMetric(label: 'Files', value: fmtCount(s.files), hint: delta(d?.files))),
          SizedBox(width: 170, child: DsMetric(label: 'Lines', value: fmtCount(s.lines), hint: delta(d?.lines))),
          SizedBox(width: 170, child: DsMetric(label: 'Symbols', value: fmtCount(s.symbols), hint: delta(d?.symbols))),
          SizedBox(width: 170, child: DsMetric(label: 'Links', value: fmtCount(s.links), hint: delta(d?.links))),
        ]),
        const SizedBox(height: DsSpace.x3),
        _RulesLine(snap: s),
        const SizedBox(height: DsSpace.x3),
      ]);
      if (d == null) {
        children.add(Text('This is the oldest commit in the list, so there is nothing earlier to compare it with.', style: t.bodySmall));
      } else if (d.alerts.isEmpty && d.removedDeps.isEmpty && d.resolvedCycles.isEmpty && d.addedGroups.isEmpty && d.removedGroups.isEmpty) {
        children.add(Text('No drift: no new or removed dependencies between folders, and no cycles changed.', style: t.bodySmall));
      } else {
        children.addAll([
          Text('DRIFT', style: t.labelSmall),
          const SizedBox(height: DsSpace.x2),
          for (final a in d.alerts) _Line(icon: a.kind == 'new_cycle' || a.kind == 'rule_errors_up' || a.kind == 'rules_cannot_run' ? Icons.error_outline : Icons.warning_amber_rounded, color: a.kind == 'new_dependency' ? p.warn : p.error, text: a.detail),
          for (final x in d.removedDeps) _Line(icon: Icons.remove_circle_outline, color: p.ok, text: '${x.from} no longer depends on ${x.to}'),
          for (final x in d.resolvedCycles) _Line(icon: Icons.check_circle_outline, color: p.ok, text: 'cycle resolved: $x'),
          for (final x in d.addedGroups) _Line(icon: Icons.add_circle_outline, color: p.info, text: 'new folder: $x'),
          for (final x in d.removedGroups) _Line(icon: Icons.remove_circle_outline, color: p.muted, text: 'folder gone: $x'),
        ]);
      }
    }
    return DsPanel(child: ListView(shrinkWrap: true, children: children));
  }
}

class _RulesLine extends StatelessWidget {
  const _RulesLine({required this.snap});
  final Snapshot snap;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    if (!snap.rulesConfigured) return Text('No rules file, so no rule counts.', style: t.bodySmall);
    if (snap.rulesInvalid) return Text('The rules file cannot be read, so no rule counts.', style: t.bodySmall);
    final e = snap.ruleErrors ?? 0, w = snap.ruleWarnings ?? 0;
    return Wrap(spacing: DsSpace.x2, crossAxisAlignment: WrapCrossAlignment.center, children: [
      DsBadge(label: '$e rule ${e == 1 ? 'error' : 'errors'}', tone: e > 0 ? Tone.error : Tone.ok),
      DsBadge(label: '$w ${w == 1 ? 'warning' : 'warnings'}', tone: w > 0 ? Tone.warn : Tone.ok),
      if (snap.brokenRules > 0) DsBadge(label: '${snap.brokenRules} cannot run', tone: Tone.error, glyph: '!'),
      Text('today’s rules, run on this commit', style: t.bodySmall),
    ]);
  }
}

class _Line extends StatelessWidget {
  const _Line({required this.icon, required this.color, required this.text});
  final IconData icon;
  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: DsSpace.x2),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: DsSpace.x2),
          Expanded(child: Text(text, style: Theme.of(context).textTheme.bodyMedium)),
        ]),
      );
}

/// The folders of the project as nodes on a ring, linked by what depends on what, at one commit.
class _ArchMap extends StatelessWidget {
  const _ArchMap({required this.commit, required this.names, required this.maxLines});
  final CommitSnap commit;
  final Set<String> names;
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    final p = DsTheme.of(context).p;
    final s = commit.snapshot;
    if (s == null) return const DsNote(icon: Icons.hub_outlined, title: 'No map for this commit', body: 'It has not been analysed.');
    if (s.groups.isEmpty) return const DsNote(icon: Icons.hub_outlined, title: 'No code in this commit', body: 'Nothing in a supported language was found.');
    final fresh = {for (final x in commit.drift?.newDeps ?? const <GroupDep>[]) '${x.from}>${x.to}'};
    return Stack(children: [
      Positioned.fill(
        child: CustomPaint(
          painter: _ArchPainter(snap: s, positions: ringLayout(names), maxLines: maxLines, fresh: fresh, p: p),
        ),
      ),
      Positioned(
        left: DsSpace.x3,
        bottom: DsSpace.x3,
        child: Wrap(spacing: DsSpace.x3, children: [
          _Key(color: p.accent, label: 'depends on'),
          _Key(color: p.warn, label: 'new this commit'),
          _Key(color: p.error, label: 'in a cycle'),
        ]),
      ),
    ]);
  }
}

class _Key extends StatelessWidget {
  const _Key({required this.color, required this.label});
  final Color color;
  final String label;
  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        Container(width: 14, height: 3, color: color),
        const SizedBox(width: 6),
        Text(label, style: Theme.of(context).textTheme.bodySmall),
      ]);
}

class _ArchPainter extends CustomPainter {
  _ArchPainter({required this.snap, required this.positions, required this.maxLines, required this.fresh, required this.p});
  final Snapshot snap;
  final Map<String, Offset> positions;
  final int maxLines;
  final Set<String> fresh;
  final DsPalette p;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = math.max(10.0, math.min(size.width, size.height) / 2 - 56);
    Offset at(String n) => c + (positions[n] ?? Offset.zero) * r;
    double rad(SnapGroup g) => 9 + 19 * math.sqrt(g.lines / math.max(1, maxLines));

    canvas.drawCircle(c, r, Paint()..style = PaintingStyle.stroke..strokeWidth = 1..color = p.border);
    final present = {for (final g in snap.groups) g.name: g};
    final cyc = snap.inCycle;

    for (final d in snap.deps) {
      final a = present[d.from], b = present[d.to];
      if (a == null || b == null) continue;
      final pa = at(d.from), pb = at(d.to);
      final isNew = fresh.contains('${d.from}>${d.to}');
      final isCycle = cyc.contains(d.from) && cyc.contains(d.to);
      final color = isCycle ? p.error : (isNew ? p.warn : p.accent.withValues(alpha: 0.55));
      final dir = pb - pa;
      if (dir.distance < 1) continue;
      final u = dir / dir.distance;
      final from = pa + u * rad(a), to = pb - u * (rad(b) + 3);
      final mid = Offset.lerp(from, to, 0.5)! + Offset(-u.dy, u.dx) * 14 + (c - Offset.lerp(from, to, 0.5)!) * 0.1;
      final path = Path()..moveTo(from.dx, from.dy)..quadraticBezierTo(mid.dx, mid.dy, to.dx, to.dy);
      canvas.drawPath(path, Paint()..style = PaintingStyle.stroke..strokeWidth = (1 + math.log(d.weight + 1)).clamp(1.0, 4.0)..color = color);
      final tip = to, back = (mid - to) / math.max(1, (mid - to).distance);
      final side = Offset(-back.dy, back.dx);
      canvas.drawPath(Path()..moveTo(tip.dx, tip.dy)..lineTo(tip.dx + back.dx * 9 + side.dx * 4, tip.dy + back.dy * 9 + side.dy * 4)..lineTo(tip.dx + back.dx * 9 - side.dx * 4, tip.dy + back.dy * 9 - side.dy * 4)..close(), Paint()..color = color);
    }

    for (final g in snap.groups) {
      final o = at(g.name);
      final inCycle = cyc.contains(g.name);
      final col = inCycle ? p.error : p.accent;
      canvas.drawCircle(o, rad(g), Paint()..color = col.withValues(alpha: 0.22));
      canvas.drawCircle(o, rad(g), Paint()..style = PaintingStyle.stroke..strokeWidth = 1.5..color = col);
      final tp = TextPainter(
        text: TextSpan(text: g.name == '.' ? '(top level)' : g.name, style: TextStyle(fontFamily: DsFont.mono, fontSize: 11, color: p.text)),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: 130);
      final below = o.dy >= c.dy;
      tp.paint(canvas, Offset(o.dx - tp.width / 2, below ? o.dy + rad(g) + 4 : o.dy - rad(g) - 4 - tp.height));
    }
  }

  @override
  bool shouldRepaint(_ArchPainter old) => old.snap != snap || old.positions != positions || old.fresh != fresh || old.p != p;
}
