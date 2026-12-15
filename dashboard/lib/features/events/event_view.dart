import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/theme/theme.dart';
import '../../core/theme/tokens.dart';
import '../../core/ui/ds_badge.dart';
import '../../data/models.dart';
import '../../data/providers.dart';

/// What the reader should see for one event, derived once so every screen agrees.
class EventLook {
  const EventLook({
    required this.title,
    required this.detail,
    required this.mono,
    required this.actorLabel,
    required this.actorTone,
    required this.status,
    required this.statusTone,
    this.note,
  });

  final String title;
  final String detail;
  final bool mono;
  final String actorLabel;
  final Tone actorTone;
  final String status;
  final Tone statusTone;

  /// Honest marker shown where content does not exist (never an invented value).
  final String? note;
}

const reasoningNotStored = 'reasoning present, content not stored';

EventLook lookOf(EventItem e) {
  final (actorLabel, actorTone) = switch (e.actor) {
    'user' => ('you', Tone.info),
    'agent' => ('agent', Tone.accent),
    'system' => ('system', Tone.neutral),
    final a when a.startsWith('subagent:') => (
      'sub ${_short(a.substring(9))}',
      Tone.violet,
    ),
    final a => (a.isEmpty ? 'unknown' : a, Tone.neutral),
  };
  final (status, statusTone) = e.abandoned
      ? ('no result', Tone.warn)
      : switch (e.ok) {
          false => ('failed', Tone.error),
          true => ('ok', Tone.ok),
          null => e.done ? ('done', Tone.neutral) : ('running', Tone.accent),
        };
  switch (e.kind) {
    case 'thinking':
      final has = e.input
          .trim()
          .isNotEmpty; // the core stores reasoning text as the event's input
      return EventLook(
        title: 'reasoning',
        detail: has ? e.input : reasoningNotStored,
        mono: false,
        actorLabel: actorLabel,
        actorTone: actorTone,
        status: status,
        statusTone: statusTone,
        note: has ? null : reasoningNotStored,
      );
    case 'tool_call':
      return EventLook(
        title: e.name.isEmpty ? 'tool' : e.name,
        detail: e.input,
        mono: true,
        actorLabel: actorLabel,
        actorTone: actorTone,
        status: status,
        statusTone: statusTone,
      );
    case 'prompt':
    case 'task_input':
    case 'system_notice':
      return EventLook(
        title: e.kind.replaceAll('_', ' '),
        detail: e.input,
        mono: false,
        actorLabel: actorLabel,
        actorTone: actorTone,
        status: status,
        statusTone: statusTone,
      );
    case 'assistant_text':
      return EventLook(
        title: 'reply',
        detail: e.output.isNotEmpty ? e.output : e.input,
        mono: false,
        actorLabel: actorLabel,
        actorTone: actorTone,
        status: status,
        statusTone: statusTone,
      );
    default:
      return EventLook(
        title: e.kind.replaceAll('_', ' '),
        detail: e.input.isNotEmpty ? e.input : e.output,
        mono: false,
        actorLabel: actorLabel,
        actorTone: actorTone,
        status: status,
        statusTone: statusTone,
      );
  }
}

String _short(String id) => id.length <= 6 ? id : id.substring(0, 6);

/// One line in a feed or timeline.
class EventRow extends StatelessWidget {
  const EventRow({
    super.key,
    required this.event,
    this.selected = false,
    this.onTap,
  });

