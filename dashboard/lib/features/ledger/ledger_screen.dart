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

/// How many days the ledger covers, ending at the selected day.
final ledgerDaysProvider = NotifierProvider<LedgerDays, int>(LedgerDays.new);

class LedgerDays extends Notifier<int> {
  @override
  int build() => 7;
  void set(int days) => state = days;
}

const _ranges = [7, 30];

/// Where the tokens went: totals, per day, per model, per agent role and the biggest sessions, as the log recorded them.
class LedgerScreen extends HookConsumerWidget {
  const LedgerScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final day = ref.watch(selectedDayProvider);
    useDayAutoRefresh(ref, day);
    final days = ref.watch(ledgerDaysProvider);
    final ledger = ref.watch(ledgerProvider((to: day, days: days)));

    Widget frame(Widget body, {Widget? trailing}) => Padding(
          padding: const EdgeInsets.all(DsSpace.x5),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            DayHeader(day: day, trailing: trailing),
            const SizedBox(height: DsSpace.x3),
            _RangePicker(days: days),
            const SizedBox(height: DsSpace.x3),
            Expanded(child: body),
          ]),
        );

    return ledger.when(
      loading: () => frame(const Center(child: CircularProgressIndicator())),
      error: (e, _) => frame(e is ApiUnreachable
          ? const DsNote(icon: Icons.cloud_off, title: 'Core offline, and this range is not in the offline copy', body: 'Start the core to load the token ledger.')
          : DsNote(icon: Icons.error_outline, title: 'Cannot load the ledger', body: '$e')),
      data: (c) {
        final trailing = c.fromCache ? Padding(padding: const EdgeInsets.only(right: DsSpace.x2), child: DsBadge(label: 'offline copy · ${fmtTime(c.syncedAt.millisecondsSinceEpoch)}', tone: Tone.warn, glyph: '!')) : null;
        final l = c.value;
        if (l.events == 0) {
          return frame(DsNote(icon: Icons.sensors_off, title: 'No data captured', body: 'Transcendence recorded nothing between ${prettyDay(l.from)} and ${prettyDay(l.to)}.'), trailing: trailing);
        }
        if (l.withTokens == 0) {
          return frame(const DsNote(icon: Icons.toll_outlined, title: 'No token counts recorded', body: 'Events were captured in this range, but the agent reported no token usage with them, so there is nothing to total.'), trailing: trailing);
        }
        return frame(_Body(ledger: l, selectedDay: day), trailing: trailing);
      },
    );
  }
}

class _RangePicker extends ConsumerWidget {
  const _RangePicker({required this.days});
  final int days;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context).textTheme;
    return Row(children: [
      Text('RANGE', style: t.labelSmall),
      const SizedBox(width: DsSpace.x3),
      for (final r in _ranges) ...[
        ChoiceChip(label: Text('Last $r days'), selected: days == r, onSelected: (_) => ref.read(ledgerDaysProvider.notifier).set(r)),
        const SizedBox(width: DsSpace.x2),
      ],
    ]);
  }
}

class _Body extends StatelessWidget {
  const _Body({required this.ledger, required this.selectedDay});
  final Ledger ledger;
  final String selectedDay;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final p = DsTheme.of(context).p;
    final s = ledger.totals;
    final share = s.cacheShare;
    final wide = MediaQuery.sizeOf(context).width >= 1000;

    final tiles = LayoutBuilder(builder: (_, box) {
      final cards = [
        DsMetric(label: 'Input tokens', value: fmtCount(s.tokensIn), hint: 'fresh input, not from cache'),
        DsMetric(label: 'Output tokens', value: fmtCount(s.tokensOut), hint: 'written by the model'),
        DsMetric(label: 'Cache read', value: fmtCount(s.tokensCache), hint: 'cached input reused'),
        DsMetric(label: 'Cache share', value: share == null ? '' : '${(share * 100).toStringAsFixed(0)}%', unavailable: share == null, hint: 'of all input, from cache'),
      ];
      if (box.maxWidth < 700) {
        return Wrap(spacing: DsSpace.x3, runSpacing: DsSpace.x3, children: [for (final c in cards) SizedBox(width: (box.maxWidth - DsSpace.x3) / 2, child: c)]);
      }
      return Row(children: [for (var i = 0; i < cards.length; i++) ...[if (i > 0) const SizedBox(width: DsSpace.x3), Expanded(child: cards[i])]]);
    });

    final breakdowns = [
      _Breakdown(title: 'By model', rows: ledger.byModel, empty: 'No model was recorded with tokens.'),
      _Breakdown(title: 'By agent role', rows: ledger.byRole, empty: 'No tokens by role.'),
      _Breakdown(title: 'Biggest sessions', rows: ledger.bySession, empty: 'No sessions with tokens.'),
    ];

