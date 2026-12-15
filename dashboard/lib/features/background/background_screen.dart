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
final backgroundDaysProvider = NotifierProvider<BackgroundDays, int>(BackgroundDays.new);

class BackgroundDays extends Notifier<int> {
  @override
  int build() => 7;
  void set(int days) => state = days;
}

Tone _tone(String s) => switch (s) { 'completed' => Tone.ok, 'failed' || 'failed_to_start' => Tone.error, 'no_notice' || 'killed' => Tone.warn, _ => Tone.neutral };

String _label(String s) => switch (s) { 'no_notice' => 'no completion notice', 'failed_to_start' => 'failed to start', _ => s };

/// Work agents started without waiting for it, and the notices that reported it finished. A start with no notice
/// may still be running or may never have reported: Transcendence cannot tell which, and says so.
class BackgroundScreen extends HookConsumerWidget {
  const BackgroundScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final day = ref.watch(selectedDayProvider);
    useDayAutoRefresh(ref, day);
    final days = ref.watch(backgroundDaysProvider);
    final bg = ref.watch(backgroundProvider((to: day, days: days)));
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
                ChoiceChip(label: Text('Last $r days'), selected: days == r, onSelected: (_) => ref.read(backgroundDaysProvider.notifier).set(r)),
                const SizedBox(width: DsSpace.x2),
              ],
            ]),
            const SizedBox(height: DsSpace.x3),
            Expanded(child: body),
          ]),
        );

    return bg.when(
      loading: () => frame(const Center(child: CircularProgressIndicator())),
      error: (e, _) => frame(e is ApiUnreachable
          ? const DsNote(icon: Icons.cloud_off, title: 'Core offline, and this range is not in the offline copy', body: 'Start the core to see the background work.')
          : DsNote(icon: Icons.error_outline, title: 'Cannot load the background work', body: '$e')),
      data: (c) {
        final trailing = c.fromCache ? Padding(padding: const EdgeInsets.only(right: DsSpace.x2), child: DsBadge(label: 'offline copy · ${fmtTime(c.syncedAt.millisecondsSinceEpoch)}', tone: Tone.warn, glyph: '!')) : null;
        final w = c.value;
        if (!w.configured) {
          return frame(const DsNote(icon: Icons.schedule, title: 'No agent profile describes background work', body: 'A profile needs a [background] section (start_flag and notice_tag) for Transcendence to recognise it.'), trailing: trailing);
        }
        if (w.total == 0 && w.unmatchedTotal == 0) {
          return frame(DsNote(icon: Icons.schedule, title: 'No background work', body: 'No agent started anything in the background between ${prettyDay(w.from)} and ${prettyDay(w.to)}.'), trailing: trailing);
        }
        return frame(_Body(w: w), trailing: trailing);
      },
    );
  }
}

