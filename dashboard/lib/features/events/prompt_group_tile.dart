import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/theme/theme.dart';
import '../../core/theme/tokens.dart';
import '../../core/ui/ds_badge.dart';
import '../live/live_groups.dart';
import 'event_view.dart';

/// A prompt as an expandable heading; opening it shows what the agent did for it, one row per action.
class PromptGroupTile extends StatelessWidget {
  const PromptGroupTile({super.key, required this.group, required this.open, required this.selectedId, required this.onToggle, required this.onSelect, this.earlierLabel = 'Earlier request (its prompt was sent before this view opened)'});
  final LiveGroup group;
  final bool open;
  final int? selectedId;
  final VoidCallback onToggle;
  final void Function(int id) onSelect;

  /// Heading for responses whose prompt is not in the list.
  final String earlierLabel;

  @override
  Widget build(BuildContext context) {
    final p = DsTheme.of(context).p;
    final t = Theme.of(context).textTheme;
    final prompt = group.prompt;
    final text = prompt == null ? earlierLabel : prompt.input.replaceAll(RegExp(r'\s+'), ' ').trim();
    final title = text.isEmpty ? 'Prompt (no text stored)' : text;
    final n = group.events.length;
    return Container(
      decoration: BoxDecoration(
        borderRadius: DsRadius.mdAll,
        border: Border.all(color: group.running ? p.accent.withValues(alpha: 0.45) : p.border),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Semantics(
          button: true,
          expanded: open,
          label: 'Prompt: $title. $n responses. ${open ? 'Collapse' : 'Expand'}',
          child: InkWell(
            onTap: onToggle,
            borderRadius: DsRadius.mdAll,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: DsSpace.x3, vertical: DsSpace.x2),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Padding(padding: const EdgeInsets.only(top: 2), child: Icon(open ? Icons.expand_more : Icons.chevron_right, size: 20, color: p.muted)),
                const SizedBox(width: DsSpace.x2),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(title, maxLines: open ? 6 : 2, overflow: TextOverflow.ellipsis, style: t.titleSmall?.copyWith(color: p.text)),
                    const SizedBox(height: DsSpace.x1),
                    Wrap(spacing: DsSpace.x2, runSpacing: DsSpace.x1, crossAxisAlignment: WrapCrossAlignment.center, children: [
                      Text(fmtTime(group.startMs), style: TextStyle(fontFamily: DsFont.mono, fontSize: 12, color: p.muted)),
                      DsBadge(label: n == 1 ? '1 response' : '$n responses', tone: Tone.neutral),
                      if (group.actions > 0) DsBadge(label: group.actions == 1 ? '1 action' : '${group.actions} actions', tone: Tone.accent),
                      if (group.errors > 0) DsBadge(label: '${group.errors} failed', tone: Tone.error, glyph: '×'),
                      if (group.running) const DsBadge(label: 'running', tone: Tone.accent, glyph: '●'),
                    ]),
                  ]),
                ),
              ]),
            ),
          ),
        ),
        if (open)
          Padding(
            padding: const EdgeInsets.only(left: DsSpace.x5, right: DsSpace.x2, bottom: DsSpace.x2),
            child: n == 0
                ? Padding(padding: const EdgeInsets.all(DsSpace.x2), child: Text('No response yet.', style: t.bodyMedium?.copyWith(color: p.faint)))
                : Column(children: [
                    for (final e in group.events.reversed) Padding(padding: const EdgeInsets.only(top: 2), child: EventRow(event: e, selected: e.id == selectedId, onTap: () => onSelect(e.id))),
                  ]),
          ),
      ]),
    );
  }
}

