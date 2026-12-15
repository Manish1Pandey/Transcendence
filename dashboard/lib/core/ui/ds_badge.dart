import 'package:material_ui/material_ui.dart';

import '../theme/theme.dart';
import '../theme/tokens.dart';

enum Tone { neutral, accent, ok, warn, error, info, violet }

/// Small labelled chip. Colour is never the only signal: every badge carries text (and trust marks a glyph).
class DsBadge extends StatelessWidget {
  const DsBadge({super.key, required this.label, this.tone = Tone.neutral, this.glyph, this.mono = false});

  final String label;
  final Tone tone;
  final String? glyph;
  final bool mono;

  static Color toneColor(DsPalette p, Tone t) => switch (t) {
        Tone.neutral => p.muted,
        Tone.accent => p.accent,
        Tone.ok => p.ok,
        Tone.warn => p.warn,
        Tone.error => p.error,
        Tone.info => p.info,
        Tone.violet => p.violet,
      };

  @override
  Widget build(BuildContext context) {
    final p = DsTheme.of(context).p;
    final c = toneColor(p, tone);
    final style = TextStyle(
      fontFamily: mono ? DsFont.mono : DsFont.ui,
      fontSize: 11,
      fontWeight: FontWeight.w600,
      color: c,
      height: 1.2,
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.12),
        borderRadius: DsRadius.smAll,
        border: Border.all(color: c.withValues(alpha: 0.35)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: DsSpace.x2, vertical: 3),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (glyph != null) ...[Text(glyph!, style: style), const SizedBox(width: DsSpace.x1)],
          Text(label, style: style),
        ]),
      ),
    );
  }
}

/// How sure the engine is about a link between two symbols.
enum Trust { parsed, inferred, ambiguous, external }

class TrustBadge extends StatelessWidget {
  const TrustBadge(this.trust, {super.key});

  final Trust trust;

  static Trust fromWire(String s) => switch (s) {
        'parsed' => Trust.parsed,
        '~' => Trust.inferred,
        '?' => Trust.ambiguous,
        _ => Trust.external,
      };

  @override
  Widget build(BuildContext context) {
    final (label, glyph, tone) = switch (trust) {
      Trust.parsed => ('parsed', '✓', Tone.ok),
      Trust.inferred => ('inferred', '≈', Tone.info),
      Trust.ambiguous => ('ambiguous', '?', Tone.warn),
      Trust.external => ('external', '↗', Tone.neutral),
    };
    return DsBadge(label: label, glyph: glyph, tone: tone, mono: true);
  }
}
