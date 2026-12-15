import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../data/providers.dart';
import '../day/day_state.dart';

/// The call whose detail is open. A new day starts with none open.
final selectedNetCallProvider = NotifierProvider<SelectedNetCall, int?>(SelectedNetCall.new);

class SelectedNetCall extends Notifier<int?> {
  @override
  int? build() {
    ref.watch(selectedDayProvider);
    return null;
  }

  void select(int? id) => state = state == id ? null : id;
}

/// What the Network screen is filtered to. `kind` null means every kind.
class NetFilter {
  const NetFilter({this.kind, this.q = '', this.failed = false, this.limit = 300});
  final String? kind;
  final String q;
  final bool failed;
  final int limit;

  NetFilter copy({Object? kind = _keep, String? q, bool? failed, int? limit}) => NetFilter(kind: identical(kind, _keep) ? this.kind : kind as String?, q: q ?? this.q, failed: failed ?? this.failed, limit: limit ?? this.limit);
  static const _keep = Object();
}

final netFilterProvider = NotifierProvider<NetFilterNotifier, NetFilter>(NetFilterNotifier.new);

class NetFilterNotifier extends Notifier<NetFilter> {
  @override
  NetFilter build() {
    ref.watch(selectedDayProvider);
    return const NetFilter();
  }

  void kind(String? k) => state = state.copy(kind: k, limit: 300);
  void search(String q) => state = state.copy(q: q.trim(), limit: 300);
  void failed(bool v) => state = state.copy(failed: v, limit: 300);
  void more() => state = state.copy(limit: state.limit + 300);
}

/// The call list for the selected day and filter.
final netKeyProvider = Provider<NetKey>((ref) {
  final f = ref.watch(netFilterProvider);
  return (day: ref.watch(selectedDayProvider), kind: f.kind, q: f.q, failed: f.failed, limit: f.limit);
});
