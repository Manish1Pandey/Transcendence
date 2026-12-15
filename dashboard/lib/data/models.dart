/// Typed views of the Transcendence API. Every numeric field is parsed null-safely: SQL sums over
/// empty sets arrive as JSON null and must read as 0, never crash the dashboard.
library;

int _i(Object? v) => v is num ? v.toInt() : (v is String ? int.tryParse(v) ?? 0 : 0);
int? _iOrNull(Object? v) => v is num ? v.toInt() : null;
bool? _flag(Object? v) => v is bool ? v : (v is num ? v != 0 : null);
String _s(Object? v) => v is String ? v : (v == null ? '' : '$v');
List<Map<String, dynamic>> _list(Object? v) => v is List ? v.whereType<Map<String, dynamic>>().toList() : const [];

class CalendarDay {
  const CalendarDay({required this.day, required this.events, required this.tokens, required this.errors});
  factory CalendarDay.fromJson(Map<String, dynamic> j) =>
      CalendarDay(day: _s(j['day']), events: _i(j['events']), tokens: _i(j['tokens']), errors: _i(j['errors']));

  final String day; // local date, yyyy-MM-dd
  final int events;
  final int tokens;
  final int errors;
}

class Calendar {
  const Calendar({required this.days, required this.removedDays});
  factory Calendar.fromJson(Map<String, dynamic> j) => Calendar(
        days: _list(j['items']).map(CalendarDay.fromJson).toList(),
        removedDays: (j['removed_days'] is List ? (j['removed_days'] as List).map(_s).toList() : <String>[]),
      );

  final List<CalendarDay> days;

  /// Days deleted by retention: shown as "removed", never as an empty/quiet day.
  final List<String> removedDays;
}

class DayTotals {
  const DayTotals({
    required this.events,
    required this.sessions,
    required this.tokensIn,
    required this.tokensOut,
    required this.tokensCache,
    required this.prompts,
    required this.toolCalls,
    required this.errors,
    required this.abandoned,
    required this.thinkingBlocks,
    required this.thinkingWithText,
    required this.firstMs,
    required this.lastMs,
  });
  factory DayTotals.fromJson(Map<String, dynamic>? j) {
    final m = j ?? const <String, dynamic>{};
    return DayTotals(
      events: _i(m['events']),
      sessions: _i(m['sessions']),
      tokensIn: _i(m['tokens_in']),
      tokensOut: _i(m['tokens_out']),
      tokensCache: _i(m['tokens_cache']),
      prompts: _i(m['prompts']),
      toolCalls: _i(m['tool_calls']),
      errors: _i(m['errors']),
      abandoned: _i(m['abandoned']),
      thinkingBlocks: _i(m['thinking_blocks']),
      thinkingWithText: _i(m['thinking_with_text']),
      firstMs: _iOrNull(m['first_ms']),
      lastMs: _iOrNull(m['last_ms']),
    );
  }

  final int events, sessions, tokensIn, tokensOut, tokensCache, prompts, toolCalls, errors, abandoned, thinkingBlocks, thinkingWithText;
  final int? firstMs, lastMs;

  bool get isEmpty => events == 0;

  /// Reasoning blocks whose text was not stored by the agent (only a signature survives).
  int get thinkingNotStored => thinkingBlocks - thinkingWithText;
}

class ToolStat {
  const ToolStat({required this.name, required this.calls, required this.errors, required this.avgMs});
  factory ToolStat.fromJson(Map<String, dynamic> j) => ToolStat(name: _s(j['name']), calls: _i(j['calls']), errors: _i(j['errors']), avgMs: _i(j['avg_ms']));
  final String name;
  final int calls, errors, avgMs;
}

class RoleStat {
  const RoleStat({required this.role, required this.events, required this.agents, required this.tokensIn, required this.tokensOut});
  factory RoleStat.fromJson(Map<String, dynamic> j) =>
      RoleStat(role: _s(j['actor']), events: _i(j['events']), agents: _i(j['agents']), tokensIn: _i(j['tokens_in']), tokensOut: _i(j['tokens_out']));
  final String role; // user | agent | subagent | system
  final int events, agents, tokensIn, tokensOut;
}

class DaySummary {
  const DaySummary({required this.day, required this.totals, required this.tools, required this.roles});
  factory DaySummary.fromJson(Map<String, dynamic> j) => DaySummary(
        day: _s(j['day']),
        totals: DayTotals.fromJson(j['totals'] as Map<String, dynamic>?),
        tools: _list(j['tools']).map(ToolStat.fromJson).toList(),
        roles: _list(j['actors']).map(RoleStat.fromJson).toList(),
      );
  final String day;
  final DayTotals totals;
  final List<ToolStat> tools;
  final List<RoleStat> roles;
}

/// Outcome of a tool call. `unknown` = the tool never reported back (blocked, denied or interrupted).
enum CallOutcome { ok, failed, unknown }

class EventItem {
  const EventItem({
    required this.id,
    required this.uid,
    required this.tsMs,
    required this.session,
    required this.actor,
    required this.kind,
    required this.name,
    required this.project,
    required this.input,
    required this.output,
    required this.ok,
    required this.ms,
    required this.tokensIn,
    required this.tokensOut,
    required this.tokensCache,
    required this.model,
    required this.source,
    required this.done,
    required this.abandoned,
    this.inputLen,
    this.outputLen,
  });

  factory EventItem.fromJson(Map<String, dynamic> j) => EventItem(
        id: _i(j['id']),
        uid: _s(j['uid']),
        tsMs: _i(j['ts_ms']),
        session: _s(j['session']),
        actor: _s(j['actor']),
        kind: _s(j['kind']),
        name: _s(j['name']),
        project: _s(j['project']),
        input: _s(j['input']),
        output: _s(j['output']),
        ok: _flag(j['ok']),
        ms: _iOrNull(j['ms']),
        tokensIn: _i(j['tin']),
        tokensOut: _i(j['tout']),
        tokensCache: _i(j['tcache']),
        model: _s(j['model']),
        source: _s(j['source']),
        done: _flag(j['done']) ?? true,
        abandoned: _flag(j['abandoned']) ?? false,
        inputLen: _iOrNull(j['input_len']),
        outputLen: _iOrNull(j['output_len']),
      );

  final int id;
  final String uid;
  final int tsMs;
  final String session, actor, kind, name, project, input, output, model, source;
  final bool? ok;
  final int? ms;
  final int tokensIn, tokensOut, tokensCache;
  final bool done, abandoned;

  /// Full length of input/output in characters, when the core said so (lists carry only the first 300).
  final int? inputLen, outputLen;
  int get inputChars => inputLen ?? input.length;
  int get outputChars => outputLen ?? output.length;

  /// True when the text shown is only the start of what was recorded.
  bool get truncated => inputChars > input.length || outputChars > output.length;

  bool get isSubagent => actor.startsWith('subagent');
  String? get agentId => isSubagent && actor.contains(':') ? actor.substring(actor.indexOf(':') + 1) : null;

  CallOutcome get outcome => abandoned || ok == null ? CallOutcome.unknown : (ok! ? CallOutcome.ok : CallOutcome.failed);
}

/// One event with its complete text and the extra facts the core keeps about it.
class EventFull {
  const EventFull({required this.item, required this.meta});
  factory EventFull.fromJson(Map<String, dynamic> j) => EventFull(item: EventItem.fromJson(j), meta: j['meta'] is Map ? Map<String, dynamic>.from(j['meta'] as Map) : const {});
  final EventItem item;
  final Map<String, dynamic> meta;

  /// How long the model reasoned, when the agent reported it.
  int? get thinkingMs => _iOrNull(meta['duration_ms']);
}

class RunningCall {
  const RunningCall({required this.session, required this.actor, required this.name, required this.project, required this.input, required this.elapsedMs, required this.stale});
  factory RunningCall.fromJson(Map<String, dynamic> j) => RunningCall(
        session: _s(j['session']),
        actor: _s(j['actor']),
        name: _s(j['name']),
        project: _s(j['project']),
        input: _s(j['input']),
        elapsedMs: _i(j['elapsed_ms']),
        stale: j['state'] == 'stale',
      );
  final String session, actor, name, project, input;
  final int elapsedMs;
  final bool stale;
}

class ActorStat {
  const ActorStat({
    required this.actor,
    required this.session,
    required this.events,
    required this.toolCalls,
    required this.errors,
    required this.abandoned,
    required this.tokensIn,
    required this.tokensOut,
    required this.firstMs,
    required this.lastMs,
  });
  factory ActorStat.fromJson(Map<String, dynamic> j) => ActorStat(
        actor: _s(j['actor']),
        session: _s(j['session']),
        events: _i(j['events']),
        toolCalls: _i(j['tool_calls']),
        errors: _i(j['errors']),
        abandoned: _i(j['abandoned']),
        tokensIn: _i(j['tokens_in']),
        tokensOut: _i(j['tokens_out']),
        firstMs: _iOrNull(j['first_ms']),
        lastMs: _iOrNull(j['last_ms']),
      );
  final String actor, session;
  final int events, toolCalls, errors, abandoned, tokensIn, tokensOut;
  final int? firstMs, lastMs;
}

/// How sure the tree is about which call started a subagent. Never drawn as certain when it is a guess.
enum SpawnLink { inferred, ambiguous }

class SpawnCall {
  const SpawnCall({required this.id, required this.name, required this.tsMs, required this.link});
  final int id;
  final String name;
  final int tsMs;
  final SpawnLink link;
}

/// One agent in a session: the main agent, or a subagent it started.
class AgentNode {
  const AgentNode({
    required this.actor,
    required this.isMain,
    required this.agentId,
    required this.agentType,
    required this.status,
    required this.events,
    required this.toolCalls,
    required this.errors,
    required this.abandoned,
    required this.tokensIn,
    required this.tokensOut,
    required this.firstMs,
    required this.lastMs,
    this.spawnedBy,
  });
  factory AgentNode.fromJson(Map<String, dynamic> j) {
    final sp = j['spawned_by'];
    return AgentNode(
      actor: _s(j['actor']),
      isMain: j['role'] != 'subagent',
      agentId: _s(j['agent_id']),
      agentType: _s(j['agent_type']),
      status: _s(j['status']),
      events: _i(j['events']),
      toolCalls: _i(j['tool_calls']),
      errors: _i(j['errors']),
      abandoned: _i(j['abandoned']),
      tokensIn: _i(j['tokens_in']),
      tokensOut: _i(j['tokens_out']),
      firstMs: _i(j['first_ms']),
      lastMs: _i(j['last_ms']),
      spawnedBy: sp is Map<String, dynamic> ? SpawnCall(id: _i(sp['id']), name: _s(sp['name']), tsMs: _i(sp['ts_ms']), link: sp['link'] == 'ambiguous' ? SpawnLink.ambiguous : SpawnLink.inferred) : null,
    );
  }
  final String actor, agentId, agentType, status;
  final bool isMain;
  final int events, toolCalls, errors, abandoned, tokensIn, tokensOut, firstMs, lastMs;
  final SpawnCall? spawnedBy;
}

