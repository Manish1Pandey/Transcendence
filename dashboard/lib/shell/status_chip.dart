import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme/theme.dart';
import '../core/theme/tokens.dart';
import '../data/live_feed.dart';

/// Connection state of the live feed, always as text plus a dot (colour is never the only signal).
class StatusChip extends HookConsumerWidget {
  const StatusChip({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = DsTheme.of(context).p;
    final status = ref.watch(liveFeedProvider.select((s) => s.status));
    final (label, color) = switch (status) {
      FeedStatus.live => ('Live', p.ok),
      FeedStatus.connecting => ('Connecting', p.warn),
      FeedStatus.reconnecting => ('Reconnecting', p.warn),
      FeedStatus.offline => ('Core offline', p.error),
    };
    final reduce = MediaQuery.of(context).disableAnimations;
    final pulse = useAnimationController(duration: const Duration(milliseconds: 1400));
    useEffect(() {
      if (status == FeedStatus.live && !reduce) {
        pulse.repeat(reverse: true);
      } else {
        pulse.stop();
        pulse.value = 0;
      }
      return null;
    }, [status, reduce]);
    return Semantics(
      label: 'Connection: $label',
      child: DecoratedBox(
        decoration: BoxDecoration(color: color.withValues(alpha: 0.10), borderRadius: DsRadius.mdAll, border: Border.all(color: color.withValues(alpha: 0.35))),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: DsSpace.x3, vertical: DsSpace.x2),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            AnimatedBuilder(
              animation: pulse,
              builder: (_, _) => Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(shape: BoxShape.circle, color: color, boxShadow: [BoxShadow(color: color.withValues(alpha: 0.6 * pulse.value), blurRadius: 8, spreadRadius: 2 * pulse.value)]),
              ),
            ),
            const SizedBox(width: DsSpace.x2),
            Text(label, style: TextStyle(fontFamily: DsFont.ui, fontSize: 12, fontWeight: FontWeight.w600, color: color)),
          ]),
        ),
      ),
    );
  }
}
