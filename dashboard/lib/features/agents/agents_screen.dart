import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/theme/theme.dart';
import '../../core/theme/tokens.dart';
import '../../core/ui/ds_badge.dart';
import '../../core/ui/ds_note.dart';
import '../../core/ui/ds_panel.dart';
import '../../data/api_client.dart';
import '../../data/models.dart';
import '../../data/providers.dart';
import '../day/day_header.dart';
import '../day/day_state.dart';
import '../events/event_view.dart';
import 'agents_state.dart';

String _short(String id) => id.length <= 8 ? id : id.substring(0, 8);

String _projectName(String path) {
  final parts = path.split('/').where((x) => x.isNotEmpty).toList();
  return parts.isEmpty ? 'unknown project' : parts.last;
}

/// Who ran what: every session of a day as a tree, the main agent and the subagents it started, with each one's own work.
class AgentsScreen extends HookConsumerWidget {
  const AgentsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final day = ref.watch(selectedDayProvider);
    useDayAutoRefresh(ref, day);
    final tree = ref.watch(dayTreeProvider(day));
    final removed = ref.watch(calendarProvider).value?.value.removedDays.contains(day) ?? false;

    Widget frame(Widget body, {Widget? trailing}) => Padding(
          padding: const EdgeInsets.all(DsSpace.x5),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [DayHeader(day: day, trailing: trailing), const SizedBox(height: DsSpace.x3), Expanded(child: body)]),
        );

    if (removed) {
      return frame(DsNote(icon: Icons.delete_sweep_outlined, title: 'This day was removed', body: 'The retention policy deleted ${prettyDay(day)}, including who ran what.'));
    }
    return tree.when(
      loading: () => frame(const Center(child: CircularProgressIndicator())),
      error: (e, _) => frame(e is ApiUnreachable
          ? DsNote(icon: Icons.cloud_off, title: 'Core offline, and this day is not in the offline copy', body: 'Start the core to load the agents of ${prettyDay(day)}.')
          : DsNote(icon: Icons.error_outline, title: 'Cannot load this day', body: '$e')),
      data: (c) {
        final trailing = c.fromCache ? Padding(padding: const EdgeInsets.only(right: DsSpace.x2), child: DsBadge(label: 'offline copy · ${fmtTime(c.syncedAt.millisecondsSinceEpoch)}', tone: Tone.warn, glyph: '!')) : null;
        if (c.value.isEmpty) {
          return frame(DsNote(icon: Icons.account_tree_outlined, title: 'No agents recorded', body: 'No agent activity was captured on ${prettyDay(day)}. Either nothing ran, or the core or the agent hooks were not running.'), trailing: trailing);
        }
        return frame(_Body(day: day, sessions: c.value), trailing: trailing);
      },
    );
  }
}

class _Body extends ConsumerWidget {
  const _Body({required this.day, required this.sessions});
  final String day;
  final List<SessionNode> sessions;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final wide = MediaQuery.sizeOf(context).width >= 1000;
    final open = ref.watch(selectedAgentEventProvider);
    final subs = sessions.fold<int>(0, (n, s) => n + s.agents.where((a) => !a.isMain).length);
    final t = Theme.of(context).textTheme;
    // The session that was active most recently is on top.
    final latestFirst = [...sessions]..sort((a, b) => b.lastMs.compareTo(a.lastMs));

    final list = ListView(children: [
      Padding(padding: const EdgeInsets.only(bottom: DsSpace.x3), child: Text('${sessions.length} ${sessions.length == 1 ? 'session' : 'sessions'} · $subs ${subs == 1 ? 'subagent' : 'subagents'}', style: t.bodySmall)),
      for (final s in latestFirst) Padding(padding: const EdgeInsets.only(bottom: DsSpace.x3), child: _SessionCard(day: day, session: s)),
      const _Legend(),
    ]);
    final detail = open == null
        ? null
        : DsPanel(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                Expanded(child: Text('Event detail', style: t.titleMedium)),
                IconButton(tooltip: 'Close', icon: const Icon(Icons.close, size: 18), onPressed: () => ref.read(selectedAgentEventProvider.notifier).select(null)),
              ]),
              Expanded(child: SingleChildScrollView(child: EventDetail(key: ValueKey(open.id), preview: open))),
            ]),
          );

    return wide
        ? Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(flex: 3, child: list),
            if (detail != null) ...[const SizedBox(width: DsSpace.x3), Expanded(flex: 2, child: detail)],
          ])
        : Column(children: [Expanded(flex: 3, child: list), if (detail != null) ...[const SizedBox(height: DsSpace.x3), Expanded(flex: 2, child: detail)]]);
  }
}