class SessionNode {
  const SessionNode({required this.session, required this.project, required this.firstMs, required this.lastMs, required this.prompts, required this.events, required this.tokensIn, required this.tokensOut, required this.agents});
  factory SessionNode.fromJson(Map<String, dynamic> j) => SessionNode(
        session: _s(j['session']),
        project: _s(j['project']),
        firstMs: _i(j['first_ms']),
        lastMs: _i(j['last_ms']),
        prompts: _i(j['prompts']),
        events: _i(j['events']),
        tokensIn: _i(j['tokens_in']),
        tokensOut: _i(j['tokens_out']),
        agents: _list(j['agents']).map(AgentNode.fromJson).toList(),
      );
  final String session, project;
  final int firstMs, lastMs, prompts, events, tokensIn, tokensOut;
  final List<AgentNode> agents;
}

List<SessionNode> parseTree(Map<String, dynamic> j) => _list(j['sessions']).map(SessionNode.fromJson).toList();

/// One request: a prompt and everything it set off (reasoning, tools, subagents, reply) up to the next prompt.
class RequestSummary {
  const RequestSummary({
    required this.id,
    required this.tsMs,
    required this.endMs,
    required this.session,
    required this.project,
    required this.prompt,
    required this.promptLen,
    required this.events,
    required this.toolCalls,
    required this.errors,
    required this.abandoned,
    required this.thinking,
    required this.subagents,
    required this.replies,
    required this.tokensIn,
    required this.tokensOut,
    required this.tokensCache,
    required this.running,
    required this.reply,
    required this.replyLen,
    required this.model,
  });
  factory RequestSummary.fromJson(Map<String, dynamic> j) => RequestSummary(
        id: _i(j['id']),
        tsMs: _i(j['ts_ms']),
        endMs: _i(j['end_ms']),
        session: _s(j['session']),
        project: _s(j['project']),
        prompt: _s(j['prompt']),
        promptLen: _i(j['prompt_len']),
        events: _i(j['events']),
        toolCalls: _i(j['tool_calls']),
        errors: _i(j['errors']),
        abandoned: _i(j['abandoned']),
        thinking: _i(j['thinking']),
        subagents: _i(j['subagents']),
        replies: _i(j['replies']),
        tokensIn: _i(j['tokens_in']),
        tokensOut: _i(j['tokens_out']),
        tokensCache: _i(j['tokens_cache']),
        running: _i(j['running']),
        reply: j['reply'] is String ? j['reply'] as String : null,
        replyLen: _i(j['reply_len']),
        model: _s(j['model']),
      );
  final int id, tsMs, endMs, promptLen, events, toolCalls, errors, abandoned, thinking, subagents, replies, tokensIn, tokensOut, tokensCache, running, replyLen;
  final String session, project, prompt, model;
  final String? reply;

  int get durationMs => (endMs - tsMs).clamp(0, 1 << 62);
  bool get isRunning => running > 0;
}

/// A request with every event it set off, oldest first.
class RequestDetail {
  const RequestDetail({required this.summary, required this.items, required this.truncated});
  factory RequestDetail.fromJson(Map<String, dynamic> j) => RequestDetail(
        summary: RequestSummary.fromJson(j['request'] is Map<String, dynamic> ? j['request'] as Map<String, dynamic> : const {}),
        items: parseEvents(j),
        truncated: j['truncated'] == true,
      );
  final RequestSummary summary;
  final List<EventItem> items;

  /// True when the request had more events than the core sends (it caps at 5000).
  final bool truncated;
}

List<RequestSummary> parseRequests(Map<String, dynamic> j) => _list(j['items']).map(RequestSummary.fromJson).toList();

/// Tokens as the log recorded them. `cache` is cached-input tokens the agent reported; no prices are
/// stored anywhere, so the ledger never shows a cost.
class TokenSums {
  const TokenSums({required this.tokensIn, required this.tokensOut, required this.tokensCache});
  factory TokenSums.fromJson(Map<String, dynamic> j) => TokenSums(tokensIn: _i(j['tokens_in']), tokensOut: _i(j['tokens_out']), tokensCache: _i(j['tokens_cache']));
  final int tokensIn, tokensOut, tokensCache;

  int get total => tokensIn + tokensOut;

  /// Share of all input that was served from cache, or null when no input was recorded.
  double? get cacheShare => (tokensIn + tokensCache) == 0 ? null : tokensCache / (tokensIn + tokensCache);
}

class LedgerRow {
  const LedgerRow({required this.key, required this.label, required this.sums, this.detail});
  final String key, label;
  final String? detail;
  final TokenSums sums;
}

class Ledger {
  const Ledger({
    required this.from,
    required this.to,
    required this.days,
    required this.totals,
    required this.events,
    required this.withTokens,
    required this.sessions,
    required this.byDay,
    required this.byModel,
    required this.byRole,
    required this.bySession,
  });
  factory Ledger.fromJson(Map<String, dynamic> j) {
    final t = j['totals'] is Map<String, dynamic> ? j['totals'] as Map<String, dynamic> : const <String, dynamic>{};
    List<LedgerRow> rows(String k, String keyField, String Function(Map<String, dynamic>) label, [String? Function(Map<String, dynamic>)? detail]) =>
        _list(j[k]).map((r) => LedgerRow(key: _s(r[keyField]), label: label(r), detail: detail?.call(r), sums: TokenSums.fromJson(r))).toList();
    return Ledger(
      from: _s(j['from']),
      to: _s(j['to']),
      days: _i(j['days']),
      totals: TokenSums.fromJson(t),
      events: _i(t['events']),
      withTokens: _i(t['with_tokens']),
      sessions: _i(t['sessions']),
      byDay: rows('by_day', 'day', (r) => _s(r['day'])),
      byModel: rows('by_model', 'model', (r) => _s(r['model']), (r) => '${_i(r['events'])} events'),
      byRole: rows('by_role', 'role', (r) => _s(r['role']), (r) => _i(r['agents']) > 1 ? '${_i(r['agents'])} agents' : null),
      bySession: rows('by_session', 'session', (r) => _s(r['project']).isEmpty ? _s(r['session']) : _s(r['project']), (r) => _s(r['day'])),
    );
  }

  final String from, to;
  final int days, events, withTokens, sessions;
  final TokenSums totals;
  final List<LedgerRow> byDay, byModel, byRole, bySession;
}

class RuleInfo {
  const RuleInfo({required this.id, required this.kind, required this.severity, required this.path, required this.violations, this.message, this.error});
  factory RuleInfo.fromJson(Map<String, dynamic> j) => RuleInfo(
        id: _s(j['id']),
        kind: _s(j['kind']),
        severity: _s(j['severity']),
        path: _s(j['path']),
        violations: _i(j['violations']),
        message: j['message'] is String ? j['message'] as String : null,
        error: j['error'] is String ? j['error'] as String : null,
      );
  final String id, kind, severity, path;
  final int violations;
  final String? message;

  /// Why the rule could not run; a rule with an error was NOT checked, so it never counts as passing.
  final String? error;

  bool get isError => severity == 'error';
}

class Violation {
  const Violation({required this.rule, required this.severity, required this.file, required this.line, required this.detail});
  factory Violation.fromJson(Map<String, dynamic> j) =>
      Violation(rule: _s(j['rule']), severity: _s(j['severity']), file: _s(j['file']), line: _iOrNull(j['line']), detail: _s(j['detail']));
  final String rule, severity, file, detail;
  final int? line;
}

/// Result of checking the code against the project's policy file.
class RulesReport {
  const RulesReport({
    required this.configured,
    required this.path,
    required this.error,
    required this.filesChecked,
    required this.errors,
    required this.warnings,
    required this.brokenRules,
    required this.rules,
    required this.violations,
    required this.truncated,
  });
  factory RulesReport.fromJson(Map<String, dynamic> j) => RulesReport(
        configured: j['configured'] == true,
        path: _s(j['path']),
        error: j['error'] is String ? j['error'] as String : null,
        filesChecked: _i(j['files_checked']),
        errors: _i(j['errors']),
        warnings: _i(j['warnings']),
        brokenRules: _i(j['broken_rules']),
        rules: _list(j['rules']).map(RuleInfo.fromJson).toList(),
        violations: _list(j['violations']).map(Violation.fromJson).toList(),
        truncated: j['truncated'] == true,
      );
  final bool configured, truncated;
  final String path;

  /// The policy file exists but cannot be read as a policy.
  final String? error;
  final int filesChecked, errors, warnings, brokenRules;
  final List<RuleInfo> rules;
  final List<Violation> violations;
}

/// One recorded tool call flagged by a security view. `text` is what it was given (a path or command), shortened.
class SecurityHit {
  const SecurityHit({required this.id, required this.tsMs, required this.actor, required this.tool, required this.label, required this.text});
  final int id, tsMs;
  final String actor, tool, label, text;
}

class CountedHits {
  const CountedHits({required this.count, required this.items});
  final int count;
  final List<SecurityHit> items;
  bool get truncated => count > items.length;
}

class RedactionStat {
  const RedactionStat({required this.name, required this.count});
  final String name;
  final int count;
}

