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
import '../events/event_view.dart';

/// Id of the reasoning block whose text is open. A new day starts with none open.
final selectedReasoningProvider = NotifierProvider<SelectedReasoning, int?>(SelectedReasoning.new);

class SelectedReasoning extends Notifier<int?> {
  @override
  int? build() {
    ref.watch(selectedDayProvider);
    return null;
  }

  void select(int? id) => state = state == id ? null : id;
}

const _kind = DayFilter(kind: 'thinking');

/// Which reasoning blocks are listed: null follows the default (only those with text, when any exist).
final reasoningTextOnlyProvider = NotifierProvider<ReasoningTextOnly, bool?>(ReasoningTextOnly.new);

class ReasoningTextOnly extends Notifier<bool?> {
  @override
  bool? build() {
    ref.watch(selectedDayProvider);
    return null;
  }

  void set(bool v) => state = v;
}

/// What the model reasoned, per day: every reasoning block, its text when the agent stored it, and an honest marker when it did not.
class ReasoningScreen extends HookConsumerWidget {
  const ReasoningScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final day = ref.watch(selectedDayProvider);
    useDayAutoRefresh(ref, day);
    final summary = ref.watch(daySummaryProvider(day));
    final removed = ref.watch(calendarProvider).value?.value.removedDays.contains(day) ?? false;

    Widget frame(Widget body, {Widget? trailing}) => Padding(
          padding: const EdgeInsets.all(DsSpace.x5),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [DayHeader(day: day, trailing: trailing), const SizedBox(height: DsSpace.x3), Expanded(child: body)]),
        );

    if (removed) {
      return frame(DsNote(icon: Icons.delete_sweep_outlined, title: 'This day was removed', body: 'The retention policy deleted ${prettyDay(day)}, including its reasoning.'));
    }
    return summary.when(
      loading: () => frame(const Center(child: CircularProgressIndicator())),
      error: (e, _) => frame(e is ApiUnreachable
          ? DsNote(icon: Icons.cloud_off, title: 'Core offline, and this day is not in the offline copy', body: 'Start the core to load reasoning for ${prettyDay(day)}.')
          : DsNote(icon: Icons.error_outline, title: 'Cannot load this day', body: '$e')),
      data: (c) {
        final t = c.value.totals;
        final trailing = c.fromCache ? Padding(padding: const EdgeInsets.only(right: DsSpace.x2), child: DsBadge(label: 'offline copy · ${fmtTime(c.syncedAt.millisecondsSinceEpoch)}', tone: Tone.warn, glyph: '!')) : null;
        if (t.events == 0) {
          return frame(DsNote(icon: Icons.sensors_off, title: 'No data captured', body: 'Transcendence recorded nothing on ${prettyDay(day)}, so there is no reasoning to show.'), trailing: trailing);
        }
        if (t.thinkingBlocks == 0) {
          return frame(DsNote(icon: Icons.psychology_outlined, title: 'No reasoning on this day', body: 'The agent did not reason on ${prettyDay(day)}, or its client does not report reasoning at all.'), trailing: trailing);
        }
        return frame(_Body(day: day, totals: t), trailing: trailing);
      },
    );
  }
}

class _Body extends ConsumerWidget {
  const _Body({required this.day, required this.totals});
  final String day;
  final DayTotals totals;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = DsTheme.of(context).p;
    final t = Theme.of(context).textTheme;
    final wide = MediaQuery.sizeOf(context).width >= 1000;
    final textOnly = ref.watch(reasoningTextOnlyProvider) ?? (totals.thinkingWithText > 0);
    final key = TimelineKey(day, _kind, newestFirst: true, withText: textOnly);
    final timeline = ref.watch(timelineProvider(key));
    final selectedId = ref.watch(selectedReasoningProvider);
    final stored = totals.thinkingWithText;
    final missing = totals.thinkingNotStored;

    final tiles = Row(children: [
      Expanded(child: DsMetric(label: 'Reasoning blocks', value: fmtCount(totals.thinkingBlocks), hint: 'of ${fmtCount(totals.events)} events that day')),
      const SizedBox(width: DsSpace.x3),
      Expanded(child: DsMetric(label: 'Text stored', value: fmtCount(stored), hint: stored == 0 ? 'none readable' : 'readable below')),
      const SizedBox(width: DsSpace.x3),
      Expanded(child: DsMetric(label: 'Content not stored', value: fmtCount(missing), hint: 'present, text not written')),
    ]);