/// The main agent first (the others belong to it), then its subagents, the one that started last on top.
List<AgentNode> _agentsLatestFirst(List<AgentNode> agents) {
  final main = agents.where((a) => a.isMain).toList();
  final subs = agents.where((a) => !a.isMain).toList()..sort((a, b) => b.firstMs.compareTo(a.firstMs));
  return [...main, ...subs];
}

class _SessionCard extends ConsumerWidget {
  const _SessionCard({required this.day, required this.session});
  final String day;
  final SessionNode session;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = DsTheme.of(context).p;
    final t = Theme.of(context).textTheme;
    return DsPanel(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.folder_outlined, size: 18, color: p.muted),
          const SizedBox(width: DsSpace.x2),
          Expanded(child: Text(_projectName(session.project), style: t.titleMedium, overflow: TextOverflow.ellipsis)),
          Text('session ${_short(session.session)}', style: TextStyle(fontFamily: DsFont.mono, fontSize: 11.5, color: p.faint)),
        ]),
        const SizedBox(height: DsSpace.x1),
        Text('${fmtTime(session.firstMs)}–${fmtTime(session.lastMs)} · ${session.prompts} ${session.prompts == 1 ? 'prompt' : 'prompts'} · ${fmtCount(session.events)} events · ${fmtCount(session.tokensIn + session.tokensOut)} tokens', style: t.bodySmall),
        const SizedBox(height: DsSpace.x3),
        for (final a in _agentsLatestFirst(session.agents)) _AgentRow(agentKey: AgentKey(day, session.session, a.actor), node: a),
      ]),
    );
  }
}

class _AgentRow extends ConsumerWidget {
  const _AgentRow({required this.agentKey, required this.node});
  final AgentKey agentKey;
  final AgentNode node;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final open = ref.watch(openAgentsProvider).contains(agentKey);
    void onTap() => ref.read(openAgentsProvider.notifier).toggle(agentKey);
    final p = DsTheme.of(context).p;
    final t = Theme.of(context).textTheme;
    final sub = !node.isMain;
    final (statusLabel, statusTone, glyph) = switch (node.status) {
      'running' => ('running', Tone.accent, '●'),
      'finished' => ('finished', Tone.ok, '✓'),
      'no stop seen' => ('no stop seen', Tone.warn, '!'),
      _ => ('main agent', Tone.neutral, null),
    };
    final title = sub ? (node.agentType.isEmpty ? 'subagent' : node.agentType) : 'Main agent';
    final spawn = node.spawnedBy;
    final facts = [
      '${node.events} events',
      '${node.toolCalls} tool calls',
      if (node.errors > 0) '${node.errors} errors',
      if (node.abandoned > 0) '${node.abandoned} no result',
      '${fmtCount(node.tokensIn + node.tokensOut)} tokens',
      '${fmtTime(node.firstMs)}–${fmtTime(node.lastMs)}',
    ].join(' · ');

