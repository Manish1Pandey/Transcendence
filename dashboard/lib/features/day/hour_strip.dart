import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/theme/theme.dart';
import '../../core/theme/tokens.dart';
import '../../data/models.dart';

/// 24 bars, one per local hour. An empty hour is drawn as an empty hour, so a gap in capture is visible.
class HourStrip extends StatelessWidget {
  const HourStrip({super.key, required this.hours, required this.selectedHour, required this.onPick});
  final List<HourBucket> hours;
  final int? selectedHour;
  final void Function(int hour) onPick;

  @override
  Widget build(BuildContext context) {
    final p = DsTheme.of(context).p;
    final t = Theme.of(context).textTheme;
    final max = hours.fold<int>(0, (m, h) => h.events > m ? h.events : m);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SizedBox(
        height: 64,
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          for (final h in hours)
            Expanded(
              child: Semantics(
                button: h.events > 0,
                selected: selectedHour == h.hour,
                label: h.events == 0 ? '${two(h.hour)}:00, no events captured' : '${two(h.hour)}:00, ${h.events} events, ${h.errors} errors',
                child: Tooltip(
                  message: h.events == 0 ? '${two(h.hour)}:00 — no events captured' : '${two(h.hour)}:00 — ${h.events} events${h.errors > 0 ? ', ${h.errors} errors' : ''}',
                  child: InkWell(
                    onTap: h.events == 0 ? null : () => onPick(h.hour),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 1.5),
                      child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                        if (h.errors > 0) Container(height: 3, margin: const EdgeInsets.only(bottom: 2), decoration: BoxDecoration(color: p.error, borderRadius: BorderRadius.circular(2))),
                        AnimatedContainer(
                          duration: DsMotion.base,
                          curve: DsMotion.ease,
                          height: h.events == 0 ? 2 : 6 + 46 * (h.events / max),
                          decoration: BoxDecoration(
                            color: h.events == 0 ? p.border : (selectedHour == h.hour ? p.accent : p.accent.withValues(alpha: 0.5)),
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                      ]),
                    ),
                  ),
                ),
              ),
            ),
        ]),
      ),
      const SizedBox(height: DsSpace.x1),
      Row(children: [
        for (final h in hours) Expanded(child: Center(child: Text(h.hour % 3 == 0 ? two(h.hour) : '', style: t.labelSmall?.copyWith(fontSize: 10)))),
      ]),
    ]);
  }
}
