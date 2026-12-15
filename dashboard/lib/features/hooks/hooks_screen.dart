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

/// Days covered by the firing log, ending at the selected day.
final hooksDaysProvider = NotifierProvider<HooksDays, int>(HooksDays.new);

class HooksDays extends Notifier<int> {
  @override
  int build() => 7;
  void set(int days) => state = days;
}

/// What the agent is set up to run on its hook events, and when Transcendence's own hook fired.
/// Whether other hooks succeeded or blocked something is not visible to Transcendence, and the screen says so.
class HooksScreen extends HookConsumerWidget {
  const HooksScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final day = ref.watch(selectedDayProvider);
    useDayAutoRefresh(ref, day);
    final days = ref.watch(hooksDaysProvider);
    final cfg = ref.watch(hooksConfigProvider);
    final fir = ref.watch(hookFiringsProvider((to: day, days: days)));
    final t = Theme.of(context).textTheme;

    final offline = (cfg.value?.fromCache ?? false) || (fir.value?.fromCache ?? false);
    final syncedAt = fir.value?.syncedAt ?? cfg.value?.syncedAt;
    final trailing = offline && syncedAt != null ? Padding(padding: const EdgeInsets.only(right: DsSpace.x2), child: DsBadge(label: 'offline copy · ${fmtTime(syncedAt.millisecondsSinceEpoch)}', tone: Tone.warn, glyph: '!')) : null;

    Widget frame(Widget body) => Padding(
          padding: const EdgeInsets.all(DsSpace.x5),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            DayHeader(day: day, trailing: trailing),
            const SizedBox(height: DsSpace.x3),
            Row(children: [
              Text('RANGE', style: t.labelSmall),
              const SizedBox(width: DsSpace.x3),
              for (final r in const [7, 30]) ...[
                ChoiceChip(label: Text('Last $r days'), selected: days == r, onSelected: (_) => ref.read(hooksDaysProvider.notifier).set(r)),
                const SizedBox(width: DsSpace.x2),
              ],
            ]),
            const SizedBox(height: DsSpace.x3),
            Expanded(child: body),
          ]),
        );

    if (cfg.isLoading || fir.isLoading) return frame(const Center(child: CircularProgressIndicator()));
    final err = cfg.error ?? fir.error;
    if (err != null) {
      return frame(err is ApiUnreachable
          ? const DsNote(icon: Icons.cloud_off, title: 'Core offline, and the hooks are not in the offline copy', body: 'Start the core to see the hooks.')
          : DsNote(icon: Icons.error_outline, title: 'Cannot load the hooks', body: '$err'));
    }
    return frame(ListView(children: [
      _Config(config: cfg.requireValue.value),
      const SizedBox(height: DsSpace.x4),
      _Firings(f: fir.requireValue.value),
    ]));
  }
}

class _Config extends StatelessWidget {
  const _Config({required this.config});
  final HooksConfig config;

  @override
  Widget build(BuildContext context) {
    final p = DsTheme.of(context).p;
    final t = Theme.of(context).textTheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('CONFIGURED HOOKS', style: t.labelSmall),
      const SizedBox(height: DsSpace.x2),
      if (config.profiles.isEmpty) Text('No agent profile is installed.', style: t.bodyMedium),
      for (final pr in config.profiles)
        Padding(
          padding: const EdgeInsets.only(bottom: DsSpace.x3),
          child: DsPanel(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Text(pr.profile, style: t.titleSmall),
                const SizedBox(width: DsSpace.x2),
                Expanded(child: Text(pr.file, style: TextStyle(fontFamily: DsFont.mono, fontSize: 11, color: p.muted), overflow: TextOverflow.ellipsis)),
              ]),
              const SizedBox(height: DsSpace.x2),
              if (pr.status == 'not_found') Text('The settings file does not exist, so the agent has no hooks configured here.', style: t.bodyMedium),
              if (pr.status == 'invalid') Text('The settings file cannot be read: ${pr.error}', style: t.bodyMedium?.copyWith(color: p.error)),
              if (pr.status == 'ok' && pr.events.isEmpty) Text('The settings file defines no hooks.', style: t.bodyMedium),
              for (final e in pr.events) ...[
                Padding(padding: const EdgeInsets.only(top: DsSpace.x2), child: Text(e.event, style: TextStyle(fontFamily: DsFont.mono, fontSize: 12, fontWeight: FontWeight.w600, color: p.text))),
                for (final en in e.entries)
                  Padding(
                    padding: const EdgeInsets.only(left: DsSpace.x3, top: 2),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(en.matcher == null || en.matcher!.isEmpty ? 'any tool' : en.matcher!, style: t.bodySmall),
                      const SizedBox(width: DsSpace.x2),
                      Expanded(child: SelectableText(en.commands.join('\n'), style: TextStyle(fontFamily: DsFont.mono, fontSize: 12, color: p.text))),
                      if (en.ours) const Padding(padding: EdgeInsets.only(left: DsSpace.x2), child: DsBadge(label: 'Transcendence', tone: Tone.accent)),
                    ]),
                  ),
              ],
              if (pr.status != 'invalid' && pr.notConnected.isNotEmpty) ...[
                const SizedBox(height: DsSpace.x3),
                Text('Transcendence is not hooked into: ${pr.notConnected.join(', ')}', style: t.bodyMedium?.copyWith(color: p.warn)),
                Text('Events on those are not recorded. To connect, run `transcendence connect ${pr.profile} --apply` (it makes a backup first).', style: t.bodySmall),
              ],
              if (pr.status == 'ok' && pr.notConnected.isEmpty) Padding(padding: const EdgeInsets.only(top: DsSpace.x3), child: const DsBadge(label: 'Transcendence is hooked into every event it listens to', tone: Tone.ok, glyph: '✓')),
            ]),
          ),
        ),
    ]);
  }
}

