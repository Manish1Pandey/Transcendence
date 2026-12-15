import 'dart:convert';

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
import 'network_state.dart';

const _kinds = <(String?, String)>[(null, 'All'), ('http', 'HTTP'), ('ws', 'WebSocket'), ('hook', 'Hooks')];

String _kindLabel(String k) => switch (k) { 'http' => 'HTTP', 'ws' => 'WebSocket', 'hook' => 'Hook', _ => k };

/// Every call the engine received or made that day: API requests and responses, WebSocket frames, agent hooks.
/// Latest first. Credentials are masked by the core before anything is stored.
class NetworkScreen extends HookConsumerWidget {
  const NetworkScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final day = ref.watch(selectedDayProvider);
    useDayAutoRefresh(ref, day);
    final filter = ref.watch(netFilterProvider);
    final calls = ref.watch(networkProvider(ref.watch(netKeyProvider)));
    final removed = ref.watch(calendarProvider).value?.value.removedDays.contains(day) ?? false;
    final search = useTextEditingController(text: filter.q);
    final t = Theme.of(context).textTheme;

    Widget frame(Widget body, {Widget? trailing}) => Padding(
          padding: const EdgeInsets.all(DsSpace.x5),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            DayHeader(day: day, trailing: trailing),
            const SizedBox(height: DsSpace.x3),
            Wrap(spacing: DsSpace.x2, runSpacing: DsSpace.x2, crossAxisAlignment: WrapCrossAlignment.center, children: [
              for (final (k, label) in _kinds) ChoiceChip(label: Text(label), selected: filter.kind == k, onSelected: (_) => ref.read(netFilterProvider.notifier).kind(k)),
              FilterChip(label: const Text('Failed only'), selected: filter.failed, onSelected: (v) => ref.read(netFilterProvider.notifier).failed(v)),
              SizedBox(
                width: 260,
                child: TextField(
                  controller: search,
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: 'Search path, query or method',
                    prefixIcon: const Icon(Icons.search, size: 18),
                    suffixIcon: filter.q.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Clear search',
                            icon: const Icon(Icons.close, size: 16),
                            onPressed: () {
                              search.clear();
                              ref.read(netFilterProvider.notifier).search('');
                            }),
                  ),
                  onSubmitted: (v) => ref.read(netFilterProvider.notifier).search(v),
                ),
              ),
              Text('Latest first', style: t.bodySmall),
            ]),
            const SizedBox(height: DsSpace.x3),
            Expanded(child: body),
          ]),
        );

    if (removed) {
      return frame(DsNote(icon: Icons.delete_sweep_outlined, title: 'This day was removed', body: 'The retention policy deleted ${prettyDay(day)}, including its network calls.'));
    }
    return calls.when(
      loading: () => frame(const Center(child: CircularProgressIndicator())),
      error: (e, _) => frame(e is ApiUnreachable
          ? DsNote(icon: Icons.cloud_off, title: 'Core offline, and this day is not in the offline copy', body: 'Start the core to load the network calls of ${prettyDay(day)}.')
          : DsNote(icon: Icons.error_outline, title: 'Cannot load the network calls', body: '$e')),
      data: (c) {
        final trailing = c.fromCache ? Padding(padding: const EdgeInsets.only(right: DsSpace.x2), child: DsBadge(label: 'offline copy · ${fmtTime(c.syncedAt.millisecondsSinceEpoch)}', tone: Tone.warn, glyph: '!')) : null;
        if (c.value.items.isEmpty) {
          final filtered = filter.kind != null || filter.q.isNotEmpty || filter.failed;
          return frame(
              DsNote(
                icon: Icons.swap_vert,
                title: filtered ? 'No calls match' : 'No calls recorded',
                body: filtered ? 'Nothing on ${prettyDay(day)} matches these filters (${c.value.total} calls that day).' : 'Calls are recorded while the core runs. Nothing was recorded on ${prettyDay(day)}; calls made before this feature existed are not in the log.',
              ),
              trailing: trailing);
        }
        return frame(_Body(page: c.value), trailing: trailing);
      },
    );
  }
}

