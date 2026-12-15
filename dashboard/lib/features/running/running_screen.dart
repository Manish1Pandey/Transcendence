import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/theme/theme.dart';
import '../../core/theme/tokens.dart';
import '../../core/ui/ds_badge.dart';
import '../../core/ui/ds_panel.dart';
import '../../data/providers.dart';

/// Tools in flight right now: started, no result yet.
class RunningScreen extends ConsumerWidget {
  const RunningScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = DsTheme.of(context).p;
    final t = Theme.of(context).textTheme;
    final snap = ref.watch(runningProvider);
    return Padding(
      padding: const EdgeInsets.all(DsSpace.x5),
      child: snap.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => _Message(icon: Icons.error_outline, title: 'Cannot read running tools', body: '$e'),
        data: (s) {
          if (s.calls.isEmpty) {
            return _Message(
              icon: Icons.check_circle_outline,
              title: s.offline ? 'Core unreachable' : 'Nothing is running',
              body: s.offline ? 'The last known list was empty. It updates as soon as the core is back.' : 'No tool call is in flight. A call appears here from the moment it starts until its result arrives.',
            );
          }
          return DsPanel(
            padding: EdgeInsets.zero,
            child: Column(children: [
              if (s.offline)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(DsSpace.x3),
                  child: Text('Core unreachable — showing the last known list; elapsed times are frozen.', style: t.bodySmall?.copyWith(color: p.warn)),
                ),
              Expanded(
                child: ListView.separated(
                  padding: const EdgeInsets.all(DsSpace.x3),
                  itemCount: s.calls.length,
                  separatorBuilder: (_, _) => Divider(height: 1, color: p.border),
                  itemBuilder: (_, i) {
                    final c = s.calls[i];
                    return Padding(
                      padding: const EdgeInsets.symmetric(horizontal: DsSpace.x2, vertical: DsSpace.x3),
                      child: Row(children: [
                        SizedBox(width: 130, child: Text(c.name, overflow: TextOverflow.ellipsis, style: TextStyle(fontFamily: DsFont.mono, fontSize: 13, fontWeight: FontWeight.w600, color: p.text))),
                        SizedBox(width: 96, child: Align(alignment: Alignment.centerLeft, child: DsBadge(label: c.actor.startsWith('subagent:') ? 'subagent' : c.actor, tone: c.actor.startsWith('subagent:') ? Tone.violet : Tone.accent))),
                        Expanded(child: Text(c.input.replaceAll(RegExp(r'\s+'), ' '), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontFamily: DsFont.mono, fontSize: 12, color: p.muted))),
                        const SizedBox(width: DsSpace.x3),
                        Text(fmtDuration(c.elapsedMs), style: TextStyle(fontFamily: DsFont.mono, fontSize: 12, color: p.text)),
                        const SizedBox(width: DsSpace.x3),
                        DsBadge(label: c.stale ? 'no result yet' : 'running', tone: c.stale ? Tone.warn : Tone.accent, glyph: c.stale ? '!' : '●'),
                      ]),
                    );
                  },
                ),
              ),
            ]),
          );
        },
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.icon, required this.title, required this.body});
  final IconData icon;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final p = DsTheme.of(context).p;
    final t = Theme.of(context).textTheme;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 36, color: p.faint),
          const SizedBox(height: DsSpace.x3),
          Text(title, style: t.titleMedium),
          const SizedBox(height: DsSpace.x2),
          Text(body, textAlign: TextAlign.center, style: t.bodyMedium?.copyWith(color: p.muted)),
        ]),
      ),
    );
  }
}