class _Firings extends ConsumerWidget {
  const _Firings({required this.f});
  final HookFirings f;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = DsTheme.of(context).p;
    final t = Theme.of(context).textTheme;
    final began = f.firstMs == null ? null : DateTime.fromMillisecondsSinceEpoch(f.firstMs!);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('FIRING LOG · Transcendence’s own hook', style: t.labelSmall),
      const SizedBox(height: DsSpace.x2),
      if (f.total == 0)
        DsPanel(child: Text(began == null ? 'The hook has not fired yet. Nothing was logged.' : 'The hook did not fire between ${prettyDay(f.from)} and ${prettyDay(f.to)}. The log began ${fmtDay(began)}.', style: t.bodyMedium))
      else ...[
        Wrap(spacing: DsSpace.x2, runSpacing: DsSpace.x2, children: [
          SizedBox(width: 170, child: DsMetric(label: 'Firings', value: fmtCount(f.total), hint: began == null ? null : 'log began ${fmtDay(began)}')),
          SizedBox(width: 170, child: DsMetric(label: 'Never reported', value: fmtCount(f.neverReported), hint: 'of ${fmtCount(f.toolCalls)} tool calls')),
        ]),
        const SizedBox(height: DsSpace.x3),
        DsPanel(
          padding: const EdgeInsets.symmetric(vertical: DsSpace.x2),
          child: Column(children: [
            for (final c in f.byEvent)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: DsSpace.x3, vertical: 4),
                child: Row(children: [
                  Expanded(child: Text(c.event, style: TextStyle(fontFamily: DsFont.mono, fontSize: 13, color: p.text))),
                  Text('last ${fmtTime(c.lastMs)}', style: t.bodySmall),
                  const SizedBox(width: DsSpace.x3),
                  SizedBox(width: 60, child: Text(fmtCount(c.count), textAlign: TextAlign.end, style: TextStyle(fontFamily: DsFont.mono, fontSize: 14, color: p.text))),
                ]),
              ),
          ]),
        ),
        if (f.neverReported > 0)
          Padding(
            padding: const EdgeInsets.only(top: DsSpace.x2),
            child: Text('${f.neverReported} tool ${f.neverReported == 1 ? 'call' : 'calls'} started and never reported back. A hook may have blocked them, or permissions denied them, or they were interrupted. Transcendence cannot tell which.', style: t.bodySmall),
          ),
        const SizedBox(height: DsSpace.x3),
        Text('LATEST FIRINGS', style: t.labelSmall),
        const SizedBox(height: DsSpace.x2),
        DsPanel(
          padding: const EdgeInsets.symmetric(vertical: DsSpace.x2),
          child: Column(children: [
            for (final x in f.recent)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: DsSpace.x3, vertical: 3),
                child: Row(children: [
                  Expanded(child: Text('${fmtDay(DateTime.fromMillisecondsSinceEpoch(x.tsMs))} ${fmtTime(x.tsMs)} · ${x.event}${x.tool.isEmpty ? '' : ' · ${x.tool}'}', style: TextStyle(fontFamily: DsFont.mono, fontSize: 12, color: p.text), overflow: TextOverflow.ellipsis)),
                  if (x.requestId != null && x.requestDay != null)
                    TextButton(key: ValueKey('open-firing-${x.id}'), style: TextButton.styleFrom(minimumSize: const Size(0, 28), padding: const EdgeInsets.symmetric(horizontal: 8)), onPressed: () => openRequest(ref, x.requestDay!, x.requestId!), child: const Text('Request'))
                  else
                    Text('no request', style: t.bodySmall),
                ]),
              ),
          ]),
        ),
        if (f.total > f.recent.length) Padding(padding: const EdgeInsets.only(top: DsSpace.x2), child: Text('Showing the latest ${f.recent.length} of ${fmtCount(f.total)} firings', style: t.bodySmall)),
      ],
      const SizedBox(height: DsSpace.x3),
      Text('What Transcendence cannot see: the exit status of any hook, what a hook printed, or which hook blocked an action. It only sees that its own hook was run, and the calls that never reported back.', style: t.bodySmall),
    ]);
  }
}
