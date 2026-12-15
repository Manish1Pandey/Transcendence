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

/// The agents the reader has opened. A new day starts with none open.
final openAgentsProvider = NotifierProvider<OpenAgents, Set<AgentKey>>(OpenAgents.new);

class OpenAgents extends Notifier<Set<AgentKey>> {
  @override
  Set<AgentKey> build() {
    ref.watch(selectedDayProvider);
    return const {};
  }

  void toggle(AgentKey k) => state = state.contains(k) ? ({...state}..remove(k)) : {...state, k};
}

/// The event whose detail is open (from any opened agent). A new day starts with none.
final selectedAgentEventProvider = NotifierProvider<SelectedAgentEvent, EventItem?>(SelectedAgentEvent.new);

class SelectedAgentEvent extends Notifier<EventItem?> {
  @override
  EventItem? build() {
    ref.watch(selectedDayProvider);
    return null;
  }

  void select(EventItem? e) => state = (e == null || state?.id == e.id) ? null : e;
}

/// The latest page (200) of one agent's events that day, latest first.
final agentEventsProvider = FutureProvider.autoDispose.family<Cached<EventPage>, AgentKey>(
  (ref, k) async => (await ref.watch(repositoryProvider.future)).events(DayEventsQuery(k.day, session: k.session, actor: k.actor, newestFirst: true)),
  retry: noRetry,
);
