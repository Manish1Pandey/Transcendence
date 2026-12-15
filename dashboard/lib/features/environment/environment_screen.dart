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
import '../tools/tools_screen.dart' show openRequest;

/// Days covered, ending at the selected day.
final environmentDaysProvider = NotifierProvider<EnvironmentDays, int>(EnvironmentDays.new);

class EnvironmentDays extends Notifier<int> {
  @override
  int build() => 7;
  void set(int days) => state = days;
}

String _stamp(int ms) => '${fmtDay(DateTime.fromMillisecondsSinceEpoch(ms))} ${fmtTime(ms)}';

/// The toolchains the project uses and the agents ran, and the files that configure the agent. A config change is dated
/// when Transcendence noticed it; an agent's own edit is dated exactly. What changed inside a file is not kept.
class EnvironmentScreen extends HookConsumerWidget {
  const EnvironmentScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final day = ref.watch(selectedDayProvider);
    useDayAutoRefresh(ref, day);
    final days = ref.watch(environmentDaysProvider);
    final env = ref.watch(environmentProvider((to: day, days: days)));
    final t = Theme.of(context).textTheme;

    Widget frame(Widget body, {Widget? trailing}) => Padding(
          padding: const EdgeInsets.all(DsSpace.x5),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            DayHeader(day: day, trailing: trailing),
            const SizedBox(height: DsSpace.x3),
            Row(children: [
              Text('RANGE', style: t.labelSmall),
              const SizedBox(width: DsSpace.x3),
              for (final r in const [7, 30]) ...[
                ChoiceChip(label: Text('Last $r days'), selected: days == r, onSelected: (_) => ref.read(environmentDaysProvider.notifier).set(r)),
                const SizedBox(width: DsSpace.x2),
              ],
            ]),
            const SizedBox(height: DsSpace.x3),
            Expanded(child: body),
          ]),
        );

    return env.when(
      loading: () => frame(const Center(child: CircularProgressIndicator())),
      error: (e, _) => frame(e is ApiUnreachable
          ? const DsNote(icon: Icons.cloud_off, title: 'Core offline, and this range is not in the offline copy', body: 'Start the core to see the environment. It reads files and runs version checks, so it has no offline copy of its own beyond the last range you viewed.')
          : DsNote(icon: Icons.error_outline, title: 'Cannot load the environment', body: '$e')),
      data: (c) {
        final trailing = c.fromCache ? Padding(padding: const EdgeInsets.only(right: DsSpace.x2), child: DsBadge(label: 'offline copy · ${fmtTime(c.syncedAt.millisecondsSinceEpoch)}', tone: Tone.warn, glyph: '!')) : null;
        return frame(_Body(r: c.value), trailing: trailing);
      },
    );
  }
}

class _Body extends ConsumerWidget {
  const _Body({required this.r});
  final EnvironmentReport r;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = DsTheme.of(context).p;
    final t = Theme.of(context).textTheme;
    final present = r.config.where((f) => f.exists).length;
    final changed = r.config.fold<int>(0, (n, f) => n + f.changes);
    return ListView(children: [
      Wrap(spacing: DsSpace.x3, runSpacing: DsSpace.x3, children: [
        SizedBox(width: 170, child: DsMetric(label: 'Toolchains', value: '${r.toolchains.length}')),
        SizedBox(width: 170, child: DsMetric(label: 'Shell commands', value: fmtCount(r.shellCalls))),
        SizedBox(width: 170, child: DsMetric(label: 'Config files', value: '$present', hint: 'of ${r.config.length} watched')),
        SizedBox(width: 170, child: DsMetric(label: 'Config changes', value: '$changed', hint: 'seen since watching')),
        SizedBox(width: 170, child: DsMetric(label: 'Agent edits', value: '${r.editsTotal}', hint: 'to config files')),
      ]),
      const SizedBox(height: DsSpace.x4),
      Text('TOOLCHAINS', style: t.labelSmall),
      const SizedBox(height: DsSpace.x2),
      DsPanel(
        padding: const EdgeInsets.symmetric(vertical: DsSpace.x2),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (r.toolchains.isEmpty) Padding(padding: const EdgeInsets.all(DsSpace.x3), child: Text('No manifest in the project and no known command run in this range.', style: t.bodySmall)),
          for (final tc in r.toolchains) _ToolchainRow(key: ValueKey('toolchain-${tc.name}'), tc: tc),
        ]),
      ),
      if (r.otherCommands.isNotEmpty) ...[
        const SizedBox(height: DsSpace.x3),
        Text('OTHER COMMANDS AGENTS RAN', style: t.labelSmall),
        const SizedBox(height: DsSpace.x2),
        Wrap(spacing: DsSpace.x2, runSpacing: DsSpace.x2, children: [
          for (final e in r.otherCommands.entries) DsBadge(label: '${e.key} · ${e.value}', tone: Tone.neutral),
        ]),
        if (r.otherTotal > r.otherCommands.length) Padding(padding: const EdgeInsets.only(top: DsSpace.x2), child: Text('Showing ${r.otherCommands.length} of ${r.otherTotal} programs', style: t.bodySmall)),
      ],
      const SizedBox(height: DsSpace.x4),
      Text('CONFIG FILES', style: t.labelSmall),
      const SizedBox(height: DsSpace.x2),
      DsPanel(
        padding: const EdgeInsets.symmetric(vertical: DsSpace.x2),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final f in r.config) _ConfigRow(key: ValueKey('config-${f.path}'), f: f)]),
      ),
      const SizedBox(height: DsSpace.x4),
      Text('AGENT EDITS TO CONFIG FILES', style: t.labelSmall),
      const SizedBox(height: DsSpace.x2),
      DsPanel(
        padding: const EdgeInsets.symmetric(vertical: DsSpace.x2),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (r.edits.isEmpty) Padding(padding: const EdgeInsets.all(DsSpace.x3), child: Text('No agent edited a config file in this range.', style: t.bodySmall)),
          for (var i = 0; i < r.edits.length; i++) _EditRow(key: ValueKey('edit-$i'), index: i, e: r.edits[i]),
        ]),
      ),
      if (r.editsTotal > r.edits.length) Padding(padding: const EdgeInsets.only(top: DsSpace.x2), child: Text('Showing the latest ${r.edits.length} of ${r.editsTotal} edits', style: t.bodySmall)),
      const SizedBox(height: DsSpace.x3),
      for (final n in r.notAvailable) Padding(padding: const EdgeInsets.only(bottom: 2), child: Text('Not available: $n', style: t.bodySmall?.copyWith(color: p.muted))),
    ]);
  }
}

