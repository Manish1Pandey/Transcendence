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

/// The engine itself: version, how big its stores are, whether the code index can be trusted, and whether the
/// hook mapping matches what was received. A store that does not exist yet is shown as absent, never as zero.
class CoreScreen extends HookConsumerWidget {
  const CoreScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final core = ref.watch(coreProvider);
    final t = Theme.of(context).textTheme;

    Widget frame(Widget body, {Widget? badge}) => Padding(
          padding: const EdgeInsets.all(DsSpace.x5),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Text('Core health', style: t.headlineSmall),
              const Spacer(),
              ?badge,
              IconButton(key: const Key('core-refresh'), tooltip: 'Refresh', icon: const Icon(Icons.refresh), onPressed: () => ref.invalidate(coreProvider)),
            ]),
            const SizedBox(height: DsSpace.x3),
            Expanded(child: body),
          ]),
        );

    if (core.isLoading) return frame(const Center(child: CircularProgressIndicator()));
    if (core.hasError) {
      final e = core.error;
      return frame(e is ApiUnreachable
          ? const DsNote(icon: Icons.cloud_off, title: 'Core offline, and its health is not in the offline copy', body: 'Start the core to see its health.')
          : DsNote(icon: Icons.error_outline, title: 'Cannot load the core health', body: '$e'));
    }
    final c = core.requireValue;
    final h = c.value;
    final badge = c.fromCache
        ? Padding(padding: const EdgeInsets.only(right: DsSpace.x2), child: DsBadge(label: 'offline copy · ${fmtTime(c.syncedAt.millisecondsSinceEpoch)}', tone: Tone.warn, glyph: '!'))
        : null;
    return frame(
      ListView(children: [
        Wrap(spacing: DsSpace.x3, runSpacing: DsSpace.x3, children: [
          SizedBox(width: 170, child: DsMetric(label: 'Version', value: h.version, hint: 'port ${h.port}')),
          SizedBox(width: 170, child: DsMetric(label: 'Event log', value: h.events.bytes == null ? '' : fmtBytes(h.events.bytes!), unavailable: h.events.bytes == null, hint: '${fmtCount(h.events.events)} events')),
          SizedBox(width: 170, child: DsMetric(label: 'Code index', value: h.index.bytes == null ? '' : fmtBytes(h.index.bytes!), unavailable: !h.index.present, hint: h.index.present ? '${fmtCount(h.index.files)} files' : 'not built yet')),
          SizedBox(width: 170, child: DsMetric(label: 'Rules', value: h.rules.configured ? '${h.rules.errors} ${h.rules.errors == 1 ? 'error' : 'errors'}' : '', unavailable: !h.rules.configured, hint: h.rules.configured ? '${h.rules.warnings} ${h.rules.warnings == 1 ? 'warning' : 'warnings'}' : 'no rules file')),
        ]),
        const SizedBox(height: DsSpace.x4),
        _Events(e: h.events),
        const SizedBox(height: DsSpace.x3),
        _Index(i: h.index),
        const SizedBox(height: DsSpace.x3),
        _Rules(r: h.rules),
        const SizedBox(height: DsSpace.x3),
        _Cache(c: h.history),
        const SizedBox(height: DsSpace.x3),
        _Where(h: h),
        const SizedBox(height: DsSpace.x3),
        for (final n in h.notTracked) DsNote(icon: Icons.visibility_off_outlined, title: 'Not tracked', body: n),
      ]),
      badge: badge,
    );
  }
}

Widget _row(BuildContext context, String k, String v) {
  final p = DsTheme.of(context).p;
  final t = Theme.of(context).textTheme;
  return Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SizedBox(width: 190, child: Text(k, style: t.bodySmall)),
      Expanded(child: Text(v, style: TextStyle(fontFamily: DsFont.mono, fontSize: 12, color: p.text))),
    ]),
  );
}

Widget _title(BuildContext context, String s, [Widget? badge]) {
  final t = Theme.of(context).textTheme;
  return Padding(padding: const EdgeInsets.only(bottom: DsSpace.x2), child: Row(children: [Text(s.toUpperCase(), style: t.labelSmall), const SizedBox(width: DsSpace.x2), ?badge]));
}

class _Events extends StatelessWidget {
  const _Events({required this.e});
  final EventStore e;

  @override
  Widget build(BuildContext context) {
    final m = e.mapping;
    final t = Theme.of(context).textTheme;
    final tone = switch (m.status) { 'ok' => Tone.ok, 'mapping suspect' => Tone.error, _ => Tone.neutral };
    return DsPanel(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _title(context, 'Event log'),
        _row(context, 'Events', fmtCount(e.events)),
        _row(context, 'Days with events', '${e.days}${e.removedDays > 0 ? ' (+${e.removedDays} removed)' : ''}'),
        _row(context, 'Running now', '${e.running}'),
        _row(context, 'Hook firings logged', fmtCount(e.hookFirings)),
        _row(context, 'First event', e.firstMs == null ? 'none yet' : '${fmtDay(DateTime.fromMillisecondsSinceEpoch(e.firstMs!))} ${fmtTime(e.firstMs!)}'),
        _row(context, 'Last event', e.lastMs == null ? 'none yet' : '${fmtDay(DateTime.fromMillisecondsSinceEpoch(e.lastMs!))} ${fmtTime(e.lastMs!)}'),
        _row(context, 'Size on disk', e.bytes == null ? 'not available' : fmtBytes(e.bytes!)),
        const SizedBox(height: DsSpace.x3),
        _title(context, 'Hook mapping', DsBadge(label: m.status, tone: tone, glyph: m.status == 'ok' ? '✓' : (m.status == 'mapping suspect' ? '!' : null))),
        Text(
          m.hookEvents == 0
              ? 'No hook events have arrived yet, so the profile field names cannot be checked against real payloads.'
              : 'Checked against ${fmtCount(m.hookEvents)} hook events: every required field was present in the payloads received.',
          style: t.bodySmall,
        ),
        for (final p in m.problems) Padding(padding: const EdgeInsets.only(top: 4), child: Text('• $p', style: t.bodyMedium)),
        if (m.keys.isNotEmpty) Padding(padding: const EdgeInsets.only(top: DsSpace.x2), child: Text('Payload fields seen: ${m.keys.join(', ')}', style: t.bodySmall)),
      ]),
    );
  }
}

