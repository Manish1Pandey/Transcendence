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

/// Days covered, ending at the selected day.
final agentProfileDaysProvider = NotifierProvider<AgentProfileDays, int>(AgentProfileDays.new);

class AgentProfileDays extends Notifier<int> {
  @override
  int build() => 7;
  void set(int days) => state = days;
}

String _stamp(int ms) => '${fmtDay(DateTime.fromMillisecondsSinceEpoch(ms))} ${fmtTime(ms)}';
String _short(String id) => id.length > 8 ? id.substring(0, 8) : id;

/// Per agent: the models it used, how large its context got, compactions, retries and model switches, the skills it
/// loaded and the permission mode it ran in; plus the instruction and memory files that exist for it.
class AgentProfileScreen extends HookConsumerWidget {
  const AgentProfileScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final day = ref.watch(selectedDayProvider);
    useDayAutoRefresh(ref, day);
    final days = ref.watch(agentProfileDaysProvider);
    final rep = ref.watch(agentsReportProvider((to: day, days: days)));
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
                ChoiceChip(label: Text('Last $r days'), selected: days == r, onSelected: (_) => ref.read(agentProfileDaysProvider.notifier).set(r)),
                const SizedBox(width: DsSpace.x2),
              ],
            ]),
            const SizedBox(height: DsSpace.x3),
            Expanded(child: body),
          ]),
        );

    return rep.when(
      loading: () => frame(const Center(child: CircularProgressIndicator())),
      error: (e, _) => frame(e is ApiUnreachable
          ? const DsNote(icon: Icons.cloud_off, title: 'Core offline, and this range is not in the offline copy', body: 'Start the core to see the agent profile.')
          : DsNote(icon: Icons.error_outline, title: 'Cannot load the agent profile', body: '$e')),
      data: (c) {
        final trailing = c.fromCache ? Padding(padding: const EdgeInsets.only(right: DsSpace.x2), child: DsBadge(label: 'offline copy · ${fmtTime(c.syncedAt.millisecondsSinceEpoch)}', tone: Tone.warn, glyph: '!')) : null;
        return frame(_Body(r: c.value), trailing: trailing);
      },
    );
  }
}

class _Body extends StatelessWidget {
  const _Body({required this.r});
  final AgentsReport r;

