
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
import '../events/event_view.dart';
import '../events/prompt_group_tile.dart';
import '../live/live_groups.dart';
import 'calendar_heatmap.dart';
import 'day_header.dart';
import 'day_state.dart';
import 'hour_strip.dart';

/// Everything that happened on one calendar day.
class DayScreen extends HookConsumerWidget {
  const DayScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final day = ref.watch(selectedDayProvider);
    useDayAutoRefresh(ref, day);

    final wide = MediaQuery.sizeOf(context).width >= 1100;
    final detail = _DayDetail(day: day);
    return Padding(
      padding: const EdgeInsets.all(DsSpace.x5),
      child: wide
          ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const SizedBox(width: 320, child: SingleChildScrollView(child: CalendarHeatmap())),
              const SizedBox(width: DsSpace.x5),
              Expanded(child: detail),
            ])
          : SingleChildScrollView(child: Column(children: [Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 380), child: const CalendarHeatmap())), const SizedBox(height: DsSpace.x4), SizedBox(height: 900, child: detail)])),
    );
  }
}

class _DayDetail extends ConsumerWidget {
  const _DayDetail({required this.day});
  final String day;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final summary = ref.watch(daySummaryProvider(day));
    final cal = ref.watch(calendarProvider).value?.value;
    final removed = cal?.removedDays.contains(day) ?? false;

    Widget header(Widget? trailing) => DayHeader(day: day, trailing: trailing);

    if (removed) {
      return Column(children: [
        header(null),
        Expanded(child: DsNote(icon: Icons.delete_sweep_outlined, title: 'This day was removed', body: 'The retention policy deleted ${prettyDay(day)}. It is not empty and was not quiet: its data no longer exists.')),
      ]);
    }

    return summary.when(
      loading: () => Column(children: [header(null), const Expanded(child: Center(child: CircularProgressIndicator()))]),
      error: (e, _) => Column(children: [
        header(null),
        Expanded(
          child: e is ApiUnreachable
              ? DsNote(icon: Icons.cloud_off, title: 'Core offline, and this day is not in the offline copy', body: 'Start the core to load ${prettyDay(day)}. Days you opened before are kept for offline viewing.')
              : DsNote(icon: Icons.error_outline, title: 'Cannot load this day', body: '$e'),
        ),
      ]),
      data: (c) {
        final s = c.value;
        final trailing = c.fromCache ? Padding(padding: const EdgeInsets.only(right: DsSpace.x2), child: DsBadge(label: 'offline copy · ${fmtTime(c.syncedAt.millisecondsSinceEpoch)}', tone: Tone.warn, glyph: '!')) : null;
        if (s.totals.events == 0) {
          return Column(children: [
            header(trailing),
            Expanded(child: DsNote(icon: Icons.sensors_off, title: 'No data captured', body: 'Transcendence recorded nothing on ${prettyDay(day)}. Either nothing happened, or the core or the agent hooks were not running — it cannot tell which, so this is not shown as a quiet day.')),
          ]);
        }
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          header(trailing),
          const SizedBox(height: DsSpace.x3),
          _Tiles(s: s),
          const SizedBox(height: DsSpace.x4),
          _HoursPanel(day: day),
          const SizedBox(height: DsSpace.x4),
          Expanded(child: _Tabs(day: day, summary: s)),
        ]);
      },
    );
  }
}

class _Tiles extends StatelessWidget {
  const _Tiles({required this.s});
  final DaySummary s;

  @override
  Widget build(BuildContext context) {
    final t = s.totals;
    final tiles = [
      DsMetric(label: 'Events', value: fmtCount(t.events), hint: '${t.sessions} sessions'),
      DsMetric(label: 'Prompts', value: fmtCount(t.prompts), hint: t.firstMs == null ? null : '${fmtTime(t.firstMs!)} – ${fmtTime(t.lastMs ?? t.firstMs!)}'),
      DsMetric(label: 'Tool calls', value: fmtCount(t.toolCalls), hint: '${t.errors} errors · ${t.abandoned} no result'),
      DsMetric(label: 'Tokens', value: fmtCount(t.tokensIn + t.tokensOut), hint: 'in ${fmtCount(t.tokensIn)} · out ${fmtCount(t.tokensOut)} · cache ${fmtCount(t.tokensCache)}'),
      DsMetric(label: 'Reasoning', value: fmtCount(t.thinkingBlocks), hint: '${t.thinkingWithText} with stored text'),
    ];
    return LayoutBuilder(builder: (context, c) {
      final cols = c.maxWidth >= 900 ? 5 : (c.maxWidth >= 560 ? 3 : 2);
      final w = (c.maxWidth - DsSpace.x3 * (cols - 1)) / cols;
      return Wrap(spacing: DsSpace.x3, runSpacing: DsSpace.x3, children: [for (final x in tiles) SizedBox(width: w, child: x)]);
    });
  }
}

