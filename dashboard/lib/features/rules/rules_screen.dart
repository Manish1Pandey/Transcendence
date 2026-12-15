import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/theme/theme.dart';
import '../../core/theme/tokens.dart';
import '../../core/ui/ds_badge.dart';
import '../../core/ui/ds_metric.dart';
import '../../core/ui/ds_note.dart';
import '../../core/ui/ds_panel.dart';
import '../../data/api_client.dart';
import '../../data/models.dart';
import '../../data/providers.dart';

/// The rule whose violations are listed; null shows all of them.
final selectedRuleProvider = NotifierProvider<SelectedRule, String?>(SelectedRule.new);

class SelectedRule extends Notifier<String?> {
  @override
  String? build() => null;
  void select(String id) => state = state == id ? null : id;
}

const _example = '''[[rule]]
id = "ui-not-data"
kind = "forbidden_import"
path = "lib/ui/**"
import = "/data/"
message = "UI goes through a repository"

[[rule]]
id = "small-files"
kind = "max_lines"
max = 600
severity = "warn"''';

/// Policy-as-code: the rules in the project's `.transcendence/rules.toml` and what currently breaks them.
class RulesScreen extends ConsumerWidget {
  const RulesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final report = ref.watch(rulesProvider);
    final t = Theme.of(context).textTheme;

    final path = report.value?.value.path;
    Widget frame(Widget body, {bool cached = false, DateTime? at}) => Padding(
          padding: const EdgeInsets.all(DsSpace.x5),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Expanded(child: Text(path == null ? 'Checked against the project rules file' : 'Checked against $path', style: t.bodySmall, overflow: TextOverflow.ellipsis)),
              if (cached && at != null) Padding(padding: const EdgeInsets.only(left: DsSpace.x2), child: DsBadge(label: 'offline copy · ${fmtTime(at.millisecondsSinceEpoch)}', tone: Tone.warn, glyph: '!')),
              IconButton(tooltip: 'Check again', onPressed: () => ref.invalidate(rulesProvider), icon: const Icon(Icons.refresh)),
            ]),
            const SizedBox(height: DsSpace.x3),
            Expanded(child: body),
          ]),
        );

    return report.when(
      loading: () => frame(const Center(child: CircularProgressIndicator())),
      error: (e, _) => frame(e is ApiUnreachable
          ? const DsNote(icon: Icons.cloud_off, title: 'Core offline, and rules are not in the offline copy', body: 'Start the core to check the code against its rules.')
          : DsNote(icon: Icons.error_outline, title: 'Cannot check the rules', body: '$e')),
      data: (c) {
        final r = c.value;
        Widget body;
        if (r.error != null) {
          body = DsNote(icon: Icons.rule_folder_outlined, title: 'The rules file cannot be read', body: '${r.error}\n\n${r.path}');
        } else if (!r.configured) {
          body = _NotConfigured(path: r.path);
        } else if (r.rules.isEmpty) {
          body = DsNote(icon: Icons.rule, title: 'The rules file has no rules', body: 'Add a [[rule]] entry to ${r.path}.');
        } else {
          body = _Body(report: r);
        }
        return frame(body, cached: c.fromCache, at: c.syncedAt);
      },
    );
  }
}

class _NotConfigured extends StatelessWidget {
  const _NotConfigured({required this.path});
  final String path;

  @override
  Widget build(BuildContext context) {
    final p = DsTheme.of(context).p;
    final t = Theme.of(context).textTheme;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.rule_folder_outlined, size: 36, color: p.faint),
          const SizedBox(height: DsSpace.x3),
          Text('No rules defined for this project', style: t.titleMedium),
          const SizedBox(height: DsSpace.x2),
          Text('Rules live in one file. Create it and they are checked against the code index, here and with `transcendence check`:', textAlign: TextAlign.center, style: t.bodyMedium?.copyWith(color: p.muted)),
          const SizedBox(height: DsSpace.x3),
          SelectableText(path, style: TextStyle(fontFamily: DsFont.mono, fontSize: 12, color: p.text)),
          const SizedBox(height: DsSpace.x3),
          DsPanel(child: SizedBox(width: double.infinity, child: SelectableText(_example, style: TextStyle(fontFamily: DsFont.mono, fontSize: 12, color: p.muted, height: 1.5)))),
          const SizedBox(height: DsSpace.x2),
          Text('Kinds: forbidden_import, naming, max_lines. To block commits that break an error rule, run `transcendence git-hook --apply` in the repository.', textAlign: TextAlign.center, style: t.bodySmall),
        ]),
      ),
    );
  }
}

class _Body extends ConsumerWidget {
  const _Body({required this.report});
  final RulesReport report;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = DsTheme.of(context).p;
    final t = Theme.of(context).textTheme;
    final selected = ref.watch(selectedRuleProvider);
    final wide = MediaQuery.sizeOf(context).width >= 1000;
    final shown = selected == null ? report.violations : report.violations.where((v) => v.rule == selected).toList();
    final clean = report.errors == 0 && report.warnings == 0 && report.brokenRules == 0;

