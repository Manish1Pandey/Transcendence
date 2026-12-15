import 'dart:convert';

import 'api_client.dart';
import 'mirror.dart';
import 'models.dart';

/// A value plus where it came from. `fromCache` data is the last known state, never a live one.
class Cached<T> {
  const Cached(this.value, {required this.fromCache, required this.syncedAt});
  final T value;
  final bool fromCache;

  /// When the data was last fetched from the core.
  final DateTime syncedAt;
}

/// Which slice of a day to read. `actor` is a prefix (`subagent` matches every subagent); the hour range is local time.
class DayEventsQuery {
  const DayEventsQuery(this.day, {this.session, this.kind, this.actor, this.fromMs, this.toMs, this.after, this.newestFirst = false, this.withText = false, this.limit = 200});
  final String day;
  final String? session, kind, actor;
  final int? fromMs, toMs;
  final EventCursor? after;

  /// Latest events first; the cursor then continues further back in the day.
  final bool newestFirst;

  /// Only events that carry text (the reasoning blocks whose text was stored).
  final bool withText;
  final int limit;

  /// The same slice, one page later.
  DayEventsQuery page(EventCursor c) => DayEventsQuery(day, session: session, kind: kind, actor: actor, fromMs: fromMs, toMs: toMs, after: c, newestFirst: newestFirst, withText: withText, limit: limit);

  String get key => 'events:$day:${newestFirst ? 'desc' : 'asc'}${withText ? ':text' : ''}:${session ?? '*'}:${kind ?? '*'}:${actor ?? '*'}:${fromMs ?? ''}-${toMs ?? ''}:${after == null ? '' : '${after!.tsMs}.${after!.id}'}:$limit';

  @override
  bool operator ==(Object other) => other is DayEventsQuery && other.key == key;
  @override
  int get hashCode => key.hashCode;
}

/// Reads from the core; mirrors every answer; falls back to the mirror only when the core is unreachable.
class Repository {
  Repository(this.client, this.mirror, {DateTime Function()? now}) : _now = now ?? DateTime.now;

  final ApiClient client;
  final Mirror mirror;
  final DateTime Function() _now;

  Future<Cached<T>> _cached<T>(String key, Future<Map<String, dynamic>> Function() fetch, T Function(Map<String, dynamic>) parse) async {
    try {
      final raw = await fetch();
      final at = _now();
      await mirror.write(key, jsonEncode(raw), at.millisecondsSinceEpoch);
      return Cached(parse(raw), fromCache: false, syncedAt: at);
    } on ApiUnreachable {
      final e = await mirror.read(key);
      if (e == null) rethrow; // nothing cached: say the core is down, do not invent data
      return Cached(parse(jsonDecode(e.json) as Map<String, dynamic>), fromCache: true, syncedAt: DateTime.fromMillisecondsSinceEpoch(e.atMs));
    }
  }

