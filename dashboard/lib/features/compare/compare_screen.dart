import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/theme/theme.dart';
import '../../core/theme/tokens.dart';
import '../../core/ui/ds_note.dart';
import '../../core/ui/ds_panel.dart';
import '../../data/api_client.dart';
import '../../data/models.dart';
import '../../data/providers.dart';

/// The two sessions being compared (session ids); either may be unset.
final compareSelectionProvider = NotifierProvider<CompareSelection, ({String? a, String? b})>(CompareSelection.new);

class CompareSelection extends Notifier<({String? a, String? b})> {
  @override
  ({String? a, String? b}) build() => (a: null, b: null);
  void setA(String? id) => state = (a: id, b: state.b);
  void setB(String? id) => state = (a: state.a, b: id);
}

String _label(SessionBrief s) {
  final p = (s.firstPrompt ?? '').replaceAll('\n', ' ').trim();
  final when = DateTime.fromMillisecondsSinceEpoch(s.firstMs);
  return '${p.isEmpty ? s.id : (p.length > 48 ? '${p.substring(0, 48)}…' : p)} · ${fmtDay(when)} ${fmtTime(s.firstMs)}';
}

/// Two sessions side by side, from what was recorded. Differences are shown, not judged.
class CompareScreen extends ConsumerWidget {
  const CompareScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sessions = ref.watch(sessionsProvider);
    final sel = ref.watch(compareSelectionProvider);
    final t = Theme.of(context).textTheme;

    Widget frame(Widget body, {List<SessionBrief>? list, bool cached = false, DateTime? at}) {
      Widget picker(String key, String hint, String? value, void Function(String?) set) => DropdownButton<String>(
            key: ValueKey(key),
            isExpanded: true,
            hint: Text(hint),
            value: list != null && list.any((s) => s.id == value) ? value : null,
            items: [for (final s in list ?? const <SessionBrief>[]) DropdownMenuItem(value: s.id, child: Text(_label(s), overflow: TextOverflow.ellipsis))],
            onChanged: list == null ? null : set,
          );
      return Padding(
        padding: const EdgeInsets.all(DsSpace.x5),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          LayoutBuilder(builder: (context, box) {
            final a = picker('pick-a', 'Session A', sel.a, ref.read(compareSelectionProvider.notifier).setA);
            final b = picker('pick-b', 'Session B', sel.b, ref.read(compareSelectionProvider.notifier).setB);
            final refresh = IconButton(tooltip: 'Reload', onPressed: () { ref.invalidate(sessionsProvider); ref.invalidate(compareProvider); }, icon: const Icon(Icons.refresh));
            return box.maxWidth >= 700
                ? Row(children: [Expanded(child: a), const SizedBox(width: DsSpace.x3), Expanded(child: b), refresh])
                : Column(children: [a, b, Align(alignment: Alignment.centerRight, child: refresh)]);
          }),
          if (cached && at != null) Padding(padding: const EdgeInsets.only(bottom: DsSpace.x2), child: Text('offline copy · ${fmtTime(at.millisecondsSinceEpoch)}', style: t.bodySmall)),
          const SizedBox(height: DsSpace.x3),
          Expanded(child: body),
        ]),
      );
    }

    return sessions.when(
      loading: () => frame(const Center(child: CircularProgressIndicator())),
      error: (e, _) => frame(e is ApiUnreachable
          ? const DsNote(icon: Icons.cloud_off, title: 'Core offline, and sessions are not in the offline copy', body: 'Start the core to compare sessions.')
          : DsNote(icon: Icons.error_outline, title: 'Cannot read the sessions', body: '$e')),
      data: (c) {
        final list = c.value;
        Widget body;
        if (list.length < 2) {
          body = DsNote(icon: Icons.compare_arrows, title: list.isEmpty ? 'No sessions recorded yet' : 'Only one session recorded', body: 'Comparing needs two sessions.');
        } else if (sel.a == null || sel.b == null) {
          body = const DsNote(icon: Icons.compare_arrows, title: 'Pick two sessions', body: 'Choose a session in each box above to see them side by side.');
        } else if (sel.a == sel.b) {
          body = const DsNote(icon: Icons.compare_arrows, title: 'Same session twice', body: 'Pick two different sessions.');
        } else {
          body = _Result(k: (a: sel.a!, b: sel.b!));
        }
        return frame(body, list: list, cached: c.fromCache, at: c.syncedAt);
      },
    );
  }
}

class _Result extends ConsumerWidget {
  const _Result({required this.k});
  final ({String a, String b}) k;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ref.watch(compareProvider(k)).when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => e is ApiUnreachable
              ? const DsNote(icon: Icons.cloud_off, title: 'Core offline, and this comparison is not in the offline copy', body: 'Start the core to compare these sessions.')
              : DsNote(icon: Icons.error_outline, title: 'Cannot compare', body: '$e'),
          data: (c) {
            final r = c.value;
            if (!r.a.found || !r.b.found) {
              final gone = [if (!r.a.found) r.a.id, if (!r.b.found) r.b.id];
              return DsNote(icon: Icons.search_off, title: 'Session not found', body: 'The core has no events for ${gone.join(' and ')}.');
            }
            return _Table(r: r);
          },
        );
  }
}