class _HoursPanel extends ConsumerWidget {
  const _HoursPanel({required this.day});
  final String day;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context).textTheme;
    final hours = ref.watch(dayHoursProvider(day));
    final filter = ref.watch(dayFilterProvider);
    return DsPanel(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Text('ACTIVITY BY HOUR', style: t.labelSmall),
          const Spacer(),
          if (filter.hour != null) TextButton(onPressed: () => ref.read(dayFilterProvider.notifier).set(filter.copyWith(hour: null)), child: Text('Showing ${two(filter.hour!)}:00 · clear')),
        ]),
        const SizedBox(height: DsSpace.x2),
        hours.when(
          loading: () => const SizedBox(height: 84, child: Center(child: CircularProgressIndicator())),
          error: (e, _) => SizedBox(height: 40, child: Text('Hourly view unavailable: $e', style: t.bodySmall)),
          data: (h) => HourStrip(
            hours: h.value,
            selectedHour: filter.hour,
            onPick: (hr) => ref.read(dayFilterProvider.notifier).set(filter.copyWith(hour: filter.hour == hr ? null : hr)),
          ),
        ),
      ]),
    );
  }
}

class _Tabs extends ConsumerWidget {
  const _Tabs({required this.day, required this.summary});
  final String day;
  final DaySummary summary;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tab = ref.watch(dayTabProvider);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Align(
        alignment: Alignment.centerLeft,
        child: SegmentedButton<DayTab>(
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(value: DayTab.timeline, label: Text('Timeline'), icon: Icon(Icons.timeline, size: 16)),
            ButtonSegment(value: DayTab.tools, label: Text('Tools'), icon: Icon(Icons.build_outlined, size: 16)),
            ButtonSegment(value: DayTab.actors, label: Text('Actors'), icon: Icon(Icons.hub_outlined, size: 16)),
          ],
          selected: {tab},
          onSelectionChanged: (s) => ref.read(dayTabProvider.notifier).set(s.first),
        ),
      ),
      const SizedBox(height: DsSpace.x3),
      Expanded(
        child: switch (tab) {
          DayTab.timeline => _TimelineTab(day: day),
          DayTab.tools => _ToolsTab(tools: summary.tools),
          DayTab.actors => _ActorsTab(day: day),
        },
      ),
    ]);
  }
}

const _roles = [(null, 'All'), ('user', 'You'), ('agent', 'Agent'), ('subagent', 'Subagents'), ('system', 'System')];
const _kinds = [(null, 'All kinds'), ('prompt', 'Prompts'), ('tool_call', 'Tool calls'), ('thinking', 'Reasoning'), ('assistant_text', 'Replies'), ('agent_start', 'Subagent starts')];

class _TimelineTab extends ConsumerWidget {
  const _TimelineTab({required this.day});
  final String day;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = DsTheme.of(context).p;
    final t = Theme.of(context).textTheme;
    final filter = ref.watch(dayFilterProvider);
    final key = TimelineKey(day, filter, newestFirst: true);
    final tl = ref.watch(timelineProvider(key));
    final selectedId = ref.watch(selectedDayEventProvider);
    final wide = MediaQuery.sizeOf(context).width >= 1100;

