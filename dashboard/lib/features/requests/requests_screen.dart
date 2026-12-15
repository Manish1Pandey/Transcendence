import 'package:flutter_hooks/flutter_hooks.dart';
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
import '../events/event_view.dart';
import 'requests_state.dart';

String _short(String id) => id.length <= 8 ? id : id.substring(0, 8);

String _oneLine(String s) => s.replaceAll(RegExp(r'\s+'), ' ').trim();

/// Each prompt with everything it set off: the input, the process (replayable step by step) and the output.
class RequestsScreen extends HookConsumerWidget {
  const RequestsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final day = ref.watch(selectedDayProvider);
    useDayAutoRefresh(ref, day);
    final requests = ref.watch(dayRequestsProvider(day));
    final removed = ref.watch(calendarProvider).value?.value.removedDays.contains(day) ?? false;

    Widget frame(Widget body, {Widget? trailing}) => Padding(
          padding: const EdgeInsets.all(DsSpace.x5),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [DayHeader(day: day, trailing: trailing), const SizedBox(height: DsSpace.x3), Expanded(child: body)]),
        );

    if (removed) {
      return frame(DsNote(icon: Icons.delete_sweep_outlined, title: 'This day was removed', body: 'The retention policy deleted ${prettyDay(day)}, including its requests.'));
    }
    return requests.when(
      loading: () => frame(const Center(child: CircularProgressIndicator())),
      error: (e, _) => frame(e is ApiUnreachable
          ? DsNote(icon: Icons.cloud_off, title: 'Core offline, and this day is not in the offline copy', body: 'Start the core to load the requests of ${prettyDay(day)}.')
          : DsNote(icon: Icons.error_outline, title: 'Cannot load this day', body: '$e')),
      data: (c) {
        final trailing = c.fromCache ? Padding(padding: const EdgeInsets.only(right: DsSpace.x2), child: DsBadge(label: 'offline copy · ${fmtTime(c.syncedAt.millisecondsSinceEpoch)}', tone: Tone.warn, glyph: '!')) : null;
        if (c.value.isEmpty) {
          return frame(DsNote(icon: Icons.chat_bubble_outline, title: 'No requests', body: 'No prompt was recorded on ${prettyDay(day)}. Either nothing was asked, or the core or the agent hooks were not running.'), trailing: trailing);
        }
        return frame(_Body(requests: c.value), trailing: trailing);
      },
    );
  }
}

class _Body extends ConsumerWidget {
  const _Body({required this.requests});
  final List<RequestSummary> requests;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final wide = MediaQuery.sizeOf(context).width >= 1000;
    final selectedId = ref.watch(selectedRequestProvider);
    RequestSummary? selected;
    for (final r in requests) {
      if (r.id == selectedId) selected = r;
    }
    final t = Theme.of(context).textTheme;

    // The latest request is on top.
    final latestFirst = [...requests]..sort((a, b) {
        final c = b.tsMs.compareTo(a.tsMs);
        return c != 0 ? c : b.id.compareTo(a.id);
      });
    final list = ListView.separated(
      itemCount: latestFirst.length + 1,
      separatorBuilder: (_, _) => const SizedBox(height: 2),
      itemBuilder: (_, i) {
        if (i == 0) return Padding(padding: const EdgeInsets.only(bottom: DsSpace.x2, left: DsSpace.x2), child: Text('${requests.length} ${requests.length == 1 ? 'request' : 'requests'}', style: t.bodySmall));
        final r = latestFirst[i - 1];
        return _RequestTile(request: r, selected: r.id == selectedId, onTap: () => ref.read(selectedRequestProvider.notifier).select(r.id));
      },
    );
    final listPanel = DsPanel(padding: const EdgeInsets.all(DsSpace.x2), child: list);
    final detail = selected == null ? null : RequestDetailView(request: selected, onBack: wide ? null : () => ref.read(selectedRequestProvider.notifier).select(null));

    if (wide) {
      return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(flex: 2, child: listPanel),
        const SizedBox(width: DsSpace.x3),
        Expanded(flex: 3, child: detail ?? const DsPanel(child: DsNote(icon: Icons.touch_app_outlined, title: 'Pick a request', body: 'Select a prompt to see its input, replay what happened step by step, and read the output.'))),
      ]);
    }
    return detail ?? listPanel;
  }
}

