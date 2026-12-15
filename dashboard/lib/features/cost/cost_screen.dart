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
final costDaysProvider = NotifierProvider<CostDays, int>(CostDays.new);

class CostDays extends Notifier<int> {
  @override
  int build() => 7;
  void set(int days) => state = days;
}

String _money(double v, String cur) => '${cur.isEmpty ? '' : '$cur '}${v < 1 ? v.toStringAsFixed(4) : v.toStringAsFixed(2)}';

/// Where the tokens went: per agent, per request and per week. Spend appears only when the user has supplied prices;
/// otherwise it says so. Savings versus raw reads and usage against a weekly cap are stated as not available.
class CostScreen extends HookConsumerWidget {
  const CostScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final day = ref.watch(selectedDayProvider);
    useDayAutoRefresh(ref, day);
    final days = ref.watch(costDaysProvider);
    final cost = ref.watch(costProvider((to: day, days: days)));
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
                ChoiceChip(label: Text('Last $r days'), selected: days == r, onSelected: (_) => ref.read(costDaysProvider.notifier).set(r)),
                const SizedBox(width: DsSpace.x2),
              ],
            ]),
            const SizedBox(height: DsSpace.x3),
            Expanded(child: body),
          ]),
        );

    return cost.when(
      loading: () => frame(const Center(child: CircularProgressIndicator())),
      error: (e, _) => frame(e is ApiUnreachable
          ? const DsNote(icon: Icons.cloud_off, title: 'Core offline, and this range is not in the offline copy', body: 'Start the core to see the cost.')
          : DsNote(icon: Icons.error_outline, title: 'Cannot load the cost', body: '$e')),
      data: (c) {
        final trailing = c.fromCache ? Padding(padding: const EdgeInsets.only(right: DsSpace.x2), child: DsBadge(label: 'offline copy · ${fmtTime(c.syncedAt.millisecondsSinceEpoch)}', tone: Tone.warn, glyph: '!')) : null;
        final r = c.value;
        if (r.totals.events == 0) {
          return frame(DsNote(icon: Icons.payments_outlined, title: 'No tokens recorded', body: 'No event between ${prettyDay(r.from)} and ${prettyDay(r.to)} carries token counts. Hook events carry none; they come from the transcript.'), trailing: trailing);
        }
        return frame(_Body(r: r), trailing: trailing);
      },
    );
  }
}

