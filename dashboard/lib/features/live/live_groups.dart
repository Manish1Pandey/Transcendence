import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../data/models.dart';

/// One prompt and everything the agent did because of it.
///
/// Same rule as the core's Requests view: a prompt owns every later event of its session until that
/// session's next prompt (so subagent work and replies belong to it too).
class LiveGroup {
  const LiveGroup({required this.key, required this.prompt, required this.session, required this.events});

  /// Stable across rebuilds: the prompt's event id, or `earlier:<session>` when the prompt was not seen.
  final String key;

  /// The prompt event; null when the feed started after the prompt was sent (see [LiveGroup.promptSeen]).
  final EventItem? prompt;
  final String session;

  /// The prompt's responses in the order they happened (oldest first), without the prompt itself.
  /// Screens show them latest first.
  final List<EventItem> events;

  bool get promptSeen => prompt != null;
  int get actions => events.where((e) => e.kind == 'tool_call').length;
  int get errors => events.where((e) => e.ok == false).length;
  bool get running => events.any((e) => !e.done && !e.abandoned);
  int get startMs => prompt?.tsMs ?? (events.isEmpty ? 0 : events.first.tsMs);
  int get lastMs => events.isEmpty ? startMs : events.last.tsMs;
}

/// Groups events (oldest first) by prompt. Groups come back newest first, or oldest first with `newestFirst: false`;
/// events inside each group are always chronological.
List<LiveGroup> groupByPrompt(List<EventItem> feed, {bool newestFirst = true}) {
  final order = <String>[];
  final prompts = <String, EventItem?>{};
  final sessions = <String, String>{};
  final members = <String, List<EventItem>>{};
  final current = <String, String>{}; // session -> key of its open group

  for (final e in feed) {
    if (e.kind == 'prompt') {
      final key = 'p${e.id}';
      order.add(key);
      prompts[key] = e;
      sessions[key] = e.session;
      members[key] = [];
      current[e.session] = key;
      continue;
    }
    var key = current[e.session];
    if (key == null) {
      key = 'earlier:${e.session}';
      order.add(key);
      prompts[key] = null;
      sessions[key] = e.session;
      members[key] = [];
      current[e.session] = key;
    }
    members[key]!.add(e);
  }

  final groups = [for (final k in order) LiveGroup(key: k, prompt: prompts[k], session: sessions[k]!, events: members[k]!)];
  groups.sort((a, b) {
    final c = a.startMs.compareTo(b.startMs);
    return c != 0 ? c : a.key.compareTo(b.key);
  });
  return newestFirst ? groups.reversed.toList() : groups;
}

/// Groups the reader has opened or closed by hand. Everything else follows the default:
/// only the newest group is open, so the page is never a wall of rows.
final liveGroupOverridesProvider = NotifierProvider<GroupOverrides, Map<String, bool>>(GroupOverrides.new);

/// The same, for the day timeline (where every group starts closed).
final dayGroupOverridesProvider = NotifierProvider<GroupOverrides, Map<String, bool>>(GroupOverrides.new);

class GroupOverrides extends Notifier<Map<String, bool>> {
  @override
  Map<String, bool> build() => const {};

  void toggle(String key, {required bool currentlyOpen}) => state = {...state, key: !currentlyOpen};
}