/// What the event log recorded about security on one day. Only recorded facts; see `limits` for what is not checked.
class DaySecurity {
  const DaySecurity({
    required this.day,
    required this.events,
    required this.toolCalls,
    required this.redactionEvents,
    required this.redactionTotal,
    required this.redactions,
    required this.sensitive,
    required this.outside,
    required this.neverReported,
    required this.failedCalls,
    required this.limits,
  });
  factory DaySecurity.fromJson(Map<String, dynamic> j) {
    Map<String, dynamic> m(Object? v) => v is Map<String, dynamic> ? v : const {};
    CountedHits hits(String k, String label, String Function(Map<String, dynamic>) text) {
      final g = m(j[k]);
      return CountedHits(
        count: _i(g['count']),
        items: _list(g['items']).map((r) => SecurityHit(id: _i(r['id']), tsMs: _i(r['ts_ms']), actor: _s(r['actor']), tool: _s(r['tool']), label: label.isEmpty ? '' : _s(r[label]), text: text(r))).toList(),
      );
    }

    final red = m(j['redactions']);
    return DaySecurity(
      day: _s(j['day']),
      events: _i(j['events']),
      toolCalls: _i(j['tool_calls']),
      redactionEvents: _i(red['events']),
      redactionTotal: _i(red['total']),
      redactions: _list(red['by_pattern']).map((r) => RedactionStat(name: _s(r['name']), count: _i(r['count']))).toList(),
      sensitive: hits('sensitive_paths', 'pattern', (r) => _s(r['input'])),
      outside: hits('outside_project', '', (r) => _s(r['path'])),
      neverReported: hits('never_reported', '', (r) => _s(r['input'])),
      failedCalls: _i(j['failed_calls']),
      limits: j['limits'] is List ? (j['limits'] as List).map(_s).toList() : const [],
    );
  }
  final String day;
  final int events, toolCalls, redactionEvents, redactionTotal, failedCalls;
  final List<RedactionStat> redactions;
  final CountedHits sensitive, outside, neverReported;
  final List<String> limits;
}

class CodeTagExample {
  const CodeTagExample({required this.file, required this.line, required this.name, required this.kind});
  final String file, name, kind;
  final int line;
}

class CodeTag {
  const CodeTag({required this.tag, required this.words, required this.symbols, required this.files, required this.examples});
  final String tag;
  final List<String> words;
  final int symbols, files;
  final List<CodeTagExample> examples;
}

/// Name-based sensitive-data tags over the code index. Always inferred, never proof of data flow.
class CodeTags {
  const CodeTags({required this.filesIndexed, required this.tags});
  factory CodeTags.fromJson(Map<String, dynamic> j) => CodeTags(
        filesIndexed: _i(j['files_indexed']),
        tags: _list(j['tags'])
            .map((t) => CodeTag(
                  tag: _s(t['tag']),
                  words: t['words'] is List ? (t['words'] as List).map(_s).toList() : const [],
                  symbols: _i(t['symbols']),
                  files: _i(t['files']),
                  examples: _list(t['examples']).map((e) => CodeTagExample(file: _s(e['file']), line: _i(e['line']), name: _s(e['name']), kind: _s(e['kind']))).toList(),
                ))
            .toList(),
      );
  final int filesIndexed;
  final List<CodeTag> tags;
}

class RadarNode {
  const RadarNode({required this.path, required this.lang, required this.lines, required this.symbols, required this.reads, required this.writes, required this.lastMs});
  factory RadarNode.fromJson(Map<String, dynamic> j) => RadarNode(
        path: _s(j['path']),
        lang: _s(j['lang']),
        lines: _i(j['lines']),
        symbols: _i(j['symbols']),
        reads: _i(j['reads']),
        writes: _i(j['writes']),
        lastMs: _iOrNull(j['last_ms']),
      );
  final String path, lang;
  final int lines, symbols, reads, writes;
  final int? lastMs;

  bool get touched => reads > 0 || writes > 0;
}

class RadarEdge {
  const RadarEdge({required this.from, required this.to, required this.weight, required this.inferred});
  final String from, to;
  final int weight;

  /// Some of the links behind this edge are inferred (`~`), not all parsed.
  final bool inferred;
}

/// The code index as a file graph, with the files agents touched on one day marked.
class RadarMap {
  const RadarMap({required this.day, required this.filesIndexed, required this.nodes, required this.edges, required this.truncated, required this.touched, required this.outsideRoot, required this.notIndexed});
  factory RadarMap.fromJson(Map<String, dynamic> j) => RadarMap(
        day: _s(j['day']),
        filesIndexed: _i(j['files_indexed']),
        nodes: _list(j['nodes']).map(RadarNode.fromJson).toList(),
        edges: _list(j['edges']).map((e) => RadarEdge(from: _s(e['from']), to: _s(e['to']), weight: _i(e['weight']), inferred: _s(e['trust']) != 'parsed')).toList(),
        truncated: j['truncated'] == true,
        touched: _i(j['touched']),
        outsideRoot: _i(j['touched_outside_root']),
        notIndexed: _i(j['touched_not_indexed']),
      );
  final String day;
  final int filesIndexed, touched, outsideRoot, notIndexed;
  final List<RadarNode> nodes;
  final List<RadarEdge> edges;
  final bool truncated;
}

class CodeStats {
  const CodeStats({required this.files, required this.symbols, required this.edges, required this.resolved, required this.ambiguous, required this.languages});
  factory CodeStats.fromJson(Map<String, dynamic> j) => CodeStats(
        files: _i(j['files']),
        symbols: _i(j['symbols']),
        edges: _i(j['edges']),
        resolved: _i(j['resolved']),
        ambiguous: _i(j['ambiguous']),
        languages: {for (final l in _list(j['items'])) _s(l['lang']): _i(l['files'])},
      );
  final int files, symbols, edges, resolved, ambiguous;
  final Map<String, int> languages;
}

/// One page of a day's events plus where the next page starts.
class EventPage {
  const EventPage({required this.items, required this.total, this.next});
  factory EventPage.fromJson(Map<String, dynamic> j) {
    final n = j['next'];
    return EventPage(
      items: parseEvents(j),
      total: _i(j['total']),
      next: n is Map<String, dynamic> ? EventCursor(_i(n['ts_ms']), _i(n['id'])) : null,
    );
  }
  final List<EventItem> items;

  /// Events matching the filter in the whole day, not just this page.
  final int total;
  final EventCursor? next;
}

class EventCursor {
  const EventCursor(this.tsMs, this.id);
  final int tsMs, id;
}

class HourBucket {
  const HourBucket({required this.hour, required this.events, required this.errors});
  factory HourBucket.fromJson(Map<String, dynamic> j) => HourBucket(hour: _i(j['hour']), events: _i(j['events']), errors: _i(j['errors']));
  final int hour, events, errors;
}

/// Always 24 buckets (00-23); a missing hour reads as zero events.
List<HourBucket> parseHours(Map<String, dynamic> j) {
  final by = {for (final b in _list(j['items']).map(HourBucket.fromJson)) b.hour: b};
  return [for (var h = 0; h < 24; h++) by[h] ?? HourBucket(hour: h, events: 0, errors: 0)];
}

List<EventItem> parseEvents(Map<String, dynamic> j) => _list(j['items']).map(EventItem.fromJson).toList();
List<ActorStat> parseActors(Map<String, dynamic> j) => _list(j['items']).map(ActorStat.fromJson).toList();
List<RunningCall> parseRunning(Map<String, dynamic> j) => _list(j['items']).map(RunningCall.fromJson).toList();

// ---- Time travel ----

class SnapGroup {
  const SnapGroup({required this.name, required this.files, required this.lines});
  factory SnapGroup.fromJson(Map<String, dynamic> j) => SnapGroup(name: _s(j['name']), files: _i(j['files']), lines: _i(j['lines']));
  final String name;
  final int files, lines;
}

class GroupDep {
  const GroupDep({required this.from, required this.to, required this.weight});
  factory GroupDep.fromJson(Map<String, dynamic> j) => GroupDep(from: _s(j['from']), to: _s(j['to']), weight: _i(j['weight']));
  final String from, to;
  final int weight;
}

class HistoryAlert {
  const HistoryAlert({required this.kind, required this.detail});
  factory HistoryAlert.fromJson(Map<String, dynamic> j) => HistoryAlert(kind: _s(j['kind']), detail: _s(j['detail']));
  final String kind, detail;
}

/// The code as it was at one commit.
class Snapshot {
  const Snapshot({
    required this.files,
    required this.lines,
    required this.symbols,
    required this.links,
    required this.groups,
    required this.deps,
    required this.cycles,
    required this.rulesConfigured,
    required this.rulesInvalid,
    required this.ruleErrors,
    required this.ruleWarnings,
    required this.brokenRules,
  });
  factory Snapshot.fromJson(Map<String, dynamic> j) {
    final r = j['rules'] is Map<String, dynamic> ? j['rules'] as Map<String, dynamic> : const <String, dynamic>{};
    return Snapshot(
      files: _i(j['files']),
      lines: _i(j['lines']),
      symbols: _i(j['symbols']),
      links: _i(j['links']),
      groups: _list(j['groups']).map(SnapGroup.fromJson).toList(),
      deps: _list(j['deps']).map(GroupDep.fromJson).toList(),
      cycles: j['cycles'] is List ? [for (final c in j['cycles'] as List) if (c is List) c.map((e) => '$e').toList()] : const [],
      rulesConfigured: r['configured'] == true,
      rulesInvalid: r['invalid'] == true,
      ruleErrors: r['errors'] is num ? _i(r['errors']) : null,
      ruleWarnings: r['warnings'] is num ? _i(r['warnings']) : null,
      brokenRules: _i(r['broken_rules']),
    );
  }
  final int files, lines, symbols, links, brokenRules;
  final List<SnapGroup> groups;
  final List<GroupDep> deps;
  final List<List<String>> cycles;
  final bool rulesConfigured, rulesInvalid;

  /// Null when no usable rules file exists, so nothing is claimed.
  final int? ruleErrors, ruleWarnings;

  Set<String> get inCycle => {for (final c in cycles) ...c};
}

/// What changed from the previous commit in the list.
class Drift {
  const Drift({
    required this.files,
    required this.lines,
    required this.symbols,
    required this.links,
    required this.newDeps,
    required this.removedDeps,
    required this.newCycles,
    required this.resolvedCycles,
    required this.addedGroups,
    required this.removedGroups,
    required this.alerts,
  });
  factory Drift.fromJson(Map<String, dynamic> j) => Drift(
        files: _i(j['files']),
        lines: _i(j['lines']),
        symbols: _i(j['symbols']),
        links: _i(j['links']),
        newDeps: _list(j['new_deps']).map(GroupDep.fromJson).toList(),
        removedDeps: _list(j['removed_deps']).map(GroupDep.fromJson).toList(),
        newCycles: _strs(j['new_cycles']),
        resolvedCycles: _strs(j['resolved_cycles']),
        addedGroups: _strs(j['added_groups']),
        removedGroups: _strs(j['removed_groups']),
        alerts: _list(j['alerts']).map(HistoryAlert.fromJson).toList(),
      );
  final int files, lines, symbols, links;
  final List<GroupDep> newDeps, removedDeps;
  final List<String> newCycles, resolvedCycles, addedGroups, removedGroups;
  final List<HistoryAlert> alerts;
}

