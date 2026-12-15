import 'package:flutter/services.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/theme/tokens.dart';
import '../../core/ui/ds_badge.dart';
import '../../core/ui/ds_markdown.dart';
import '../../core/ui/ds_note.dart';
import '../../core/ui/ds_panel.dart';
import '../../data/api_client.dart';
import '../../data/providers.dart';
import '../day/day_header.dart';
import '../day/day_state.dart';

/// The document shown: srs, frd, dfd, or day (the report of the selected day).
final docKindProvider = NotifierProvider<DocKind, String>(DocKind.new);

class DocKind extends Notifier<String> {
  @override
  String build() => 'srs';
  void set(String kind) => state = kind;
}

/// The outcome of the last save: where the file went, or why it did not.
class DocSave {
  const DocSave({this.busy = false, this.path, this.error});
  final bool busy;
  final String? path, error;
}

final docSaveProvider = NotifierProvider<DocSaver, DocSave>(DocSaver.new);

class DocSaver extends Notifier<DocSave> {
  @override
  DocSave build() => const DocSave();

  Future<void> save(String kind, String format, String? day) async {
    state = const DocSave(busy: true);
    try {
      final path = await (await ref.read(repositoryProvider.future)).saveDoc(kind, format, day);
      state = DocSave(path: path);
    } on ApiException catch (e) {
      state = DocSave(error: e.message);
    }
  }

  void clear() => state = const DocSave();
}

const _kinds = [('srs', 'Requirements (SRS)'), ('frd', 'Functions (FRD)'), ('dfd', 'Data flow (DFD)'), ('day', 'Day report')];

/// Generated documents of the project, and a report of the selected day, with copy and save.
class DocsScreen extends HookConsumerWidget {
  const DocsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final day = ref.watch(selectedDayProvider);
    useDayAutoRefresh(ref, day);
    final kind = ref.watch(docKindProvider);
    final key = (kind: kind, day: kind == 'day' ? day : null);
    final doc = ref.watch(docProvider(key));
    final save = ref.watch(docSaveProvider);
    final t = Theme.of(context).textTheme;

    Widget frame(Widget body, {Widget? trailing}) => Padding(
          padding: const EdgeInsets.all(DsSpace.x5),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            DayHeader(day: day, trailing: trailing),
            const SizedBox(height: DsSpace.x3),
            Wrap(spacing: DsSpace.x2, runSpacing: DsSpace.x2, crossAxisAlignment: WrapCrossAlignment.center, children: [
              Text('DOCUMENT', style: t.labelSmall),
              for (final k in _kinds)
                ChoiceChip(key: ValueKey('doc-${k.$1}'), label: Text(k.$2), selected: kind == k.$1, onSelected: (_) {
                  ref.read(docSaveProvider.notifier).clear();
                  ref.read(docKindProvider.notifier).set(k.$1);
                }),
            ]),
            const SizedBox(height: DsSpace.x3),
            Expanded(child: body),
          ]),
        );

    return doc.when(
      loading: () => frame(const Center(child: CircularProgressIndicator())),
      error: (e, _) => frame(e is ApiUnreachable
          ? const DsNote(icon: Icons.cloud_off, title: 'Core offline, and this document is not in the offline copy', body: 'Start the core to generate it.')
          : DsNote(icon: Icons.error_outline, title: kind == 'day' ? 'No report for $day' : 'Cannot generate this document', body: '$e')),
      data: (c) {
        final d = c.value;
        final trailing = c.fromCache ? Padding(padding: const EdgeInsets.only(right: DsSpace.x2), child: DsBadge(label: 'offline copy · ${fmtTime(c.syncedAt.millisecondsSinceEpoch)}', tone: Tone.warn, glyph: '!')) : null;
        final dayArg = kind == 'day' ? day : null;
        Widget saveBtn(String id, String label, String format) => OutlinedButton(
              key: ValueKey('save-$id'),
              onPressed: save.busy || c.fromCache ? null : () => ref.read(docSaveProvider.notifier).save(kind, format, dayArg),
              child: Text(label),
            );
        return frame(
          ListView(children: [
            Wrap(spacing: DsSpace.x2, runSpacing: DsSpace.x2, crossAxisAlignment: WrapCrossAlignment.center, children: [
              OutlinedButton(
                key: const ValueKey('copy-doc'),
                onPressed: () => Clipboard.setData(ClipboardData(text: d.markdown)),
                child: const Text('Copy markdown'),
              ),
              saveBtn('md', 'Save .md', 'md'),
              saveBtn('html', 'Save .html', 'html'),
              if (d.hasSvg) saveBtn('svg', 'Save drawing .svg', 'svg'),
              saveBtn('json', 'Save .json', 'json'),
            ]),
            if (c.fromCache) Padding(padding: const EdgeInsets.only(top: DsSpace.x2), child: Text('Saving needs the core; this is the offline copy.', key: const ValueKey('save-offline'), style: t.bodySmall)),
            if (save.path != null) Padding(padding: const EdgeInsets.only(top: DsSpace.x2), child: SelectableText('Saved to ${save.path}', key: const ValueKey('saved-path'), style: t.bodySmall)),
            if (save.error != null) Padding(padding: const EdgeInsets.only(top: DsSpace.x2), child: Text('Not saved: ${save.error}', key: const ValueKey('save-error'), style: t.bodySmall)),
            const SizedBox(height: DsSpace.x3),
            DsPanel(child: DsMarkdown(d.markdown)),
          ]),
          trailing: trailing,
        );
      },
    );
  }
}