  final EventItem event;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = DsTheme.of(context).p;
    final t = Theme.of(context).textTheme;
    final l = lookOf(event);
    final detail = l.detail.replaceAll(RegExp(r'\s+'), ' ').trim();
    return Semantics(
      button: onTap != null,
      selected: selected,
      label: '${l.actorLabel} ${l.title} ${l.status}',
      child: InkWell(
        onTap: onTap,
        borderRadius: DsRadius.mdAll,
        child: AnimatedContainer(
          duration: DsMotion.fast,
          padding: const EdgeInsets.symmetric(
            horizontal: DsSpace.x3,
            vertical: DsSpace.x2,
          ),
          decoration: BoxDecoration(
            borderRadius: DsRadius.mdAll,
            color: selected
                ? p.accent.withValues(alpha: 0.10)
                : Colors.transparent,
            border: Border.all(
              color: selected
                  ? p.accent.withValues(alpha: 0.45)
                  : Colors.transparent,
            ),
          ),
          child: LayoutBuilder(
            builder: (context, box) {
              final status = DsBadge(
                label: l.status,
                tone: l.statusTone,
                glyph: switch (l.statusTone) {
                  Tone.ok => '✓',
                  Tone.error => '×',
                  Tone.warn => '!',
                  Tone.accent => '●',
                  _ => null,
                },
              );
              final detailStyle = l.note != null
                  ? t.bodyMedium?.copyWith(
                      color: p.faint,
                      fontStyle: FontStyle.italic,
                    )
                  : (l.mono
                        ? TextStyle(
                            fontFamily: DsFont.mono,
                            fontSize: 12,
                            color: p.muted,
                          )
                        : t.bodyMedium?.copyWith(color: p.muted));
              if (box.maxWidth < 520) {
                // Narrow: two lines, so nothing is squeezed out of sight.
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          fmtTime(event.tsMs),
                          style: TextStyle(
                            fontFamily: DsFont.mono,
                            fontSize: 12,
                            color: p.muted,
                          ),
                        ),
                        const SizedBox(width: DsSpace.x2),
                        DsBadge(label: l.actorLabel, tone: l.actorTone),
                        const SizedBox(width: DsSpace.x2),
                        Expanded(
                          child: Text(
                            l.title,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontFamily: l.mono ? DsFont.mono : DsFont.ui,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: p.text,
                            ),
                          ),
                        ),
                        status,
                      ],
                    ),
                    const SizedBox(height: DsSpace.x1),
                    Text(
                      detail.isEmpty ? '—' : detail,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: detailStyle,
                    ),
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  SizedBox(
                    width: 72,
                    child: Text(
                      fmtTime(event.tsMs),
                      style: TextStyle(
                        fontFamily: DsFont.mono,
                        fontSize: 12,
                        color: p.muted,
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 92,
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: DsBadge(label: l.actorLabel, tone: l.actorTone),
                    ),
                  ),
                  SizedBox(
                    width: 120,
                    child: Text(
                      l.title,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: l.mono ? DsFont.mono : DsFont.ui,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: p.text,
                      ),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      detail.isEmpty ? '—' : detail,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: l.note != null
                          ? t.bodyMedium?.copyWith(
                              color: p.faint,
                              fontStyle: FontStyle.italic,
                            )
                          : (l.mono
                                ? TextStyle(
                                    fontFamily: DsFont.mono,
                                    fontSize: 12,
                                    color: p.muted,
                                  )
                                : t.bodyMedium?.copyWith(color: p.muted)),
                    ),
                  ),
                  const SizedBox(width: DsSpace.x3),
                  if (event.ms != null)
                    Padding(
                      padding: const EdgeInsets.only(right: DsSpace.x3),
                      child: Text(
                        fmtDuration(event.ms),
                        style: TextStyle(
                          fontFamily: DsFont.mono,
                          fontSize: 11,
                          color: p.faint,
                        ),
                      ),
                    ),
                  DsBadge(
                    label: l.status,
                    tone: l.statusTone,
                    glyph: switch (l.statusTone) {
                      Tone.ok => '✓',
                      Tone.error => '×',
                      Tone.warn => '!',
                      Tone.accent => '●',
                      _ => null,
                    },
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

/// Full input and output of one event.
class EventDetail extends ConsumerWidget {
  const EventDetail({super.key, required this.preview});

  /// The event as listed; its text may be cut. The complete text is fetched when it is.
  final EventItem preview;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    var event = preview;
    String? textNote;
    if (preview.truncated) {
      final full = ref.watch(eventFullProvider(preview.id));
      event = full.value?.value.item ?? preview;
      textNote = full.when(
        data: (_) => null,
        loading: () => 'Loading the complete text…',
        error: (e, _) =>
            'Showing the first ${preview.input.length > preview.output.length ? preview.input.length : preview.output.length} of ${preview.inputChars > preview.outputChars ? preview.inputChars : preview.outputChars} characters; the complete text could not be loaded ($e).',
      );
    }
    final p = DsTheme.of(context).p;
    final t = Theme.of(context).textTheme;
    final l = lookOf(event);
    Widget block(String label, String text, {bool italic = false}) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label.toUpperCase(), style: t.labelSmall),
        const SizedBox(height: DsSpace.x1),
        DecoratedBox(
          decoration: BoxDecoration(
            color: p.bg,
            borderRadius: DsRadius.mdAll,
            border: Border.all(color: p.border),
          ),
          child: Padding(
            padding: const EdgeInsets.all(DsSpace.x3),
            child: SelectableText(
              text,
              style: TextStyle(
                fontFamily: l.mono && !italic ? DsFont.mono : DsFont.ui,
                fontSize: 12.5,
                height: 1.5,
                color: italic ? p.faint : p.text,
                fontStyle: italic ? FontStyle.italic : FontStyle.normal,
              ),
            ),
          ),
        ),
        const SizedBox(height: DsSpace.x4),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: DsSpace.x2,
          runSpacing: DsSpace.x2,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(l.title, style: t.titleLarge),
            DsBadge(label: l.actorLabel, tone: l.actorTone),
            DsBadge(label: l.status, tone: l.statusTone),
            if (event.model.isNotEmpty) DsBadge(label: event.model, mono: true),
          ],
        ),
        const SizedBox(height: DsSpace.x1),
        Text(
          '${fmtTime(event.tsMs)} · ${event.session.isEmpty ? 'no session' : 'session ${_short(event.session)}'}${event.ms != null ? ' · ${fmtDuration(event.ms)}' : ''}',
          style: t.bodySmall,
        ),
        const SizedBox(height: DsSpace.x4),
        if (event.input.isNotEmpty && event.kind != 'thinking')
          block('Input', event.input),
        if (event.kind == 'thinking')
          block(
            'Reasoning',
            event.input.trim().isEmpty ? reasoningNotStored : event.input,
            italic: event.input.trim().isEmpty,
          )
        else if (event.output.isNotEmpty)
          block('Output', event.output),
        if (event.input.isEmpty &&
            event.output.isEmpty &&
            event.kind != 'thinking')
          block(
            'Content',
            'No input or output was recorded for this event.',
            italic: true,
          ),
        if (textNote != null)
          Padding(
            padding: const EdgeInsets.only(bottom: DsSpace.x3),
            child: Text(textNote, style: t.bodySmall),
          ),
        if (event.tokensIn + event.tokensOut + event.tokensCache > 0)
          Wrap(
            spacing: DsSpace.x2,
            children: [
              DsBadge(label: 'in ${fmtCount(event.tokensIn)}', mono: true),
              DsBadge(label: 'out ${fmtCount(event.tokensOut)}', mono: true),
              DsBadge(
                label: 'cache ${fmtCount(event.tokensCache)}',
                mono: true,
              ),
            ],
          ),
      ],
    );
  }
}
