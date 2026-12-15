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
import '../tools/tools_screen.dart' show openRequest;

/// Days of warnings and refusals shown, ending at the selected day.
final budgetsDaysProvider = NotifierProvider<BudgetsDays, int>(BudgetsDays.new);

class BudgetsDays extends Notifier<int> {
  @override
  int build() => 7;
  void set(int days) => state = days;
}

String _stamp(int ms) => '${fmtDay(DateTime.fromMillisecondsSinceEpoch(ms))} ${fmtTime(ms)}';
String _short(String id) => id.length > 8 ? id.substring(0, 8) : id;
String _unit(BudgetRow b) => b.measure == 'tokens' ? 'tokens' : 'tool calls';

(String, Tone, String) _look(String? state, String action) => switch (state) {
      'over' => (action == 'block' ? 'blocking' : 'over limit', Tone.error, '×'),
      'warn' => ('warning', Tone.warn, '!'),
      'block' => ('blocked a call', Tone.error, '×'),
      _ => ('within limit', Tone.ok, '✓'),
    };

const _example = '[[budget]]\nname = "daily tokens"\nscope = "day"        # day | task (the current request)\nmeasure = "tokens"   # tokens | tool_calls\nlimit = 2000000\nwarn_at = 0.8\naction = "block"     # block | warn';

/// Limits on tokens or tool calls per day or per request: where each stands, and every warning and refusal so far.
class BudgetsScreen extends HookConsumerWidget {
  const BudgetsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final day = ref.watch(selectedDayProvider);
    useDayAutoRefresh(ref, day);
    final days = ref.watch(budgetsDaysProvider);
    final rep = ref.watch(budgetsProvider((to: day, days: days)));
    final t = Theme.of(context).textTheme;

    Widget frame(Widget body, {Widget? trailing}) => Padding(
          padding: const EdgeInsets.all(DsSpace.x5),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            DayHeader(day: day, trailing: trailing),
            const SizedBox(height: DsSpace.x3),
            Row(children: [
              Text('HISTORY', style: t.labelSmall),
              const SizedBox(width: DsSpace.x3),
              for (final r in const [7, 30]) ...[
                ChoiceChip(label: Text('Last $r days'), selected: days == r, onSelected: (_) => ref.read(budgetsDaysProvider.notifier).set(r)),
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
          ? const DsNote(icon: Icons.cloud_off, title: 'Core offline, and this range is not in the offline copy', body: 'Start the core to see budgets.')
          : DsNote(icon: Icons.error_outline, title: 'Cannot load budgets', body: '$e')),
      data: (c) {
        final trailing = c.fromCache ? Padding(padding: const EdgeInsets.only(right: DsSpace.x2), child: DsBadge(label: 'offline copy · ${fmtTime(c.syncedAt.millisecondsSinceEpoch)}', tone: Tone.warn, glyph: '!')) : null;
        return frame(_Body(r: c.value), trailing: trailing);
      },
    );
  }
}

class _Body extends StatelessWidget {
  const _Body({required this.r});
  final BudgetsReport r;

  @override
  Widget build(BuildContext context) {
    final p = DsTheme.of(context).p;
    final t = Theme.of(context).textTheme;
    final mono = TextStyle(fontFamily: DsFont.mono, fontSize: 12, color: p.text);
    Widget head(String s) => Padding(padding: const EdgeInsets.only(top: DsSpace.x4, bottom: DsSpace.x2), child: Text(s, style: t.labelSmall));
    return ListView(children: [
      if (r.budgets.isEmpty)
        DsPanel(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('No budget is set, so nothing is limited.', style: t.titleSmall),
            const SizedBox(height: DsSpace.x2),
            Text('Add one to ${r.suggestedFile} (or ~/.transcendence/budget.toml):', style: t.bodySmall),
            const SizedBox(height: DsSpace.x2),
            Text(_example, key: const ValueKey('budget-example'), style: mono),
          ]),
        )
      else ...[
        Text('Rules from ${r.file}', key: const ValueKey('budget-file'), style: t.bodySmall),
        const SizedBox(height: DsSpace.x2),
        for (final b in r.budgets) Padding(padding: const EdgeInsets.only(bottom: DsSpace.x3), child: _BudgetCard(key: ValueKey('budget-${b.name}'), b: b)),
      ],
      head('WARNINGS AND REFUSALS'),
      DsPanel(
        padding: const EdgeInsets.symmetric(vertical: DsSpace.x2),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (r.events.isEmpty) Padding(padding: const EdgeInsets.all(DsSpace.x3), child: Text('No warning and no refusal in this range.', style: t.bodySmall)),
          for (var i = 0; i < r.events.length; i++)
            Padding(
              key: ValueKey('budget-event-$i'),
              padding: const EdgeInsets.symmetric(horizontal: DsSpace.x3, vertical: 5),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Wrap(spacing: DsSpace.x2, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  Text(_stamp(r.events[i].tsMs), style: t.bodySmall),
                  Builder(builder: (_) {
                    final l = _look(r.events[i].state, 'block');
                    return DsBadge(label: r.events[i].state == 'block' ? 'blocked a call' : r.events[i].state == 'over' ? 'limit reached' : 'warning', tone: l.$2, glyph: l.$3);
                  }),
                  Text('${r.events[i].name} · ${_short(r.events[i].session)}', style: t.bodySmall),
                ]),
                Text(r.events[i].text, style: t.bodySmall),
              ]),
            ),
        ]),
      ),
      if (r.eventsTotal > r.events.length) Padding(padding: const EdgeInsets.only(top: DsSpace.x2), child: Text('Showing the latest ${r.events.length} of ${r.eventsTotal}', style: t.bodySmall)),
      head('NOT AVAILABLE'),
      for (final n in r.notAvailable) Padding(padding: const EdgeInsets.only(bottom: 4), child: Text('Not available: $n', style: t.bodySmall)),
    ]);
  }
}

