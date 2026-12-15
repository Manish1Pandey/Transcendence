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

/// The commit whose files are open; null shows none.
final openCommitProvider = NotifierProvider<OpenCommit, String?>(OpenCommit.new);

class OpenCommit extends Notifier<String?> {
  @override
  String? build() => null;
  void toggle(String sha) => state = state == sha ? null : sha;
}

String _lines(int? ins, int? del) => ins == null || del == null ? 'binary' : '+$ins −$del';

/// What the agents did to the code on one day, set against what git shows: files each actor read and changed,
/// the commits made that day, and the uncommitted diff. A change git shows nothing for is said to be exactly that.
class CodeScreen extends HookConsumerWidget {
  const CodeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final day = ref.watch(selectedDayProvider);
    useDayAutoRefresh(ref, day);
    final code = ref.watch(dayCodeProvider(day));

    Widget frame(Widget body, {Widget? trailing}) => Padding(
          padding: const EdgeInsets.all(DsSpace.x5),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            DayHeader(day: day, trailing: trailing),
            const SizedBox(height: DsSpace.x3),
            Expanded(child: body),
          ]),
        );

    return code.when(
      loading: () => frame(const Center(child: CircularProgressIndicator())),
      error: (e, _) => frame(e is ApiUnreachable
          ? const DsNote(icon: Icons.cloud_off, title: 'Core offline, and this day is not in the offline copy', body: 'Start the core to see the code activity.')
          : DsNote(icon: Icons.error_outline, title: 'Cannot load the code activity', body: '$e')),
      data: (c) {
        final trailing = c.fromCache ? Padding(padding: const EdgeInsets.only(right: DsSpace.x2), child: DsBadge(label: 'offline copy · ${fmtTime(c.syncedAt.millisecondsSinceEpoch)}', tone: Tone.warn, glyph: '!')) : null;
        return frame(_Body(d: c.value), trailing: trailing);
      },
    );
  }
}

class _Body extends StatelessWidget {
  const _Body({required this.d});
  final CodeDay d;

  @override
  Widget build(BuildContext context) {
    final g = d.git;
    return ListView(children: [
      Wrap(spacing: DsSpace.x3, runSpacing: DsSpace.x3, children: [
        SizedBox(width: 170, child: DsMetric(label: 'Files read', value: fmtCount(d.filesRead), hint: d.outsideProject > 0 ? '${d.outsideProject} outside the project' : null)),
        SizedBox(width: 170, child: DsMetric(label: 'Files changed', value: fmtCount(d.filesChanged))),
        SizedBox(width: 170, child: DsMetric(label: 'Commits', value: fmtCount(g.commits.length), unavailable: !g.supported, hint: g.supported ? 'made this day' : null)),
        SizedBox(width: 170, child: DsMetric(label: 'Uncommitted', value: fmtCount(g.working?.count ?? 0), unavailable: !g.supported, hint: g.supported ? '${d.uncommittedByAgents} changed by agents' : null)),
      ]),
      const SizedBox(height: DsSpace.x4),
      if (!g.supported) DsNote(icon: Icons.account_tree_outlined, title: 'Git is not read for this project', body: '${g.reason ?? 'unknown'}. Agent activity is still listed below; what git shows for each file is not.'),
      if (g.supported) ...[
        _Commits(g: g),
        const SizedBox(height: DsSpace.x3),
        _Working(g: g, d: d),
        const SizedBox(height: DsSpace.x3),
      ],
      _Actors(d: d),
    ]);
  }
}

class _Commits extends ConsumerWidget {
  const _Commits({required this.g});
  final GitDay g;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = DsTheme.of(context).p;
    final t = Theme.of(context).textTheme;
    final open = ref.watch(openCommitProvider);
    return DsPanel(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('COMMITS THIS DAY · ${g.branch} @ ${g.head}', style: t.labelSmall),
        const SizedBox(height: DsSpace.x2),
        if (g.commits.isEmpty) Text('No commit was made on this day.', style: t.bodyMedium),
        for (final c in g.commits) ...[
          InkWell(
            key: Key('commit-${c.sha.substring(0, 7)}'),
            onTap: () => ref.read(openCommitProvider.notifier).toggle(c.sha),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(children: [
                Text(c.sha.substring(0, 7), style: TextStyle(fontFamily: DsFont.mono, fontSize: 12, color: p.accent)),
                const SizedBox(width: DsSpace.x2),
                Expanded(child: Text(c.subject, style: t.bodyMedium, overflow: TextOverflow.ellipsis)),
                const SizedBox(width: DsSpace.x2),
                Text('${fmtTime(c.tsMs)} · ${c.author} · ${c.files} ${c.files == 1 ? 'file' : 'files'} · ${_lines(c.ins, c.del)}', style: t.bodySmall),
              ]),
            ),
          ),
          if (open == c.sha) ...[
            for (final f in c.items)
              Padding(
                padding: const EdgeInsets.only(left: DsSpace.x4, bottom: 2),
                child: Row(children: [
                  Expanded(child: Text(f.path, style: TextStyle(fontFamily: DsFont.mono, fontSize: 12, color: p.text), overflow: TextOverflow.ellipsis)),
                  Text(_lines(f.ins, f.del), style: t.bodySmall),
                ]),
              ),
            if (c.files > c.items.length) Padding(padding: const EdgeInsets.only(left: DsSpace.x4), child: Text('Showing ${c.items.length} of ${c.files} files', style: t.bodySmall)),
          ],
        ],
      ]),
    );
  }
}

