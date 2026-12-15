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
import '../../shell/sections.dart';
import '../day/day_header.dart';
import '../day/day_state.dart';
import '../requests/requests_state.dart';

/// Days covered, ending at the selected day.
final toolsDaysProvider = NotifierProvider<ToolsDays, int>(ToolsDays.new);

class ToolsDays extends Notifier<int> {
  @override
  int build() => 7;
  void set(int days) => state = days;
}

/// The tool whose calls are listed; null shows none.
final selectedToolProvider = NotifierProvider<SelectedTool, String?>(SelectedTool.new);

class SelectedTool extends Notifier<String?> {
  @override
  String? build() => null;
  void select(String? name) => state = name;
}

/// Limits the tool list to one server; null shows all tools.
final selectedServerProvider = NotifierProvider<SelectedServer, String?>(SelectedServer.new);

class SelectedServer extends Notifier<String?> {
  @override
  String? build() => null;
  void select(String? name) => state = state == name ? null : name;
}

/// Jump to a request in the Requests section, on the day it happened.
void openRequest(WidgetRef ref, String day, int id) {
  ref.read(selectedDayProvider.notifier).select(day);
  ref.read(selectedSectionProvider.notifier).select('requests');
  ref.read(selectedRequestProvider.notifier).open(id);
}

String _ms(int? ms) => ms == null ? 'no timing' : fmtDuration(ms);

/// Every tool the agents called: how often, how often it failed, how slow, and the calls themselves,
/// each linked to the request that set it off. Tools from an external server are grouped by server.
class ToolsScreen extends HookConsumerWidget {
  const ToolsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final day = ref.watch(selectedDayProvider);
    useDayAutoRefresh(ref, day);
    final days = ref.watch(toolsDaysProvider);
    final over = ref.watch(toolsProvider((to: day, days: days)));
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
                ChoiceChip(label: Text('Last $r days'), selected: days == r, onSelected: (_) => ref.read(toolsDaysProvider.notifier).set(r)),
                const SizedBox(width: DsSpace.x2),
              ],
            ]),
            const SizedBox(height: DsSpace.x3),
            Expanded(child: body),
          ]),
        );

    return over.when(
      loading: () => frame(const Center(child: CircularProgressIndicator())),
      error: (e, _) => frame(e is ApiUnreachable
          ? const DsNote(icon: Icons.cloud_off, title: 'Core offline, and this range is not in the offline copy', body: 'Start the core to see the tools.')
          : DsNote(icon: Icons.error_outline, title: 'Cannot load the tools', body: '$e')),
      data: (c) {
        final trailing = c.fromCache ? Padding(padding: const EdgeInsets.only(right: DsSpace.x2), child: DsBadge(label: 'offline copy · ${fmtTime(c.syncedAt.millisecondsSinceEpoch)}', tone: Tone.warn, glyph: '!')) : null;
        final o = c.value;
        if (o.tools.isEmpty) {
          return frame(DsNote(icon: Icons.build_circle_outlined, title: 'No tool calls', body: 'No agent called a tool between ${prettyDay(o.from)} and ${prettyDay(o.to)}.'), trailing: trailing);
        }
        return frame(_Body(o: o, to: day, days: days), trailing: trailing);
      },
    );
  }
}

class _Body extends ConsumerWidget {
  const _Body({required this.o, required this.to, required this.days});
  final ToolsOverview o;
  final String to;
  final int days;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final server = ref.watch(selectedServerProvider);
    final selected = ref.watch(selectedToolProvider);
    final shown = o.tools.where((x) => server == null || x.server == server).toList();
    final current = selected == null ? null : o.tools.where((x) => x.name == selected).firstOrNull;
    final list = _List(o: o, shown: shown, selected: selected, server: server);
    final detail = current == null ? null : _Detail(tool: current, to: to, days: days);

    return LayoutBuilder(builder: (context, box) {
      if (box.maxWidth >= 900) {
        return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(flex: 3, child: list),
          const SizedBox(width: DsSpace.x3),
          Expanded(flex: 2, child: detail ?? const DsPanel(child: Center(child: Text('Select a tool to see its calls')))),
        ]);
      }
      return detail == null ? list : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Align(alignment: Alignment.centerLeft, child: TextButton.icon(onPressed: () => ref.read(selectedToolProvider.notifier).select(null), icon: const Icon(Icons.arrow_back), label: const Text('All tools'))),
        Expanded(child: detail),
      ]);
    });
  }
}