  Future<Cached<Calendar>> calendar() => _cached('calendar', client.calendar, Calendar.fromJson);
  Future<Cached<DaySummary>> day(String d) => _cached('day:$d', () => client.day(d), DaySummary.fromJson);
  Future<Cached<EventPage>> events(DayEventsQuery q) => _cached(
      q.key,
      () => client.dayEvents(q.day, session: q.session, kind: q.kind, actor: q.actor, fromMs: q.fromMs, toMs: q.toMs, afterTs: q.after?.tsMs, afterId: q.after?.id, newestFirst: q.newestFirst, withText: q.withText, limit: q.limit),
      EventPage.fromJson);
  Future<Cached<NetPage>> network(String d, {String? kind, String? q, bool failed = false, int limit = 300}) =>
      _cached('network:$d:${kind ?? '*'}:${q ?? ''}:${failed ? 'f' : 'a'}:$limit', () => client.dayNetwork(d, kind: kind, q: q, failed: failed, limit: limit), NetPage.fromJson);
  Future<Cached<NetDetail>> networkCall(int id) => _cached('network:$id', () => client.networkCall(id), NetDetail.fromJson);
  Future<Cached<EventFull>> event(int id) => _cached('event:$id', () => client.event(id), EventFull.fromJson);
  Future<Cached<List<HourBucket>>> hours(String d) => _cached('hours:$d', () => client.dayHours(d), parseHours);
  Future<Cached<DaySecurity>> daySecurity(String d) => _cached('security:$d', () => client.daySecurity(d), DaySecurity.fromJson);
  Future<Cached<CodeTags>> codeSecurity() => _cached('security:code', client.codeSecurity, CodeTags.fromJson);
  Future<Cached<RadarMap>> radar(String d) => _cached('radar:$d', () => client.dayRadar(d), RadarMap.fromJson);
  Future<Cached<HistoryReport>> history() => _cached('history', client.history, HistoryReport.fromJson);
  Future<Cached<List<SessionBrief>>> sessions() => _cached('sessions', client.sessions, parseSessions);
  Future<Cached<Comparison>> compare(String a, String b) => _cached('compare:$a:$b', () => client.compare(a, b), Comparison.fromJson);
  Future<Cached<ToolsOverview>> tools(String to, int days) => _cached('tools:$to:$days', () => client.tools(to, days: days), ToolsOverview.fromJson);
  Future<Cached<ToolCalls>> toolCalls(String name, String to, int days) => _cached('toolcalls:$name:$to:$days', () => client.toolCalls(name, to, days: days), ToolCalls.fromJson);
  Future<Cached<CodeDay>> dayCode(String d) => _cached('code:$d', () => client.dayCode(d), CodeDay.fromJson);
  Future<Cached<BackgroundWork>> background(String to, int days) => _cached('background:$to:$days', () => client.background(to, days: days), BackgroundWork.fromJson);
  Future<Cached<PluginsList>> plugins() => _cached('plugins', client.plugins, PluginsList.fromJson);
  Future<Cached<PluginTable>> pluginPanel(String name, String id) => _cached('plugin:$name:$id', () => client.pluginPanel(name, id), PluginTable.fromJson);
  Future<Cached<DocPayload>> doc(String kind, String? day) => _cached('doc:$kind:${day ?? ''}', () => client.doc(kind, day: day), DocPayload.fromJson);

  /// Writes the document into the project on the core's machine; returns where. Needs the core: never answered from the offline copy.
  Future<String> saveDoc(String kind, String format, String? day) async => '${(await client.saveDoc(kind, format, day: day))['path']}';
  Future<Cached<BudgetsReport>> budgets(String to, int days) => _cached('budgets:$to:$days', () => client.budgets(to, days: days), BudgetsReport.fromJson);
  Future<Cached<WasteReport>> waste(String to, int days) => _cached('waste:$to:$days', () => client.waste(to, days: days), WasteReport.fromJson);
  Future<Cached<AgentsReport>> agents(String to, int days) => _cached('agents:$to:$days', () => client.agents(to, days: days), AgentsReport.fromJson);
  Future<Cached<EnvironmentReport>> environment(String to, int days) => _cached('environment:$to:$days', () => client.environment(to, days: days), EnvironmentReport.fromJson);
  Future<Cached<CostReport>> cost(String to, int days) => _cached('cost:$to:$days', () => client.cost(to, days: days), CostReport.fromJson);
  Future<Cached<CoreHealth>> core() => _cached('core', client.core, CoreHealth.fromJson);
  Future<Cached<HooksConfig>> hooksConfig() => _cached('hooks:config', client.hooksConfig, HooksConfig.fromJson);
  Future<Cached<HookFirings>> hookFirings(String to, int days) => _cached('hooks:firings:$to:$days', () => client.hookFirings(to, days: days), HookFirings.fromJson);
  Future<Cached<RulesReport>> rules() => _cached('rules', client.rules, RulesReport.fromJson);
  Future<Cached<Ledger>> ledger(String to, int days) => _cached('ledger:$to:$days', () => client.ledger(to, days: days), Ledger.fromJson);
  Future<Cached<List<RequestSummary>>> requests(String d) => _cached('requests:$d', () => client.dayRequests(d), parseRequests);
  Future<Cached<RequestDetail>> request(int id) => _cached('request:$id', () => client.request(id), RequestDetail.fromJson);
  Future<Cached<List<SessionNode>>> tree(String d) => _cached('tree:$d', () => client.dayTree(d), parseTree);
  Future<Cached<List<ActorStat>>> actors(String d) => _cached('actors:$d', () => client.dayActors(d), parseActors);
  Future<Cached<CodeStats>> codeStats() => _cached('code:stats', client.codeStats, CodeStats.fromJson);

  /// Live state is never served from the mirror: a stale "running" list would be a lie.
  Future<List<RunningCall>> running() async => parseRunning(await client.running());
}