class _RequestTile extends StatelessWidget {
  const _RequestTile({required this.request, required this.selected, required this.onTap});
  final RequestSummary request;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = DsTheme.of(context).p;
    final t = Theme.of(context).textTheme;
    final r = request;
    final (label, tone, glyph) = r.isRunning ? ('running', Tone.accent, '●') : (r.errors > 0 ? ('${r.errors} errors', Tone.error, '×') : ('done', Tone.ok, '✓'));
    final facts = [
      fmtDuration(r.durationMs),
      '${r.toolCalls} tool calls',
      if (r.subagents > 0) '${r.subagents} subagents',
      '${fmtCount(r.tokensIn + r.tokensOut)} tokens',
    ].join(' · ');
    return Semantics(
      button: true,
      selected: selected,
      label: 'Request at ${fmtTime(r.tsMs)}: ${_oneLine(r.prompt)}',
      child: InkWell(
        onTap: onTap,
        borderRadius: DsRadius.mdAll,
        child: AnimatedContainer(
          duration: DsMotion.fast,
          padding: const EdgeInsets.symmetric(horizontal: DsSpace.x3, vertical: DsSpace.x2),
          decoration: BoxDecoration(
            borderRadius: DsRadius.mdAll,
            color: selected ? p.accent.withValues(alpha: 0.10) : Colors.transparent,
            border: Border.all(color: selected ? p.accent.withValues(alpha: 0.45) : Colors.transparent),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Text(fmtTime(r.tsMs), style: TextStyle(fontFamily: DsFont.mono, fontSize: 12, color: p.muted)),
              const SizedBox(width: DsSpace.x2),
              Text('session ${_short(r.session)}', style: TextStyle(fontFamily: DsFont.mono, fontSize: 11, color: p.faint)),
              const Spacer(),
              DsBadge(label: label, tone: tone, glyph: glyph),
            ]),
            const SizedBox(height: DsSpace.x1),
            Text(_oneLine(r.prompt).isEmpty ? '(empty prompt)' : _oneLine(r.prompt), maxLines: 2, overflow: TextOverflow.ellipsis, style: t.bodyMedium?.copyWith(color: p.text, fontWeight: FontWeight.w500)),
            const SizedBox(height: 2),
            Text(facts, style: t.bodySmall),
          ]),
        ),
      ),
    );
  }
}

/// A long text shown whole: the listed part first, the complete text once fetched.
class _FullText extends ConsumerWidget {
  const _FullText({required this.label, required this.item, required this.text, required this.length, this.italic = false});
  final String label;
  final EventItem? item;
  final String text;
  final int length;
  final bool italic;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = DsTheme.of(context).p;
    final t = Theme.of(context).textTheme;
    var shown = text;
    String? note;
    final it = item;
    if (it != null && length > text.length) {
      final full = ref.watch(eventFullProvider(it.id));
      final f = full.value?.value.item;
      if (f != null) {
        shown = label == 'INPUT' ? f.input : f.output;
      } else {
        note = full.hasError ? 'Showing the first ${text.length} of ${fmtCount(length)} characters; the complete text could not be loaded (${full.error}).' : 'Loading the complete text…';
      }
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label, style: t.labelSmall),
      const SizedBox(height: DsSpace.x1),
      DecoratedBox(
        decoration: BoxDecoration(color: p.bg, borderRadius: DsRadius.mdAll, border: Border.all(color: p.border)),
        child: Padding(
          padding: const EdgeInsets.all(DsSpace.x3),
          // Long text scrolls inside its own box, so the replay below is never pushed out of reach.
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 130),
            child: SingleChildScrollView(child: SizedBox(width: double.infinity, child: SelectableText(shown, style: TextStyle(fontFamily: DsFont.ui, fontSize: 13, height: 1.55, color: italic ? p.faint : p.text, fontStyle: italic ? FontStyle.italic : FontStyle.normal)))),
          ),
        ),
      ),
      if (note != null) Padding(padding: const EdgeInsets.only(top: DsSpace.x1), child: Text(note, style: t.bodySmall)),
    ]);
  }
}

