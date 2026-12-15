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

/// Security for one day, from what was recorded: redactions, sensitive names tools were given, paths outside the
/// project, calls that never reported, plus name-based sensitive-data tags in the code. Nothing here is a guess dressed as fact.
class SecurityScreen extends HookConsumerWidget {
  const SecurityScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final day = ref.watch(selectedDayProvider);
    useDayAutoRefresh(ref, day);
    final sec = ref.watch(daySecurityProvider(day));
    final removed = ref.watch(calendarProvider).value?.value.removedDays.contains(day) ?? false;

    Widget frame(Widget body, {Widget? trailing}) => Padding(
          padding: const EdgeInsets.all(DsSpace.x5),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [DayHeader(day: day, trailing: trailing), const SizedBox(height: DsSpace.x3), Expanded(child: body)]),
        );

    if (removed) {
      return frame(DsNote(icon: Icons.delete_sweep_outlined, title: 'This day was removed', body: 'The retention policy deleted ${prettyDay(day)}, including its security records.'));
    }
    return sec.when(
      loading: () => frame(const Center(child: CircularProgressIndicator())),
      error: (e, _) => frame(e is ApiUnreachable
          ? DsNote(icon: Icons.cloud_off, title: 'Core offline, and this day is not in the offline copy', body: 'Start the core to load security for ${prettyDay(day)}.')
          : DsNote(icon: Icons.error_outline, title: 'Cannot load security', body: '$e')),
      data: (c) {
        final trailing = c.fromCache ? Padding(padding: const EdgeInsets.only(right: DsSpace.x2), child: DsBadge(label: 'offline copy · ${fmtTime(c.syncedAt.millisecondsSinceEpoch)}', tone: Tone.warn, glyph: '!')) : null;
        if (c.value.events == 0) {
          return frame(DsNote(icon: Icons.sensors_off, title: 'No data captured', body: 'Transcendence recorded nothing on ${prettyDay(day)}, so there is nothing to check.'), trailing: trailing);
        }
        return frame(_Body(s: c.value), trailing: trailing);
      },
    );
  }
}

class _Body extends ConsumerWidget {
  const _Body({required this.s});
  final DaySecurity s;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = DsTheme.of(context).p;
    final t = Theme.of(context).textTheme;
    final tags = ref.watch(codeSecurityProvider);

    final tiles = LayoutBuilder(builder: (_, box) {
      final cards = [
        DsMetric(label: 'Secrets redacted', value: fmtCount(s.redactionTotal), hint: 'in ${fmtCount(s.redactionEvents)} events, never stored'),
        DsMetric(label: 'Sensitive names', value: fmtCount(s.sensitive.count), hint: 'tool calls that mentioned one'),
        DsMetric(label: 'Outside project', value: fmtCount(s.outside.count), hint: 'file tools, paths beyond the project'),
        DsMetric(label: 'Never reported', value: fmtCount(s.neverReported.count), hint: 'blocked or interrupted calls'),
      ];
      if (box.maxWidth < 700) {
        return Wrap(spacing: DsSpace.x3, runSpacing: DsSpace.x3, children: [for (final c in cards) SizedBox(width: (box.maxWidth - DsSpace.x3) / 2, child: c)]);
      }
      return Row(children: [for (var i = 0; i < cards.length; i++) ...[if (i > 0) const SizedBox(width: DsSpace.x3), Expanded(child: cards[i])]]);
    });