  @override
  Widget build(BuildContext context) {
    final p = DsTheme.of(context).p;
    final t = Theme.of(context).textTheme;
    Widget head(String s) => Padding(padding: const EdgeInsets.only(top: DsSpace.x4, bottom: DsSpace.x2), child: Text(s, style: t.labelSmall));
    Widget empty(String s) => Padding(padding: const EdgeInsets.all(DsSpace.x3), child: Text(s, style: t.bodySmall));
    final mono = TextStyle(fontFamily: DsFont.mono, fontSize: 12, color: p.text);
    return ListView(children: [
      Wrap(spacing: DsSpace.x3, runSpacing: DsSpace.x3, children: [
        SizedBox(width: 170, child: DsMetric(label: 'Models', value: '${r.models.length}')),
        SizedBox(width: 170, child: DsMetric(label: 'Compactions', value: '${r.compactionsTotal}')),
        SizedBox(width: 170, child: DsMetric(label: 'API retries', value: '${r.retriesTotal}')),
        SizedBox(width: 170, child: DsMetric(label: 'Model switches', value: '${r.fallbacks.length}', hint: r.refusals > 0 ? '${r.refusals} refusals with no fallback' : null)),
        SizedBox(width: 170, child: DsMetric(label: 'Skills loaded', value: '${r.skills.fold<int>(0, (n, s) => n + s.uses)}')),
      ]),
      head('MODELS'),
      DsPanel(
        padding: const EdgeInsets.symmetric(vertical: DsSpace.x2),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (r.models.isEmpty) empty('No request with token counts in this range, so no model is known. Hook events carry no model; transcripts do.'),
          for (final m in r.models)
            Padding(
              key: ValueKey('model-${m.model}'),
              padding: const EdgeInsets.symmetric(horizontal: DsSpace.x3, vertical: 5),
              child: Row(children: [
                Expanded(child: Text(m.model, style: mono, overflow: TextOverflow.ellipsis)),
                Text('${fmtCount(m.requests)} requests · ${fmtCount(m.tokensIn)} in · ${fmtCount(m.tokensOut)} out${m.tokensCache > 0 ? ' · ${fmtCount(m.tokensCache)} cache' : ''}', style: t.bodySmall),
              ]),
            ),
        ]),
      ),
      head('AGENTS'),
      DsPanel(
        padding: const EdgeInsets.symmetric(vertical: DsSpace.x2),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (r.actors.isEmpty) empty('No agent activity in this range.'),
          for (final a in r.actors) _AgentCard(key: ValueKey('agent-${a.session}-${a.actor}'), a: a, widest: r.actors.map((x) => x.ctxMax).fold<int>(0, (m, x) => x > m ? x : m)),
        ]),
      ),
      if (r.actorsTotal > r.actors.length) Padding(padding: const EdgeInsets.only(top: DsSpace.x2), child: Text('Showing ${r.actors.length} of ${r.actorsTotal} agents', style: t.bodySmall)),
      head('COMPACTIONS'),
      DsPanel(
        padding: const EdgeInsets.symmetric(vertical: DsSpace.x2),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (r.compactions.isEmpty) empty('No compaction in this range.'),
          for (var i = 0; i < r.compactions.length; i++)
            Padding(
              key: ValueKey('compaction-$i'),
              padding: const EdgeInsets.symmetric(horizontal: DsSpace.x3, vertical: 4),
              child: Row(children: [
                Text(_stamp(r.compactions[i].tsMs), style: t.bodySmall),
                const SizedBox(width: DsSpace.x3),
                DsBadge(label: r.compactions[i].trigger.isEmpty ? 'unknown trigger' : r.compactions[i].trigger, tone: Tone.neutral),
                const SizedBox(width: DsSpace.x2),
                Expanded(child: Text('${r.compactions[i].preTokens == null ? '?' : fmtCount(r.compactions[i].preTokens!)} → ${r.compactions[i].postTokens == null ? '?' : fmtCount(r.compactions[i].postTokens!)} tokens${r.compactions[i].durationMs == null ? '' : ' · ${fmtDuration(r.compactions[i].durationMs)}'}', style: mono)),
                Text('${r.compactions[i].actor} · ${_short(r.compactions[i].session)}', style: t.bodySmall),
              ]),
            ),
        ]),
      ),
      if (r.compactionsTotal > r.compactions.length) Padding(padding: const EdgeInsets.only(top: DsSpace.x2), child: Text('Showing the latest ${r.compactions.length} of ${r.compactionsTotal}', style: t.bodySmall)),
      head('RETRIES AND MODEL SWITCHES'),
      DsPanel(
        padding: const EdgeInsets.symmetric(vertical: DsSpace.x2),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (r.retriesTotal == 0 && r.fallbacks.isEmpty) empty('No API retry and no model switch in this range.'),
          if (r.retrySources.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: DsSpace.x3, vertical: 4),
              child: Wrap(spacing: DsSpace.x2, runSpacing: DsSpace.x2, children: [for (final e in r.retrySources.entries) DsBadge(label: '${e.key} · ${e.value}', tone: Tone.warn)]),
            ),
          for (var i = 0; i < r.retries.length; i++)
            Padding(
              key: ValueKey('retry-$i'),
              padding: const EdgeInsets.symmetric(horizontal: DsSpace.x3, vertical: 3),
              child: Row(children: [
                Text(_stamp(r.retries[i].tsMs), style: t.bodySmall),
                const SizedBox(width: DsSpace.x3),
                Text(r.retries[i].attempt == null ? 'retry' : 'attempt ${r.retries[i].attempt}${r.retries[i].max == null ? '' : ' of ${r.retries[i].max}'}', style: mono),
                const SizedBox(width: DsSpace.x3),
                Expanded(child: Text(r.retries[i].message.isEmpty ? '(no message)' : r.retries[i].message, style: t.bodySmall, overflow: TextOverflow.ellipsis)),
              ]),
            ),
          if (r.retriesTotal > r.retries.length) Padding(padding: const EdgeInsets.symmetric(horizontal: DsSpace.x3, vertical: 3), child: Text('Showing the latest ${r.retries.length} of ${r.retriesTotal} retries', style: t.bodySmall)),
          for (var i = 0; i < r.fallbacks.length; i++)
            Padding(
              key: ValueKey('switch-$i'),
              padding: const EdgeInsets.symmetric(horizontal: DsSpace.x3, vertical: 3),
              child: Row(children: [
                Text(_stamp(r.fallbacks[i].tsMs), style: t.bodySmall),
                const SizedBox(width: DsSpace.x3),
                DsBadge(label: 'model switched', tone: Tone.warn, glyph: '!'),
                const SizedBox(width: DsSpace.x2),
                Expanded(child: Text('${r.fallbacks[i].from} → ${r.fallbacks[i].to} · ${r.fallbacks[i].trigger}${r.fallbacks[i].scope.isEmpty ? '' : ' · ${r.fallbacks[i].scope}'}', style: mono, overflow: TextOverflow.ellipsis)),
              ]),
            ),
        ]),
      ),
      head('SKILLS LOADED'),
      DsPanel(
        padding: const EdgeInsets.symmetric(vertical: DsSpace.x2),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (r.skills.isEmpty) empty('No skill was loaded in this range.'),
          for (final s in r.skills)
            Padding(
              key: ValueKey('skill-${s.name}'),
              padding: const EdgeInsets.symmetric(horizontal: DsSpace.x3, vertical: 4),
              child: Row(children: [
                Expanded(child: Text(s.name, style: mono, overflow: TextOverflow.ellipsis)),
                Text('${s.uses} use${s.uses == 1 ? '' : 's'} · last ${_stamp(s.lastMs)}', style: t.bodySmall),
              ]),
            ),
        ]),
      ),
      head('PERMISSION MODE'),
      if (r.modes.isEmpty)
        Text('No event in this range reported a permission mode. Hooks report it from the version that added this screen onward; older events carry none.', style: t.bodySmall)
      else
        Wrap(spacing: DsSpace.x2, runSpacing: DsSpace.x2, children: [for (final e in r.modes.entries) DsBadge(key: ValueKey('mode-${e.key}'), label: '${e.key} · ${e.value} events', tone: e.key == 'default' || e.key == 'plan' ? Tone.neutral : Tone.warn)]),
      head('INSTRUCTION FILES'),
      DsPanel(padding: const EdgeInsets.symmetric(vertical: DsSpace.x2), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final f in r.instructions) _FileRow(key: ValueKey('instr-${f.path}'), f: f)])),
      head('MEMORY FILES'),
      DsPanel(
        padding: const EdgeInsets.symmetric(vertical: DsSpace.x2),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (r.memory.isEmpty) empty('No memory file matches ${r.memoryPattern.isEmpty ? 'the profile pattern' : r.memoryPattern}.'),
          for (final f in r.memory) _FileRow(key: ValueKey('memory-${f.path}'), f: f),
        ]),
      ),
      const SizedBox(height: DsSpace.x3),
      for (final n in r.notAvailable) Padding(padding: const EdgeInsets.only(bottom: 2), child: Text('Not available: $n', style: t.bodySmall?.copyWith(color: p.muted))),
    ]);
  }
}