    final explain = stored == 0
        ? Padding(
            padding: const EdgeInsets.only(top: DsSpace.x3),
            child: DsPanel(
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(Icons.info_outline, size: 18, color: p.info),
                const SizedBox(width: DsSpace.x3),
                Expanded(child: Text('The agent reasoned ${totals.thinkingBlocks} times on this day, but its client did not write any reasoning text to disk. Transcendence shows only what exists: when and how often it reasoned, never an invented thought.', style: t.bodyMedium)),
              ]),
            ),
          )
        : const SizedBox.shrink();

    final list = timeline.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => DsNote(icon: Icons.error_outline, title: 'Cannot load reasoning', body: '$e'),
      data: (x) {
        if (x.items.isEmpty) return const DsNote(icon: Icons.psychology_outlined, title: 'No reasoning blocks', body: 'This day has no reasoning events.');
        return ListView.separated(
          padding: const EdgeInsets.all(DsSpace.x2),
          itemCount: x.items.length + 1,
          separatorBuilder: (_, _) => const SizedBox(height: 2),
          itemBuilder: (_, i) {
            if (i == x.items.length) {
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: DsSpace.x3),
                child: Column(children: [
                  Text('Showing ${x.items.length} of ${x.total}${x.fromCache ? ' · offline copy' : ''}', style: t.bodySmall),
                  if (x.loadError != null) Text(x.loadError!, style: t.bodySmall?.copyWith(color: p.error)),
                  if (x.next != null)
                    Padding(
                      padding: const EdgeInsets.only(top: DsSpace.x2),
                      child: OutlinedButton(onPressed: x.loadingMore ? null : () => ref.read(timelineProvider(key).notifier).loadMore(), child: Text(x.loadingMore ? 'Loading…' : 'Load more')),
                    ),
                ]),
              );
            }
            final e = x.items[i];
            return ReasoningRow(event: e, selected: e.id == selectedId, onTap: () => ref.read(selectedReasoningProvider.notifier).select(e.id));
          },
        );
      },
    );

    EventItem? selected;
    for (final e in timeline.value?.items ?? const <EventItem>[]) {
      if (e.id == selectedId) selected = e;
    }
    final choose = Padding(
      padding: const EdgeInsets.fromLTRB(DsSpace.x3, DsSpace.x2, DsSpace.x3, DsSpace.x1),
      child: Wrap(spacing: DsSpace.x2, runSpacing: DsSpace.x1, crossAxisAlignment: WrapCrossAlignment.center, children: [
        ChoiceChip(label: Text('Text stored (${fmtCount(stored)})'), selected: textOnly, onSelected: (_) => ref.read(reasoningTextOnlyProvider.notifier).set(true)),
        ChoiceChip(label: Text('All (${fmtCount(totals.thinkingBlocks)})'), selected: !textOnly, onSelected: (_) => ref.read(reasoningTextOnlyProvider.notifier).set(false)),
        Text('Latest first', style: t.bodySmall),
      ]),
    );
    final listPanel = DsPanel(padding: EdgeInsets.zero, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [choose, Expanded(child: list)]));
    final detail = selected == null ? null : DsPanel(child: SingleChildScrollView(child: ReasoningDetail(preview: selected)));

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      tiles,
      explain,
      const SizedBox(height: DsSpace.x3),
      Expanded(
        child: wide
            ? Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Expanded(flex: 3, child: listPanel),
                if (detail != null) ...[const SizedBox(width: DsSpace.x3), Expanded(flex: 2, child: detail)],
              ])
            : Column(children: [Expanded(flex: 3, child: listPanel), if (detail != null) ...[const SizedBox(height: DsSpace.x3), Expanded(flex: 2, child: detail)]]),
      ),
    ]);
  }
}