class _Body extends ConsumerWidget {
  const _Body({required this.page});
  final NetPage page;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final wide = MediaQuery.sizeOf(context).width >= 1000;
    final selectedId = ref.watch(selectedNetCallProvider);
    final t = Theme.of(context).textTheme;
    final more = page.items.length >= ref.watch(netFilterProvider).limit;
    final list = ListView.separated(
      itemCount: page.items.length + 2,
      separatorBuilder: (_, _) => const SizedBox(height: 2),
      itemBuilder: (_, i) {
        if (i == 0) return Padding(padding: const EdgeInsets.only(bottom: DsSpace.x2, left: DsSpace.x2), child: Text('${page.items.length} of ${page.total} calls', style: t.bodySmall));
        if (i == page.items.length + 1) {
          return more ? Padding(padding: const EdgeInsets.all(DsSpace.x2), child: OutlinedButton(onPressed: () => ref.read(netFilterProvider.notifier).more(), child: const Text('Load older calls'))) : const SizedBox.shrink();
        }
        final c = page.items[i - 1];
        return _CallTile(call: c, selected: c.id == selectedId, onTap: () => ref.read(selectedNetCallProvider.notifier).select(c.id));
      },
    );
    final listPanel = DsPanel(padding: const EdgeInsets.all(DsSpace.x2), child: list);
    final detail = selectedId == null ? null : _Detail(id: selectedId, onBack: wide ? null : () => ref.read(selectedNetCallProvider.notifier).select(null));
    if (wide) {
      return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(flex: 3, child: listPanel),
        const SizedBox(width: DsSpace.x3),
        Expanded(flex: 3, child: detail ?? const DsPanel(child: DsNote(icon: Icons.touch_app_outlined, title: 'Pick a call', body: 'Select a call to read its headers and its request and response bodies.'))),
      ]);
    }
    return detail ?? listPanel;
  }
}

Tone _statusTone(NetCall c) => c.status == null ? Tone.neutral : (c.failed ? Tone.error : Tone.ok);

class _CallTile extends StatelessWidget {
  const _CallTile({required this.call, required this.selected, required this.onTap});
  final NetCall call;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = DsTheme.of(context).p;
    final t = Theme.of(context).textTheme;
    final c = call;
    final size = c.reqBytes + c.respBytes;
    return Semantics(
      button: true,
      selected: selected,
      label: '${_kindLabel(c.kind)} ${c.method} ${c.path}${c.status == null ? '' : ' status ${c.status}'}',
      child: InkWell(
        borderRadius: DsRadius.mdAll,
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: DsSpace.x3, vertical: DsSpace.x2),
          decoration: BoxDecoration(color: selected ? p.accent.withValues(alpha: 0.12) : null, borderRadius: DsRadius.mdAll),
          child: LayoutBuilder(builder: (_, box) {
            final full = c.query.isEmpty ? c.path : '${c.path}?${c.query}';
            final status = c.status == null ? null : DsBadge(label: '${c.status}', tone: _statusTone(c), glyph: c.failed ? '×' : '✓', mono: true);
            final kind = DsBadge(label: _kindLabel(c.kind), tone: switch (c.kind) { 'ws' => Tone.violet, 'hook' => Tone.info, _ => Tone.neutral });
            final facts = [fmtTime(c.tsMs), if (c.ms > 0) fmtDuration(c.ms), if (size > 0) fmtBytes(size)].join(' · ');
            if (box.maxWidth < 560) {
              return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  kind,
                  const SizedBox(width: DsSpace.x2),
                  Expanded(child: Text(c.method, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodySmall?.copyWith(fontWeight: FontWeight.w700))),
                  ?status,
                ]),
                const SizedBox(height: 2),
                Text(full, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodyMedium),
                Text(facts, style: t.bodySmall),
              ]);
            }
            return Row(children: [
              SizedBox(width: 74, child: Text(fmtTime(c.tsMs), style: t.bodySmall)),
              kind,
              const SizedBox(width: DsSpace.x2),
              SizedBox(width: c.kind == 'hook' ? 128 : 56, child: Text(c.method, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodySmall?.copyWith(fontWeight: FontWeight.w700))),
              Expanded(child: Text(full, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodyMedium)),
              ...?(status == null ? null : [const SizedBox(width: DsSpace.x2), status]),
              const SizedBox(width: DsSpace.x2),
              SizedBox(width: 64, child: Text(c.ms == 0 ? '' : fmtDuration(c.ms), textAlign: TextAlign.end, style: t.bodySmall)),
              SizedBox(width: 68, child: Text(size == 0 ? '' : fmtBytes(size), textAlign: TextAlign.end, style: t.bodySmall)),
            ]);
          }),
        ),
      ),
    );
  }
}

