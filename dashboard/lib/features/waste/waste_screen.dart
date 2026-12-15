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
final wasteDaysProvider = NotifierProvider<WasteDays, int>(WasteDays.new);

class WasteDays extends Notifier<int> {
  @override
  int build() => 7;
  void set(int days) => state = days;
}

String _stamp(int ms) => '${fmtDay(DateTime.fromMillisecondsSinceEpoch(ms))} ${fmtTime(ms)}';
String _short(String id) => id.length > 8 ? id.substring(0, 8) : id;

const _titles = {'repeated_read': 'Repeated reads', 'repeated_failure': 'Repeated failures', 'search_loop': 'Search loops'};
const _words = {'repeated_read': 'same read', 'repeated_failure': 'same call failed', 'search_loop': 'searches in a row'};

/// Agents doing the same thing again without getting anywhere: the identical file read repeated with no write to it,
/// the identical call failing again and again, and long runs of searches. Reports; it does not stop anything.
class WasteScreen extends HookConsumerWidget {
  const WasteScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final day = ref.watch(selectedDayProvider);
    useDayAutoRefresh(ref, day);
    final days = ref.watch(wasteDaysProvider);
    final rep = ref.watch(wasteProvider((to: day, days: days)));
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
                ChoiceChip(label: Text('Last $r days'), selected: days == r, onSelected: (_) => ref.read(wasteDaysProvider.notifier).set(r)),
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
          ? const DsNote(icon: Icons.cloud_off, title: 'Core offline, and this range is not in the offline copy', body: 'Start the core to see waste.')
          : DsNote(icon: Icons.error_outline, title: 'Cannot load waste', body: '$e')),
      data: (c) {
        final trailing = c.fromCache ? Padding(padding: const EdgeInsets.only(right: DsSpace.x2), child: DsBadge(label: 'offline copy · ${fmtTime(c.syncedAt.millisecondsSinceEpoch)}', tone: Tone.warn, glyph: '!')) : null;
        return frame(_Body(r: c.value), trailing: trailing);
      },
    );
  }
}

class _Body extends StatelessWidget {
  const _Body({required this.r});
  final WasteReport r;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final limits = {'repeated_read': r.repeatReads, 'repeated_failure': r.repeatFailures, 'search_loop': r.searchLoop};
    Widget head(String s) => Padding(padding: const EdgeInsets.only(top: DsSpace.x4, bottom: DsSpace.x2), child: Text(s, style: t.labelSmall));
    return ListView(children: [
      Wrap(spacing: DsSpace.x3, runSpacing: DsSpace.x3, children: [
        for (final k in r.kinds)
          SizedBox(
            key: ValueKey('kind-${k.kind}'),
            width: 200,
            child: DsMetric(label: _titles[k.kind] ?? k.kind, value: '${k.findings}', hint: k.findings == 0 ? 'none at ${limits[k.kind]}+' : '${k.repeatCalls} repeat calls · flagged at ${limits[k.kind]}+'),
          ),
      ]),
      head('FINDINGS'),
      DsPanel(
        padding: const EdgeInsets.symmetric(vertical: DsSpace.x2),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (r.findings.isEmpty)
            Padding(padding: const EdgeInsets.all(DsSpace.x3), child: Text('Nothing flagged in this range. The limits are ${r.repeatReads} identical reads, ${r.repeatFailures} identical failures or ${r.searchLoop} searches in a row.', style: t.bodySmall)),
          for (var i = 0; i < r.findings.length; i++) _Row(key: ValueKey('finding-$i'), index: i, f: r.findings[i]),
        ]),
      ),
      if (r.total > r.findings.length) Padding(padding: const EdgeInsets.only(top: DsSpace.x2), child: Text('Showing the latest ${r.findings.length} of ${r.total}', style: t.bodySmall)),
      if (r.notAvailable.isNotEmpty) ...[
        head('NOT AVAILABLE'),
        for (final n in r.notAvailable) Padding(padding: const EdgeInsets.only(bottom: 4), child: Text('Not available: $n', style: t.bodySmall)),
      ],
    ]);
  }
}

class _Row extends ConsumerWidget {
  const _Row({super.key, required this.index, required this.f});
  final int index;
  final WasteFinding f;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = DsTheme.of(context).p;
    final t = Theme.of(context).textTheme;
    final mono = TextStyle(fontFamily: DsFont.mono, fontSize: 12, color: p.text);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: DsSpace.x3, vertical: 6),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Wrap(spacing: DsSpace.x2, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
          Text(_stamp(f.lastMs), style: t.bodySmall),
          DsBadge(label: '${f.count}× ${_words[f.kind] ?? f.kind}', tone: Tone.warn, glyph: '!'),
          Text('${f.actor.isEmpty ? 'main' : f.actor} · ${_short(f.session)}', style: t.bodySmall),
          if (f.requestId != null && f.requestDay != null)
            TextButton(key: ValueKey('open-finding-$index'), style: TextButton.styleFrom(minimumSize: const Size(0, 28), padding: const EdgeInsets.symmetric(horizontal: 8)), onPressed: () => openRequest(ref, f.requestDay!, f.requestId!), child: const Text('Request')),
        ]),
        const SizedBox(height: 2),
        Text(f.target, style: mono, overflow: TextOverflow.ellipsis),
        for (final s in f.samples) Text(s, style: t.bodySmall, overflow: TextOverflow.ellipsis),
      ]),
    );
  }
}
