import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../app.dart';
import '../core/theme/theme.dart';
import '../core/theme/tokens.dart';
import '../data/live_feed.dart';
import 'brand_mark.dart';
import 'sections.dart';
import 'status_chip.dart';

/// Navigation rail + top bar + the selected screen. Narrow windows get a bottom bar instead.
class AppShell extends ConsumerWidget {
  const AppShell({super.key});

  static const wideBreakpoint = 820.0;
  static const labelBreakpoint = 1100.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = DsTheme.of(context).p;
    final sections = ref.watch(sectionsProvider);
    final selectedId = ref.watch(selectedSectionProvider);
    final selected = sections.firstWhere((s) => s.id == selectedId, orElse: () => sections.first);
    final width = MediaQuery.sizeOf(context).width;
    final wide = width >= wideBreakpoint;
    final labels = width >= labelBreakpoint;

    final body = Column(children: [
      _TopBar(title: selected.label, showBrand: !wide),
      const _OfflineBanner(),
      Expanded(child: KeyedSubtree(key: ValueKey(selected.id), child: selected.builder(context))),
    ]);

    return Scaffold(
      backgroundColor: p.bg,
      body: SafeArea(
        child: wide
            ? Row(children: [
                _Rail(sections: sections, selectedId: selected.id, labels: labels),
                VerticalDivider(width: 1, color: p.border),
                Expanded(child: body),
              ])
            : body,
      ),
      bottomNavigationBar: wide ? null : _BottomBar(sections: sections, selectedId: selected.id),
    );
  }
}

/// Narrow bottom bar: the first few sections, and a More entry for the rest so labels never get cramped.
class _BottomBar extends ConsumerWidget {
  const _BottomBar({required this.sections, required this.selectedId});
  final List<Section> sections;
  final String selectedId;
  static const shown = 4;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tight = sections.length > shown + 1;
    final visible = tight ? sections.take(shown).toList() : sections;
    final rest = tight ? sections.skip(shown).toList() : const <Section>[];
    final index = sections.indexWhere((s) => s.id == selectedId);
    return NavigationBar(
      labelTextStyle: WidgetStatePropertyAll(Theme.of(context).textTheme.labelSmall?.copyWith(fontSize: 10, letterSpacing: 0)),
      selectedIndex: index < visible.length ? index : visible.length,
      onDestinationSelected: (i) {
        if (i < visible.length) {
          ref.read(selectedSectionProvider.notifier).select(visible[i].id);
        } else {
          showModalBottomSheet<void>(
            context: context,
            isScrollControlled: true,
            useSafeArea: true,
            builder: (sheet) => SafeArea(
              child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
                for (final s in rest)
                  ListTile(
                    leading: Icon(s.icon),
                    title: Text(s.label),
                    selected: s.id == selectedId,
                    onTap: () {
                      ref.read(selectedSectionProvider.notifier).select(s.id);
                      Navigator.of(sheet).pop();
                    },
                  ),
              ])),
            ),
          );
        }
      },
      destinations: [
        for (final s in visible) NavigationDestination(icon: Icon(s.icon), label: s.label),
        if (tight) const NavigationDestination(icon: Icon(Icons.more_horiz), label: 'More'),
      ],
    );
  }
}

class _Rail extends ConsumerWidget {
  const _Rail({required this.sections, required this.selectedId, required this.labels});
  final List<Section> sections;
  final String selectedId;
  final bool labels;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = DsTheme.of(context).p;
    final t = Theme.of(context).textTheme;
    return Container(
      width: labels ? 216 : 68,
      color: p.surface,
      padding: const EdgeInsets.symmetric(vertical: DsSpace.x4, horizontal: DsSpace.x3),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.only(left: DsSpace.x2, bottom: DsSpace.x5),
          child: Row(children: [
            BrandMark(color: p.accent),
            if (labels) ...[const SizedBox(width: DsSpace.x3), Text('Transcendence', style: t.titleLarge)],
          ]),
        ),
        // Scrolls when the window is shorter than the list; every item stays built so each remains reachable.
        Expanded(
          child: SingleChildScrollView(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (final s in sections)
                Padding(
                  padding: const EdgeInsets.only(bottom: DsSpace.x1),
                  child: _RailItem(section: s, selected: s.id == selectedId, labels: labels, onTap: () => ref.read(selectedSectionProvider.notifier).select(s.id)),
                ),
            ]),
          ),
        ),
      ]),
    );
  }
}