List<String> _strs(Object? v) => v is List ? v.map((e) => '$e').toList() : const [];

class CommitSnap {
  const CommitSnap({required this.sha, required this.tsMs, required this.author, required this.subject, required this.snapshot, required this.error, required this.drift, required this.baseline});
  factory CommitSnap.fromJson(Map<String, dynamic> j) => CommitSnap(
        sha: _s(j['sha']),
        tsMs: _i(j['ts_ms']),
        author: _s(j['author']),
        subject: _s(j['subject']),
        snapshot: j['snapshot'] is Map<String, dynamic> ? Snapshot.fromJson(j['snapshot'] as Map<String, dynamic>) : null,
        error: j['error'] is String ? j['error'] as String : null,
        drift: j['drift'] is Map<String, dynamic> ? Drift.fromJson(j['drift'] as Map<String, dynamic>) : null,
        baseline: j['baseline'] == true,
      );
  final String sha, author, subject;
  final int tsMs;

  /// Null while not analysed yet, or when it could not be (then [error] says why).
  final Snapshot? snapshot;
  final String? error;
  final Drift? drift;

  /// The oldest commit in the list: nothing to compare it with.
  final bool baseline;

  String get shortSha => sha.length > 8 ? sha.substring(0, 8) : sha;
}

class HistoryReport {
  const HistoryReport({required this.git, required this.supported, required this.reason, required this.depth, required this.pending, required this.commits});
  factory HistoryReport.fromJson(Map<String, dynamic> j) => HistoryReport(
        git: j['git'] == true,
        supported: j['supported'] != false,
        reason: j['reason'] is String ? j['reason'] as String : null,
        depth: _i(j['depth']),
        pending: _i(j['pending']),
        commits: _list(j['commits']).map(CommitSnap.fromJson).toList(),
      );
  final bool git, supported;
  final String? reason;
  final int depth, pending;

  /// Newest first, as the core sends them.
  final List<CommitSnap> commits;
}

// ---- Session compare ----

class SessionBrief {
  const SessionBrief({required this.id, required this.project, required this.firstMs, required this.lastMs, required this.events, required this.toolCalls, required this.firstPrompt});
  factory SessionBrief.fromJson(Map<String, dynamic> j) => SessionBrief(
        id: _s(j['session']),
        project: _s(j['project']),
        firstMs: _i(j['first_ms']),
        lastMs: _i(j['last_ms']),
        events: _i(j['events']),
        toolCalls: _i(j['tool_calls']),
        firstPrompt: j['first_prompt'] is String ? j['first_prompt'] as String : null,
      );
  final String id, project;
  final int firstMs, lastMs, events, toolCalls;
  final String? firstPrompt;
}

List<SessionBrief> parseSessions(Map<String, dynamic> j) => _list(j['items']).map(SessionBrief.fromJson).toList();

/// One session's totals. When [found] is false only [id] is meaningful.
class SessionStats {
  const SessionStats({
    required this.id,
    required this.found,
    required this.events,
    required this.durationMs,
    required this.prompts,
    required this.toolCalls,
    required this.failed,
    required this.abandoned,
    required this.subagents,
    required this.tokensIn,
    required this.tokensOut,
    required this.tokensCache,
    required this.withTokens,
    required this.models,
    required this.filesRead,
    required this.filesChanged,
    required this.filesOutside,
  });
  factory SessionStats.fromJson(Map<String, dynamic> j) => SessionStats(
        id: _s(j['id']),
        found: j['found'] == true,
        events: _i(j['events']),
        durationMs: _i(j['duration_ms']),
        prompts: _i(j['prompts']),
        toolCalls: _i(j['tool_calls']),
        failed: _i(j['failed']),
        abandoned: _i(j['abandoned']),
        subagents: _i(j['subagents']),
        tokensIn: _i(j['tokens_in']),
        tokensOut: _i(j['tokens_out']),
        tokensCache: _i(j['tokens_cache']),
        withTokens: _i(j['with_tokens']),
        models: _strs(j['models']),
        filesRead: _i(j['files_read']),
        filesChanged: _i(j['files_changed']),
        filesOutside: _i(j['files_outside_project']),
      );
  final String id;
  final bool found;
  final int events, durationMs, prompts, toolCalls, failed, abandoned, subagents, tokensIn, tokensOut, tokensCache, withTokens, filesRead, filesChanged, filesOutside;
  final List<String> models;

  /// No event of this session carried token counts, so token rows are "not available", never 0.
  bool get hasTokens => withTokens > 0;
}

class ToolCompare {
  const ToolCompare({required this.name, required this.a, required this.aFailed, required this.b, required this.bFailed});
  factory ToolCompare.fromJson(Map<String, dynamic> j) => ToolCompare(name: _s(j['name']), a: _i(j['a']), aFailed: _i(j['a_failed']), b: _i(j['b']), bFailed: _i(j['b_failed']));
  final String name;
  final int a, aFailed, b, bFailed;
}

class Comparison {
  const Comparison({required this.a, required this.b, required this.tools, required this.shared, required this.onlyA, required this.onlyACount, required this.onlyB, required this.onlyBCount});
  factory Comparison.fromJson(Map<String, dynamic> j) {
    final f = j['files'] is Map<String, dynamic> ? j['files'] as Map<String, dynamic> : const <String, dynamic>{};
    return Comparison(
      a: SessionStats.fromJson(j['a'] is Map<String, dynamic> ? j['a'] as Map<String, dynamic> : const {}),
      b: SessionStats.fromJson(j['b'] is Map<String, dynamic> ? j['b'] as Map<String, dynamic> : const {}),
      tools: _list(j['tools']).map(ToolCompare.fromJson).toList(),
      shared: _i(f['shared']),
      onlyA: _strs(f['only_a']),
      onlyACount: _i(f['only_a_count']),
      onlyB: _strs(f['only_b']),
      onlyBCount: _i(f['only_b_count']),
    );
  }
  final SessionStats a, b;
  final List<ToolCompare> tools;
  final int shared, onlyACount, onlyBCount;
  final List<String> onlyA, onlyB;
}

// ---- Related items: tools and servers ----

/// Calls, failures and latency of one tool (or of one server's tools together) over a range.
/// Latency is over the calls that recorded a duration ([timed]); with none, it is unknown, not 0.
class ToolUse {
  const ToolUse({required this.name, required this.server, required this.calls, required this.failed, required this.abandoned, required this.timed, required this.avgMs, required this.p95Ms, required this.maxMs, required this.lastMs, required this.sessions, required this.tools});
  factory ToolUse.fromJson(Map<String, dynamic> j) => ToolUse(
        name: _s(j['name']),
        server: j['server'] is String ? j['server'] as String : null,
        calls: _i(j['calls']),
        failed: _i(j['failed']),
        abandoned: _i(j['abandoned']),
        timed: _i(j['timed']),
        avgMs: j['avg_ms'] is num ? _i(j['avg_ms']) : null,
        p95Ms: j['p95_ms'] is num ? _i(j['p95_ms']) : null,
        maxMs: j['max_ms'] is num ? _i(j['max_ms']) : null,
        lastMs: _i(j['last_ms']),
        sessions: _i(j['sessions']),
        tools: _i(j['tools']),
      );
  final String name;

  /// The server this tool comes from; null for the agent's own tools (and for server rows).
  final String? server;
  final int calls, failed, abandoned, timed, lastMs, sessions, tools;
  final int? avgMs, p95Ms, maxMs;
}

class ToolsOverview {
  const ToolsOverview({required this.from, required this.to, required this.tools, required this.toolCount, required this.servers});
  factory ToolsOverview.fromJson(Map<String, dynamic> j) => ToolsOverview(
        from: _s(j['from']),
        to: _s(j['to']),
        tools: _list(j['tools']).map(ToolUse.fromJson).toList(),
        toolCount: _i(j['tool_count']),
        servers: _list(j['servers']).map(ToolUse.fromJson).toList(),
      );
  final String from, to;
  final List<ToolUse> tools, servers;

  /// How many different tools were used; may exceed [tools] when the list is capped.
  final int toolCount;
}

class ToolCall {
  const ToolCall({required this.id, required this.tsMs, required this.session, required this.actor, required this.input, required this.output, required this.ok, required this.ms, required this.done, required this.abandoned, required this.requestId, required this.requestDay});
  factory ToolCall.fromJson(Map<String, dynamic> j) => ToolCall(
        id: _i(j['id']),
        tsMs: _i(j['ts_ms']),
        session: _s(j['session']),
        actor: _s(j['actor']),
        input: _s(j['input']),
        output: _s(j['output']),
        ok: j['ok'] is num ? _i(j['ok']) == 1 : null,
        ms: j['ms'] is num ? _i(j['ms']) : null,
        done: _i(j['done']) == 1,
        abandoned: _i(j['abandoned']) == 1,
        requestId: j['request_id'] is num ? _i(j['request_id']) : null,
        requestDay: j['request_day'] is String ? j['request_day'] as String : null,
      );
  final int id, tsMs;
  final String session, actor, input, output;

  /// Null while the call has no result yet.
  final bool? ok;
  final int? ms;
  final bool done, abandoned;

  /// The request (prompt event) that set this call off; null when no prompt was recorded before it.
  final int? requestId;
  final String? requestDay;
}

class ToolCalls {
  const ToolCalls({required this.name, required this.total, required this.items});
  factory ToolCalls.fromJson(Map<String, dynamic> j) => ToolCalls(name: _s(j['name']), total: _i(j['total']), items: _list(j['items']).map(ToolCall.fromJson).toList());
  final String name;
  final int total;
  final List<ToolCall> items;
}

// ---- Related items: hooks ----

class HookEntry {
  const HookEntry({required this.matcher, required this.commands, required this.ours});
  factory HookEntry.fromJson(Map<String, dynamic> j) => HookEntry(matcher: j['matcher'] is String ? j['matcher'] as String : null, commands: _strs(j['commands']), ours: j['ours'] == true);
  final String? matcher;
  final List<String> commands;

  /// This entry is Transcendence's own hook.
  final bool ours;
}

class HookEventConfig {
  const HookEventConfig({required this.event, required this.entries});
  factory HookEventConfig.fromJson(Map<String, dynamic> j) => HookEventConfig(event: _s(j['event']), entries: _list(j['entries']).map(HookEntry.fromJson).toList());
  final String event;
  final List<HookEntry> entries;
}