    final count = tl.value == null ? '' : '${tl.value!.items.length} of ${tl.value!.total} events${tl.value!.fromCache ? ' · offline copy' : ''}';
    final chips = Wrap(spacing: DsSpace.x2, runSpacing: DsSpace.x2, crossAxisAlignment: WrapCrossAlignment.center, children: [
      for (final r in _roles)
        ChoiceChip(
          label: Text(r.$2),
          labelStyle: TextStyle(fontFamily: DsFont.ui, fontSize: 12.5, fontWeight: FontWeight.w600, color: filter.actor == r.$1 ? p.accent : p.muted),
          side: BorderSide(color: filter.actor == r.$1 ? p.accent.withValues(alpha: 0.5) : p.border),
          selected: filter.actor == r.$1,
          onSelected: (_) => ref.read(dayFilterProvider.notifier).set(filter.copyWith(actor: r.$1)),
        ),
      const SizedBox(width: DsSpace.x2),
      DropdownButton<String?>(
        value: filter.kind,
        underline: const SizedBox.shrink(),
        borderRadius: DsRadius.mdAll,
        items: [for (final k in _kinds) DropdownMenuItem(value: k.$1, child: Text(k.$2, style: t.bodyMedium))],
        onChanged: (v) => ref.read(dayFilterProvider.notifier).set(filter.copyWith(kind: v)),
      ),
      if (!filter.isEmpty) TextButton(onPressed: () => ref.read(dayFilterProvider.notifier).clear(), child: const Text('Clear filters')),
    ]);
    final bar = Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
      Expanded(child: chips),
      const SizedBox(width: DsSpace.x3),
      Text(count, style: TextStyle(fontFamily: DsFont.mono, fontSize: 12, color: p.muted)),
    ]);

    final body = tl.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => DsNote(icon: e is ApiUnreachable ? Icons.cloud_off : Icons.error_outline, title: e is ApiUnreachable ? 'Core offline' : 'Cannot load the timeline', body: '$e'),
      data: (x) {
        if (x.items.isEmpty) return DsNote(icon: Icons.filter_alt_off_outlined, title: 'No events match', body: 'Nothing on this day matches the current filters.');
        EventItem? sel;
        for (final e in x.items) {
          if (e.id == selectedId) sel = e;
        }
        // The latest comes first. Unfiltered, each prompt is a heading with its responses inside. A filter (role, kind or hour) removes
        // the prompts or cuts across them, so a filtered timeline stays a flat list and says so.
        final grouped = filter.isEmpty;
        final groups = grouped ? groupByPrompt(x.items.reversed.toList()) : const <LiveGroup>[];
        final overrides = ref.watch(dayGroupOverridesProvider);
        final rows = grouped ? groups.length : x.items.length;
        final list = Column(children: [
          if (!grouped) Padding(padding: const EdgeInsets.only(left: DsSpace.x3, top: DsSpace.x1), child: Align(alignment: Alignment.centerLeft, child: Text('Filtered: shown as a flat list. Clear the filters to group by prompt.', style: t.bodySmall?.copyWith(color: p.muted)))),
          Expanded(
            child: ListView.separated(
              padding: const EdgeInsets.all(DsSpace.x3),
              itemCount: rows + 1,
              separatorBuilder: (_, _) => SizedBox(height: grouped ? DsSpace.x2 : 2),
              itemBuilder: (_, i) {
                if (i == rows) {
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: DsSpace.x3),
                    child: Column(children: [
                      Text('Showing ${x.items.length} of ${x.total}${x.fromCache ? ' · offline copy from ${fmtTime(x.syncedAt.millisecondsSinceEpoch)}' : ''}', style: t.bodySmall),
                      if (x.loadError != null) Text(x.loadError!, style: t.bodySmall?.copyWith(color: p.error)),
                      if (x.next != null)
                        Padding(
                          padding: const EdgeInsets.only(top: DsSpace.x2),
                          child: OutlinedButton(onPressed: x.loadingMore ? null : () => ref.read(timelineProvider(key).notifier).loadMore(), child: Text(x.loadingMore ? 'Loading…' : 'Load more')),
                        ),
                    ]),
                  );
                }
                if (grouped) {
                  final g = groups[i];
                  final open = overrides[g.key] ?? false;
                  return PromptGroupTile(
                    group: g,
                    open: open,
                    selectedId: selectedId,
                    earlierLabel: x.next != null ? 'Earlier request (its prompt is further back: load more)' : 'Earlier request (its prompt is not on this day)',
                    onToggle: () => ref.read(dayGroupOverridesProvider.notifier).toggle(g.key, currentlyOpen: open),
                    onSelect: (id) => ref.read(selectedDayEventProvider.notifier).select(id),
                  );
                }
                final e = x.items[i];
                return EventRow(event: e, selected: e.id == selectedId, onTap: () => ref.read(selectedDayEventProvider.notifier).select(e.id));
              },
            ),
          ),
        ]);
        final panel = sel == null ? null : DsPanel(child: SingleChildScrollView(child: EventDetail(preview: sel)));
        return wide
            ? Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Expanded(flex: 3, child: list),
                if (panel != null) ...[const SizedBox(width: DsSpace.x3), Expanded(flex: 2, child: panel)],
              ])
            : Column(children: [Expanded(flex: 3, child: list), if (panel != null) ...[const SizedBox(height: DsSpace.x3), Expanded(flex: 2, child: panel)]]);
      },
    );

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      bar,
      const SizedBox(height: DsSpace.x3),
      Expanded(child: DsPanel(padding: const EdgeInsets.all(DsSpace.x2), child: body)),
    ]);
  }
}