    return ListView(children: [
      tiles,
      const SizedBox(height: DsSpace.x3),
      _DayBars(rows: ledger.byDay, selectedDay: selectedDay),
      const SizedBox(height: DsSpace.x3),
      if (wide)
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [for (var i = 0; i < breakdowns.length; i++) ...[if (i > 0) const SizedBox(width: DsSpace.x3), Expanded(child: breakdowns[i])]])
      else
        for (final b in breakdowns) Padding(padding: const EdgeInsets.only(bottom: DsSpace.x3), child: b),
      const SizedBox(height: DsSpace.x3),
      DsPanel(
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(Icons.info_outline, size: 18, color: p.info),
          const SizedBox(width: DsSpace.x3),
          Expanded(
            child: Text(
              'Tokens are exactly what the agent reported, across ${ledger.sessions} sessions: ${fmtCount(ledger.withTokens)} of ${fmtCount(ledger.events)} events carried a count. '
              'No prices are recorded, so no cost is shown.',
              style: t.bodyMedium,
            ),
          ),
        ]),
      ),
    ]);
  }
}

/// One stacked bar per day (input under output). The selected day is outlined.
class _DayBars extends StatelessWidget {
  const _DayBars({required this.rows, required this.selectedDay});
  final List<LedgerRow> rows;
  final String selectedDay;

  @override
  Widget build(BuildContext context) {
    final p = DsTheme.of(context).p;
    final t = Theme.of(context).textTheme;
    final peak = rows.fold<int>(0, (m, r) => r.sums.total > m ? r.sums.total : m);
    const h = 120.0;
    return DsPanel(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Text('TOKENS PER DAY', style: t.labelSmall),
          const Spacer(),
          _Key(color: p.accent, label: 'input'),
          const SizedBox(width: DsSpace.x3),
          _Key(color: p.violet, label: 'output'),
        ]),
        const SizedBox(height: DsSpace.x3),
        SizedBox(
          height: h + 18,
          child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            for (final r in rows)
              Expanded(
                child: Tooltip(
                  message: '${prettyDay(r.key)}\n${fmtCount(r.sums.tokensIn)} in · ${fmtCount(r.sums.tokensOut)} out',
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 1.5),
                    child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                      Container(
                        height: peak == 0 ? 0 : h * r.sums.tokensOut / peak,
                        decoration: BoxDecoration(color: p.violet, borderRadius: const BorderRadius.vertical(top: Radius.circular(3))),
                      ),
                      Container(
                        height: peak == 0 ? 0 : h * r.sums.tokensIn / peak,
                        decoration: BoxDecoration(color: p.accent, border: r.key == selectedDay ? Border.all(color: p.text, width: 1.5) : null),
                      ),
                      if (r.sums.total == 0) Container(height: 2, color: p.border),
                      const SizedBox(height: 4),
                      SizedBox(height: 14, child: rows.length <= 8 || r.key.endsWith('-01') || r.key == selectedDay ? Text(r.key.substring(8), style: t.bodySmall, maxLines: 1) : null),
                    ]),
                  ),
                ),
              ),
          ]),
        ),
      ]),
    );
  }
}

class _Key extends StatelessWidget {
  const _Key({required this.color, required this.label});
  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        Container(width: 10, height: 10, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(2))),
        const SizedBox(width: DsSpace.x1),
        Text(label, style: Theme.of(context).textTheme.bodySmall),
      ]);
}

class _Breakdown extends StatelessWidget {
  const _Breakdown({required this.title, required this.rows, required this.empty});
  final String title, empty;
  final List<LedgerRow> rows;

  @override
  Widget build(BuildContext context) {
    final p = DsTheme.of(context).p;
    final t = Theme.of(context).textTheme;
    final peak = rows.fold<int>(0, (m, r) => r.sums.total > m ? r.sums.total : m);
    return DsPanel(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title.toUpperCase(), style: t.labelSmall),
        const SizedBox(height: DsSpace.x3),
        if (rows.isEmpty) Text(empty, style: t.bodySmall),
        for (final r in rows)
          Padding(
            padding: const EdgeInsets.only(bottom: DsSpace.x3),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(child: Text(r.label, style: t.bodyMedium?.copyWith(color: p.text), overflow: TextOverflow.ellipsis)),
                Text(fmtCount(r.sums.total), style: TextStyle(fontFamily: DsFont.mono, fontSize: 13, color: p.text)),
              ]),
              const SizedBox(height: 4),
              ClipRRect(
                borderRadius: BorderRadius.circular(2),
                child: LinearProgressIndicator(value: peak == 0 ? 0 : r.sums.total / peak, minHeight: 4, color: p.accent, backgroundColor: p.border),
              ),
              const SizedBox(height: 4),
              Text(
                [
                  '${fmtCount(r.sums.tokensIn)} in · ${fmtCount(r.sums.tokensOut)} out',
                  if (r.sums.tokensCache > 0) '${fmtCount(r.sums.tokensCache)} cached',
                  if (r.detail != null) r.detail!,
                ].join(' · '),
                style: t.bodySmall,
              ),
            ]),
          ),
      ]),
    );
  }
}