class _Working extends StatelessWidget {
  const _Working({required this.g, required this.d});
  final GitDay g;
  final CodeDay d;

  @override
  Widget build(BuildContext context) {
    final p = DsTheme.of(context).p;
    final t = Theme.of(context).textTheme;
    final w = g.working;
    final byAgent = {for (final a in d.actors) for (final f in a.files) if (f.writes > 0) f.path};
    return DsPanel(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('UNCOMMITTED NOW${w == null || w.count == 0 ? '' : ' · ${w.count} files · ${_lines(w.ins, w.del)}'}', style: t.labelSmall),
        const SizedBox(height: DsSpace.x2),
        if (w == null || w.count == 0) Text('The working tree matches the last commit.', style: t.bodyMedium),
        if (w != null)
          for (final i in w.items)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(children: [
                SizedBox(width: 84, child: Text(i.status, style: t.bodySmall)),
                Expanded(child: Text(i.path, style: TextStyle(fontFamily: DsFont.mono, fontSize: 12, color: p.text), overflow: TextOverflow.ellipsis)),
                if (byAgent.contains(i.path)) const Padding(padding: EdgeInsets.only(right: DsSpace.x2), child: DsBadge(label: 'agent changed it', tone: Tone.accent)),
                Text(i.status == 'untracked' ? 'lines not counted' : _lines(i.ins, i.del), style: t.bodySmall),
              ]),
            ),
        if (w != null && w.truncated) Text('Showing the first ${w.items.length} of ${w.count} files', style: t.bodySmall),
        const SizedBox(height: DsSpace.x1),
        Text('This is the state right now, not at the end of the selected day.', style: t.bodySmall),
      ]),
    );
  }
}

class _Actors extends StatelessWidget {
  const _Actors({required this.d});
  final CodeDay d;

  @override
  Widget build(BuildContext context) {
    final p = DsTheme.of(context).p;
    final t = Theme.of(context).textTheme;
    if (d.actors.isEmpty) return const DsNote(icon: Icons.description_outlined, title: 'No file activity', body: 'No agent read or changed a file on this day.');
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('BY AGENT', style: t.labelSmall),
      const SizedBox(height: DsSpace.x2),
      for (final a in d.actors)
        Padding(
          padding: const EdgeInsets.only(bottom: DsSpace.x3),
          child: DsPanel(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(child: Text(a.actor, style: t.titleSmall)),
                Text('${a.reads} read · ${a.changes} changed', style: t.bodySmall),
              ]),
              const SizedBox(height: DsSpace.x2),
              for (final f in a.files)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(children: [
                    Expanded(child: Text(f.path, style: TextStyle(fontFamily: DsFont.mono, fontSize: 12, color: f.inProject ? p.text : p.muted), overflow: TextOverflow.ellipsis)),
                    if (!f.inProject) const Padding(padding: EdgeInsets.only(right: DsSpace.x2), child: DsBadge(label: 'outside project', tone: Tone.warn)),
                    if (f.state != null) Padding(padding: const EdgeInsets.only(right: DsSpace.x2), child: _state(f.state!)),
                    Text(f.writes > 0 ? '${f.writes}× changed${f.reads > 0 ? ' · ${f.reads}× read' : ''}' : '${f.reads}× read', style: t.bodySmall),
                  ]),
                ),
              if (a.truncated) Text('Showing the first ${a.files.length} files', style: t.bodySmall),
            ]),
          ),
        ),
      if (d.actorsTotal > d.actors.length) Text('Showing ${d.actors.length} of ${d.actorsTotal} agents', style: t.bodySmall),
      Text('"no difference in git" means the agent edited the file but git shows no change: it was reverted, or the change was committed on another day.', style: t.bodySmall),
    ]);
  }

  Widget _state(String s) => switch (s) {
        'uncommitted' => const DsBadge(label: 'uncommitted', tone: Tone.warn),
        'committed' => const DsBadge(label: 'committed this day', tone: Tone.ok, glyph: '✓'),
        _ => const DsBadge(label: 'no difference in git'),
      };
}