class _ToolchainRow extends StatelessWidget {
  const _ToolchainRow({super.key, required this.tc});
  final Toolchain tc;

  @override
  Widget build(BuildContext context) {
    final p = DsTheme.of(context).p;
    final t = Theme.of(context).textTheme;
    final mono = TextStyle(fontFamily: DsFont.mono, fontSize: 12, color: p.text);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: DsSpace.x3, vertical: 6),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Flexible(child: Text(tc.name, style: t.bodyMedium, overflow: TextOverflow.ellipsis)),
              const SizedBox(width: DsSpace.x2),
              DsBadge(label: tc.inProject ? 'in project' : 'used by agents only', tone: tc.inProject ? Tone.ok : Tone.neutral),
            ]),
            const SizedBox(height: 2),
            if (tc.manifests.isNotEmpty) Text(tc.manifests.join(' · '), style: t.bodySmall),
            Text(
              tc.version != null ? tc.version! : (tc.versionError != null ? 'version not available: ${tc.versionError}' : 'version not checked: no manifest in the project'),
              style: tc.version != null ? mono : t.bodySmall?.copyWith(color: p.muted),
            ),
          ]),
        ),
        const SizedBox(width: DsSpace.x2),
        Text(tc.runs == 0 ? 'not run by agents' : '${tc.runs} run${tc.runs == 1 ? '' : 's'} · last ${fmtTime(tc.lastMs!)}', style: t.bodySmall),
      ]),
    );
  }
}

class _ConfigRow extends StatelessWidget {
  const _ConfigRow({super.key, required this.f});
  final ConfigFile f;

  @override
  Widget build(BuildContext context) {
    final p = DsTheme.of(context).p;
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: DsSpace.x3, vertical: 6),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text(f.path, style: TextStyle(fontFamily: DsFont.mono, fontSize: 12, color: f.exists ? p.text : p.faint), overflow: TextOverflow.ellipsis)),
          const SizedBox(width: DsSpace.x2),
          DsBadge(label: f.scope, tone: Tone.neutral),
          const SizedBox(width: DsSpace.x2),
          if (!f.exists)
            DsBadge(label: f.removed ? 'removed since watched' : 'not present', tone: f.removed ? Tone.warn : Tone.neutral)
          else if (f.changes > 0)
            DsBadge(label: 'changed ${f.changes}×', tone: Tone.warn, glyph: '!')
          else
            const DsBadge(label: 'unchanged', tone: Tone.ok),
        ]),
        if (f.exists) Text('${fmtBytes(f.bytes ?? 0)}${f.modifiedMs == null ? '' : ' · file modified ${_stamp(f.modifiedMs!)}'}${f.watchingSinceMs == null ? '' : ' · watching since ${_stamp(f.watchingSinceMs!)}'}', style: t.bodySmall),
        for (final h in f.history) Padding(padding: const EdgeInsets.only(top: 2), child: Text('noticed changed ${_stamp(h.seenMs)}${h.bytes == null ? '' : ' · now ${fmtBytes(h.bytes!)}'}', style: t.bodySmall?.copyWith(color: p.muted))),
      ]),
    );
  }
}

class _EditRow extends ConsumerWidget {
  const _EditRow({super.key, required this.index, required this.e});
  final int index;
  final ConfigEdit e;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = DsTheme.of(context).p;
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: DsSpace.x3, vertical: 5),
      child: Row(children: [
        Text(_stamp(e.tsMs), style: t.bodySmall),
        const SizedBox(width: DsSpace.x3),
        DsBadge(label: e.tool, tone: Tone.neutral),
        const SizedBox(width: DsSpace.x2),
        Expanded(child: Text(e.path, style: TextStyle(fontFamily: DsFont.mono, fontSize: 12, color: p.text), overflow: TextOverflow.ellipsis)),
        const SizedBox(width: DsSpace.x2),
        Text(e.actor.isEmpty ? 'main' : e.actor, style: t.bodySmall),
        if (e.requestId != null && e.requestDay != null)
          TextButton(key: ValueKey('open-edit-$index'), style: TextButton.styleFrom(minimumSize: const Size(0, 28), padding: const EdgeInsets.symmetric(horizontal: 8)), onPressed: () => openRequest(ref, e.requestDay!, e.requestId!), child: const Text('Request')),
      ]),
    );
  }
}