class _List extends ConsumerWidget {
  const _List({required this.o, required this.shown, required this.selected, required this.server});
  final ToolsOverview o;
  final List<ToolUse> shown;
  final String? selected, server;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = DsTheme.of(context).p;
    final t = Theme.of(context).textTheme;
    return ListView(children: [
      if (o.servers.isNotEmpty) ...[
        Text('SERVERS', style: t.labelSmall),
        const SizedBox(height: DsSpace.x2),
        Wrap(spacing: DsSpace.x2, runSpacing: DsSpace.x2, children: [
          for (final s in o.servers)
            FilterChip(
              key: ValueKey('server-${s.name}'),
              selected: server == s.name,
              onSelected: (_) => ref.read(selectedServerProvider.notifier).select(s.name),
              label: Text('${s.name} · ${fmtCount(s.calls)} ${s.calls == 1 ? 'call' : 'calls'}${s.failed > 0 ? ' · ${s.failed} failed' : ''}'),
            ),
        ]),
        const SizedBox(height: DsSpace.x3),
      ],
      Text('TOOLS', style: t.labelSmall),
      const SizedBox(height: DsSpace.x2),
      DsPanel(
        padding: const EdgeInsets.symmetric(vertical: DsSpace.x2),
        child: Column(children: [
          for (final x in shown)
            InkWell(
              key: ValueKey('tool-${x.name}'),
              onTap: () => ref.read(selectedToolProvider.notifier).select(x.name),
              child: Container(
                color: x.name == selected ? p.accent.withValues(alpha: 0.12) : null,
                padding: const EdgeInsets.symmetric(horizontal: DsSpace.x3, vertical: DsSpace.x2),
                child: Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(x.name, style: TextStyle(fontFamily: DsFont.mono, fontSize: 13, color: p.text), overflow: TextOverflow.ellipsis),
                      Text('${x.server == null ? 'built in' : 'server ${x.server}'} · ${_ms(x.avgMs)}${x.avgMs == null ? '' : ' avg'}', style: t.bodySmall),
                    ]),
                  ),
                  if (x.failed > 0) Padding(padding: const EdgeInsets.only(right: DsSpace.x2), child: DsBadge(label: '${x.failed} failed', tone: Tone.error)),
                  Text(fmtCount(x.calls), style: TextStyle(fontFamily: DsFont.mono, fontSize: 14, color: p.text)),
                ]),
              ),
            ),
        ]),
      ),
      if (o.toolCount > o.tools.length) Padding(padding: const EdgeInsets.only(top: DsSpace.x2), child: Text('Showing the ${o.tools.length} most used of ${o.toolCount} tools', style: t.bodySmall)),
    ]);
  }
}

class _Detail extends ConsumerWidget {
  const _Detail({required this.tool, required this.to, required this.days});
  final ToolUse tool;
  final String to;
  final int days;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context).textTheme;
    final calls = ref.watch(toolCallsProvider((name: tool.name, to: to, days: days)));
    final timing = tool.timed == 0 ? 'no call recorded a duration' : 'timed on ${tool.timed} of ${tool.calls} calls';
    return ListView(children: [
      Text(tool.name, style: t.titleMedium),
      Text(tool.server == null ? 'built in to the agent' : 'from server ${tool.server}', style: t.bodySmall),
      const SizedBox(height: DsSpace.x3),
      Wrap(spacing: DsSpace.x2, runSpacing: DsSpace.x2, children: [
        SizedBox(width: 150, child: DsMetric(label: 'Calls', value: fmtCount(tool.calls), hint: '${tool.sessions} ${tool.sessions == 1 ? 'session' : 'sessions'}')),
        SizedBox(width: 150, child: DsMetric(label: 'Failed', value: fmtCount(tool.failed), hint: tool.abandoned > 0 ? '${tool.abandoned} never reported' : null)),
        SizedBox(width: 150, child: DsMetric(label: 'Average', value: fmtDuration(tool.avgMs), unavailable: tool.avgMs == null, hint: timing)),
        SizedBox(width: 150, child: DsMetric(label: 'Slowest 5%', value: fmtDuration(tool.p95Ms), unavailable: tool.p95Ms == null, hint: tool.maxMs == null ? null : 'max ${fmtDuration(tool.maxMs)}')),
      ]),
      const SizedBox(height: DsSpace.x4),
      Text('CALLS', style: t.labelSmall),
      const SizedBox(height: DsSpace.x2),
      calls.when(
        loading: () => const Padding(padding: EdgeInsets.all(DsSpace.x4), child: Center(child: CircularProgressIndicator())),
        error: (e, _) => Text(e is ApiUnreachable ? 'Core offline: the calls are not in the offline copy.' : 'Cannot load the calls: $e', style: t.bodyMedium),
        data: (c) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          DsPanel(
            padding: const EdgeInsets.symmetric(vertical: DsSpace.x2),
            child: Column(children: [for (final x in c.value.items) _CallRow(call: x)]),
          ),
          if (c.value.total > c.value.items.length) Padding(padding: const EdgeInsets.only(top: DsSpace.x2), child: Text('Showing the latest ${c.value.items.length} of ${c.value.total} calls', style: t.bodySmall)),
        ]),
      ),
    ]);
  }
}

class _CallRow extends ConsumerWidget {
  const _CallRow({required this.call});
  final ToolCall call;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = DsTheme.of(context).p;
    final t = Theme.of(context).textTheme;
    final when = DateTime.fromMillisecondsSinceEpoch(call.tsMs);
    final status = call.abandoned
        ? const DsBadge(label: 'never reported', tone: Tone.warn)
        : !call.done
            ? const DsBadge(label: 'running', tone: Tone.info)
            : call.ok == false
                ? const DsBadge(label: 'failed', tone: Tone.error)
                : const DsBadge(label: 'ok', tone: Tone.ok);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: DsSpace.x3, vertical: DsSpace.x2),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text('${fmtDay(when)} ${fmtTime(call.tsMs)} · ${call.actor}${call.ms == null ? '' : ' · ${fmtDuration(call.ms)}'}', style: TextStyle(fontFamily: DsFont.mono, fontSize: 11, color: p.muted))),
          status,
        ]),
        if (call.input.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 2), child: Text(call.input, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontFamily: DsFont.mono, fontSize: 12, color: p.text))),
        Align(
          alignment: Alignment.centerLeft,
          child: call.requestId == null || call.requestDay == null
              ? Text('no request recorded before this call', style: t.bodySmall)
              : TextButton(
                  key: ValueKey('open-request-${call.id}'),
                  style: TextButton.styleFrom(padding: EdgeInsets.zero, minimumSize: const Size(0, 28), alignment: Alignment.centerLeft),
                  onPressed: () => openRequest(ref, call.requestDay!, call.requestId!),
                  child: const Text('Open the request'),
                ),
        ),
      ]),
    );
  }
}
