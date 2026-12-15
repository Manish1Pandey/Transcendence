import 'package:material_ui/material_ui.dart';

import '../theme/theme.dart';
import '../theme/tokens.dart';

/// A centred empty / explanatory state: says plainly why there is nothing to show.
class DsNote extends StatelessWidget {
  const DsNote({super.key, required this.icon, required this.title, required this.body});
  final IconData icon;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final p = DsTheme.of(context).p;
    final t = Theme.of(context).textTheme;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 36, color: p.faint),
          const SizedBox(height: DsSpace.x3),
          Text(title, textAlign: TextAlign.center, style: t.titleMedium),
          const SizedBox(height: DsSpace.x2),
          Text(body, textAlign: TextAlign.center, style: t.bodyMedium?.copyWith(color: p.muted)),
        ]),
      ),
    );
  }
}