class _Detail extends ConsumerWidget {
  const _Detail({required this.id, this.onBack});
  final int id;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = ref.watch(networkCallProvider(id));
    final t = Theme.of(context).textTheme;
    return DsPanel(
      child: d.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => DsNote(icon: e is ApiUnreachable ? Icons.cloud_off : Icons.error_outline, title: e is ApiUnreachable ? 'Core offline' : 'Cannot load this call', body: e is ApiUnreachable ? 'Start the core to read this call.' : '$e'),
        data: (c) {
          final x = c.value;
          final k = x.call;
          return ListView(children: [
            if (onBack != null) Align(alignment: Alignment.centerLeft, child: TextButton.icon(onPressed: onBack, icon: const Icon(Icons.arrow_back, size: 16), label: const Text('Back to calls'))),
            Wrap(spacing: DsSpace.x2, runSpacing: DsSpace.x1, crossAxisAlignment: WrapCrossAlignment.center, children: [
              DsBadge(label: _kindLabel(k.kind)),
              Text(k.method, style: t.titleSmall),
              if (k.status != null) DsBadge(label: '${k.status}', tone: _statusTone(k), glyph: k.failed ? '×' : '✓', mono: true),
            ]),
            const SizedBox(height: DsSpace.x2),
            SelectableText(k.query.isEmpty ? k.path : '${k.path}?${k.query}', style: t.bodyMedium),
            const SizedBox(height: DsSpace.x1),
            Text([fmtTime(k.tsMs), if (k.ms > 0) fmtDuration(k.ms), 'request ${fmtBytes(k.reqBytes)}', 'response ${fmtBytes(k.respBytes)}', if (k.conn.isNotEmpty) k.conn].join(' · '), style: t.bodySmall),
            if (k.note.isNotEmpty) Padding(padding: const EdgeInsets.only(top: DsSpace.x1), child: Text(k.note, style: t.bodySmall)),
            if (k.truncated) const Padding(padding: EdgeInsets.only(top: DsSpace.x2), child: DsBadge(label: 'a body was cut at 200,000 characters', tone: Tone.warn, glyph: '!')),
            _Block(title: 'Request headers', text: x.reqHeaders),
            _Block(title: 'Request body', text: x.reqBody, empty: 'No request body'),
            _Block(title: 'Response headers', text: x.respHeaders),
            _Block(title: 'Response body', text: x.respBody, empty: k.note.contains('not stored') ? 'Not stored: dashboard files are not kept' : 'No response body'),
            const SizedBox(height: DsSpace.x3),
            Text('Everything is shown exactly as it was sent, including the access token. Keep this screen to yourself.', style: t.bodySmall),
          ]);
        },
      ),
    );
  }
}

String _pretty(String s) {
  try {
    return const JsonEncoder.withIndent('  ').convert(jsonDecode(s));
  } catch (_) {
    return s;
  }
}

class _Block extends StatelessWidget {
  const _Block({required this.title, required this.text, this.empty = 'None'});
  final String title, text, empty;

  @override
  Widget build(BuildContext context) {
    final p = DsTheme.of(context).p;
    final t = Theme.of(context).textTheme;
    final shown = text.isEmpty || text == '{}' ? '' : _pretty(text);
    return Padding(
      padding: const EdgeInsets.only(top: DsSpace.x3),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title.toUpperCase(), style: t.labelSmall),
        const SizedBox(height: DsSpace.x1),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(DsSpace.x2),
          decoration: BoxDecoration(color: p.raised, borderRadius: DsRadius.mdAll),
          child: shown.isEmpty ? Text(empty, style: t.bodySmall) : SelectableText(shown, style: TextStyle(fontFamily: DsFont.mono, fontSize: 12, height: 1.4, color: p.text)),
        ),
      ]),
    );
  }
}