class _Table extends StatelessWidget {
  const _Table({required this.r});
  final Comparison r;

  @override
  Widget build(BuildContext context) {
    final p = DsTheme.of(context).p;
    final t = Theme.of(context).textTheme;
    final (a, b) = (r.a, r.b);

    Widget row(String label, String va, String vb, {String? diff, bool head = false}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Row(children: [
            Expanded(flex: 3, child: Text(label, style: head ? t.labelSmall : t.bodyMedium?.copyWith(color: p.muted))),
            Expanded(flex: 3, child: Text(va, textAlign: TextAlign.end, style: head ? t.labelSmall : TextStyle(fontFamily: DsFont.mono, fontSize: 13, color: p.text))),
            Expanded(flex: 3, child: Text(vb, textAlign: TextAlign.end, style: head ? t.labelSmall : TextStyle(fontFamily: DsFont.mono, fontSize: 13, color: p.text))),
            Expanded(flex: 2, child: Text(diff ?? '', textAlign: TextAlign.end, style: TextStyle(fontFamily: DsFont.mono, fontSize: 12, color: p.muted))),
          ]),
        );
    String sd(int x, int y) => y == x ? 'same' : '${y > x ? '+' : '−'}${fmtCount((y - x).abs())}';
    Widget num(String label, int x, int y) => row(label, fmtCount(x), fmtCount(y), diff: sd(x, y));
    Widget tok(String label, int Function(SessionStats) f) => row(label, a.hasTokens ? fmtCount(f(a)) : 'not available', b.hasTokens ? fmtCount(f(b)) : 'not available',
        diff: a.hasTokens && b.hasTokens ? sd(f(a), f(b)) : null);

    final summary = DsPanel(
      child: Column(children: [
        row('', 'A', 'B', diff: 'B − A', head: true),
        row('Duration', fmtDuration(a.durationMs), fmtDuration(b.durationMs)),
        num('Events', a.events, b.events),
        num('Prompts', a.prompts, b.prompts),
        num('Tool calls', a.toolCalls, b.toolCalls),
        num('Failed calls', a.failed, b.failed),
        num('Never reported', a.abandoned, b.abandoned),
        num('Subagents', a.subagents, b.subagents),
        tok('Input tokens', (s) => s.tokensIn),
        tok('Output tokens', (s) => s.tokensOut),
        tok('Cache read', (s) => s.tokensCache),
        row('Models', a.models.isEmpty ? 'none recorded' : a.models.join(', '), b.models.isEmpty ? 'none recorded' : b.models.join(', ')),
        num('Files read', a.filesRead, b.filesRead),
        num('Files changed', a.filesChanged, b.filesChanged),
        num('Outside project', a.filesOutside, b.filesOutside),
      ]),
    );

    final tools = DsPanel(
      child: Column(children: [
        row('TOOL', 'A', 'B', diff: 'B − A', head: true),
        if (r.tools.isEmpty) Align(alignment: Alignment.centerLeft, child: Text('Neither session called a tool.', style: t.bodySmall)),
        for (final x in r.tools)
          row(x.name, x.a == 0 ? '–' : '${fmtCount(x.a)}${x.aFailed > 0 ? ' (${x.aFailed} failed)' : ''}', x.b == 0 ? '–' : '${fmtCount(x.b)}${x.bFailed > 0 ? ' (${x.bFailed} failed)' : ''}', diff: sd(x.a, x.b)),
      ]),
    );

    Widget files(String title, List<String> list, int count) => DsPanel(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('$title · $count', style: t.labelSmall),
            const SizedBox(height: DsSpace.x2),
            if (list.isEmpty) Text('none', style: t.bodySmall),
            for (final f in list) Padding(padding: const EdgeInsets.only(bottom: 2), child: SelectableText(f, style: TextStyle(fontFamily: DsFont.mono, fontSize: 12, color: p.text))),
            if (count > list.length) Text('Showing the first ${list.length} of $count', style: t.bodySmall),
          ]),
        );

    return ListView(children: [
      summary,
      const SizedBox(height: DsSpace.x3),
      tools,
      const SizedBox(height: DsSpace.x3),
      Text('Files in the project: ${fmtCount(r.shared)} touched by both', style: t.bodySmall),
      const SizedBox(height: DsSpace.x2),
      files('Only in A', r.onlyA, r.onlyACount),
      const SizedBox(height: DsSpace.x2),
      files('Only in B', r.onlyB, r.onlyBCount),
    ]);
  }
}
