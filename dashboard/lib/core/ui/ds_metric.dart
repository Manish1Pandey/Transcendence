import 'package:material_ui/material_ui.dart';

import '../theme/theme.dart';
import '../theme/tokens.dart';
import 'ds_panel.dart';

/// One number with its label. `unavailable` renders "not available" instead of a guessed value.
class DsMetric extends StatelessWidget {
  const DsMetric({super.key, required this.label, required this.value, this.hint, this.unavailable = false});

  final String label;
  final String value;
  final String? hint;
  final bool unavailable;

  @override
  Widget build(BuildContext context) {
    final p = DsTheme.of(context).p;
    final t = Theme.of(context).textTheme;
    return DsPanel(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text(label.toUpperCase(), style: t.labelSmall),
        const SizedBox(height: DsSpace.x2),
        Text(
          unavailable ? 'not available' : value,
          style: unavailable
              ? t.bodyMedium?.copyWith(color: p.faint, fontStyle: FontStyle.italic)
              : TextStyle(fontFamily: DsFont.mono, fontSize: 26, fontWeight: FontWeight.w500, color: p.text, height: 1.1),
        ),
        if (hint != null) ...[const SizedBox(height: DsSpace.x1), Text(hint!, style: t.bodySmall)],
      ]),
    );
  }
}