    return ListView(children: [
      tiles,
      const SizedBox(height: DsSpace.x3),
      _Section(
        title: 'Redactions',
        caption: 'Secrets found in prompts and tool data were replaced before anything was written to disk.',
        empty: 'Nothing was redacted on this day.',
        children: [
          if (s.redactions.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: DsSpace.x3, vertical: DsSpace.x2),
              child: Wrap(spacing: DsSpace.x2, runSpacing: DsSpace.x2, children: [for (final r in s.redactions) DsBadge(label: '${r.name} · ${r.count}', tone: Tone.violet, mono: true)]),
            ),
        ],
      ),
      _Section(title: 'Sensitive names mentioned', caption: 'The tool was given a path or command naming something sensitive. This shows it was mentioned, not that it was read.', empty: 'No tool call mentioned a sensitive name.', count: s.sensitive.count, shown: s.sensitive.items.length, children: [for (final h in s.sensitive.items) _HitRow(h: h, badge: h.label, tone: Tone.warn)]),
      _Section(title: 'Outside the project', caption: 'File tools given an absolute path beyond the session\'s project folder.', empty: 'No file tool left the project.', count: s.outside.count, shown: s.outside.items.length, children: [for (final h in s.outside.items) _HitRow(h: h, badge: 'outside', tone: Tone.info)]),
      _Section(title: 'Never reported', caption: 'Calls that started but never finished: blocked by a hook or permission, or interrupted.', empty: 'Every call that started also reported back.', count: s.neverReported.count, shown: s.neverReported.items.length, children: [for (final h in s.neverReported.items) _HitRow(h: h, badge: 'no result', tone: Tone.error)]),
      DsPanel(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Text('SENSITIVE-DATA TAGS IN CODE', style: t.labelSmall),
            const SizedBox(width: DsSpace.x2),
            const DsBadge(label: '~ inferred from names', tone: Tone.warn),
          ]),
          const SizedBox(height: DsSpace.x1),
          Text('Symbols whose name words suggest card, credential, token or identity data. A name is a hint, not proof of data flow.', style: t.bodySmall),
          const SizedBox(height: DsSpace.x3),
          tags.when(
            loading: () => const Padding(padding: EdgeInsets.all(DsSpace.x3), child: Center(child: CircularProgressIndicator())),
            error: (e, _) => Text(e is ApiUnreachable ? 'Core offline: code tags are not in the offline copy.' : 'Cannot load code tags: $e', style: t.bodySmall?.copyWith(color: p.warn)),
            data: (c) => c.value.filesIndexed == 0
                ? Text('The code index is empty, so nothing was tagged.', style: t.bodyMedium?.copyWith(color: p.muted))
                : Column(children: [for (final tag in c.value.tags) _TagRow(tag: tag)]),
          ),
        ]),
      ),
      const SizedBox(height: DsSpace.x3),
      DsPanel(
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(Icons.info_outline, size: 18, color: p.info),
          const SizedBox(width: DsSpace.x3),
          Expanded(child: Text(['${fmtCount(s.toolCalls)} tool calls on this day, ${fmtCount(s.failedCalls)} failed.', ...s.limits, 'Data-flow tracing is not available.'].join(' '), style: t.bodyMedium)),
        ]),
      ),
    ]);
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.caption, required this.empty, required this.children, this.count, this.shown});
  final String title, caption, empty;
  final List<Widget> children;
  final int? count, shown;

  @override
  Widget build(BuildContext context) {
    final p = DsTheme.of(context).p;
    final t = Theme.of(context).textTheme;
    final none = children.isEmpty;
    return Padding(
      padding: const EdgeInsets.only(bottom: DsSpace.x3),
      child: DsPanel(
        padding: const EdgeInsets.symmetric(vertical: DsSpace.x3),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: DsSpace.x3),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title.toUpperCase(), style: t.labelSmall),
              const SizedBox(height: DsSpace.x1),
              Text(caption, style: t.bodySmall),
            ]),
          ),
          const SizedBox(height: DsSpace.x2),
          if (none) Padding(padding: const EdgeInsets.symmetric(horizontal: DsSpace.x3, vertical: DsSpace.x2), child: Text(empty, style: t.bodyMedium?.copyWith(color: p.muted))),
          ...children,
          if (count != null && shown != null && count! > shown!) Padding(padding: const EdgeInsets.symmetric(horizontal: DsSpace.x3, vertical: DsSpace.x2), child: Text('Showing the first $shown of $count.', style: t.bodySmall)),
        ]),
      ),
    );
  }
}

class _HitRow extends StatelessWidget {
  const _HitRow({required this.h, required this.badge, required this.tone});
  final SecurityHit h;
  final String badge;
  final Tone tone;

  @override
  Widget build(BuildContext context) {
    final p = DsTheme.of(context).p;
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: DsSpace.x3, vertical: DsSpace.x2),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(width: 64, child: Text(fmtTime(h.tsMs), style: TextStyle(fontFamily: DsFont.mono, fontSize: 12, color: p.muted))),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${h.tool} · ${h.actor}', style: t.bodyMedium?.copyWith(color: p.text)),
            Text(h.text, style: TextStyle(fontFamily: DsFont.mono, fontSize: 11, color: p.muted), maxLines: 2, overflow: TextOverflow.ellipsis),
          ]),
        ),
        const SizedBox(width: DsSpace.x2),
        DsBadge(label: badge, tone: tone),
      ]),
    );
  }
}

class _TagRow extends StatelessWidget {
  const _TagRow({required this.tag});
  final CodeTag tag;

  @override
  Widget build(BuildContext context) {
    final p = DsTheme.of(context).p;
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: DsSpace.x3),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Text(tag.tag, style: t.titleSmall),
          const SizedBox(width: DsSpace.x2),
          Text(tag.symbols == 0 ? 'no matching symbols' : '${tag.symbols} symbols in ${tag.files} files', style: t.bodySmall),
          const Spacer(),
          Text(tag.words.join(' · '), style: TextStyle(fontFamily: DsFont.mono, fontSize: 11, color: p.faint)),
        ]),
        for (final e in tag.examples.take(4))
          Padding(
            padding: const EdgeInsets.only(left: DsSpace.x3, top: 2),
            child: Text('${e.file}:${e.line}  ${e.kind} ${e.name}', style: TextStyle(fontFamily: DsFont.mono, fontSize: 11, color: p.muted), overflow: TextOverflow.ellipsis),
          ),
        if (tag.symbols > tag.examples.take(4).length) Padding(padding: const EdgeInsets.only(left: DsSpace.x3, top: 2), child: Text('and ${tag.symbols - tag.examples.take(4).length} more', style: t.bodySmall)),
      ]),
    );
  }
}