class _Body extends ConsumerWidget {
  const _Body({required this.w});
  final BackgroundWork w;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = DsTheme.of(context).p;
    final t = Theme.of(context).textTheme;
    int n(String k) => w.byStatus[k] ?? 0;
    final other = w.total - n('completed') - n('failed') - n('no_notice') - n('failed_to_start');
    return ListView(children: [
      Wrap(spacing: DsSpace.x3, runSpacing: DsSpace.x3, children: [
        SizedBox(width: 170, child: DsMetric(label: 'Started', value: fmtCount(w.total), hint: w.byTool.entries.map((e) => '${e.value} ${e.key}').join(' · '))),
        SizedBox(width: 170, child: DsMetric(label: 'Completed', value: fmtCount(n('completed')))),
        SizedBox(width: 170, child: DsMetric(label: 'Failed', value: fmtCount(n('failed') + n('failed_to_start')), hint: other > 0 ? '$other ended another way (e.g. stopped)' : null)),
        SizedBox(width: 170, child: DsMetric(label: 'No notice', value: fmtCount(n('no_notice')), hint: 'running or never reported')),
        SizedBox(width: 170, child: DsMetric(label: 'Agent tokens', value: fmtCount(w.subagentTokens), unavailable: w.tasks.every((x) => x.tokens == null), hint: 'as the notices report')),
      ]),
      const SizedBox(height: DsSpace.x4),
      Text('TASKS', style: t.labelSmall),
      const SizedBox(height: DsSpace.x2),
      DsPanel(
        padding: const EdgeInsets.symmetric(vertical: DsSpace.x2),
        child: Column(children: [
          for (final x in w.tasks)
            Padding(
              key: ValueKey('task-${x.id}'),
              padding: const EdgeInsets.symmetric(horizontal: DsSpace.x3, vertical: 6),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  DsBadge(label: _label(x.status), tone: _tone(x.status)),
                  const SizedBox(width: DsSpace.x2),
                  Text(x.tool, style: TextStyle(fontFamily: DsFont.mono, fontSize: 12, color: p.accent)),
                  const SizedBox(width: DsSpace.x2),
                  Expanded(child: Text(x.what.isEmpty ? '(no description)' : x.what, style: t.bodyMedium, overflow: TextOverflow.ellipsis)),
                  if (x.requestId != null && x.requestDay != null)
                    TextButton(key: ValueKey('open-task-${x.id}'), style: TextButton.styleFrom(minimumSize: const Size(0, 28), padding: const EdgeInsets.symmetric(horizontal: 8)), onPressed: () => openRequest(ref, x.requestDay!, x.requestId!), child: const Text('Request')),
                ]),
                const SizedBox(height: 2),
                Text(
                  [
                    'started ${fmtDay(DateTime.fromMillisecondsSinceEpoch(x.startedMs))} ${fmtTime(x.startedMs)}',
                    x.actor,
                    if (x.waitedMs != null) 'notice ${fmtDuration(x.waitedMs)} later',
                    if (x.reportedMs != null) 'agent reports ${fmtDuration(x.reportedMs)} of work',
                    if (x.tokens != null) '${fmtCount(x.tokens!)} tokens',
                    if (x.toolUses != null) '${x.toolUses} tool uses',
                  ].join(' · '),
                  style: t.bodySmall,
                ),
                if (x.summary != null && x.summary!.isNotEmpty) Text(x.summary!, style: t.bodySmall?.copyWith(color: p.muted)),
              ]),
            ),
        ]),
      ),
      if (w.total > w.tasks.length) Padding(padding: const EdgeInsets.only(top: DsSpace.x2), child: Text('Showing the latest ${w.tasks.length} of ${fmtCount(w.total)} tasks', style: t.bodySmall)),
      const SizedBox(height: DsSpace.x1),
      Text('"No completion notice" means the log holds no report for the task: it may still be running, or it may never have reported. Transcendence cannot tell which. "Notice later" is when the report reached the agent, not how long the work took.', style: t.bodySmall),
      if (w.unmatchedTotal > 0) ...[
        const SizedBox(height: DsSpace.x4),
        Text('REPORTS WITH NO START IN THE LOG', style: t.labelSmall),
        const SizedBox(height: DsSpace.x2),
        DsPanel(
          padding: const EdgeInsets.symmetric(vertical: DsSpace.x2),
          child: Column(children: [
            for (final u in w.unmatched)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: DsSpace.x3, vertical: 3),
                child: Row(children: [
                  DsBadge(label: _label(u.status), tone: _tone(u.status)),
                  const SizedBox(width: DsSpace.x2),
                  Expanded(child: Text('${fmtDay(DateTime.fromMillisecondsSinceEpoch(u.tsMs))} ${fmtTime(u.tsMs)} · ${u.summary.isEmpty ? u.taskId : u.summary}', style: t.bodySmall, overflow: TextOverflow.ellipsis)),
                ]),
              ),
          ]),
        ),
        Padding(padding: const EdgeInsets.only(top: DsSpace.x2), child: Text('These tasks were started before Transcendence began logging, or on a day before this range.${w.unmatchedTotal > w.unmatched.length ? ' Showing ${w.unmatched.length} of ${w.unmatchedTotal}.' : ''}', style: t.bodySmall)),
      ],
    ]);
  }
}