class _BudgetCard extends ConsumerWidget {
  const _BudgetCard({super.key, required this.b});
  final BudgetRow b;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = DsTheme.of(context).p;
    final t = Theme.of(context).textTheme;
    final mono = TextStyle(fontFamily: DsFont.mono, fontSize: 12, color: p.text);
    Widget bar(int used, String state) {
      final l = _look(state, b.action);
      final color = switch (state) { 'over' => p.error, 'warn' => p.warn, _ => p.accent };
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text('${fmtCount(used)} of ${fmtCount(b.limit)} ${_unit(b)}', style: mono)),
          DsBadge(label: l.$1, tone: l.$2, glyph: l.$3),
        ]),
        const SizedBox(height: 4),
        ClipRRect(borderRadius: BorderRadius.circular(2), child: LinearProgressIndicator(value: (used / b.limit).clamp(0.0, 1.0), minHeight: 6, color: color, backgroundColor: p.border)),
      ]);
    }

    return DsPanel(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Wrap(spacing: DsSpace.x2, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
          Text(b.name, style: t.titleSmall),
          DsBadge(label: b.scope == 'day' ? 'per day' : 'per request'),
          DsBadge(label: b.measure == 'tokens' ? 'tokens' : 'tool calls'),
          DsBadge(label: b.action == 'block' ? 'blocks at limit' : 'warns only'),
          Text('warns at ${(b.warnAt * 100).round()}%', style: t.bodySmall),
        ]),
        const SizedBox(height: DsSpace.x2),
        if (b.scope == 'day' && b.used != null) bar(b.used!, b.state ?? 'ok'),
        if (b.scope == 'day' && b.measure == 'tokens')
          Padding(padding: const EdgeInsets.only(top: 4), child: Text(b.asOfMs == null ? 'No request with token counts yet today.' : 'Tokens counted up to ${fmtTime(b.asOfMs!)} (the last transcript import).', style: t.bodySmall)),
        if (b.scope == 'task') ...[
          if (b.tasks.isEmpty) Text('No request on this day.', style: t.bodySmall),
          for (var i = 0; i < b.tasks.length; i++)
            Padding(
              key: ValueKey('task-${b.name}-$i'),
              padding: const EdgeInsets.only(top: DsSpace.x2),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(children: [
                  Expanded(child: Text(b.tasks[i].text.isEmpty ? '(no text)' : b.tasks[i].text, style: t.bodySmall, maxLines: 1, overflow: TextOverflow.ellipsis)),
                  TextButton(key: ValueKey('open-task-${b.name}-$i'), style: TextButton.styleFrom(minimumSize: const Size(0, 28), padding: const EdgeInsets.symmetric(horizontal: 8)), onPressed: () => openRequest(ref, b.tasks[i].requestDay, b.tasks[i].requestId), child: const Text('Request')),
                ]),
                bar(b.tasks[i].used, b.tasks[i].state),
              ]),
            ),
          if (b.tasksTotal > b.tasks.length) Padding(padding: const EdgeInsets.only(top: 4), child: Text('Showing the heaviest ${b.tasks.length} of ${b.tasksTotal} requests', style: t.bodySmall)),
        ],
      ]),
    );
  }
}