/// One request: input, replayable process, output.
class RequestDetailView extends HookConsumerWidget {
  const RequestDetailView({super.key, required this.request, this.onBack});
  final RequestSummary request;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context).textTheme;
    final detail = ref.watch(requestDetailProvider(request.id));
    final r = request;

    final head = Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (onBack != null) IconButton(tooltip: 'Back to requests', icon: const Icon(Icons.arrow_back), onPressed: onBack),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Wrap(spacing: DsSpace.x2, runSpacing: DsSpace.x1, crossAxisAlignment: WrapCrossAlignment.center, children: [
            Text('Request at ${fmtTime(r.tsMs)}', style: t.titleLarge),
            DsBadge(label: r.isRunning ? 'running' : (r.errors > 0 ? '${r.errors} errors' : 'done'), tone: r.isRunning ? Tone.accent : (r.errors > 0 ? Tone.error : Tone.ok)),
            if (r.model.isNotEmpty) DsBadge(label: r.model, mono: true),
          ]),
          const SizedBox(height: 2),
          Text('session ${_short(r.session)} · took ${fmtDuration(r.durationMs)} · ${r.events} events · in ${fmtCount(r.tokensIn)} · out ${fmtCount(r.tokensOut)} · cache ${fmtCount(r.tokensCache)}', style: t.bodySmall),
        ]),
      ),
    ]);

    return DsPanel(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        head,
        const SizedBox(height: DsSpace.x3),
        Expanded(
          child: detail.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => DsNote(icon: Icons.error_outline, title: 'Cannot load this request', body: '$e'),
            data: (c) => _Content(detail: c.value, fromCache: c.fromCache),
          ),
        ),
      ]),
    );
  }
}

class _Content extends ConsumerWidget {
  const _Content({required this.detail, required this.fromCache});
  final RequestDetail detail;
  final bool fromCache;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context).textTheme;
    final s = detail.summary;
    final items = detail.items;
    final prompt = items.isEmpty ? null : items.first;
    EventItem? reply;
    for (final e in items) {
      if (e.kind == 'assistant_text' && e.actor == 'agent') reply = e;
    }

    return ListView(children: [
      if (fromCache) Padding(padding: const EdgeInsets.only(bottom: DsSpace.x2), child: Text('Offline copy: this request was read from the last time it was opened.', style: t.bodySmall)),
      _FullText(label: 'INPUT', item: prompt, text: s.prompt, length: s.promptLen),
      const SizedBox(height: DsSpace.x4),
      Text('PROCESS · REPLAY', style: t.labelSmall),
      const SizedBox(height: DsSpace.x2),
      _Replay(detail: detail),
      const SizedBox(height: DsSpace.x4),
      if (reply != null)
        _FullText(label: 'OUTPUT', item: reply, text: reply.output, length: reply.outputChars)
      else
        _FullText(label: 'OUTPUT', item: null, text: s.isRunning ? 'Still running: no reply yet.' : 'No reply was recorded for this request.', length: 0, italic: true),
    ]);
  }
}

class _Replay extends HookConsumerWidget {
  const _Replay({required this.detail});
  final RequestDetail detail;

  static const double rowHeight = 34;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = DsTheme.of(context).p;
    final t = Theme.of(context).textTheme;
    final id = detail.summary.id;
    final items = detail.items;
    final rp = ref.watch(replayProvider(id));
    final ctl = ref.read(replayProvider(id).notifier);
    final n = items.length;
    final at = n == 0 ? -1 : (rp.cursor ?? n - 1).clamp(0, n - 1);
    final scroll = useScrollController();

    // Keep the current step in view while stepping or playing.
    useEffect(() {
      if (at < 0 || !scroll.hasClients) return null;
      final top = at * rowHeight;
      final view = scroll.position.viewportDimension;
      if (top < scroll.offset) {
        scroll.jumpTo(top);
      } else if (top + rowHeight > scroll.offset + view) {
        scroll.jumpTo(top + rowHeight - view);
      }
      return null;
    }, [at]);

    if (n == 0) return Text('This request has no recorded steps.', style: t.bodySmall);

