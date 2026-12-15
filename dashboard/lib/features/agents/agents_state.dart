import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../data/models.dart';
import '../../data/providers.dart';
import '../../data/repository.dart';
import '../day/day_state.dart';

/// One agent of one session on one day.
class AgentKey {
  const AgentKey(this.day, this.session, this.actor);
  final String day, session, actor;

  @override
  bool operator ==(Object other) => other is AgentKey && other.day == day && other.session == session && other.actor == actor;
  @override
  int get hashCode => Object.hash(day, session, actor);
}

/// The agent whose events are open. A new day starts with none open.
final selectedAgentProvider = NotifierProvider<SelectedAgent, AgentKey?>(SelectedAgent.new);

class SelectedAgent extends Notifier<AgentKey?> {
  @override
  AgentKey? build() {
    ref.watch(selectedDayProvider);
    return null;
  }

  void select(AgentKey? k) => state = state == k ? null : k;
}

/// The event inside that agent's list whose detail is open.
final selectedAgentEventProvider = NotifierProvider<SelectedAgentEvent, int?>(SelectedAgentEvent.new);

class SelectedAgentEvent extends Notifier<int?> {
  @override
  int? build() {
    ref.watch(selectedAgentProvider);
    return null;
  }

  void select(int? id) => state = state == id ? null : id;
}

/// The first page (200) of one agent's events that day.
final agentEventsProvider = FutureProvider.autoDispose.family<Cached<EventPage>, AgentKey>(
  (ref, k) async => (await ref.watch(repositoryProvider.future)).events(DayEventsQuery(k.day, session: k.session, actor: k.actor)),
  retry: noRetry,
);