/// The hooks one agent has configured, read from its own settings file.
class HookProfile {
  const HookProfile({required this.profile, required this.file, required this.status, required this.error, required this.events, required this.notConnected});
  factory HookProfile.fromJson(Map<String, dynamic> j) => HookProfile(
        profile: _s(j['profile']),
        file: _s(j['file']),
        status: _s(j['status']),
        error: j['error'] is String ? j['error'] as String : null,
        events: _list(j['events']).map(HookEventConfig.fromJson).toList(),
        notConnected: _strs(j['not_connected']),
      );
  final String profile, file, status;

  /// `ok`, `not_found` (no settings file) or `invalid` (not readable as settings).
  final String? error;
  final List<HookEventConfig> events;

  /// Hook events Transcendence listens to for this agent that it is not yet hooked into.
  final List<String> notConnected;
}

class HooksConfig {
  const HooksConfig({required this.profiles});
  factory HooksConfig.fromJson(Map<String, dynamic> j) => HooksConfig(profiles: _list(j['profiles']).map(HookProfile.fromJson).toList());
  final List<HookProfile> profiles;
}

class FiringCount {
  const FiringCount({required this.profile, required this.event, required this.count, required this.lastMs});
  factory FiringCount.fromJson(Map<String, dynamic> j) => FiringCount(profile: _s(j['profile']), event: _s(j['event']), count: _i(j['count']), lastMs: _i(j['last_ms']));
  final String profile, event;
  final int count, lastMs;
}

class Firing {
  const Firing({required this.id, required this.tsMs, required this.profile, required this.event, required this.session, required this.tool, required this.requestId, required this.requestDay});
  factory Firing.fromJson(Map<String, dynamic> j) => Firing(
        id: _i(j['id']),
        tsMs: _i(j['ts_ms']),
        profile: _s(j['profile']),
        event: _s(j['event']),
        session: _s(j['session']),
        tool: _s(j['tool']),
        requestId: j['request_id'] is num ? _i(j['request_id']) : null,
        requestDay: j['request_day'] is String ? j['request_day'] as String : null,
      );
  final int id, tsMs;
  final String profile, event, session, tool;
  final int? requestId;
  final String? requestDay;
}

class HookFirings {
  const HookFirings({required this.from, required this.to, required this.total, required this.firstMs, required this.byEvent, required this.recent, required this.neverReported, required this.toolCalls});
  factory HookFirings.fromJson(Map<String, dynamic> j) => HookFirings(
        from: _s(j['from']),
        to: _s(j['to']),
        total: _i(j['total']),
        firstMs: j['first_ms'] is num ? _i(j['first_ms']) : null,
        byEvent: _list(j['by_event']).map(FiringCount.fromJson).toList(),
        recent: _list(j['recent']).map(Firing.fromJson).toList(),
        neverReported: _i(j['never_reported']),
        toolCalls: _i(j['tool_calls']),
      );
  final String from, to;
  final int total, neverReported, toolCalls;

  /// When the firing log began; null when nothing was ever logged. Firings before this were not recorded.
  final int? firstMs;
  final List<FiringCount> byEvent;
  final List<Firing> recent;
}

/// One problem the hook mapping check found, or the status the core gave it.
class HookMapping {
  const HookMapping({required this.hookEvents, required this.status, required this.problems, required this.keys});
  factory HookMapping.fromJson(Map<String, dynamic> j) => HookMapping(hookEvents: _i(j['hook_events']), status: _s(j['status']), problems: _strs(j['problems']), keys: _strs(j['payload_keys_seen']));
  final int hookEvents;
  final String status;
  final List<String> problems, keys;
}

class EventStore {
  const EventStore({required this.path, required this.bytes, required this.events, required this.days, required this.removedDays, required this.running, required this.hookFirings, required this.firstMs, required this.lastMs, required this.mapping});
  factory EventStore.fromJson(Map<String, dynamic> j) => EventStore(
        path: _s(j['path']),
        bytes: j['bytes'] is num ? _i(j['bytes']) : null,
        events: _i(j['events']),
        days: _i(j['days']),
        removedDays: _i(j['removed_days']),
        running: _i(j['running']),
        hookFirings: _i(j['hook_firings']),
        firstMs: j['first_ms'] is num ? _i(j['first_ms']) : null,
        lastMs: j['last_ms'] is num ? _i(j['last_ms']) : null,
        mapping: HookMapping.fromJson((j['hook_mapping'] as Map?)?.cast<String, dynamic>() ?? const {}),
      );
  final String path;
  final int? bytes, firstMs, lastMs;
  final int events, days, removedDays, running, hookFirings;
  final HookMapping mapping;
}

class LangCount {
  const LangCount({required this.lang, required this.files, required this.lines});
  factory LangCount.fromJson(Map<String, dynamic> j) => LangCount(lang: _s(j['lang']), files: _i(j['files']), lines: _i(j['lines']));
  final String lang;
  final int files, lines;
}

class CodeIndexInfo {
  const CodeIndexInfo({required this.present, required this.path, this.bytes, this.updatedMs, this.files = 0, this.symbols = 0, this.edges = 0, this.resolved = 0, this.ambiguous = 0, this.resolvedPct, this.ambiguousPct, this.missingOnDisk = 0, this.languages = const []});
  factory CodeIndexInfo.fromJson(Map<String, dynamic> j) => CodeIndexInfo(
        present: j['present'] == true,
        path: _s(j['path']),
        bytes: j['bytes'] is num ? _i(j['bytes']) : null,
        updatedMs: j['updated_ms'] is num ? _i(j['updated_ms']) : null,
        files: _i(j['files']),
        symbols: _i(j['symbols']),
        edges: _i(j['edges']),
        resolved: _i(j['resolved']),
        ambiguous: _i(j['ambiguous']),
        resolvedPct: j['resolved_pct'] is num ? (j['resolved_pct'] as num).toDouble() : null,
        ambiguousPct: j['ambiguous_pct'] is num ? (j['ambiguous_pct'] as num).toDouble() : null,
        missingOnDisk: _i(j['missing_on_disk']),
        languages: _list(j['languages']).map(LangCount.fromJson).toList(),
      );
  final bool present;
  final String path;
  final int? bytes, updatedMs;
  final int files, symbols, edges, resolved, ambiguous, missingOnDisk;
  final double? resolvedPct, ambiguousPct;
  final List<LangCount> languages;
}

class HistoryCacheInfo {
  const HistoryCacheInfo({required this.present, required this.path, this.bytes, this.snapshots = 0});
  factory HistoryCacheInfo.fromJson(Map<String, dynamic> j) => HistoryCacheInfo(present: j['present'] == true, path: _s(j['path']), bytes: j['bytes'] is num ? _i(j['bytes']) : null, snapshots: _i(j['snapshots']));
  final bool present;
  final String path;
  final int? bytes;
  final int snapshots;
}

class RulesSummary {
  const RulesSummary({required this.configured, required this.path, this.error, this.rules = 0, this.errors = 0, this.warnings = 0, this.broken = 0});
  factory RulesSummary.fromJson(Map<String, dynamic> j) => RulesSummary(
        configured: j['configured'] == true,
        path: _s(j['path']),
        error: j['error'] is String ? j['error'] as String : null,
        rules: _i(j['rules']),
        errors: _i(j['errors']),
        warnings: _i(j['warnings']),
        broken: _i(j['broken']),
      );
  final bool configured;
  final String path;
  final String? error;
  final int rules, errors, warnings, broken;
}

/// What GET /api/core answers: the engine itself, its stores, and how far the code index can be trusted.
class CoreHealth {
  const CoreHealth({required this.version, required this.port, required this.root, required this.home, required this.events, required this.index, required this.history, required this.rules, required this.notTracked});
  factory CoreHealth.fromJson(Map<String, dynamic> j) => CoreHealth(
        version: _s(j['version']),
        port: _i(j['port']),
        root: _s(j['root']),
        home: _s(j['home']),
        events: EventStore.fromJson((j['events'] as Map?)?.cast<String, dynamic>() ?? const {}),
        index: CodeIndexInfo.fromJson((j['index'] as Map?)?.cast<String, dynamic>() ?? const {}),
        history: HistoryCacheInfo.fromJson((j['history'] as Map?)?.cast<String, dynamic>() ?? const {}),
        rules: RulesSummary.fromJson((j['rules'] as Map?)?.cast<String, dynamic>() ?? const {}),
        notTracked: _strs(j['not_tracked']),
      );
  final String version, root, home;
  final int port;
  final EventStore events;
  final CodeIndexInfo index;
  final HistoryCacheInfo history;
  final RulesSummary rules;
  final List<String> notTracked;
}

class CommitFile {
  const CommitFile({required this.path, this.ins, this.del});
  factory CommitFile.fromJson(Map<String, dynamic> j) => CommitFile(path: _s(j['path']), ins: j['ins'] is num ? _i(j['ins']) : null, del: j['del'] is num ? _i(j['del']) : null);
  final String path;
  final int? ins, del; // null for a binary file: git gives no line counts
}

class GitCommitInfo {
  const GitCommitInfo({required this.sha, required this.tsMs, required this.author, required this.subject, required this.files, required this.ins, required this.del, required this.items});
  factory GitCommitInfo.fromJson(Map<String, dynamic> j) => GitCommitInfo(
        sha: _s(j['sha']),
        tsMs: _i(j['ts_ms']),
        author: _s(j['author']),
        subject: _s(j['subject']),
        files: _i(j['files']),
        ins: _i(j['ins']),
        del: _i(j['del']),
        items: _list(j['items']).map(CommitFile.fromJson).toList(),
      );
  final String sha, author, subject;
  final int tsMs, files, ins, del;
  final List<CommitFile> items;
}

class WorkingChange {
  const WorkingChange({required this.path, required this.status, this.ins, this.del});
  factory WorkingChange.fromJson(Map<String, dynamic> j) => WorkingChange(path: _s(j['path']), status: _s(j['status']), ins: j['ins'] is num ? _i(j['ins']) : null, del: j['del'] is num ? _i(j['del']) : null);
  final String path, status;
  final int? ins, del;
}

class WorkingTree {
  const WorkingTree({required this.count, required this.ins, required this.del, required this.items, required this.truncated});
  factory WorkingTree.fromJson(Map<String, dynamic> j) => WorkingTree(count: _i(j['count']), ins: _i(j['ins']), del: _i(j['del']), items: _list(j['items']).map(WorkingChange.fromJson).toList(), truncated: j['truncated'] == true);
  final int count, ins, del;
  final List<WorkingChange> items;
  final bool truncated;
}