/// One reasoning block in the list: its text right there when it was stored, an honest marker when it was not.
class ReasoningRow extends StatelessWidget {
  const ReasoningRow({super.key, required this.event, required this.selected, required this.onTap});
  final EventItem event;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = DsTheme.of(context).p;
    final t = Theme.of(context).textTheme;
    final l = lookOf(event);
    final has = event.input.trim().isNotEmpty;
    return Semantics(
      button: true,
      selected: selected,
      label: 'Reasoning at ${fmtTime(event.tsMs)}, ${has ? 'text stored' : 'text not stored'}',
      child: InkWell(
        onTap: onTap,
        borderRadius: DsRadius.mdAll,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: DsSpace.x3, vertical: DsSpace.x2),
          decoration: BoxDecoration(
            borderRadius: DsRadius.mdAll,
            color: selected ? p.accent.withValues(alpha: 0.10) : Colors.transparent,
            border: Border.all(color: selected ? p.accent.withValues(alpha: 0.45) : Colors.transparent),
          ),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(width: 72, child: Text(fmtTime(event.tsMs), style: TextStyle(fontFamily: DsFont.mono, fontSize: 12, color: p.muted))),
            SizedBox(width: 92, child: Align(alignment: Alignment.centerLeft, child: DsBadge(label: l.actorLabel, tone: l.actorTone))),
            Expanded(
              child: has
                  ? Text(event.input.trim(), maxLines: 6, overflow: TextOverflow.ellipsis, style: t.bodyMedium?.copyWith(color: p.text, height: 1.5))
                  : Text(reasoningNotStored, style: t.bodyMedium?.copyWith(color: p.faint, fontStyle: FontStyle.italic)),
            ),
          ]),
        ),
      ),
    );
  }
}

/// One reasoning block in full: the complete text when stored, how long the model took, and how big it was.
class ReasoningDetail extends ConsumerWidget {
  const ReasoningDetail({super.key, required this.preview});
  final EventItem preview;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = DsTheme.of(context).p;
    final t = Theme.of(context).textTheme;
    final full = ref.watch(eventFullProvider(preview.id));
    final item = full.value?.value.item ?? preview;
    final ms = full.value?.value.thinkingMs;
    final l = lookOf(item);
    final has = item.input.trim().isNotEmpty;
    final words = has ? item.input.trim().split(RegExp(r'\s+')).length : 0;
    final cut = preview.truncated && full.value == null;

    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Wrap(spacing: DsSpace.x2, runSpacing: DsSpace.x2, crossAxisAlignment: WrapCrossAlignment.center, children: [
        Text('Reasoning', style: t.titleLarge),
        DsBadge(label: l.actorLabel, tone: l.actorTone),
        DsBadge(label: has ? 'text stored' : 'text not stored', tone: has ? Tone.ok : Tone.neutral, glyph: has ? '✓' : null),
        if (ms != null) DsBadge(label: 'took ${fmtDuration(ms)}', mono: true),
      ]),
      const SizedBox(height: DsSpace.x1),
      Text('${fmtTime(item.tsMs)} · ${item.session.isEmpty ? 'no session' : 'session ${item.session.length <= 6 ? item.session : item.session.substring(0, 6)}'}${item.model.isEmpty ? '' : ' · ${item.model}'}', style: t.bodySmall),
      const SizedBox(height: DsSpace.x4),
      if (has) ...[
        Text('TEXT · ${fmtCount(item.inputChars)} characters · ${fmtCount(words)}${cut ? '+' : ''} words', style: t.labelSmall),
        const SizedBox(height: DsSpace.x1),
        DecoratedBox(
          decoration: BoxDecoration(color: p.bg, borderRadius: DsRadius.mdAll, border: Border.all(color: p.border)),
          child: Padding(padding: const EdgeInsets.all(DsSpace.x3), child: SelectableText(item.input, style: TextStyle(fontFamily: DsFont.ui, fontSize: 13, height: 1.6, color: p.text))),
        ),
        if (cut) Padding(padding: const EdgeInsets.only(top: DsSpace.x2), child: Text(full.hasError ? 'Showing the first ${preview.input.length} of ${fmtCount(preview.inputChars)} characters; the complete text could not be loaded (${full.error}).' : 'Loading the complete text…', style: t.bodySmall)),
      ] else
        DecoratedBox(
          decoration: BoxDecoration(color: p.bg, borderRadius: DsRadius.mdAll, border: Border.all(color: p.border)),
          child: Padding(
            padding: const EdgeInsets.all(DsSpace.x3),
            child: Text('$reasoningNotStored. The agent reported that it reasoned here${ms == null ? '' : ' for ${fmtDuration(ms)}'}, but its client did not write the thought itself to disk.', style: t.bodyMedium?.copyWith(color: p.faint, fontStyle: FontStyle.italic)),
          ),
        ),
    ]);
  }
}