class _Index extends StatelessWidget {
  const _Index({required this.i});
  final CodeIndexInfo i;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    if (!i.present) {
      return DsPanel(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _title(context, 'Code index'),
          Text('The code index has not been built for this project. Run `transcendence analyze` to build it; code maps, impact and rules need it.', style: t.bodyMedium),
        ]),
      );
    }
    String pct(double? v) => v == null ? 'no call edges' : '${v.toStringAsFixed(1)}%';
    return DsPanel(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _title(context, 'Code index', i.missingOnDisk > 0 ? DsBadge(label: '${i.missingOnDisk} indexed files gone from disk', tone: Tone.warn, glyph: '!') : const DsBadge(label: 'matches the working tree', tone: Tone.ok, glyph: '✓')),
        _row(context, 'Files', fmtCount(i.files)),
        _row(context, 'Symbols', fmtCount(i.symbols)),
        _row(context, 'Call edges', fmtCount(i.edges)),
        _row(context, 'Linked to a definition', '${fmtCount(i.resolved)} (${pct(i.resolvedPct)})'),
        _row(context, 'Ambiguous (?)', '${fmtCount(i.ambiguous)} (${pct(i.ambiguousPct)})'),
        _row(context, 'Last updated', i.updatedMs == null ? 'not available' : '${fmtDay(DateTime.fromMillisecondsSinceEpoch(i.updatedMs!))} ${fmtTime(i.updatedMs!)}'),
        _row(context, 'Size on disk', i.bytes == null ? 'not available' : fmtBytes(i.bytes!)),
        const SizedBox(height: DsSpace.x2),
        Text('Edges not linked are calls to code outside the project or that could not be matched; ambiguous ones had several candidates and are marked ? wherever they are used.', style: t.bodySmall),
        if (i.missingOnDisk > 0) Padding(padding: const EdgeInsets.only(top: DsSpace.x2), child: Text('The index is behind the working tree. Run `transcendence analyze` to refresh it.', style: t.bodyMedium)),
        if (i.languages.isNotEmpty) ...[
          const SizedBox(height: DsSpace.x3),
          _title(context, 'Languages'),
          for (final l in i.languages) _row(context, l.lang, '${fmtCount(l.files)} files · ${fmtCount(l.lines)} lines'),
        ],
      ]),
    );
  }
}

class _Rules extends StatelessWidget {
  const _Rules({required this.r});
  final RulesSummary r;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final Widget body;
    if (r.error != null) {
      body = Text(r.error!, style: t.bodyMedium);
    } else if (!r.configured) {
      body = Text('No rules file at ${r.path}.', style: t.bodyMedium);
    } else {
      body = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _row(context, 'Rules', '${r.rules}'),
        _row(context, 'Errors', '${r.errors}'),
        _row(context, 'Warnings', '${r.warnings}'),
        _row(context, 'Rules that cannot run', '${r.broken}'),
      ]);
    }
    final blocking = r.error != null || r.errors > 0 || r.broken > 0;
    return DsPanel(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _title(context, 'Rules', r.configured ? DsBadge(label: blocking ? 'blocks a check' : 'passing', tone: blocking ? Tone.error : Tone.ok, glyph: blocking ? '!' : '✓') : null),
        body,
      ]),
    );
  }
}

class _Cache extends StatelessWidget {
  const _Cache({required this.c});
  final HistoryCacheInfo c;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return DsPanel(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _title(context, 'Time-travel cache'),
        if (!c.present) Text('No commit has been analysed yet, so there is no cache.', style: t.bodyMedium),
        if (c.present) ...[
          _row(context, 'Commit snapshots', fmtCount(c.snapshots)),
          _row(context, 'Size on disk', c.bytes == null ? 'not available' : fmtBytes(c.bytes!)),
        ],
      ]),
    );
  }
}

class _Where extends StatelessWidget {
  const _Where({required this.h});
  final CoreHealth h;

  @override
  Widget build(BuildContext context) => DsPanel(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _title(context, 'Where things live'),
          _row(context, 'Project', h.root),
          _row(context, 'Transcendence home', h.home),
          _row(context, 'Event log', h.events.path),
          _row(context, 'Code index', h.index.path),
          _row(context, 'Time-travel cache', h.history.path),
          _row(context, 'Rules file', h.rules.path),
        ]),
      );
}