class GitDay {
  const GitDay({required this.supported, this.reason, this.branch = '', this.head = '', this.commits = const [], this.working});
  factory GitDay.fromJson(Map<String, dynamic> j) => GitDay(
        supported: j['supported'] == true,
        reason: j['reason'] is String ? j['reason'] as String : null,
        branch: _s(j['branch']),
        head: _s(j['head']),
        commits: _list(j['commits']).map(GitCommitInfo.fromJson).toList(),
        working: j['working'] is Map ? WorkingTree.fromJson((j['working'] as Map).cast<String, dynamic>()) : null,
      );
  final bool supported;
  final String? reason;
  final String branch, head;
  final List<GitCommitInfo> commits;
  final WorkingTree? working;
}

class CodeFile {
  const CodeFile({required this.path, required this.inProject, required this.reads, required this.writes, required this.lastMs, this.state});
  factory CodeFile.fromJson(Map<String, dynamic> j) => CodeFile(path: _s(j['path']), inProject: j['in_project'] != false, reads: _i(j['reads']), writes: _i(j['writes']), lastMs: _i(j['last_ms']), state: j['state'] is String ? j['state'] as String : null);
  final String path;
  final bool inProject;
  final int reads, writes, lastMs;
  /// uncommitted | committed | no_difference, only for a written project file in a readable repository.
  final String? state;
}

class CodeActor {
  const CodeActor({required this.actor, required this.reads, required this.changes, required this.files, required this.truncated});
  factory CodeActor.fromJson(Map<String, dynamic> j) => CodeActor(actor: _s(j['actor']), reads: _i(j['reads']), changes: _i(j['changes']), files: _list(j['files']).map(CodeFile.fromJson).toList(), truncated: j['truncated'] == true);
  final String actor;
  final int reads, changes;
  final List<CodeFile> files;
  final bool truncated;
}

/// What GET /api/day/{d}/code answers.
class CodeDay {
  const CodeDay({required this.day, required this.git, required this.actors, required this.actorsTotal, required this.filesRead, required this.filesChanged, required this.outsideProject, required this.uncommittedByAgents});
  factory CodeDay.fromJson(Map<String, dynamic> j) {
    final t = (j['totals'] as Map?)?.cast<String, dynamic>() ?? const {};
    return CodeDay(
      day: _s(j['day']),
      git: GitDay.fromJson((j['git'] as Map?)?.cast<String, dynamic>() ?? const {}),
      actors: _list(j['actors']).map(CodeActor.fromJson).toList(),
      actorsTotal: _i(j['actors_total']),
      filesRead: _i(t['files_read']),
      filesChanged: _i(t['files_changed']),
      outsideProject: _i(t['outside_project']),
      uncommittedByAgents: _i(t['changed_agents_uncommitted']),
    );
  }
  final String day;
  final GitDay git;
  final List<CodeActor> actors;
  final int actorsTotal, filesRead, filesChanged, outsideProject, uncommittedByAgents;
}

class BgTask {
  const BgTask({required this.id, required this.tool, required this.actor, required this.session, required this.startedMs, required this.day, required this.what, required this.status, this.taskId, this.summary, this.outputFile, this.noticeMs, this.waitedMs, this.reportedMs, this.tokens, this.toolUses, required this.notices, this.requestId, this.requestDay});
  factory BgTask.fromJson(Map<String, dynamic> j) => BgTask(
        id: _i(j['id']),
        tool: _s(j['tool']),
        actor: _s(j['actor']),
        session: _s(j['session']),
        startedMs: _i(j['started_ms']),
        day: _s(j['day']),
        what: _s(j['what']),
        status: _s(j['status']),
        taskId: j['task_id'] is String ? j['task_id'] as String : null,
        summary: j['summary'] is String ? j['summary'] as String : null,
        outputFile: j['output_file'] is String ? j['output_file'] as String : null,
        noticeMs: j['notice_ms'] is num ? _i(j['notice_ms']) : null,
        waitedMs: j['waited_ms'] is num ? _i(j['waited_ms']) : null,
        reportedMs: j['reported_ms'] is num ? _i(j['reported_ms']) : null,
        tokens: j['tokens'] is num ? _i(j['tokens']) : null,
        toolUses: j['tool_uses'] is num ? _i(j['tool_uses']) : null,
        notices: _i(j['notices']),
        requestId: j['request_id'] is num ? _i(j['request_id']) : null,
        requestDay: j['request_day'] is String ? j['request_day'] as String : null,
      );
  final int id, startedMs, notices;
  final String tool, actor, session, day, what;
  /// completed | failed | killed ... as the agent reported, or no_notice, or failed_to_start.
  final String status;
  final String? taskId, summary, outputFile, requestDay;
  final int? noticeMs, waitedMs, reportedMs, tokens, toolUses, requestId;
}

class BgNotice {
  const BgNotice({required this.tsMs, required this.day, required this.taskId, required this.status, required this.summary, this.tokens});
  factory BgNotice.fromJson(Map<String, dynamic> j) => BgNotice(tsMs: _i(j['ts_ms']), day: _s(j['day']), taskId: _s(j['task_id']), status: _s(j['status']), summary: _s(j['summary']), tokens: j['tokens'] is num ? _i(j['tokens']) : null);
  final int tsMs;
  final String day, taskId, status, summary;
  final int? tokens;
}

/// What GET /api/background answers.
class BackgroundWork {
  const BackgroundWork({required this.from, required this.to, required this.configured, required this.total, required this.tasks, required this.byStatus, required this.byTool, required this.subagentTokens, required this.unmatched, required this.unmatchedTotal});
  factory BackgroundWork.fromJson(Map<String, dynamic> j) => BackgroundWork(
        from: _s(j['from']),
        to: _s(j['to']),
        configured: j['configured'] == true,
        total: _i(j['total']),
        tasks: _list(j['tasks']).map(BgTask.fromJson).toList(),
        byStatus: {for (final e in ((j['by_status'] as Map?) ?? const {}).entries) '${e.key}': _i(e.value)},
        byTool: {for (final r in _list(j['by_tool'])) _s(r['tool']): _i(r['count'])},
        subagentTokens: _i(j['subagent_tokens']),
        unmatched: _list(j['unmatched']).map(BgNotice.fromJson).toList(),
        unmatchedTotal: _i(j['unmatched_total']),
      );
  final String from, to;
  final bool configured;
  final int total, subagentTokens, unmatchedTotal;
  final List<BgTask> tasks;
  final Map<String, int> byStatus, byTool;
  final List<BgNotice> unmatched;
}

/// Token sums for one slice of cost data; `spend` is null when no prices are configured.
class CostSum {
  const CostSum({required this.tokensIn, required this.tokensOut, required this.tokensCache, required this.events, this.spend, required this.unpricedEvents});
  factory CostSum.fromJson(Map<String, dynamic> j) => CostSum(
        tokensIn: _i(j['tokens_in']),
        tokensOut: _i(j['tokens_out']),
        tokensCache: _i(j['tokens_cache']),
        events: _i(j['events']),
        spend: j['spend'] is num ? (j['spend'] as num).toDouble() : null,
        unpricedEvents: _i(j['unpriced_events']),
      );
  final int tokensIn, tokensOut, tokensCache, events, unpricedEvents;
  final double? spend;
  int get weight => tokensIn + tokensOut;
}

class CostActor {
  const CostActor({required this.session, required this.actor, required this.sum});
  factory CostActor.fromJson(Map<String, dynamic> j) => CostActor(session: _s(j['session']), actor: _s(j['actor']), sum: CostSum.fromJson(j));
  final String session, actor;
  final CostSum sum;
}

class CostRequest {
  const CostRequest({required this.id, this.day, required this.text, required this.sum});
  factory CostRequest.fromJson(Map<String, dynamic> j) => CostRequest(id: _i(j['id']), day: j['day'] is String ? j['day'] as String : null, text: _s(j['text']), sum: CostSum.fromJson(j));
  final int id;
  final String? day;
  final String text;
  final CostSum sum;
}

class CostWeek {
  const CostWeek({required this.week, required this.sum});
  factory CostWeek.fromJson(Map<String, dynamic> j) => CostWeek(week: _s(j['week']), sum: CostSum.fromJson(j));
  final String week;
  final CostSum sum;
}

/// What GET /api/cost answers.
class CostReport {
  const CostReport({required this.from, required this.to, required this.totals, required this.pricesPresent, required this.pricesPath, required this.currency, required this.actors, required this.actorsTotal, required this.requests, required this.requestsTotal, required this.unattributed, required this.weeks, required this.unpricedModels, required this.notAvailable});
  factory CostReport.fromJson(Map<String, dynamic> j) {
    final p = (j['prices'] as Map?)?.cast<String, dynamic>() ?? const {};
    return CostReport(
      from: _s(j['from']),
      to: _s(j['to']),
      totals: CostSum.fromJson((j['totals'] as Map?)?.cast<String, dynamic>() ?? const {}),
      pricesPresent: p['present'] == true,
      pricesPath: _s(p['path']),
      currency: _s(p['currency']),
      actors: _list(j['actors']).map(CostActor.fromJson).toList(),
      actorsTotal: _i(j['actors_total']),
      requests: _list(j['requests']).map(CostRequest.fromJson).toList(),
      requestsTotal: _i(j['requests_total']),
      unattributed: CostSum.fromJson((j['unattributed'] as Map?)?.cast<String, dynamic>() ?? const {}),
      weeks: _list(j['weeks']).map(CostWeek.fromJson).toList(),
      unpricedModels: {for (final r in _list(j['unpriced_models'])) _s(r['model']): _i(r['events'])},
      notAvailable: _strs(j['not_available']),
    );
  }
  final String from, to, pricesPath, currency;
  final CostSum totals, unattributed;
  final bool pricesPresent;
  final List<CostActor> actors;
  final List<CostRequest> requests;
  final List<CostWeek> weeks;
  final int actorsTotal, requestsTotal;
  final Map<String, int> unpricedModels;
  final List<String> notAvailable;
}

class Toolchain {
  const Toolchain({required this.name, required this.manifests, required this.version, required this.versionError, required this.runs, required this.lastMs, required this.inProject});
  factory Toolchain.fromJson(Map<String, dynamic> j) => Toolchain(
        name: _s(j['name']),
        manifests: j['manifests'] is List ? (j['manifests'] as List).map(_s).toList() : const [],
        version: j['version'] is String ? j['version'] as String : null,
        versionError: j['version_error'] is String ? j['version_error'] as String : null,
        runs: _i(j['runs']),
        lastMs: _iOrNull(j['last_ms']),
        inProject: j['in_project'] == true,
      );
  final String name;
  final List<String> manifests;
  final String? version, versionError;
  final int runs;
  final int? lastMs;
  final bool inProject;
}