class _RailItem extends StatelessWidget {
  const _RailItem({required this.section, required this.selected, required this.labels, required this.onTap});
  final Section section;
  final bool selected;
  final bool labels;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = DsTheme.of(context).p;
    final color = selected ? p.accent : p.muted;
    return Semantics(
      button: true,
      selected: selected,
      label: section.label,
      child: Tooltip(
        message: labels ? '' : section.label,
        child: InkWell(
          onTap: onTap,
          borderRadius: DsRadius.mdAll,
          child: AnimatedContainer(
            duration: DsMotion.base,
            curve: DsMotion.ease,
            height: 42,
            padding: const EdgeInsets.symmetric(horizontal: DsSpace.x3),
            decoration: BoxDecoration(
              borderRadius: DsRadius.mdAll,
              color: selected ? p.accent.withValues(alpha: 0.12) : Colors.transparent,
              border: Border.all(color: selected ? p.accent.withValues(alpha: 0.4) : Colors.transparent),
            ),
            child: Row(mainAxisAlignment: labels ? MainAxisAlignment.start : MainAxisAlignment.center, children: [
              Icon(section.icon, size: 20, color: color),
              if (labels) ...[const SizedBox(width: DsSpace.x3), Text(section.label, style: TextStyle(fontFamily: DsFont.ui, fontSize: 13, fontWeight: FontWeight.w600, color: selected ? p.text : p.muted))],
            ]),
          ),
        ),
      ),
    );
  }
}

class _TopBar extends ConsumerWidget {
  const _TopBar({required this.title, required this.showBrand});
  final String title;
  final bool showBrand;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = DsTheme.of(context).p;
    final t = Theme.of(context).textTheme;
    final dark = ref.watch(themeModeProvider) == ThemeMode.dark;
    return Container(
      height: 60,
      padding: const EdgeInsets.symmetric(horizontal: DsSpace.x5),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: p.border))),
      child: Row(children: [
        if (showBrand) ...[BrandMark(color: p.accent, size: 24), const SizedBox(width: DsSpace.x3)],
        Text(title, style: t.headlineMedium),
        const Spacer(),
        const StatusChip(),
        const SizedBox(width: DsSpace.x3),
        IconButton(
          tooltip: dark ? 'Switch to light theme' : 'Switch to dark theme',
          icon: Icon(dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined, color: p.muted),
          onPressed: () => ref.read(themeModeProvider.notifier).set(dark ? ThemeMode.light : ThemeMode.dark),
        ),
      ]),
    );
  }
}

/// Shown only when the core cannot be reached; says what the user is looking at.
class _OfflineBanner extends ConsumerWidget {
  const _OfflineBanner();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final feed = ref.watch(liveFeedProvider);
    if (feed.status == FeedStatus.live || feed.status == FeedStatus.connecting) return const SizedBox.shrink();
    final p = DsTheme.of(context).p;
    final offline = feed.status == FeedStatus.offline;
    final color = offline ? p.error : p.warn;
    final text = offline ? (feed.error ?? 'The Transcendence core is not reachable.') : 'Connection lost. Retrying; nothing is missed — the feed resumes from the last event.';
    return Semantics(
      liveRegion: true,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: DsSpace.x5, vertical: DsSpace.x2),
        color: color.withValues(alpha: 0.10),
        child: Row(children: [
          Icon(offline ? Icons.cloud_off : Icons.sync_problem, size: 16, color: color),
          const SizedBox(width: DsSpace.x2),
          Expanded(child: Text(text, style: TextStyle(fontFamily: DsFont.ui, fontSize: 12.5, color: color))),
          if (offline) TextButton(onPressed: () => ref.read(liveFeedProvider.notifier).reconnect(), child: const Text('Retry')),
        ]),
      ),
    );
  }
}
