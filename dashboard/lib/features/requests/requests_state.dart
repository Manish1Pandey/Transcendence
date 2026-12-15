import 'dart:async';

import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../data/providers.dart';
import '../day/day_state.dart';

/// The request whose detail is open. A new day starts with none open.
final selectedRequestProvider = NotifierProvider<SelectedRequest, int?>(SelectedRequest.new);

class SelectedRequest extends Notifier<int?> {
  @override
  int? build() {
    ref.watch(selectedDayProvider);
    return null;
  }

  void select(int? id) => state = state == id ? null : id;

  /// Open this request even if it is already open (never toggles it closed).
  void open(int id) => state = id;
}

/// Time between steps while a replay plays. A provider so tests do not wait in real time.
final replayStepProvider = Provider<Duration>((ref) => const Duration(milliseconds: 700));

/// Where a replay is. `cursor` null means "the finished request" (every step shown).
class ReplayState {
  const ReplayState({this.cursor, this.playing = false});
  final int? cursor;
  final bool playing;
}

final replayProvider = NotifierProvider.autoDispose.family<ReplayNotifier, ReplayState, int>(ReplayNotifier.new);

class ReplayNotifier extends Notifier<ReplayState> {
  ReplayNotifier(this.requestId);
  final int requestId;
  Timer? _timer;

  int get _steps => ref.read(requestDetailProvider(requestId)).value?.value.items.length ?? 0;

  @override
  ReplayState build() {
    ref.onDispose(() => _timer?.cancel());
    return const ReplayState();
  }

  /// The step shown now (the last one when the replay has not been touched).
  int current() {
    final n = _steps;
    if (n == 0) return -1;
    return (state.cursor ?? n - 1).clamp(0, n - 1);
  }

  void seek(int i) {
    final n = _steps;
    if (n == 0) return;
    _stop();
    state = ReplayState(cursor: i.clamp(0, n - 1));
  }

  void next() => seek(current() + 1);
  void prev() => seek(current() - 1);
  void first() => seek(0);
  void last() => seek(_steps - 1);

  void toggle() {
    if (state.playing) {
      _stop();
      state = ReplayState(cursor: current());
      return;
    }
    final n = _steps;
    if (n < 2) return;
    // Playing from the end starts over.
    state = ReplayState(cursor: current() >= n - 1 ? 0 : current(), playing: true);
    _timer = Timer.periodic(ref.read(replayStepProvider), (_) {
      final at = current();
      if (at >= _steps - 1) {
        _stop();
        state = ReplayState(cursor: at);
      } else {
        state = ReplayState(cursor: at + 1, playing: true);
      }
    });
  }

  void _stop() {
    _timer?.cancel();
    _timer = null;
  }
}
