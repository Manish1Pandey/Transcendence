import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/theme/theme.dart';
import '../../core/theme/tokens.dart';
import '../../core/ui/ds_panel.dart';
import '../../data/models.dart';
import '../../data/providers.dart';
import 'day_state.dart';

const _monthNames = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

int _valueOf(CalendarDay d, HeatMetric m) => switch (m) { HeatMetric.events => d.events, HeatMetric.tokens => d.tokens, HeatMetric.errors => d.errors };

/// 0 = nothing, 1..4 = relative to the busiest day of the whole log, so months are comparable.
int heatLevel(int value, int max) {
  if (value <= 0 || max <= 0) return 0;
  final r = value / max;
  return r < 0.15 ? 1 : (r < 0.40 ? 2 : (r < 0.70 ? 3 : 4));
}

/// Month grid, shaded by activity. Pick any day to open it.
class CalendarHeatmap extends ConsumerWidget {
  const CalendarHeatmap({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = DsTheme.of(context).p;
    final t = Theme.of(context).textTheme;
    final cal = ref.watch(calendarProvider);
    final month = ref.watch(shownMonthProvider);
    final metric = ref.watch(heatMetricProvider);
    final selected = ref.watch(selectedDayProvider);
    final today = ref.watch(todayProvider);

    return DsPanel(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          IconButton(tooltip: 'Previous month', visualDensity: VisualDensity.compact, icon: const Icon(Icons.chevron_left), onPressed: () => ref.read(shownMonthProvider.notifier).move(-1)),
          Expanded(child: Text('${_monthNames[month.month - 1]} ${month.year}', textAlign: TextAlign.center, style: t.titleMedium)),
          IconButton(tooltip: 'Next month', visualDensity: VisualDensity.compact, icon: const Icon(Icons.chevron_right), onPressed: () => ref.read(shownMonthProvider.notifier).move(1)),
        ]),
        const SizedBox(height: DsSpace.x2),
        SegmentedButton<HeatMetric>(
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(value: HeatMetric.events, label: Text('Events')),
            ButtonSegment(value: HeatMetric.tokens, label: Text('Tokens')),
            ButtonSegment(value: HeatMetric.errors, label: Text('Errors')),
          ],
          selected: {metric},
          onSelectionChanged: (s) => ref.read(heatMetricProvider.notifier).set(s.first),
        ),
        const SizedBox(height: DsSpace.x4),
        cal.when(
          loading: () => const SizedBox(height: 220, child: Center(child: CircularProgressIndicator())),
          error: (e, _) => SizedBox(height: 120, child: Center(child: Text('Calendar unavailable: $e', style: t.bodySmall))),
          data: (c) {
            final byDay = {for (final d in c.value.days) d.day: d};
            final removed = c.value.removedDays.toSet();
            final max = c.value.days.fold<int>(0, (m, d) => _valueOf(d, metric) > m ? _valueOf(d, metric) : m);
            return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _Grid(month: month, byDay: byDay, removed: removed, max: max, metric: metric, selected: selected, today: today, onPick: (d) {
                ref.read(selectedDayProvider.notifier).select(d);
              }),
              const SizedBox(height: DsSpace.x3),
              _Legend(metric: metric, max: max),
              if (c.fromCache) Padding(padding: const EdgeInsets.only(top: DsSpace.x2), child: Text('Core offline · calendar as of ${fmtTime(c.syncedAt.millisecondsSinceEpoch)}', style: t.bodySmall?.copyWith(color: p.warn))),
            ]);
          },
        ),
      ]),
    );
  }
}

Color heatColor(DsPalette p, HeatMetric m, int level) {
  final base = m == HeatMetric.errors ? p.error : p.accent;
  return level == 0 ? Colors.transparent : base.withValues(alpha: const <double>[0, 0.16, 0.32, 0.55, 0.85][level]);
}

class _Grid extends StatelessWidget {
  const _Grid({required this.month, required this.byDay, required this.removed, required this.max, required this.metric, required this.selected, required this.today, required this.onPick});
  final DateTime month;
  final Map<String, CalendarDay> byDay;
  final Set<String> removed;
  final int max;
  final HeatMetric metric;
  final String selected, today;
  final void Function(String) onPick;

  @override
  Widget build(BuildContext context) {
    final p = DsTheme.of(context).p;
    final t = Theme.of(context).textTheme;
    final lead = (DateTime(month.year, month.month).weekday + 6) % 7; // Monday first
    final days = DateTime(month.year, month.month + 1, 0).day;
    final cells = <Widget>[
      for (final w in _weekdays) Center(child: Text(w, style: t.labelSmall)),
      for (var i = 0; i < lead; i++) const SizedBox.shrink(),
      for (var d = 1; d <= days; d++) _cell(context, p, fmtDay(DateTime(month.year, month.month, d)), d),
    ];
    return GridView.count(crossAxisCount: 7, shrinkWrap: true, physics: const NeverScrollableScrollPhysics(), mainAxisSpacing: 4, crossAxisSpacing: 4, children: cells);
  }

  Widget _cell(BuildContext context, DsPalette p, String day, int n) {
    final data = byDay[day];
    final isRemoved = removed.contains(day);
    final value = data == null ? 0 : _valueOf(data, metric);
    final level = heatLevel(value, max);
    final isSel = day == selected;
    final future = day.compareTo(today) > 0;
    final what = isRemoved
        ? 'removed by the retention policy'
        : data == null
            ? 'no data captured'
            : '${data.events} events, ${fmtCount(data.tokens)} tokens, ${data.errors} errors';
    final onHot = level >= 3;
    return Semantics(
      button: !future,
      selected: isSel,
      label: '$day, $what',
      child: Tooltip(
        message: '$day\n$what',
        child: InkWell(
          onTap: future ? null : () => onPick(day),
          borderRadius: DsRadius.smAll,
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: DsRadius.smAll,
              color: heatColor(p, metric, level),
              border: Border.all(color: isSel ? p.text : (day == today ? p.accent : p.border), width: isSel ? 1.6 : 1),
            ),
            child: Center(
              child: isRemoved
                  ? Icon(Icons.delete_sweep_outlined, size: 14, color: p.faint)
                  : Text('$n', style: TextStyle(fontFamily: DsFont.mono, fontSize: 12, fontWeight: isSel ? FontWeight.w700 : FontWeight.w500, color: future ? p.faint : (onHot ? (p.brightness == Brightness.dark ? p.bg : p.onAccent) : p.text))),
            ),
          ),
        ),
      ),
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend({required this.metric, required this.max});
  final HeatMetric metric;
  final int max;

  @override
  Widget build(BuildContext context) {
    final p = DsTheme.of(context).p;
    final t = Theme.of(context).textTheme;
    return Row(children: [
      Text('less', style: t.bodySmall),
      const SizedBox(width: DsSpace.x2),
      for (var l = 0; l <= 4; l++)
        Container(width: 16, height: 12, margin: const EdgeInsets.only(right: 3), decoration: BoxDecoration(color: heatColor(p, metric, l), borderRadius: BorderRadius.circular(3), border: Border.all(color: p.border))),
      const SizedBox(width: DsSpace.x1),
      Text('more${max > 0 ? ' · peak ${fmtCount(max)}' : ''}', style: t.bodySmall),
    ]);
  }
}