class _Body extends ConsumerWidget {
  const _Body({required this.r});
  final CostReport r;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = DsTheme.of(context).p;
    final t = Theme.of(context).textTheme;
    final tot = r.totals;
    final partial = r.pricesPresent && tot.unpricedEvents > 0;
    return ListView(children: [
      Wrap(spacing: DsSpace.x3, runSpacing: DsSpace.x3, children: [
        SizedBox(width: 170, child: DsMetric(label: 'Tokens in', value: fmtCount(tot.tokensIn))),
        SizedBox(width: 170, child: DsMetric(label: 'Tokens out', value: fmtCount(tot.tokensOut))),
        SizedBox(width: 170, child: DsMetric(label: 'Cache tokens', value: fmtCount(tot.tokensCache))),
        SizedBox(
          width: 220,
          child: DsMetric(
            label: 'Spend',
            value: tot.spend == null ? '' : _money(tot.spend!, r.currency),
            unavailable: tot.spend == null,
            hint: !r.pricesPresent ? 'no prices file' : (partial ? 'at least: ${tot.unpricedEvents} events not priced' : null),
          ),
        ),
      ]),
      const SizedBox(height: DsSpace.x3),
      if (!r.pricesPresent) DsNote(icon: Icons.sell_outlined, title: 'Spend needs prices', body: 'Transcendence has no built-in prices. Add per-million rates in ${r.pricesPath} (matches, input, output, cache per model) and spend appears.'),
      if (partial)
        DsNote(icon: Icons.warning_amber_outlined, title: 'Some tokens could not be priced', body: 'No price matches ${r.unpricedModels.entries.map((e) => '${e.key} (${e.value})').join(', ')}, or cache tokens had no cache rate. Spend is a lower bound.'),
      const SizedBox(height: DsSpace.x3),
      Text('BY AGENT', style: t.labelSmall),
      const SizedBox(height: DsSpace.x2),
      DsPanel(
        padding: const EdgeInsets.symmetric(vertical: DsSpace.x2),
        child: Column(children: [
          for (final a in r.actors)
            _Bar(
              key: ValueKey('actor-${a.session}-${a.actor}'),
              label: a.actor.isEmpty ? '(unnamed)' : a.actor,
              sub: 'session ${a.session.length > 8 ? a.session.substring(0, 8) : a.session}',
              sum: a.sum,
              max: r.actors.first.sum.weight,
              cur: r.currency,
            ),
        ]),
      ),
      if (r.actorsTotal > r.actors.length) Padding(padding: const EdgeInsets.only(top: DsSpace.x2), child: Text('Showing ${r.actors.length} of ${r.actorsTotal} agents', style: t.bodySmall)),
      const SizedBox(height: DsSpace.x4),
      Text('BY REQUEST', style: t.labelSmall),
      const SizedBox(height: DsSpace.x2),
      DsPanel(
        padding: const EdgeInsets.symmetric(vertical: DsSpace.x2),
        child: Column(children: [
          for (final q in r.requests)
            _Bar(
              key: ValueKey('request-${q.id}'),
              label: q.text.isEmpty ? '(empty prompt)' : q.text,
              sub: q.day ?? '',
              sum: q.sum,
              max: r.requests.first.sum.weight,
              cur: r.currency,
              action: q.day == null ? null : TextButton(key: ValueKey('open-cost-${q.id}'), style: TextButton.styleFrom(minimumSize: const Size(0, 28), padding: const EdgeInsets.symmetric(horizontal: 8)), onPressed: () => openRequest(ref, q.day!, q.id), child: const Text('Request')),
            ),
        ]),
      ),
      if (r.requestsTotal > r.requests.length) Padding(padding: const EdgeInsets.only(top: DsSpace.x2), child: Text('Showing the heaviest ${r.requests.length} of ${r.requestsTotal} requests', style: t.bodySmall)),
      if (r.unattributed.events > 0) Padding(padding: const EdgeInsets.only(top: DsSpace.x2), child: Text('${r.unattributed.events} events (${fmtCount(r.unattributed.weight)} tokens) came before any prompt in this range, so no request owns them.', style: t.bodySmall)),
      const SizedBox(height: DsSpace.x4),
      Text('BY WEEK (STARTING MONDAY)', style: t.labelSmall),
      const SizedBox(height: DsSpace.x2),
      DsPanel(
        padding: const EdgeInsets.symmetric(vertical: DsSpace.x2),
        child: Column(children: [
          for (final w in r.weeks) _Bar(key: ValueKey('week-${w.week}'), label: w.week, sub: '${w.sum.events} events', sum: w.sum, max: r.weeks.map((x) => x.sum.weight).reduce((a, b) => a > b ? a : b), cur: r.currency),
        ]),
      ),
      const SizedBox(height: DsSpace.x3),
      for (final n in r.notAvailable) Padding(padding: const EdgeInsets.only(bottom: 2), child: Text('Not available: $n', style: t.bodySmall?.copyWith(color: p.muted))),
      Text('Tokens are what the transcript reported; hook events carry none. Cache tokens are shown apart and priced only with the cache rate you set.', style: t.bodySmall),
    ]);
  }
}

class _Bar extends StatelessWidget {
  const _Bar({super.key, required this.label, required this.sub, required this.sum, required this.max, required this.cur, this.action});
  final String label, sub, cur;
  final CostSum sum;
  final int max;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final p = DsTheme.of(context).p;
    final t = Theme.of(context).textTheme;
    final share = max <= 0 ? 0.0 : (sum.weight / max).clamp(0.0, 1.0);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: DsSpace.x3, vertical: 5),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text(label, style: t.bodyMedium, overflow: TextOverflow.ellipsis)),
          ?action,
          const SizedBox(width: DsSpace.x2),
          Text('${fmtCount(sum.tokensIn)} in · ${fmtCount(sum.tokensOut)} out${sum.tokensCache > 0 ? ' · ${fmtCount(sum.tokensCache)} cache' : ''}${sum.spend == null ? '' : ' · ${_money(sum.spend!, cur)}'}', style: TextStyle(fontFamily: DsFont.mono, fontSize: 12, color: p.text)),
        ]),
        const SizedBox(height: 3),
        ClipRRect(
          borderRadius: BorderRadius.circular(2),
          child: LinearProgressIndicator(value: share, minHeight: 4, color: p.accent, backgroundColor: p.border),
        ),
        if (sub.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 2), child: Text(sub, style: t.bodySmall)),
      ]),
    );
  }
}