class ConfigChange {
  const ConfigChange({required this.seenMs, required this.bytes});
  factory ConfigChange.fromJson(Map<String, dynamic> j) => ConfigChange(seenMs: _i(j['seen_ms']), bytes: _iOrNull(j['bytes']));
  final int seenMs;
  final int? bytes;
}

class ConfigFile {
  const ConfigFile({required this.path, required this.scope, required this.exists, required this.bytes, required this.modifiedMs, required this.watchingSinceMs, required this.changes, required this.history, required this.removed});
  factory ConfigFile.fromJson(Map<String, dynamic> j) => ConfigFile(
        path: _s(j['path']),
        scope: _s(j['scope']),
        exists: j['exists'] == true,
        bytes: _iOrNull(j['bytes']),
        modifiedMs: _iOrNull(j['modified_ms']),
        watchingSinceMs: _iOrNull(j['watching_since_ms']),
        changes: _i(j['changes']),
        history: _list(j['history']).map(ConfigChange.fromJson).toList(),
        removed: j['removed_since_watched'] == true,
      );
  final String path, scope;
  final bool exists, removed;
  final int? bytes, modifiedMs, watchingSinceMs;
  final int changes;
  final List<ConfigChange> history;
}

class ConfigEdit {
  const ConfigEdit({required this.tsMs, required this.day, required this.path, required this.tool, required this.actor, required this.requestId, required this.requestDay});
  factory ConfigEdit.fromJson(Map<String, dynamic> j) => ConfigEdit(
        tsMs: _i(j['ts_ms']),
        day: _s(j['day']),
        path: _s(j['path']),
        tool: _s(j['tool']),
        actor: _s(j['actor']),
        requestId: _iOrNull(j['request_id']),
        requestDay: j['request_day'] is String ? j['request_day'] as String : null,
      );
  final int tsMs;
  final String day, path, tool, actor;
  final int? requestId;
  final String? requestDay;
}

/// What GET /api/environment answers.
class EnvironmentReport {
  const EnvironmentReport({required this.from, required this.to, required this.toolchains, required this.shellCalls, required this.otherCommands, required this.otherTotal, required this.config, required this.edits, required this.editsTotal, required this.notAvailable});
  factory EnvironmentReport.fromJson(Map<String, dynamic> j) => EnvironmentReport(
        from: _s(j['from']),
        to: _s(j['to']),
        toolchains: _list(j['toolchains']).map(Toolchain.fromJson).toList(),
        shellCalls: _i(j['shell_calls']),
        otherCommands: {for (final r in _list(j['other_commands'])) _s(r['name']): _i(r['runs'])},
        otherTotal: _i(j['other_total']),
        config: _list(j['config']).map(ConfigFile.fromJson).toList(),
        edits: _list(j['edits']).map(ConfigEdit.fromJson).toList(),
        editsTotal: _i(j['edits_total']),
        notAvailable: j['not_available'] is List ? (j['not_available'] as List).map(_s).toList() : const [],
      );
  final String from, to;
  final List<Toolchain> toolchains;
  final int shellCalls, otherTotal, editsTotal;
  final Map<String, int> otherCommands;
  final List<ConfigFile> config;
  final List<ConfigEdit> edits;
  final List<String> notAvailable;
}

class ModelUse {
  const ModelUse({required this.model, required this.requests, required this.tokensIn, required this.tokensOut, required this.tokensCache});
  factory ModelUse.fromJson(Map<String, dynamic> j) => ModelUse(model: _s(j['model']), requests: _i(j['requests']), tokensIn: _i(j['tokens_in']), tokensOut: _i(j['tokens_out']), tokensCache: _i(j['tokens_cache']));
  final String model;
  final int requests, tokensIn, tokensOut, tokensCache;
}

class AgentRow {
  const AgentRow({required this.session, required this.actor, required this.agentType, required this.requests, required this.models, required this.ctxMax, required this.ctxLast, required this.ctxAvg, required this.compactions, required this.retries, required this.toolCalls, required this.failedCalls, required this.skills});
  factory AgentRow.fromJson(Map<String, dynamic> j) {
    final c = (j['context'] as Map?)?.cast<String, dynamic>() ?? const {};
    return AgentRow(
      session: _s(j['session']),
      actor: _s(j['actor']),
      agentType: j['agent_type'] is String ? j['agent_type'] as String : null,
      requests: _i(j['requests']),
      models: j['models'] is List ? (j['models'] as List).map(_s).toList() : const [],
      ctxMax: _i(c['max']),
      ctxLast: _i(c['last']),
      ctxAvg: _i(c['avg']),
      compactions: _i(j['compactions']),
      retries: _i(j['retries']),
      toolCalls: _i(j['tool_calls']),
      failedCalls: _i(j['failed_calls']),
      skills: {for (final r in _list(j['skills'])) _s(r['name']): _i(r['uses'])},
    );
  }
  final String session, actor;
  final String? agentType;
  final int requests, ctxMax, ctxLast, ctxAvg, compactions, retries, toolCalls, failedCalls;
  final List<String> models;
  final Map<String, int> skills;
}

class SkillUse {
  const SkillUse({required this.name, required this.uses, required this.lastMs});
  factory SkillUse.fromJson(Map<String, dynamic> j) => SkillUse(name: _s(j['name']), uses: _i(j['uses']), lastMs: _i(j['last_ms']));
  final String name;
  final int uses, lastMs;
}

class Compaction {
  const Compaction({required this.tsMs, required this.session, required this.actor, required this.trigger, required this.preTokens, required this.postTokens, required this.durationMs});
  factory Compaction.fromJson(Map<String, dynamic> j) => Compaction(tsMs: _i(j['ts_ms']), session: _s(j['session']), actor: _s(j['actor']), trigger: _s(j['trigger']), preTokens: _iOrNull(j['pre_tokens']), postTokens: _iOrNull(j['post_tokens']), durationMs: _iOrNull(j['duration_ms']));
  final int tsMs;
  final String session, actor, trigger;
  final int? preTokens, postTokens, durationMs;
}

class ApiRetry {
  const ApiRetry({required this.tsMs, required this.actor, required this.attempt, required this.max, required this.waitMs, required this.source, required this.message});
  factory ApiRetry.fromJson(Map<String, dynamic> j) => ApiRetry(tsMs: _i(j['ts_ms']), actor: _s(j['actor']), attempt: _iOrNull(j['attempt']), max: _iOrNull(j['max']), waitMs: _iOrNull(j['wait_ms']), source: _s(j['source']), message: _s(j['message']));
  final int tsMs;
  final String actor, source, message;
  final int? attempt, max, waitMs;
}

class ModelSwitch {
  const ModelSwitch({required this.tsMs, required this.session, required this.from, required this.to, required this.trigger, required this.scope});
  factory ModelSwitch.fromJson(Map<String, dynamic> j) => ModelSwitch(tsMs: _i(j['ts_ms']), session: _s(j['session']), from: _s(j['from']), to: _s(j['to']), trigger: _s(j['trigger']), scope: _s(j['scope']));
  final int tsMs;
  final String session, from, to, trigger, scope;
}

class AgentFile {
  const AgentFile({required this.path, required this.scope, required this.exists, required this.bytes, required this.modifiedMs});
  factory AgentFile.fromJson(Map<String, dynamic> j) => AgentFile(path: _s(j['path']), scope: _s(j['scope']), exists: j['exists'] == true, bytes: _iOrNull(j['bytes']), modifiedMs: _iOrNull(j['modified_ms']));
  final String path, scope;
  final bool exists;
  final int? bytes, modifiedMs;
}

/// What GET /api/agents answers.
class AgentsReport {
  const AgentsReport({required this.from, required this.to, required this.models, required this.actors, required this.actorsTotal, required this.skills, required this.compactions, required this.compactionsTotal, required this.retriesTotal, required this.retrySources, required this.retries, required this.fallbacks, required this.refusals, required this.modes, required this.instructions, required this.memoryPattern, required this.memory, required this.notAvailable});
  factory AgentsReport.fromJson(Map<String, dynamic> j) {
    final r = (j['retries'] as Map?)?.cast<String, dynamic>() ?? const {};
    final m = (j['memory'] as Map?)?.cast<String, dynamic>() ?? const {};
    return AgentsReport(
      from: _s(j['from']),
      to: _s(j['to']),
      models: _list(j['models']).map(ModelUse.fromJson).toList(),
      actors: _list(j['actors']).map(AgentRow.fromJson).toList(),
      actorsTotal: _i(j['actors_total']),
      skills: _list(j['skills']).map(SkillUse.fromJson).toList(),
      compactions: _list(j['compactions']).map(Compaction.fromJson).toList(),
      compactionsTotal: _i(j['compactions_total']),
      retriesTotal: _i(r['total']),
      retrySources: {for (final x in _list(r['by_source'])) _s(x['source']): _i(x['count'])},
      retries: _list(r['latest']).map(ApiRetry.fromJson).toList(),
      fallbacks: _list(j['fallbacks']).map(ModelSwitch.fromJson).toList(),
      refusals: _i(j['refusals']),
      modes: {for (final x in _list(j['permission_modes'])) _s(x['mode']): _i(x['events'])},
      instructions: _list(j['instructions']).map(AgentFile.fromJson).toList(),
      memoryPattern: _s(m['pattern']),
      memory: _list(m['files']).map(AgentFile.fromJson).toList(),
      notAvailable: j['not_available'] is List ? (j['not_available'] as List).map(_s).toList() : const [],
    );
  }
  final String from, to, memoryPattern;
  final List<ModelUse> models;
  final List<AgentRow> actors;
  final int actorsTotal, compactionsTotal, retriesTotal, refusals;
  final List<SkillUse> skills;
  final List<Compaction> compactions;
  final Map<String, int> retrySources, modes;
  final List<ApiRetry> retries;
  final List<ModelSwitch> fallbacks;
  final List<AgentFile> instructions, memory;
  final List<String> notAvailable;
}

