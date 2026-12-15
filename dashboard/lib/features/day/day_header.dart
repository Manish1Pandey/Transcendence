import 'dart:async';

import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/theme/tokens.dart';
import '../../data/live_feed.dart';
import '../../data/providers.dart';
import '../agents/agents_state.dart';
import 'day_state.dart';

/// Reloads everything shown for a day.
void refreshDay(WidgetRef ref, String day) {
  ref.invalidate(daySummaryProvider(day));
  ref.invalidate(dayHoursProvider(day));
  ref.invalidate(dayActorsProvider(day));
  ref.invalidate(dayTreeProvider(day));
  ref.invalidate(dayRequestsProvider(day));
  ref.invalidate(requestDetailProvider);
  ref.invalidate(networkProvider);
  ref.invalidate(ledgerProvider);
  ref.invalidate(toolsProvider);
  ref.invalidate(hookFiringsProvider);
  ref.invalidate(toolCallsProvider);
  ref.invalidate(daySecurityProvider(day));
  ref.invalidate(dayRadarProvider(day));
  ref.invalidate(dayCodeProvider(day));
  ref.invalidate(backgroundProvider);
  ref.invalidate(costProvider);
  ref.invalidate(environmentProvider);
  ref.invalidate(agentsReportProvider);
  ref.invalidate(wasteProvider);
  ref.invalidate(budgetsProvider);
  ref.invalidate(docProvider);
  ref.invalidate(pluginsProvider);
  ref.invalidate(pluginPanelProvider);
  ref.invalidate(agentEventsProvider);
  ref.invalidate(calendarProvider);
  ref.invalidate(timelineProvider);
}

/// Today keeps changing: reload it shortly after new live events arrive (debounced). Other days never change.
void useDayAutoRefresh(WidgetRef ref, String day) {
  final today = ref.watch(todayProvider);
  final timer = useRef<Timer?>(null);
  useEffect(() => () => timer.value?.cancel(), const []);
  ref.listen(liveFeedProvider.select((s) => s.lastId), (prev, next) {
    if (day != today || prev == null || next == prev) return;
    timer.value?.cancel();
    timer.value = Timer(const Duration(seconds: 2), () => refreshDay(ref, day));
  });
}

/// Previous / next / Today / Refresh for the selected day, shared by every day-based screen.
class DayHeader extends ConsumerWidget {
  const DayHeader({super.key, required this.day, this.trailing});
  final String day;
  final Widget? trailing;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context).textTheme;
    final today = ref.watch(todayProvider);
    return Row(children: [
      IconButton(tooltip: 'Previous day', icon: const Icon(Icons.chevron_left), onPressed: () => _go(ref, -1)),
      IconButton(tooltip: 'Next day', icon: const Icon(Icons.chevron_right), onPressed: day == today ? null : () => _go(ref, 1)),
      const SizedBox(width: DsSpace.x2),
      Expanded(child: Text(prettyDay(day), style: t.headlineMedium)),
      if (day != today) TextButton(onPressed: () => _pick(ref, today), child: const Text('Today')),
      ?trailing,
      IconButton(tooltip: 'Refresh', icon: const Icon(Icons.refresh), onPressed: () => refreshDay(ref, day)),
    ]);
  }

  void _go(WidgetRef ref, int by) {
    ref.read(selectedDayProvider.notifier).shift(by);
    ref.read(shownMonthProvider.notifier).showDayOf(ref.read(selectedDayProvider));
  }

  void _pick(WidgetRef ref, String d) {
    ref.read(selectedDayProvider.notifier).select(d);
    ref.read(shownMonthProvider.notifier).showDayOf(d);
  }
}