class _ToolsTab extends StatelessWidget {
  const _ToolsTab({required this.tools});
  final List<ToolStat> tools;

  @override
  Widget build(BuildContext context) {
    final p = DsTheme.of(context).p;
    final t = Theme.of(context).textTheme;
    if (tools.isEmpty) return const DsNote(icon: Icons.build_outlined, title: 'No tool calls', body: 'No tool was called on this day.');
    final max = tools.fold<int>(1, (m, x) => x.calls > m ? x.calls : m);
    return DsPanel(
      child: ListView(children: [
        Row(children: [
          Expanded(flex: 3, child: Text('TOOL', style: t.labelSmall)),
          Expanded(flex: 4, child: Text('CALLS', style: t.labelSmall)),
          SizedBox(width: 70, child: Text('ERRORS', textAlign: TextAlign.right, style: t.labelSmall)),
          SizedBox(width: 90, child: Text('AVG TIME', textAlign: TextAlign.right, style: t.labelSmall)),
        ]),
        const SizedBox(height: DsSpace.x2),
        for (final x in tools)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: DsSpace.x2),
            child: Row(children: [
              Expanded(flex: 3, child: Text(x.name, overflow: TextOverflow.ellipsis, style: TextStyle(fontFamily: DsFont.mono, fontSize: 13, fontWeight: FontWeight.w600, color: p.text))),
              Expanded(
                flex: 4,
                child: Row(children: [
                  Expanded(child: ClipRRect(borderRadius: BorderRadius.circular(3), child: LinearProgressIndicator(value: x.calls / max, minHeight: 6, backgroundColor: p.border, color: p.accent))),
                  const SizedBox(width: DsSpace.x3),
                  SizedBox(width: 48, child: Text('${x.calls}', textAlign: TextAlign.right, style: TextStyle(fontFamily: DsFont.mono, fontSize: 12, color: p.text))),
                ]),
              ),
              SizedBox(width: 70, child: Align(alignment: Alignment.centerRight, child: x.errors > 0 ? DsBadge(label: '${x.errors}', tone: Tone.error, glyph: '×') : Text('0', style: TextStyle(fontFamily: DsFont.mono, fontSize: 12, color: p.faint)))),
              SizedBox(width: 90, child: Text(fmtDuration(x.avgMs), textAlign: TextAlign.right, style: TextStyle(fontFamily: DsFont.mono, fontSize: 12, color: p.muted))),
            ]),
          ),
      ]),
    );
  }
}

class _ActorsTab extends ConsumerWidget {
  const _ActorsTab({required this.day});
  final String day;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = DsTheme.of(context).p;
    final t = Theme.of(context).textTheme;
    final actors = ref.watch(dayActorsProvider(day));
    return actors.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => DsNote(icon: Icons.error_outline, title: 'Cannot load actors', body: '$e'),
      data: (c) => DsPanel(
        child: ListView.separated(
          itemCount: c.value.length,
          separatorBuilder: (_, _) => Divider(height: 1, color: p.border),
          itemBuilder: (_, i) {
            final a = c.value[i];
            final sub = a.actor.startsWith('subagent:');
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: DsSpace.x3),
              child: Row(children: [
                SizedBox(width: 150, child: Align(alignment: Alignment.centerLeft, child: DsBadge(label: sub ? 'sub ${a.actor.substring(9).substring(0, a.actor.length - 9 < 6 ? a.actor.length - 9 : 6)}' : a.actor, tone: a.actor == 'user' ? Tone.info : (sub ? Tone.violet : (a.actor == 'agent' ? Tone.accent : Tone.neutral))))),
                Expanded(child: Text('${a.events} events · ${a.toolCalls} tool calls${a.errors > 0 ? ' · ${a.errors} errors' : ''}${a.abandoned > 0 ? ' · ${a.abandoned} no result' : ''}', style: t.bodyMedium)),
                Text('${fmtCount(a.tokensIn + a.tokensOut)} tokens', style: TextStyle(fontFamily: DsFont.mono, fontSize: 12, color: p.muted)),
                const SizedBox(width: DsSpace.x3),
                Text(a.firstMs == null ? '' : '${fmtTime(a.firstMs!)}–${fmtTime(a.lastMs ?? a.firstMs!)}', style: TextStyle(fontFamily: DsFont.mono, fontSize: 12, color: p.faint)),
              ]),
            );
          },
        ),
      ),
    );
  }
}