    final tiles = LayoutBuilder(builder: (_, box) {
      final cards = [
        DsMetric(label: 'Rules', value: '${report.rules.length}', hint: report.brokenRules == 0 ? 'all could run' : '${report.brokenRules} could not run'),
        DsMetric(label: 'Errors', value: fmtCount(report.errors), hint: 'block a git hook'),
        DsMetric(label: 'Warnings', value: fmtCount(report.warnings), hint: 'reported only'),
        DsMetric(label: 'Files checked', value: fmtCount(report.filesChecked), hint: 'in the code index'),
      ];
      if (box.maxWidth < 700) {
        return Wrap(spacing: DsSpace.x3, runSpacing: DsSpace.x3, children: [for (final c in cards) SizedBox(width: (box.maxWidth - DsSpace.x3) / 2, child: c)]);
      }
      return Row(children: [for (var i = 0; i < cards.length; i++) ...[if (i > 0) const SizedBox(width: DsSpace.x3), Expanded(child: cards[i])]]);
    });

    final rules = DsPanel(
      padding: const EdgeInsets.all(DsSpace.x2),
      child: ListView(shrinkWrap: !wide, physics: wide ? null : const NeverScrollableScrollPhysics(), children: [
        for (final r in report.rules) _RuleTile(rule: r, selected: r.id == selected, onTap: () => ref.read(selectedRuleProvider.notifier).select(r.id)),
      ]),
    );

    final violations = DsPanel(
      padding: const EdgeInsets.all(DsSpace.x2),
      child: shown.isEmpty
          ? Padding(
              padding: const EdgeInsets.all(DsSpace.x5),
              child: Center(
                child: Text(
                  selected != null ? 'No violations of $selected.' : (clean ? 'No violations: every rule ran and the code passes.' : 'No violations from the rules that could run.'),
                  style: t.bodyMedium?.copyWith(color: p.muted),
                ),
              ),
            )
          : ListView.builder(
              shrinkWrap: !wide,
              physics: wide ? null : const NeverScrollableScrollPhysics(),
              itemCount: shown.length + (report.truncated ? 1 : 0),
              itemBuilder: (_, i) => i == shown.length
                  ? Padding(padding: const EdgeInsets.all(DsSpace.x3), child: Text('Showing the first ${shown.length}; more exist.', style: t.bodySmall))
                  : _ViolationRow(v: shown[i]),
            ),
    );

    if (!wide) {
      return ListView(children: [tiles, const SizedBox(height: DsSpace.x3), rules, const SizedBox(height: DsSpace.x3), Text(selected == null ? 'VIOLATIONS' : 'VIOLATIONS · $selected', style: t.labelSmall), const SizedBox(height: DsSpace.x2), violations]);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      tiles,
      const SizedBox(height: DsSpace.x3),
      Expanded(
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(flex: 4, child: rules),
          const SizedBox(width: DsSpace.x3),
          Expanded(flex: 6, child: violations),
        ]),
      ),
    ]);
  }
}

class _RuleTile extends StatelessWidget {
  const _RuleTile({required this.rule, required this.selected, required this.onTap});
  final RuleInfo rule;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = DsTheme.of(context).p;
    final t = Theme.of(context).textTheme;
    final broken = rule.error != null;
    return Semantics(
      button: true,
      selected: selected,
      label: 'Rule ${rule.id}',
      child: InkWell(
        borderRadius: DsRadius.mdAll,
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(DsSpace.x3),
          decoration: BoxDecoration(borderRadius: DsRadius.mdAll, color: selected ? p.accent.withValues(alpha: 0.12) : null),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text(rule.id, style: t.titleSmall, overflow: TextOverflow.ellipsis)),
              if (broken)
                const DsBadge(label: 'cannot run', tone: Tone.error, glyph: '!')
              else if (rule.violations == 0)
                const DsBadge(label: 'passing', tone: Tone.ok, glyph: '✓')
              else
                DsBadge(label: '${rule.violations} ${rule.violations == 1 ? 'violation' : 'violations'}', tone: rule.isError ? Tone.error : Tone.warn),
            ]),
            const SizedBox(height: 4),
            Text('${rule.kind} · ${rule.severity} · ${rule.path}', style: TextStyle(fontFamily: DsFont.mono, fontSize: 11, color: p.muted)),
            if (broken) Padding(padding: const EdgeInsets.only(top: 4), child: Text(rule.error!, style: t.bodySmall?.copyWith(color: p.error))),
            if (!broken && rule.message != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text(rule.message!, style: t.bodySmall)),
          ]),
        ),
      ),
    );
  }
}

class _ViolationRow extends StatelessWidget {
  const _ViolationRow({required this.v});
  final Violation v;

  @override
  Widget build(BuildContext context) {
    final p = DsTheme.of(context).p;
    final t = Theme.of(context).textTheme;
    final isError = v.severity == 'error';
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: DsSpace.x3, vertical: DsSpace.x2),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(isError ? Icons.error_outline : Icons.warning_amber_rounded, size: 16, color: isError ? p.error : p.warn),
        const SizedBox(width: DsSpace.x2),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SelectableText(v.line == null ? v.file : '${v.file}:${v.line}', style: TextStyle(fontFamily: DsFont.mono, fontSize: 12, color: p.text)),
            Text(v.detail, style: t.bodySmall),
          ]),
        ),
        const SizedBox(width: DsSpace.x2),
        Text(v.rule, style: TextStyle(fontFamily: DsFont.mono, fontSize: 11, color: p.muted)),
      ]),
    );
  }
}
