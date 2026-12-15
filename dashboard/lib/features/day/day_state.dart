import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../core/format.dart';
import '../../data/models.dart';
import '../../data/providers.dart';
import '../../data/repository.dart';

/// The day being viewed, as `yyyy-MM-dd` in local time.
final selectedDayProvider = NotifierProvider<SelectedDay, String>(SelectedDay.new);

/// "Today" is a provider so tests and the midnight rollover have one place to change.
final todayProvider = Provider<String>((ref) => fmtDay(DateTime.now()));

class SelectedDay extends Notifier<String> {
  @override
  String build() => ref.read(todayProvider);

  void select(String day) => state = day;

  /// Move by whole days, never past today.
  void shift(int days) {
    final d = DateTime.parse(state);
    final next = fmtDay(DateTime(d.year, d.month, d.day + days));
    if (next.compareTo(ref.read(todayProvider)) > 0) return;
    state = next;
  }
}

/// First day of the month shown in the heat-map.
final shownMonthProvider = NotifierProvider<ShownMonth, DateTime>(ShownMonth.new);

class ShownMonth extends Notifier<DateTime> {
  @override
  DateTime build() {
    final d = DateTime.parse(ref.read(selectedDayProvider));
    return DateTime(d.year, d.month);
  }

  void move(int months) => state = DateTime(state.year, state.month + months);
  void showDayOf(String day) {
    final d = DateTime.parse(day);
    state = DateTime(d.year, d.month);
  }
}

enum HeatMetric { events, tokens, errors }

final heatMetricProvider = NotifierProvider<HeatMetricNotifier, HeatMetric>(HeatMetricNotifier.new);

class HeatMetricNotifier extends Notifier<HeatMetric> {
  @override
  HeatMetric build() => HeatMetric.events;
  void set(HeatMetric m) => state = m;
}

enum DayTab { timeline, tools, actors }

final dayTabProvider = NotifierProvider<DayTabNotifier, DayTab>(DayTabNotifier.new);

class DayTabNotifier extends Notifier<DayTab> {
  @override
  DayTab build() => DayTab.timeline;
  void set(DayTab t) => state = t;
}

/// Narrowing of the timeline: by role (`user`, `agent`, `subagent`, `system`), by kind, by hour.
class DayFilter {
  const DayFilter({this.actor, this.kind, this.hour});
  final String? actor;
  final String? kind;
  final int? hour;

  bool get isEmpty => actor == null && kind == null && hour == null;

  DayFilter copyWith({Object? actor = _keep, Object? kind = _keep, Object? hour = _keep}) =>
      DayFilter(actor: identical(actor, _keep) ? this.actor : actor as String?, kind: identical(kind, _keep) ? this.kind : kind as String?, hour: identical(hour, _keep) ? this.hour : hour as int?);

  static const _keep = Object();

  @override
  bool operator ==(Object other) => other is DayFilter && other.actor == actor && other.kind == kind && other.hour == hour;
  @override
  int get hashCode => Object.hash(actor, kind, hour);
}

final dayFilterProvider = NotifierProvider<DayFilterNotifier, DayFilter>(DayFilterNotifier.new);

class DayFilterNotifier extends Notifier<DayFilter> {
  @override
  DayFilter build() {
    ref.watch(selectedDayProvider); // a new day starts unfiltered
    return const DayFilter();
  }

  void set(DayFilter f) => state = f;
  void clear() => state = const DayFilter();
}

/// Identifies one filtered view of one day.
class TimelineKey {
  const TimelineKey(this.day, this.filter, {this.newestFirst = false, this.withText = false});
  final String day;
  final DayFilter filter;

  /// The Day screen reads from the end of the day (latest first); other screens keep the order they had.
  final bool newestFirst;

  /// Only events that carry text.
  final bool withText;

  DayEventsQuery get firstPage {
    final h = filter.hour;
    final d = DateTime.parse(day);
    return DayEventsQuery(
      day,
      actor: filter.actor,
      kind: filter.kind,
      fromMs: h == null ? null : DateTime(d.year, d.month, d.day, h).millisecondsSinceEpoch,
      toMs: h == null ? null : DateTime(d.year, d.month, d.day, h + 1).millisecondsSinceEpoch,
      newestFirst: newestFirst,
      withText: withText,
    );
  }

  @override
  bool operator ==(Object other) => other is TimelineKey && other.day == day && other.filter == filter && other.newestFirst == newestFirst && other.withText == withText;
  @override
  int get hashCode => Object.hash(day, filter, newestFirst, withText);
}

class Timeline {
  const Timeline({required this.items, required this.total, required this.next, required this.fromCache, required this.syncedAt, this.loadingMore = false, this.loadError});
  final List<EventItem> items;
  final int total;
  final EventCursor? next;
  final bool fromCache;
  final DateTime syncedAt;
  final bool loadingMore;
  final String? loadError;

  Timeline copyWith({List<EventItem>? items, EventCursor? next, bool? loadingMore, String? loadError, bool clearError = false, bool clearNext = false}) => Timeline(
        items: items ?? this.items,
        total: total,
        next: clearNext ? null : (next ?? this.next),
        fromCache: fromCache,
        syncedAt: syncedAt,
        loadingMore: loadingMore ?? this.loadingMore,
        loadError: clearError ? null : (loadError ?? this.loadError),
      );
}

final timelineProvider = AsyncNotifierProvider.autoDispose.family<TimelineNotifier, Timeline, TimelineKey>(TimelineNotifier.new, retry: noRetry);

class TimelineNotifier extends AsyncNotifier<Timeline> {
  TimelineNotifier(this.key);
  final TimelineKey key;

  @override
  Future<Timeline> build() async {
    final repo = await ref.watch(repositoryProvider.future);
    final c = await repo.events(key.firstPage);
    return Timeline(items: c.value.items, total: c.value.total, next: c.value.next, fromCache: c.fromCache, syncedAt: c.syncedAt);
  }

  /// Append the next page. A failure keeps what is already shown and says why.
  Future<void> loadMore() async {
    final cur = state.value;
    if (cur == null || cur.next == null || cur.loadingMore) return;
    state = AsyncData(cur.copyWith(loadingMore: true, clearError: true));
    try {
      final repo = await ref.read(repositoryProvider.future);
      final c = await repo.events(key.firstPage.page(cur.next!));
      final seen = {for (final e in cur.items) e.id};
      final merged = [...cur.items, ...c.value.items.where((e) => !seen.contains(e.id))];
      state = AsyncData(cur.copyWith(items: merged, next: c.value.next, clearNext: c.value.next == null, loadingMore: false));
    } on Object catch (e) {
      state = AsyncData(cur.copyWith(loadingMore: false, loadError: '$e'));
    }
  }
}

/// Event open in the day detail panel.
final selectedDayEventProvider = NotifierProvider<SelectedDayEvent, int?>(SelectedDayEvent.new);

class SelectedDayEvent extends Notifier<int?> {
  @override
  int? build() {
    ref.watch(selectedDayProvider);
    return null;
  }

  void select(int? id) => state = state == id ? null : id;
}
