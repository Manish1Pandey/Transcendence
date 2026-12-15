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

(String, Tone, String) _status(String s) => switch (s) {
      'enabled' => ('enabled', Tone.ok, '✓'),
      'changed' => ('changed, not running', Tone.warn, '!'),
      'invalid' => ('invalid', Tone.error, '×'),
      _ => ('not enabled', Tone.neutral, '–'),
    };

/// Plugins found on this machine and for this project: what each provides, whether it may run, and the tables of the
/// enabled ones. Enabling is only done from the command line, because it lets a plugin run code with your rights.
class PluginsScreen extends HookConsumerWidget {
  const PluginsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final day = ref.watch(selectedDayProvider);
    useDayAutoRefresh(ref, day);
    final rep = ref.watch(pluginsProvider);

    Widget frame(Widget body, {Widget? trailing}) => Padding(
          padding: const EdgeInsets.all(DsSpace.x5),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            DayHeader(day: day, trailing: trailing),
            const SizedBox(height: DsSpace.x3),
            Expanded(child: body),
          ]),
        );

    return rep.when(
      loading: () => frame(const Center(child: CircularProgressIndicator())),
      error: (e, _) => frame(e is ApiUnreachable
          ? const DsNote(icon: Icons.cloud_off, title: 'Core offline, and plugins are not in the offline copy', body: 'Start the core to see plugins.')
          : DsNote(icon: Icons.error_outline, title: 'Cannot load plugins', body: '$e')),
      data: (c) {
        final trailing = c.fromCache ? Padding(padding: const EdgeInsets.only(right: DsSpace.x2), child: DsBadge(label: 'offline copy · ${fmtTime(c.syncedAt.millisecondsSinceEpoch)}', tone: Tone.warn, glyph: '!')) : null;
        return frame(_Body(list: c.value), trailing: trailing);
      },
    );
  }
}

class _Body extends StatelessWidget {
  const _Body({required this.list});
  final PluginsList list;

  @override
  Widget build(BuildContext context) {
    final p = DsTheme.of(context).p;
    final t = Theme.of(context).textTheme;
    final mono = TextStyle(fontFamily: DsFont.mono, fontSize: 12, color: p.text);
    return ListView(children: [
      if (list.items.isEmpty)
        DsPanel(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('No plugin found.', style: t.titleSmall),
            const SizedBox(height: DsSpace.x2),
            Text('Plugins live in ${list.userDir} (all projects) or ${list.projectDir} (this project). Start one with:', style: t.bodySmall),
            const SizedBox(height: DsSpace.x2),
            Text('transcendence plugin new my-check --kind check', key: const ValueKey('plugin-new-cmd'), style: mono),
          ]),
        ),
      for (final r in list.items) Padding(padding: const EdgeInsets.only(bottom: DsSpace.x3), child: _PluginCard(key: ValueKey('plugin-${r.path}'), r: r)),
      if (list.items.isNotEmpty) Padding(padding: const EdgeInsets.only(top: DsSpace.x2), child: Text('Enabling a plugin lets it run programs with your rights, so it is done from the command line, after you have read it. Pinned in ${list.trustFile}.', style: t.bodySmall)),
    ]);
  }
}

class _PluginCard extends StatelessWidget {
  const _PluginCard({super.key, required this.r});
  final PluginRow r;

  @override
  Widget build(BuildContext context) {
    final p = DsTheme.of(context).p;
    final t = Theme.of(context).textTheme;
    final mono = TextStyle(fontFamily: DsFont.mono, fontSize: 12, color: p.text);
    final st = _status(r.status);
    final provides = [
      if (r.checks.isNotEmpty) '${r.checks.length} ${r.checks.length == 1 ? 'check' : 'checks'}',
      if (r.panels.isNotEmpty) '${r.panels.length} ${r.panels.length == 1 ? 'panel' : 'panels'}',
      if (r.packs) 'language packs',
      if (r.profiles) 'agent profiles',
    ];
    return DsPanel(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Wrap(spacing: DsSpace.x2, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
          Text(r.name.isEmpty ? '(unnamed)' : r.name, style: t.titleSmall),
          if (r.version.isNotEmpty) Text(r.version, style: t.bodySmall),
          DsBadge(label: st.$1, tone: st.$2, glyph: st.$3),
          DsBadge(label: r.scope),
        ]),
        if (r.description != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text(r.description!, style: t.bodySmall)),
        if (provides.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text('Provides ${provides.join(', ')}', style: t.bodySmall)),
        Padding(padding: const EdgeInsets.only(top: 4), child: SelectableText(r.path, style: t.bodySmall)),
        if (r.error != null) Padding(padding: const EdgeInsets.only(top: DsSpace.x2), child: Text('Cannot be used: ${r.error}', key: ValueKey('plugin-error-${r.path}'), style: t.bodySmall)),
        if (r.status == 'disabled') Padding(padding: const EdgeInsets.only(top: DsSpace.x2), child: SelectableText('To allow it, read it, then run: transcendence plugin enable ${r.name}', style: mono)),
        if (r.status == 'changed') Padding(padding: const EdgeInsets.only(top: DsSpace.x2), child: SelectableText('Its files changed since you enabled it, so it is not running. Read it again, then run: transcendence plugin enable ${r.name}', style: mono)),
        if (r.status == 'enabled') for (final pn in r.panels) _PanelTable(key: ValueKey('panel-${r.name}-${pn.id}'), name: r.name, panel: pn),
      ]),
    );
  }
}

class _PanelTable extends ConsumerWidget {
  const _PanelTable({super.key, required this.name, required this.panel});
  final String name;
  final PluginPanelRef panel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = DsTheme.of(context).p;
    final t = Theme.of(context).textTheme;
    final res = ref.watch(pluginPanelProvider((name: name, id: panel.id)));
    final base = (t.bodyMedium ?? const TextStyle()).copyWith(color: p.text);
    return Padding(
      padding: const EdgeInsets.only(top: DsSpace.x3),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(panel.title.toUpperCase(), style: t.labelSmall),
        const SizedBox(height: DsSpace.x2),
        res.when(
          loading: () => const LinearProgressIndicator(),
          error: (e, _) => Text('This panel failed: $e', key: ValueKey('panel-error-$name-${panel.id}'), style: t.bodySmall),
          data: (c) {
            final tb = c.value;
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Table(
                  defaultColumnWidth: const IntrinsicColumnWidth(),
                  border: TableBorder.all(color: p.border),
                  children: [
                    TableRow(children: [for (final h in tb.columns) Padding(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4), child: Text(h, style: base.copyWith(fontWeight: FontWeight.w700)))]),
                    for (final r in tb.rows) TableRow(children: [for (final cell in r) Padding(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4), child: Text(cell, style: base))]),
                  ],
                ),
              ),
              if (tb.rows.isEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text('The panel returned no rows.', style: t.bodySmall)),
              if (tb.rowsTotal > tb.rows.length) Padding(padding: const EdgeInsets.only(top: 4), child: Text('Showing ${tb.rows.length} of ${tb.rowsTotal} rows', style: t.bodySmall)),
              if (tb.note != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text(tb.note!, style: t.bodySmall)),
            ]);
          },
        ),
      ]),
    );
  }
}