class _AgentCard extends StatelessWidget {
  const _AgentCard({super.key, required this.a, required this.widest});
  final AgentRow a;
  final int widest;

  @override
  Widget build(BuildContext context) {
    final p = DsTheme.of(context).p;
    final t = Theme.of(context).textTheme;
    final share = widest <= 0 ? 0.0 : (a.ctxMax / widest).clamp(0.0, 1.0);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: DsSpace.x3, vertical: 6),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Wrap(spacing: DsSpace.x2, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
          Text(a.actor.isEmpty ? '(unnamed)' : a.actor, style: t.bodyMedium),
          if (a.agentType != null) ...[DsBadge(label: a.agentType!, tone: Tone.neutral)],
          Text('session ${_short(a.session)}', style: t.bodySmall),
          if (a.compactions > 0) DsBadge(label: '${a.compactions} compaction${a.compactions == 1 ? '' : 's'}', tone: Tone.warn),
          if (a.retries > 0) DsBadge(label: '${a.retries} retr${a.retries == 1 ? 'y' : 'ies'}', tone: Tone.warn),
          if (a.failedCalls > 0) DsBadge(label: '${a.failedCalls} of ${a.toolCalls} tool calls failed', tone: Tone.error),
        ]),
        const SizedBox(height: 2),
        Text(a.requests == 0 ? 'no request with token counts, so no model or context size' : '${a.models.join(', ')} · ${a.requests} requests · context now ${fmtCount(a.ctxLast)}, largest ${fmtCount(a.ctxMax)}, average ${fmtCount(a.ctxAvg)} tokens', style: t.bodySmall),
        if (a.requests > 0) ...[
          const SizedBox(height: 3),
          ClipRRect(borderRadius: BorderRadius.circular(2), child: LinearProgressIndicator(value: share, minHeight: 4, color: p.accent, backgroundColor: p.border)),
        ],
        if (a.skills.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 3), child: Text('skills: ${a.skills.entries.map((e) => '${e.key} ×${e.value}').join(', ')}', style: t.bodySmall)),
      ]),
    );
  }
}

class _FileRow extends StatelessWidget {
  const _FileRow({super.key, required this.f});
  final AgentFile f;

  @override
  Widget build(BuildContext context) {
    final p = DsTheme.of(context).p;
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: DsSpace.x3, vertical: 5),
      child: Row(children: [
        Expanded(child: Text(f.path, style: TextStyle(fontFamily: DsFont.mono, fontSize: 12, color: f.exists ? p.text : p.faint), overflow: TextOverflow.ellipsis)),
        const SizedBox(width: DsSpace.x2),
        DsBadge(label: f.scope, tone: Tone.neutral),
        const SizedBox(width: DsSpace.x2),
        if (f.exists) Text('${fmtBytes(f.bytes ?? 0)}${f.modifiedMs == null ? '' : ' · ${_stamp(f.modifiedMs!)}'}', style: t.bodySmall) else const DsBadge(label: 'not present', tone: Tone.neutral),
      ]),
    );
  }
}