    final start = items.first.tsMs;
    final sofar = items.take(at + 1);
    final tokens = sofar.fold<int>(0, (a, e) => a + e.tokensIn + e.tokensOut);
    final calls = sofar.where((e) => e.kind == 'tool_call').length;
    final errs = sofar.where((e) => e.ok == false).length;
    final cur = items[at];

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        IconButton(tooltip: 'First step', icon: const Icon(Icons.skip_previous), onPressed: at > 0 ? ctl.first : null),
        IconButton(tooltip: 'Previous step', icon: const Icon(Icons.chevron_left), onPressed: at > 0 ? ctl.prev : null),
        IconButton(tooltip: rp.playing ? 'Pause' : 'Play', icon: Icon(rp.playing ? Icons.pause : Icons.play_arrow), onPressed: n > 1 ? ctl.toggle : null),
        IconButton(tooltip: 'Next step', icon: const Icon(Icons.chevron_right), onPressed: at < n - 1 ? ctl.next : null),
        IconButton(tooltip: 'Last step', icon: const Icon(Icons.skip_next), onPressed: at < n - 1 ? ctl.last : null),
        Expanded(child: Slider(value: at.toDouble(), min: 0, max: (n - 1).toDouble(), divisions: n > 1 ? n - 1 : null, onChanged: n > 1 ? (v) => ctl.seek(v.round()) : null)),
        Text('step ${at + 1} of $n', style: TextStyle(fontFamily: DsFont.mono, fontSize: 12, color: p.muted)),
      ]),
      Padding(
        padding: const EdgeInsets.only(bottom: DsSpace.x2),
        child: Text('so far: +${fmtDuration(cur.tsMs - start)} · $calls tool calls · $errs errors · ${fmtCount(tokens)} tokens', style: t.bodySmall),
      ),
      DecoratedBox(
        decoration: BoxDecoration(border: Border.all(color: p.border), borderRadius: DsRadius.mdAll),
        child: SizedBox(
          height: 280,
          child: ListView.builder(
            controller: scroll,
            itemExtent: rowHeight,
            itemCount: n,
            itemBuilder: (_, i) => _StepRow(event: items[i], offsetMs: items[i].tsMs - start, state: i == at ? _StepState.current : (i < at ? _StepState.done : _StepState.future), onTap: () => ctl.seek(i)),
          ),
        ),
      ),
      if (detail.truncated) Padding(padding: const EdgeInsets.only(top: DsSpace.x1), child: Text('This request has more steps than the core sends; the first $n are shown.', style: t.bodySmall)),
      const SizedBox(height: DsSpace.x3),
      Text('STEP ${at + 1}', style: t.labelSmall),
      const SizedBox(height: DsSpace.x1),
      EventDetail(key: ValueKey(cur.id), preview: cur),
    ]);
  }
}

enum _StepState { done, current, future }

class _StepRow extends StatelessWidget {
  const _StepRow({required this.event, required this.offsetMs, required this.state, required this.onTap});
  final EventItem event;
  final int offsetMs;
  final _StepState state;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = DsTheme.of(context).p;
    final l = lookOf(event);
    final sub = event.isSubagent || event.actor == 'subagent';
    final detail = _oneLine(l.detail);
    final cur = state == _StepState.current;
    return Opacity(
      opacity: state == _StepState.future ? 0.4 : 1,
      child: InkWell(
        onTap: onTap,
        child: Container(
          decoration: BoxDecoration(color: cur ? p.accent.withValues(alpha: 0.12) : null, border: Border(left: BorderSide(color: cur ? p.accent : (sub ? p.violet.withValues(alpha: 0.6) : Colors.transparent), width: 3))),
          padding: EdgeInsets.only(left: sub ? DsSpace.x4 : DsSpace.x2, right: DsSpace.x2),
          child: Row(children: [
            SizedBox(width: 64, child: Text('+${fmtDuration(offsetMs)}', style: TextStyle(fontFamily: DsFont.mono, fontSize: 11, color: p.faint))),
            SizedBox(width: 110, child: Text(l.title, overflow: TextOverflow.ellipsis, style: TextStyle(fontFamily: l.mono ? DsFont.mono : DsFont.ui, fontSize: 12.5, fontWeight: FontWeight.w600, color: p.text))),
            Expanded(child: Text(detail.isEmpty ? '—' : detail, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontFamily: l.mono ? DsFont.mono : DsFont.ui, fontSize: 12, color: l.note != null ? p.faint : p.muted, fontStyle: l.note != null ? FontStyle.italic : FontStyle.normal))),
            if (l.statusTone == Tone.error) Text('×', style: TextStyle(color: p.error, fontWeight: FontWeight.w700)),
          ]),
        ),
      ),
    );
  }
}
