import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/theme.dart';
import '../../core/theme/tokens.dart';
import '../../core/ui/ds_panel.dart';
import '../../data/live_feed.dart';
import '../../data/models.dart';
import '../events/event_view.dart';

/// Id of the event whose detail is open (null: none).
final selectedEventProvider = NotifierProvider<SelectedEvent, int?>(SelectedEvent.new);

class SelectedEvent extends Notifier<int?> {
  @override
  int? build() => null;
  void select(int? id) => state = state == id ? null : id;
}

/// Everything that happens, as it happens, newest first.
class LiveScreen extends ConsumerWidget {
  const LiveScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final feed = ref.watch(liveFeedProvider);
    final selectedId = ref.watch(selectedEventProvider);
    final newestFirst = feed.events.reversed.toList(growable: false);
    EventItem? selected;
    for (final e in newestFirst) {
      if (e.id == selectedId) selected = e;
    }
    final wide = MediaQuery.sizeOf(context).width >= 1000;

    final list = newestFirst.isEmpty
        ? _Empty(status: feed.status)
        : ListView.separated(
            padding: const EdgeInsets.all(DsSpace.x3),
            itemCount: newestFirst.length,
            separatorBuilder: (_, _) => const SizedBox(height: 2),
            itemBuilder: (_, i) {
              final e = newestFirst[i];
              return EventRow(event: e, selected: e.id == selectedId, onTap: () => ref.read(selectedEventProvider.notifier).select(e.id));
            },
          );

    final detail = selected == null ? null : DsPanel(child: SingleChildScrollView(child: EventDetail(preview: selected)));

    return Padding(
      padding: const EdgeInsets.all(DsSpace.x5),
      child: wide
          ? Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Expanded(flex: 3, child: DsPanel(padding: EdgeInsets.zero, child: list)),
              if (detail != null) ...[const SizedBox(width: DsSpace.x4), Expanded(flex: 2, child: detail)],
            ])
          : Column(children: [
              Expanded(flex: 3, child: DsPanel(padding: EdgeInsets.zero, child: list)),
              if (detail != null) ...[const SizedBox(height: DsSpace.x3), Expanded(flex: 2, child: detail)],
            ]),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.status});
  final FeedStatus status;

  @override
  Widget build(BuildContext context) {
    final p = DsTheme.of(context).p;
    final t = Theme.of(context).textTheme;
    final (title, body) = switch (status) {
      FeedStatus.live => ('Waiting for activity', 'The feed shows events from now on. Use a connected agent and every prompt, tool call and reply appears here as it happens. Earlier activity is in the day view.'),
      FeedStatus.connecting => ('Connecting to the core', 'Looking for the local Transcendence core.'),
      FeedStatus.reconnecting => ('Reconnecting', 'The connection dropped. The feed will resume from the last event it saw.'),
      FeedStatus.offline => ('Core offline', 'Start the core with `transcendence serve`, then press Retry.'),
    };
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.radar, size: 36, color: p.faint),
          const SizedBox(height: DsSpace.x3),
          Text(title, style: t.titleMedium),
          const SizedBox(height: DsSpace.x2),
          Text(body, textAlign: TextAlign.center, style: t.bodyMedium?.copyWith(color: p.muted)),
        ]),
      ),
    );
  }
}
