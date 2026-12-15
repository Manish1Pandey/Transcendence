import 'package:material_ui/material_ui.dart';

import '../theme/theme.dart';
import '../theme/tokens.dart';

/// Base surface: a quiet raised panel with a hairline border. `glow` adds a restrained accent edge
/// for the one thing on a screen that is live or selected.
class DsPanel extends StatelessWidget {
  const DsPanel({super.key, required this.child, this.padding = const EdgeInsets.all(DsSpace.x4), this.glow = false});

  final Widget child;
  final EdgeInsetsGeometry padding;
  final bool glow;

  @override
  Widget build(BuildContext context) {
    final p = DsTheme.of(context).p;
    final dark = p.brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: DsRadius.lgAll,
        color: p.surface,
        border: Border.all(color: glow ? p.accent.withValues(alpha: dark ? 0.55 : 0.7) : p.border),
        // Depth by gradient and glow only on dark; light stays flat and crisp.
        gradient: dark
            ? LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [p.raised.withValues(alpha: 0.55), p.surface])
            : null,
        boxShadow: glow && dark ? [BoxShadow(color: p.accent.withValues(alpha: 0.18), blurRadius: 24, spreadRadius: -6)] : const [],
      ),
      child: Padding(padding: padding, child: child),
    );
  }
}