    return Padding(
      padding: EdgeInsets.only(left: sub ? DsSpace.x5 : 0, bottom: 2),
      child: Stack(children: [
        if (sub) Positioned(left: -DsSpace.x3, top: 0, bottom: 0, child: Container(width: 1, color: p.border)),
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Semantics(
          button: true,
          expanded: open,
          label: '$title $statusLabel, ${node.events} events. ${open ? 'Collapse' : 'Expand'}',
          child: InkWell(
            onTap: onTap,
            borderRadius: DsRadius.mdAll,
            child: AnimatedContainer(
              duration: DsMotion.fast,
              padding: const EdgeInsets.symmetric(horizontal: DsSpace.x3, vertical: DsSpace.x2),
              decoration: BoxDecoration(
                borderRadius: DsRadius.mdAll,
                color: open ? p.accent.withValues(alpha: 0.06) : Colors.transparent,
                border: Border.all(color: open ? p.accent.withValues(alpha: 0.35) : Colors.transparent),
              ),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Wrap(spacing: DsSpace.x2, runSpacing: DsSpace.x1, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  Icon(open ? Icons.expand_more : Icons.chevron_right, size: 18, color: p.muted),
                  Icon(sub ? Icons.subdirectory_arrow_right : Icons.smart_toy_outlined, size: 16, color: sub ? p.violet : p.accent),
                  Text(title, style: t.titleSmall),
                  if (sub && node.agentId.isNotEmpty) Text(_short(node.agentId), style: TextStyle(fontFamily: DsFont.mono, fontSize: 11.5, color: p.faint)),
                  DsBadge(label: statusLabel, tone: statusTone, glyph: glyph),
                ]),
                const SizedBox(height: DsSpace.x1),
                Text(facts, style: t.bodySmall),
                if (sub && spawn != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      spawn.link == SpawnLink.inferred ? '~ started by the ${spawn.name} call at ${fmtTime(spawn.tsMs)} (inferred from timing)' : '? several calls fit: most likely the ${spawn.name} call at ${fmtTime(spawn.tsMs)}',
                      style: t.bodySmall?.copyWith(color: p.faint, fontStyle: FontStyle.italic),
                    ),
                  ),
                if (sub && spawn == null) Padding(padding: const EdgeInsets.only(top: 2), child: Text('Started by the main agent; the call that started it was not captured.', style: t.bodySmall?.copyWith(color: p.faint, fontStyle: FontStyle.italic))),
              ]),
            ),
          ),
        ),
        if (open) _AgentEvents(agentKey: agentKey),
        ]),
      ]),
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend();

  @override
  Widget build(BuildContext context) {
    final p = DsTheme.of(context).p;
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: DsSpace.x2),
      child: Text('Every subagent belongs to its session\'s main agent. Which call started it is worked out from timing, so it is marked ~ (inferred) or ? (several fit). The agents do not report deeper nesting, so none is drawn.', style: t.bodySmall?.copyWith(color: p.faint)),
    );
  }
}

/// One agent's own events inside its opened row, latest first. Clicking one opens its detail beside the list.
class _AgentEvents extends ConsumerWidget {
  const _AgentEvents({required this.agentKey});
  final AgentKey agentKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = DsTheme.of(context).p;
    final t = Theme.of(context).textTheme;
    final events = ref.watch(agentEventsProvider(agentKey));
    final openId = ref.watch(selectedAgentEventProvider)?.id;

    Widget note(Widget child) => Padding(padding: const EdgeInsets.fromLTRB(DsSpace.x5, DsSpace.x1, DsSpace.x2, DsSpace.x2), child: child);
    return events.when(
      loading: () => note(const SizedBox(height: 24, width: 24, child: CircularProgressIndicator(strokeWidth: 2))),
      error: (e, _) => note(Text('Cannot load its events: $e', style: t.bodySmall?.copyWith(color: p.error))),
      data: (c) {
        final page = c.value;
        if (page.items.isEmpty) return note(Text('This agent has no events on this day.', style: t.bodySmall));
        return Padding(
          padding: const EdgeInsets.only(left: DsSpace.x4, right: DsSpace.x1, bottom: DsSpace.x2),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (final e in page.items) Padding(padding: const EdgeInsets.only(top: 2), child: EventRow(event: e, selected: e.id == openId, onTap: () => ref.read(selectedAgentEventProvider.notifier).select(e))),
            Padding(
              padding: const EdgeInsets.all(DsSpace.x2),
              child: Text(page.total > page.items.length ? 'Showing the latest ${page.items.length} of ${page.total}. Open the Day screen for the rest.' : '${page.total} events', textAlign: TextAlign.center, style: t.bodySmall),
            ),
          ]),
        );
      },
    );
  }
}