/// One thing an agent did again without getting anywhere: `kind` is repeated_read, repeated_failure or search_loop.
class WasteFinding {
  const WasteFinding({required this.kind, required this.day, required this.session, required this.actor, required this.name, required this.target, required this.count, required this.firstMs, required this.lastMs, required this.samples, required this.requestId, required this.requestDay});
  factory WasteFinding.fromJson(Map<String, dynamic> j) => WasteFinding(
        kind: _s(j['kind']), day: _s(j['day']), session: _s(j['session']), actor: _s(j['actor']), name: _s(j['name']), target: _s(j['target']),
        count: _i(j['count']), firstMs: _i(j['first_ms']), lastMs: _i(j['last_ms']),
        samples: j['samples'] is List ? (j['samples'] as List).map(_s).toList() : const [],
        requestId: _iOrNull(j['request_id']), requestDay: j['request_day'] == null ? null : _s(j['request_day']));
  final String kind, day, session, actor, name, target;
  final int count, firstMs, lastMs;
  final List<String> samples;
  final int? requestId;
  final String? requestDay;
}

class WasteKind {
  const WasteKind({required this.kind, required this.findings, required this.repeatCalls});
  factory WasteKind.fromJson(Map<String, dynamic> j) => WasteKind(kind: _s(j['kind']), findings: _i(j['findings']), repeatCalls: _i(j['repeat_calls']));
  final String kind;
  final int findings, repeatCalls;
}

/// What GET /api/waste answers.
class WasteReport {
  const WasteReport({required this.from, required this.to, required this.repeatReads, required this.repeatFailures, required this.searchLoop, required this.kinds, required this.total, required this.findings, required this.notAvailable});
  factory WasteReport.fromJson(Map<String, dynamic> j) {
    final r = (j['rules'] as Map?)?.cast<String, dynamic>() ?? const {};
    return WasteReport(
      from: _s(j['from']), to: _s(j['to']),
      repeatReads: _i(r['repeat_reads']), repeatFailures: _i(r['repeat_failures']), searchLoop: _i(r['search_loop']),
      kinds: _list(j['kinds']).map(WasteKind.fromJson).toList(),
      total: _i(j['total']),
      findings: _list(j['findings']).map(WasteFinding.fromJson).toList(),
      notAvailable: j['not_available'] is List ? (j['not_available'] as List).map(_s).toList() : const [],
    );
  }
  final String from, to;
  final int repeatReads, repeatFailures, searchLoop, total;
  final List<WasteKind> kinds;
  final List<WasteFinding> findings;
  final List<String> notAvailable;
}

/// One request measured against a task budget.
class BudgetTask {
  const BudgetTask({required this.requestId, required this.requestDay, required this.text, required this.session, required this.used, required this.state, required this.asOfMs});
  factory BudgetTask.fromJson(Map<String, dynamic> j) => BudgetTask(requestId: _i(j['request_id']), requestDay: _s(j['request_day']), text: _s(j['text']), session: _s(j['session']), used: _i(j['used']), state: _s(j['state']), asOfMs: _iOrNull(j['as_of_ms']));
  final int requestId, used;
  final String requestDay, text, session, state;
  final int? asOfMs;
}

/// A configured limit and where it stands. `state` is ok, warn or over; `scope` day or task; `tasks` only for task scope.
class BudgetRow {
  const BudgetRow({required this.name, required this.scope, required this.measure, required this.limit, required this.warnAt, required this.action, required this.used, required this.state, required this.asOfMs, required this.tasks, required this.tasksTotal});
  factory BudgetRow.fromJson(Map<String, dynamic> j) => BudgetRow(
        name: _s(j['name']), scope: _s(j['scope']), measure: _s(j['measure']), limit: _i(j['limit']), warnAt: (j['warn_at'] as num?)?.toDouble() ?? 0.8, action: _s(j['action']),
        used: _iOrNull(j['used']), state: j['state'] == null ? null : _s(j['state']), asOfMs: _iOrNull(j['as_of_ms']),
        tasks: _list(j['tasks']).map(BudgetTask.fromJson).toList(), tasksTotal: _i(j['tasks_total']));
  final String name, scope, measure, action;
  final int limit;
  final double warnAt;
  final int? used, asOfMs;
  final String? state;
  final List<BudgetTask> tasks;
  final int tasksTotal;
}

/// A warning or a refusal the guard recorded.
class BudgetEvent {
  const BudgetEvent({required this.tsMs, required this.session, required this.name, required this.state, required this.used, required this.limit, required this.text});
  factory BudgetEvent.fromJson(Map<String, dynamic> j) => BudgetEvent(tsMs: _i(j['ts_ms']), session: _s(j['session']), name: _s(j['name']), state: _s(j['state']), used: _i(j['used']), limit: _i(j['limit']), text: _s(j['text']));
  final int tsMs, used, limit;
  final String session, name, state, text;
}

/// What GET /api/budgets answers.
class BudgetsReport {
  const BudgetsReport({required this.from, required this.to, required this.file, required this.suggestedFile, required this.budgets, required this.events, required this.eventsTotal, required this.notAvailable});
  factory BudgetsReport.fromJson(Map<String, dynamic> j) => BudgetsReport(
        from: _s(j['from']), to: _s(j['to']), file: j['file'] == null ? null : _s(j['file']), suggestedFile: _s(j['suggested_file']),
        budgets: _list(j['budgets']).map(BudgetRow.fromJson).toList(), events: _list(j['events']).map(BudgetEvent.fromJson).toList(), eventsTotal: _i(j['events_total']),
        notAvailable: j['not_available'] is List ? (j['not_available'] as List).map(_s).toList() : const []);
  final String from, to, suggestedFile;
  final String? file;
  final List<BudgetRow> budgets;
  final List<BudgetEvent> events;
  final int eventsTotal;
  final List<String> notAvailable;
}

/// A generated document: its markdown, and whether it also has a drawing (the DFD).
class DocPayload {
  const DocPayload({required this.kind, required this.title, required this.markdown, required this.hasSvg});
  factory DocPayload.fromJson(Map<String, dynamic> j) => DocPayload(kind: _s(j['kind']), title: _s(j['title']), markdown: _s(j['markdown']), hasSvg: j['svg'] != null);
  final String kind, title, markdown;
  final bool hasSvg;
}

class PluginPanelRef {
  const PluginPanelRef({required this.id, required this.title});
  factory PluginPanelRef.fromJson(Map<String, dynamic> j) => PluginPanelRef(id: _s(j['id']), title: _s(j['title']));
  final String id, title;
}

/// One plugin folder. `status`: enabled, disabled, changed (enabled once, files differ now) or invalid.
class PluginRow {
  const PluginRow({required this.name, required this.version, required this.description, required this.scope, required this.path, required this.status, required this.error, required this.checks, required this.panels, required this.packs, required this.profiles});
  factory PluginRow.fromJson(Map<String, dynamic> j) => PluginRow(
        name: _s(j['name']), version: _s(j['version']), description: j['description'] == null ? null : _s(j['description']), scope: _s(j['scope']), path: _s(j['path']), status: _s(j['status']),
        error: j['error'] == null ? null : _s(j['error']),
        checks: j['checks'] is List ? (j['checks'] as List).map(_s).toList() : const [],
        panels: _list(j['panels']).map(PluginPanelRef.fromJson).toList(),
        packs: j['packs'] == true, profiles: j['profiles'] == true);
  final String name, version, scope, path, status;
  final String? description, error;
  final List<String> checks;
  final List<PluginPanelRef> panels;
  final bool packs, profiles;
}

/// What GET /api/plugins answers.
class PluginsList {
  const PluginsList({required this.items, required this.userDir, required this.projectDir, required this.trustFile});
  factory PluginsList.fromJson(Map<String, dynamic> j) {
    final d = (j['dirs'] as Map?)?.cast<String, dynamic>() ?? const {};
    return PluginsList(items: _list(j['items']).map(PluginRow.fromJson).toList(), userDir: _s(d['user']), projectDir: _s(d['project']), trustFile: _s(j['trust_file']));
  }
  final List<PluginRow> items;
  final String userDir, projectDir, trustFile;
}

/// A table a plugin panel printed.
class PluginTable {
  const PluginTable({required this.title, required this.columns, required this.rows, required this.rowsTotal, required this.note});
  factory PluginTable.fromJson(Map<String, dynamic> j) => PluginTable(
        title: _s(j['title']), columns: j['columns'] is List ? (j['columns'] as List).map(_s).toList() : const [],
        rows: j['rows'] is List ? (j['rows'] as List).map((r) => (r as List).map(_s).toList()).toList() : const [],
        rowsTotal: _i(j['rows_total']), note: j['note'] == null ? null : _s(j['note']));
  final String title;
  final List<String> columns;
  final List<List<String>> rows;
  final int rowsTotal;
  final String? note;
}


/// One call in the network log (a list row: no headers or bodies).
class NetCall {
  const NetCall({required this.id, required this.tsMs, required this.kind, required this.method, required this.path, required this.query, required this.status, required this.ms, required this.reqBytes, required this.respBytes, required this.conn, required this.truncated, required this.note});
  factory NetCall.fromJson(Map<String, dynamic> j) => NetCall(
        id: _i(j['id']),
        tsMs: _i(j['ts_ms']),
        kind: _s(j['kind']),
        method: _s(j['method']),
        path: _s(j['path']),
        query: _s(j['query']),
        status: j['status'] == null ? null : _i(j['status']),
        ms: _i(j['ms']),
        reqBytes: _i(j['req_bytes']),
        respBytes: _i(j['resp_bytes']),
        conn: _s(j['conn']),
        truncated: _i(j['truncated']) != 0,
        note: _s(j['note']),
      );
  final int id, tsMs, ms, reqBytes, respBytes;
  final String kind, method, path, query, conn, note;
  final int? status;
  final bool truncated;
  bool get failed => (status ?? 0) >= 400;
}

class NetPage {
  const NetPage({required this.items, required this.total});
  factory NetPage.fromJson(Map<String, dynamic> j) => NetPage(items: [for (final x in (j['items'] as List? ?? const [])) NetCall.fromJson(x as Map<String, dynamic>)], total: _i(j['total']));
  final List<NetCall> items;

  /// Every call recorded that day, before any filter.
  final int total;
}

/// One call with its headers and bodies (credentials already masked by the core).
class NetDetail {
  const NetDetail({required this.call, required this.reqHeaders, required this.respHeaders, required this.reqBody, required this.respBody});
  factory NetDetail.fromJson(Map<String, dynamic> j) => NetDetail(call: NetCall.fromJson(j), reqHeaders: _s(j['req_headers']), respHeaders: _s(j['resp_headers']), reqBody: _s(j['req_body']), respBody: _s(j['resp_body']));
  final NetCall call;
  final String reqHeaders, respHeaders, reqBody, respBody;
}
