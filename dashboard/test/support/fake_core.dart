import 'dart:convert';

import 'package:transcendence_dashboard/core/config/api_settings.dart';
import 'package:transcendence_dashboard/data/api_client.dart';
import 'package:transcendence_dashboard/data/mirror.dart';
import 'package:transcendence_dashboard/data/providers.dart';
import 'package:transcendence_dashboard/data/repository.dart';
import 'package:hooks_riverpod/misc.dart' show Override;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class MemMirror implements Mirror {
  final entries = <String, MirrorEntry>{};
  @override
  Future<MirrorEntry?> read(String key) async => entries[key];
  @override
  Future<void> write(String key, String json, int atMs) async => entries[key] = MirrorEntry(json, atMs);
}

/// A scripted core with the same JSON shapes as the real one. Records every request.
class FakeCore {
  FakeCore({this.offline = false, this.today = '2026-12-12'});

  bool offline;

  /// What /api/rules answers: 'violations' (default), 'clean', 'none' (no file), 'invalid' (file not TOML), 'empty' (no rules).
  String rulesMode = 'violations';

  /// What /api/hooks/config answers: 'normal', 'connected', 'notfound', 'invalid'. /api/hooks/firings: firingsMode 'normal' or 'empty'.
  String hooksMode = 'normal';
  String firingsMode = 'normal';

  /// What /api/core answers: 'normal', 'stale' (index behind the tree), 'noindex' (nothing built), 'suspect' (hook mapping wrong), 'blocking' (rule errors).
  String coreMode = 'normal';

  /// What /api/day/{d}/code answers: 'normal', 'nogit' (not a repository), 'empty' (no file activity, clean tree).
  String codeMode = 'normal';

  /// What /api/background answers: 'normal', 'empty', 'unconfigured'.
  String backgroundMode = 'normal';

  /// What /api/cost answers: 'normal' (prices, one model unpriced), 'full' (every event priced), 'noprices', 'empty'.
  String costMode = 'normal';

  /// What /api/environment answers: 'normal' (a changed config file, agent edits, a toolchain with no version) or 'quiet'.
  String environmentMode = 'normal';

  /// What /api/agents answers: 'normal' (compactions, retries, a model switch, skills) or 'quiet' (nothing recorded).
  String agentsMode = 'normal';

  /// What /api/waste answers: 'normal' (one finding of each kind) or 'quiet' (nothing flagged).
  String wasteMode = 'normal';

  /// What /api/budgets answers: 'normal' (a day budget over its limit, one near it, a per-request budget), or 'none' (no budget file).
  String budgetsMode = 'normal';

  /// What /api/docs answers: 'normal', or 'empty' (the index is empty, so the project documents are refused).
  String docsMode = 'normal';

  /// What /api/plugins answers: 'normal' (enabled, disabled, changed and invalid plugins), or 'none'.
  String pluginsMode = 'normal';

  /// The saves the dashboard asked for: `kind:format:day`.
  final List<String> saved = [];

  /// What /api/tools answers: 'normal' or 'empty'.
  String toolsMode = 'normal';

  /// What /api/sessions answers: 'normal' (3 sessions), 'one', 'none'.
  String sessionsMode = 'normal';

  /// What /api/history answers: 'normal', 'pending' (oldest commit not analysed yet), 'error' (oldest failed), 'nongit', 'nested', 'empty'.
  String historyMode = 'normal';

  /// Whether /api/security/code answers with an empty index.
  bool emptyCodeIndex = false;

  /// When true the full-text endpoint answers with a server error (lists still work).
  bool failEventDetail = false;
  final String today;
  final requests = <Uri>[];

  /// The network log of [requestsDay].
  static final List<Map<String, dynamic>> netCalls = [
    {'id': 1, 'ts_ms': DateTime(2026, 12, 4, 9, 0, 1).millisecondsSinceEpoch, 'kind': 'hook', 'method': 'UserPromptSubmit', 'path': 'claude-code: ', 'query': '', 'status': 200, 'ms': 4, 'req_bytes': 60, 'resp_bytes': 0, 'conn': '', 'truncated': 0, 'note': 'recorded', 'req_headers': '{}', 'resp_headers': '{}', 'req_body': '{"session_id":"s1","prompt":"hello"}', 'resp_body': ''},
    {'id': 2, 'ts_ms': DateTime(2026, 12, 4, 9, 0, 2).millisecondsSinceEpoch, 'kind': 'http', 'method': 'GET', 'path': '/api/health', 'query': '', 'status': 200, 'ms': 3, 'req_bytes': 0, 'resp_bytes': 40, 'conn': '', 'truncated': 0, 'note': '', 'req_headers': '{"authorization":"Bearer abc123","host":"127.0.0.1:7878"}', 'resp_headers': '{"content-type":"application/json"}', 'req_body': '', 'resp_body': '{"ok":true,"version":"0.1.0","last_event_id":12}'},
    {'id': 3, 'ts_ms': DateTime(2026, 12, 4, 9, 0, 3).millisecondsSinceEpoch, 'kind': 'http', 'method': 'GET', 'path': '/api/nothing', 'query': 'token=abc123', 'status': 404, 'ms': 1, 'req_bytes': 0, 'resp_bytes': 0, 'conn': '', 'truncated': 0, 'note': '', 'req_headers': '{}', 'resp_headers': '{}', 'req_body': '', 'resp_body': ''},
    {'id': 4, 'ts_ms': DateTime(2026, 12, 4, 9, 0, 4).millisecondsSinceEpoch, 'kind': 'ws', 'method': 'SEND', 'path': '/api/stream', 'query': '', 'status': null, 'ms': 0, 'req_bytes': 0, 'resp_bytes': 30, 'conn': 'ws-1', 'truncated': 0, 'note': '', 'req_headers': '{}', 'resp_headers': '{}', 'req_body': '', 'resp_body': '{"id":7,"kind":"prompt"}'},
  ];

  /// Days that have data: 12-12 has 40 events, 12-11 has 450 (so it pages), 12-10 is removed, anything else is empty.
  static const busyDay = '2026-12-11';

  /// 205 events: the newest 200 start in the middle of a prompt's responses.
  static const splitDay = '2026-12-02';
  bool withSplitDay = false;
  static const removedDay = '2026-12-10';

  /// 12-07: reasoning with stored text (one long enough to be cut in lists). 12-06: reasoning the agent never stored.
  static const reasoningDay = '2026-12-07';
  static const unstoredDay = '2026-12-06';
  static final longThought = List.generate(60, (i) => 'step $i weighs the charge parser against the amount type').join('. ');

  List<Map<String, dynamic>> _reasoningEvents(String day) {
    final d = DateTime.parse(day);
    Map<String, dynamic> ev(int id, int min, String kind, {String input = '', String actor = 'agent', int? thinkMs}) => {
          'id': id,
          'uid': 'u$id',
          'ts_ms': DateTime(d.year, d.month, d.day, 14, min).millisecondsSinceEpoch,
          'session': 'sess-abcdef',
          'actor': actor,
          'kind': kind,
          'name': '',
          'project': 'demo',
          'input': input.length > 300 ? input.substring(0, 300) : input,
          'output': '',
          'input_len': input.length,
          'output_len': 0,
          'ok': null,
          'ms': null,
          'tin': 0,
          'tout': 0,
          'tcache': 0,
          'model': 'model-x',
          'source': 'transcript',
          'done': 1,
          'abandoned': 0,
          '_full': input,
          '_think_ms': thinkMs,
        };
    if (day == reasoningDay) {
      return [
        ev(7001, 0, 'prompt', input: 'Why does the charge test fail?', actor: 'user'),
        ev(7002, 1, 'thinking', input: 'The amount arrives as a string, so the parser must convert it first.', thinkMs: 4200),
        ev(7003, 2, 'thinking', thinkMs: 900),
        ev(7004, 3, 'thinking', input: longThought, thinkMs: 18300),
        ev(7005, 4, 'thinking', input: 'Subagent check: the fix matches the spec.', actor: 'subagent:a1b2c3d4e5', thinkMs: 1500),
        ev(7006, 5, 'thinking'),
      ];
    }
    return [
      ev(7101, 0, 'prompt', input: 'Summarise the repo', actor: 'user'),
      ev(7102, 1, 'thinking'),
      ev(7103, 2, 'thinking'),
    ];
  }

  /// 12-04: two scripted requests (a long finished one with a subagent, and one still running).
  static const requestsDay = '2026-12-04';
  static final longPrompt = List.generate(45, (i) => 'requirement $i must hold').join('; ');
  static final longReply = List.generate(40, (i) => 'finding $i is explained here').join('. ');

  List<Map<String, dynamic>> _requestEvents() {
    final d = DateTime.parse(requestsDay);
    var n = 0;
    Map<String, dynamic> ev(int sec, String kind, {String actor = 'agent', String name = '', String input = '', String output = '', bool? ok, int? ms, bool done = true, int tin = 0, int tout = 0, String model = ''}) {
      final id = 8000 + n++;
      return {
        'id': id,
        'uid': 'u$id',
        'ts_ms': DateTime(d.year, d.month, d.day, 16, 0, sec).millisecondsSinceEpoch,
        'session': 'sess-req001',
        'actor': actor,
        'kind': kind,
        'name': name,
        'project': '/work/payments-app',
        'input': input.length > 300 ? input.substring(0, 300) : input,
        'output': output.length > 300 ? output.substring(0, 300) : output,
        'input_len': input.length,
        'output_len': output.length,
        'ok': ok == null ? null : (ok ? 1 : 0),
        'ms': ms,
        'tin': tin,
        'tout': tout,
        'tcache': 0,
        'model': model,
        'source': 'transcript',
        'done': done ? 1 : 0,
        'abandoned': 0,
        '_full': input,
        '_full_out': output,
      };
    }

    return [
      ev(0, 'prompt', actor: 'user', input: longPrompt),
      ev(2, 'thinking', input: 'Start with the failing test, then the parser.'),
      ev(4, 'tool_call', name: 'Grep', input: 'pattern: parseAmount', ok: true, ms: 40),
      ev(6, 'tool_call', name: 'Bash', input: 'flutter test charge_test.dart', ok: false, ms: 3800, output: 'Expected 12.5, got 12'),
      ev(9, 'agent_start', actor: 'subagent:a1b2c3d4e5', name: 'SubagentStart'),
      ev(11, 'tool_call', actor: 'subagent:a1b2c3d4e5', name: 'Read', input: 'src/charge.dart', ok: true, ms: 12),
      ev(15, 'tool_call', name: 'Edit', input: 'src/charge.dart', ok: true, ms: 9),
      ev(20, 'assistant_text', output: longReply, tin: 1200, tout: 400, model: 'model-x'),
      ev(120, 'prompt', actor: 'user', input: 'Now run the whole suite'),
      ev(122, 'tool_call', name: 'Bash', input: 'flutter test', done: false),
    ];
  }

  /// Splits a day's events into requests the way the core does: a prompt and everything up to the next prompt.
  List<List<Map<String, dynamic>>> _windows(List<Map<String, dynamic>> all) {
    final out = <List<Map<String, dynamic>>>[];
    for (final e in all) {
      if (e['kind'] == 'prompt') {
        out.add([e]);
      } else if (out.isNotEmpty) {
        out.last.add(e);
      }
    }
    return out;
  }

  Map<String, dynamic> _summary(List<Map<String, dynamic>> w) {
    int sum(String k) => w.fold<int>(0, (a, e) => a + ((e[k] as int?) ?? 0));
    final replies = w.where((e) => e['kind'] == 'assistant_text' && e['actor'] == 'agent').toList();
    final models = w.where((e) => (e['model'] as String).isNotEmpty).toList();
    final p = w.first;
    return {
      'id': p['id'],
      'ts_ms': p['ts_ms'],
      'day': p['day'],
      'session': p['session'],
      'project': p['project'],
      'prompt': p['input'],
      'prompt_len': (p['input_len'] as int?) ?? (p['input'] as String).length,
      'events': w.length,
      'tool_calls': w.where((e) => e['kind'] == 'tool_call').length,
      'errors': w.where((e) => e['ok'] == 0).length,
      'abandoned': 0,
      'thinking': w.where((e) => e['kind'] == 'thinking').length,
      'subagents': w.where((e) => (e['actor'] as String).startsWith('subagent')).map((e) => e['actor']).toSet().length,
      'replies': replies.length,
      'tokens_in': sum('tin'),
      'tokens_out': sum('tout'),
      'tokens_cache': 0,
      'end_ms': w.last['ts_ms'],
      'running': w.where((e) => e['done'] == 0).length,
      'reply': replies.isEmpty ? null : replies.last['output'],
      'reply_len': replies.isEmpty ? 0 : ((replies.last['output_len'] as int?) ?? (replies.last['output'] as String).length),
      'model': models.isEmpty ? null : models.last['model'],
    };
  }

  static int countOf(String day) => day == requestsDay ? 10 : day == reasoningDay ? 6 : (day == unstoredDay ? 3 : _plainCount(day));

  static int _plainCount(String day) => day == '2026-12-12' ? 40 : (day == busyDay ? 450 : (day == splitDay ? 205 : 0));

  List<Map<String, dynamic>> eventsOf(String day) {
    if (day == reasoningDay || day == unstoredDay) return _reasoningEvents(day);
    if (day == requestsDay) return _requestEvents();
    final d = DateTime.parse(day);
    final n = countOf(day);
    return [
      for (var i = 0; i < n; i++)
        {
          'id': (day == busyDay ? 1000 : 5000) + i,
          'uid': 'u$day$i',
          'ts_ms': DateTime(d.year, d.month, d.day, 9).millisecondsSinceEpoch + i * 60000,
          'session': 'sess-abcdef',
          'actor': i % 10 == 0 ? 'user' : (i % 7 == 0 ? 'subagent:a1b2c3d4e5' : 'agent'),
          'kind': i % 10 == 0 ? 'prompt' : 'tool_call',
          'name': i % 10 == 0 ? '' : (i % 3 == 0 ? 'Bash' : 'Read'),
          'project': 'demo',
          'input': i % 10 == 0 ? 'question $i' : 'command $i',
          'output': '',
          'ok': i % 10 == 0 ? null : (i % 25 == 3 ? 0 : 1),
          'ms': 12 + i,
          'tin': 0,
          'tout': 0,
          'tcache': 0,
          'model': '',
          'source': 'hook',
          'done': 1,
          'abandoned': 0,
        },
    ];
  }

  static Map<String, dynamic> _public(Map<String, dynamic> e) => {for (final k in e.keys) if (!k.startsWith('_')) k: e[k]};

  http.Response _json(Object o) => http.Response(jsonEncode(o), 200, headers: {'content-type': 'application/json'});

  Future<http.Response> handle(http.Request r) async {
    if (offline) throw http.ClientException('refused');
    requests.add(r.url);
    final path = r.url.path;
    final q = r.url.queryParameters;
    if (path == '/api/health') return _json({'ok': true, 'last_event_id': 0});
    if (path == '/api/calendar') {
      return _json({
        'removed_days': [removedDay, '2026-12-01'],
        'items': [
          if (withSplitDay) {'day': splitDay, 'events': 205, 'tokens': 1000, 'errors': 0},
          {'day': busyDay, 'events': 450, 'tokens': 120000, 'errors': 18},
          {'day': '2026-12-12', 'events': 40, 'tokens': 9000, 'errors': 1},
          {'day': '2026-12-05', 'events': 4, 'tokens': 100, 'errors': 0},
        ],
      });
    }
    final cod = RegExp(r'^/api/day/(\d{4}-\d{2}-\d{2})/code$').firstMatch(path);
    if (cod != null) {
      final day = cod.group(1)!;
      final d = DateTime.parse(day);
      int at(int h, int m) => DateTime(d.year, d.month, d.day, h, m).millisecondsSinceEpoch;
      final git = codeMode == 'nogit'
          ? {'available': false, 'supported': false, 'reason': 'not a git repository', 'commits': [], 'working': null}
          : {
              'available': true,
              'supported': true,
              'branch': 'main',
              'head': 'c0ffee1',
              'commits': codeMode == 'empty'
                  ? []
                  : [
                      {
                        'sha': 'c0ffee1aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
                        'ts_ms': at(15, 40),
                        'author': 'dev',
                        'subject': 'Add retry to the payment client',
                        'files': 2,
                        'ins': 31,
                        'del': 4,
                        'items': [
                          {'path': 'lib/pay.dart', 'ins': 30, 'del': 4},
                          {'path': 'assets/logo.png', 'ins': null, 'del': null},
                        ],
                      },
                    ],
              'working': codeMode == 'empty'
                  ? {'count': 0, 'ins': 0, 'del': 0, 'items': [], 'truncated': false}
                  : {
                      'count': 2,
                      'ins': 9,
                      'del': 1,
                      'truncated': false,
                      'items': [
                        {'path': 'lib/auth.dart', 'status': 'modified', 'ins': 8, 'del': 1},
                        {'path': 'notes.md', 'status': 'untracked', 'ins': null, 'del': null},
                      ],
                    },
            };
      return _json({
        'day': day,
        'git': git,
        'actors_total': codeMode == 'empty' ? 0 : 2,
        'actors': codeMode == 'empty'
            ? []
            : [
                {
                  'actor': 'main',
                  'reads': 2,
                  'changes': 3,
                  'truncated': false,
                  'files': [
                    {'path': 'lib/auth.dart', 'in_project': true, 'reads': 1, 'writes': 2, 'last_ms': at(15, 30), 'state': codeMode == 'nogit' ? null : 'uncommitted'},
                    {'path': 'lib/pay.dart', 'in_project': true, 'reads': 0, 'writes': 1, 'last_ms': at(15, 20), 'state': codeMode == 'nogit' ? null : 'committed'},
                    {'path': 'lib/old.dart', 'in_project': true, 'reads': 0, 'writes': 1, 'last_ms': at(15, 10), 'state': codeMode == 'nogit' ? null : 'no_difference'},
                    {'path': '/etc/hosts', 'in_project': false, 'reads': 1, 'writes': 0, 'last_ms': at(14, 0), 'state': null},
                  ],
                },
                {
                  'actor': 'subagent:explore',
                  'reads': 1,
                  'changes': 0,
                  'truncated': false,
                  'files': [
                    {'path': 'lib/main.dart', 'in_project': true, 'reads': 1, 'writes': 0, 'last_ms': at(14, 5), 'state': null},
                  ],
                },
              ],
        'totals': {'files_read': codeMode == 'empty' ? 0 : 3, 'files_changed': codeMode == 'empty' ? 0 : 3, 'outside_project': codeMode == 'empty' ? 0 : 1, 'changed_agents_uncommitted': codeMode == 'empty' ? 0 : 1},
      });
    }
    final rad = RegExp(r'^/api/day/(\d{4}-\d{2}-\d{2})/radar$').firstMatch(path);
    if (rad != null) {
      final day = rad.group(1)!;
      final busy = day == busyDay;
      final names = [
        for (var i = 0; i < 18; i++) 'lib/ui/screen$i.dart',
        for (var i = 0; i < 14; i++) 'lib/data/repo$i.dart',
        for (var i = 0; i < 9; i++) 'lib/core/util$i.dart',
        'main.dart',
      ];
      final reads = {'lib/ui/screen3.dart': 4, 'lib/ui/screen4.dart': 1, 'lib/core/util2.dart': 2};
      final writes = {'lib/data/repo1.dart': 3, 'lib/ui/screen3.dart': 1};
      return _json({
        'day': day,
        'files_indexed': emptyCodeIndex ? 0 : names.length,
        'nodes': emptyCodeIndex
            ? []
            : [
                for (var i = 0; i < names.length; i++)
                  {
                    'path': names[i],
                    'lang': 'dart',
                    'lines': 40 + i * 53 % 700,
                    'symbols': 2 + i % 9,
                    'reads': busy ? reads[names[i]] ?? 0 : 0,
                    'writes': busy ? writes[names[i]] ?? 0 : 0,
                    'last_ms': busy && (reads.containsKey(names[i]) || writes.containsKey(names[i])) ? DateTime(2026, 12, 11, 14, 5).millisecondsSinceEpoch : null,
                  },
              ],
        'edges': emptyCodeIndex
            ? []
            : [
                for (var i = 0; i < 18; i++) {'from': 'lib/ui/screen$i.dart', 'to': 'lib/data/repo${i % 14}.dart', 'weight': 1 + i % 4, 'trust': i % 5 == 0 ? '~' : 'parsed'},
                for (var i = 0; i < 14; i++) {'from': 'lib/data/repo$i.dart', 'to': 'lib/core/util${i % 9}.dart', 'weight': 2, 'trust': 'parsed'},
                {'from': 'main.dart', 'to': 'lib/ui/screen0.dart', 'weight': 1, 'trust': 'parsed'},
              ],
        'truncated': false,
        'touched': busy ? 4 : 0,
        'touched_outside_root': busy ? 2 : 0,
        'touched_not_indexed': busy ? 1 : 0,
      });
    }
    if (path == '/api/security/code') {
      Map<String, dynamic> tag(String n, List<String> w, int sy, int f, List<List<Object>> ex) => {
            'tag': n,
            'words': w,
            'symbols': sy,
            'files': f,
            'trust': 'inferred',
            'examples': [for (final e in ex) {'file': e[0], 'line': e[1], 'name': e[2], 'kind': 'function'}],
          };
      return _json({
        'files_indexed': emptyCodeIndex ? 0 : 212,
        'tags': emptyCodeIndex
            ? []
            : [
                tag('card', ['card', 'pan', 'cvv'], 6, 3, [['lib/pay/card.dart', 12, 'cardNumber'], ['lib/pay/card.dart', 30, 'maskPan']]),
                tag('credential', ['password', 'secret'], 0, 0, []),
              ],
      });
    }
    final sec = RegExp(r'^/api/day/(\d{4}-\d{2}-\d{2})/security$').firstMatch(path);
    if (sec != null) {
      final day = sec.group(1)!;
      final empty = eventsOf(day).isEmpty;
      final plain = day == '2026-12-12';
      Map<String, dynamic> hit(int id, int ts, String tool, Map<String, Object> more) => {'id': id, 'ts_ms': ts, 'actor': 'agent', 'tool': tool, ...more};
      final t0 = DateTime(2026, 12, 12, 9, 30).millisecondsSinceEpoch;
      return _json({
        'day': day,
        'events': empty ? 0 : 450,
        'tool_calls': empty ? 0 : 130,
        'redactions': {
          'events': empty || plain ? 0 : 3,
          'total': empty || plain ? 0 : 4,
          'by_pattern': empty || plain ? [] : [{'name': 'assignment-secret', 'count': 3}, {'name': 'jwt', 'count': 1}],
          'recent': [],
        },
        'sensitive_paths': {
          'count': empty || plain ? 0 : 250,
          'items': empty || plain ? [] : [hit(1, t0, 'Read', {'pattern': 'env-file', 'input': '{"file_path":"/work/payments-app/.env"}', 'ok': 1}), hit(2, t0 + 60000, 'Bash', {'pattern': 'private-key-file', 'input': '{"command":"cat ~/.ssh/id_rsa"}', 'ok': 1})],
        },
        'outside_project': {'count': empty || plain ? 0 : 1, 'items': empty || plain ? [] : [hit(3, t0 + 120000, 'Read', {'path': '/etc/hosts', 'project': '/work/payments-app'})]},
        'never_reported': {'count': empty || plain ? 0 : 1, 'items': empty || plain ? [] : [hit(4, t0 + 180000, 'Bash', {'input': '{"command":"rm -rf build"}'})]},
        'failed_calls': empty ? 0 : 9,
        'limits': ['shell commands are matched for sensitive names but their paths are not resolved, so outside-project checks cover file tools only'],
      });
    }
    if (path == '/api/core') {
      final noIndex = coreMode == 'noindex';
      final d = DateTime.parse(requestsDay);
      int at(int h) => DateTime(d.year, d.month, d.day, h).millisecondsSinceEpoch;
      return _json({
        'version': '0.3.0',
        'port': 7676,
        'root': '/home/dev/shop',
        'home': '/home/dev/.transcendence',
        'events': {
          'path': '/home/dev/.transcendence/events.db',
          'bytes': 2411520,
          'events': noIndex ? 0 : 5120,
          'days': noIndex ? 0 : 12,
          'removed_days': 3,
          'running': 1,
          'hook_firings': 120,
          'first_ms': noIndex ? null : at(8),
          'last_ms': noIndex ? null : at(16),
          'hook_mapping': coreMode == 'suspect'
              ? {'hook_events': 40, 'status': 'mapping suspect', 'problems': ['3 hook events have an empty payload.tool_id: that profile field name does not match the payload'], 'payload_keys_seen': ['session_id', 'tool_name']}
              : noIndex
                  ? {'hook_events': 0, 'status': 'no hook events yet', 'problems': [], 'payload_keys_seen': []}
                  : {'hook_events': 40, 'status': 'ok', 'problems': [], 'payload_keys_seen': ['prompt', 'session_id', 'tool_name']},
        },
        'index': noIndex
            ? {'present': false, 'path': '/home/dev/shop/.transcendence/index.db'}
            : {
                'present': true,
                'path': '/home/dev/shop/.transcendence/index.db',
                'bytes': 868352,
                'updated_ms': at(15),
                'schema': 2,
                'files': 214,
                'symbols': 1830,
                'edges': 5400,
                'resolved': 4050,
                'ambiguous': 270,
                'resolved_pct': 75.0,
                'ambiguous_pct': 5.0,
                'missing_on_disk': coreMode == 'stale' ? 4 : 0,
                'languages': [
                  {'lang': 'dart', 'files': 150, 'lines': 21000},
                  {'lang': 'rust', 'files': 64, 'lines': 9800},
                ],
              },
        'history': noIndex ? {'present': false, 'path': '/home/dev/shop/.transcendence/history.db'} : {'present': true, 'path': '/home/dev/shop/.transcendence/history.db', 'bytes': 53248, 'snapshots': 20},
        'rules': noIndex
            ? {'configured': false, 'path': '/home/dev/shop/.transcendence/rules.toml', 'rules': 0}
            : {'configured': true, 'path': '/home/dev/shop/.transcendence/rules.toml', 'error': null, 'rules': 4, 'errors': coreMode == 'blocking' ? 2 : 0, 'warnings': 1, 'broken': 0, 'files_checked': 214},
        'not_tracked': ['cache hit rate: the core keeps no hit counter for its caches, so none is shown'],
      });
    }
    if (path == '/api/background') {
      final to = r.url.queryParameters['to']!;
      final d = DateTime.parse(requestsDay);
      int at(int h, int m) => DateTime(d.year, d.month, d.day, h, m).millisecondsSinceEpoch;
      if (backgroundMode == 'unconfigured') return _json({'from': to, 'to': to, 'days': 7, 'configured': false, 'total': 0, 'tasks': [], 'unmatched': [], 'by_status': {}, 'by_tool': [], 'subagent_tokens': 0});
      if (backgroundMode == 'empty') return _json({'from': to, 'to': to, 'days': 7, 'configured': true, 'total': 0, 'tasks': [], 'unmatched': [], 'unmatched_total': 0, 'by_status': {}, 'by_tool': [], 'subagent_tokens': 0});
      return _json({
        'from': to,
        'to': to,
        'days': 7,
        'configured': true,
        'total': 4,
        'by_status': {'completed': 1, 'failed': 1, 'no_notice': 1, 'killed': 1},
        'by_tool': [
          {'tool': 'Agent', 'count': 2},
          {'tool': 'Bash', 'count': 2},
        ],
        'subagent_tokens': 21014,
        'unmatched_total': 1,
        'unmatched': [
          {'ts_ms': at(9, 0), 'day': requestsDay, 'session': 's1', 'task_id': 'old1', 'status': 'completed', 'summary': 'Agent "audit" finished', 'tokens': null},
        ],
        'tasks': [
          {'id': 9001, 'tool': 'Agent', 'actor': 'main', 'session': 's1', 'started_ms': at(15, 0), 'day': requestsDay, 'what': 'Reply with done', 'status': 'completed', 'task_id': 'a1', 'summary': 'Agent "Reply with done" finished', 'output_file': '/tmp/a1.output', 'notice_ms': at(15, 1), 'waited_ms': 60000, 'reported_ms': 907, 'tokens': 21014, 'tool_uses': 0, 'notices': 1, 'request_id': 8000, 'request_day': requestsDay},
          {'id': 9002, 'tool': 'Bash', 'actor': 'main', 'session': 's1', 'started_ms': at(14, 0), 'day': requestsDay, 'what': 'npm run build', 'status': 'failed', 'task_id': 'b1', 'summary': 'Background command failed', 'output_file': null, 'notice_ms': at(14, 5), 'waited_ms': 300000, 'reported_ms': null, 'tokens': null, 'tool_uses': null, 'notices': 1, 'request_id': null, 'request_day': null},
          {'id': 9003, 'tool': 'Bash', 'actor': 'main', 'session': 's1', 'started_ms': at(13, 0), 'day': requestsDay, 'what': 'tail -f server.log', 'status': 'no_notice', 'task_id': null, 'summary': null, 'output_file': null, 'notice_ms': null, 'waited_ms': null, 'reported_ms': null, 'tokens': null, 'tool_uses': null, 'notices': 0, 'request_id': 8000, 'request_day': requestsDay},
          {'id': 9004, 'tool': 'Agent', 'actor': 'main', 'session': 's1', 'started_ms': at(12, 0), 'day': requestsDay, 'what': 'explore', 'status': 'killed', 'task_id': 'k1', 'summary': 'Agent stopped', 'output_file': null, 'notice_ms': at(12, 2), 'waited_ms': 120000, 'reported_ms': null, 'tokens': null, 'tool_uses': null, 'notices': 1, 'request_id': null, 'request_day': null},
        ],
      });
    }
    if (path == '/api/plugins') {
      final none = pluginsMode == 'none';
      return _json({
        'api': 1,
        'trust_file': '/home/u/.transcendence/plugins.toml',
        'dirs': {'user': '/home/u/.transcendence/plugins', 'project': '/p/.transcendence/plugins'},
        'items': none ? [] : [
          {'name': 'language-mix', 'version': '1.0.0', 'description': 'A table of how many files each language has', 'scope': 'user', 'path': '/home/u/.transcendence/plugins/language-mix', 'status': 'enabled', 'checks': [], 'panels': [{'id': 'mix', 'title': 'Language mix'}, {'id': 'broken', 'title': 'Broken panel'}], 'packs': false, 'profiles': false},
          {'name': 'stale-backups', 'version': '1.0.0', 'description': 'Flags backup files', 'scope': 'project', 'path': '/p/.transcendence/plugins/stale-backups', 'status': 'disabled', 'checks': ['no-backups'], 'panels': [], 'packs': false, 'profiles': false},
          {'name': 'more', 'version': '0.2.0', 'description': null, 'scope': 'private', 'path': '/priv/more', 'status': 'changed', 'checks': [], 'panels': [], 'packs': true, 'profiles': true},
          {'name': 'bad', 'scope': 'user', 'path': '/home/u/.transcendence/plugins/bad', 'status': 'invalid', 'error': 'it was written for plugin api 2, this transcendence speaks 1', 'checks': [], 'panels': []},
        ],
      });
    }
    if (path.startsWith('/api/plugins/')) {
      if (path.endsWith('/broken')) return http.Response(jsonEncode({'error': 'sh exited with 3: disk on fire'}), 400, headers: {'content-type': 'application/json'});
      return _json({'title': 'Language mix', 'columns': ['Language', 'Files', 'Lines'], 'rows': [['python', '12', '900'], ['rust', '3', '400']], 'rows_total': 5, 'note': 'Counted from the index.'});
    }
    if (path.startsWith('/api/docs/')) {
      final kind = path.substring('/api/docs/'.length);
      final day = r.url.queryParameters['day'];
      if (r.method == 'POST') {
        saved.add('$kind:${r.url.queryParameters['format']}:${day ?? ''}');
        return _json({'path': '/p/.transcendence/docs/$kind${day == null ? '' : '-$day'}.${r.url.queryParameters['format']}'});
      }
      if (docsMode == 'empty' && kind != 'day') return http.Response(jsonEncode({'error': 'the code index is empty: run `transcendence analyze` first'}), 400, headers: {'content-type': 'application/json'});
      if (kind == 'day' && day == '2026-12-01') return http.Response(jsonEncode({'error': 'nothing was recorded on 2026-12-01'}), 400, headers: {'content-type': 'application/json'});
      final title = {'srs': 'Software Requirements Specification', 'frd': 'Functional Requirements Document', 'dfd': 'Data Flow Diagram', 'day': 'Agent activity report, $day'}[kind] ?? kind;
      final md = '# Demo: $title\n\n- Document: ${kind.toUpperCase()}\n- Generated: 2026-12-12 11:30\n\nDerived items say where they come from. Stated items are marked *stated*.\n\n## 1. Scope\n\n12 product files and `3` components, **none** unclear.\n\n| Component | Files | Note |\n|---|---|---|\n| `app/billing` | 2 | pays \\| refunds |\n| `app/api` | 1 | none |\n\n## 2. Not derivable from code\n\n- Business purpose.\n- Performance targets.\n';
      return _json({'kind': kind, 'title': title, 'markdown': md, 'svg': kind == 'dfd' ? '<svg/>' : null, 'html': '<html></html>'});
    }
    if (path == '/api/budgets') {
      final to = r.url.queryParameters['to']!;
      final none = budgetsMode == 'none';
      int at(int h, int m) => DateTime(2026, 12, 12, h, m).millisecondsSinceEpoch;
      return _json({
        'from': to,
        'to': to,
        'days': 7,
        'file': none ? null : '/p/.transcendence/budget.toml',
        'suggested_file': '/p/.transcendence/budget.toml',
        'budgets': none ? [] : [
          {'name': 'daily tokens', 'scope': 'day', 'measure': 'tokens', 'limit': 2000000, 'warn_at': 0.8, 'action': 'block', 'used': 2100000, 'state': 'over', 'as_of_ms': at(11, 20)},
          {'name': 'daily calls', 'scope': 'day', 'measure': 'tool_calls', 'limit': 500, 'warn_at': 0.8, 'action': 'warn', 'used': 430, 'state': 'warn', 'as_of_ms': null},
          {
            'name': 'per request', 'scope': 'task', 'measure': 'tool_calls', 'limit': 50, 'warn_at': 0.8, 'action': 'block',
            'tasks': [
              {'request_id': 5, 'request_day': to, 'text': 'refactor the parser', 'session': 'abcdef123456', 'used': 61, 'state': 'over', 'as_of_ms': null},
              {'request_id': 4, 'request_day': to, 'text': 'fix the test', 'session': 'abcdef123456', 'used': 12, 'state': 'ok', 'as_of_ms': null},
            ],
            'tasks_total': 14,
          },
        ],
        'events': none ? [] : [
          {'ts_ms': at(11, 22), 'day': to, 'session': 'abcdef123456', 'name': 'daily tokens', 'state': 'block', 'used': 2100000, 'limit': 2000000, 'scope': 'day', 'measure': 'tokens', 'text': "Transcendence budget 'daily tokens' reached: 2100000 of 2000000 tokens used today."},
          {'ts_ms': at(10, 0), 'day': to, 'session': 'abcdef123456', 'name': 'daily calls', 'state': 'warn', 'used': 400, 'limit': 500, 'scope': 'day', 'measure': 'tool_calls', 'text': "Transcendence budget 'daily calls': 400 of 500 tool calls used today (80% warning)."},
        ],
        'events_total': none ? 0 : 6,
        'not_available': ['Money budgets: spend needs prices for every model used, so only tokens and tool calls can be limited.', 'Token counts are as of the last transcript import; a token budget can overshoot until the next import.'],
      });
    }
    if (path == '/api/waste') {
      final to = r.url.queryParameters['to']!;
      final quiet = wasteMode == 'quiet';
      int at(int h, int m) => DateTime(2026, 12, 12, h, m).millisecondsSinceEpoch;
      return _json({
        'from': to,
        'to': to,
        'days': 7,
        'rules': {'repeat_reads': 3, 'repeat_failures': 3, 'search_loop': 5, 'search_tools': ['Grep', 'Glob'], 'read_tools': ['Read'], 'write_tools': ['Edit']},
        'kinds': [
          {'kind': 'repeated_read', 'findings': quiet ? 0 : 5, 'repeat_calls': quiet ? 0 : 12},
          {'kind': 'repeated_failure', 'findings': quiet ? 0 : 1, 'repeat_calls': quiet ? 0 : 2},
          {'kind': 'search_loop', 'findings': quiet ? 0 : 1, 'repeat_calls': quiet ? 0 : 6},
        ],
        'total': quiet ? 0 : 7,
        'findings': quiet ? [] : [
          {'kind': 'search_loop', 'day': to, 'session': 'abcdef123456', 'actor': 'agent', 'name': 'Grep', 'target': '6 searches in a row', 'count': 6, 'first_ms': at(11, 0), 'last_ms': at(11, 5), 'samples': ['Grep: foo0', 'Grep: foo1', 'Glob: *.rs'], 'request_id': 5, 'request_day': to},
          {'kind': 'repeated_failure', 'day': to, 'session': 'abcdef123456', 'actor': 'subagent:x1', 'name': 'Bash', 'target': 'Bash: cargo test', 'count': 3, 'first_ms': at(10, 0), 'last_ms': at(10, 3), 'samples': [], 'request_id': null, 'request_day': null},
          {'kind': 'repeated_read', 'day': to, 'session': 'abcdef123456', 'actor': 'agent', 'name': 'Read', 'target': '/p/lib/a_very_long_path/that/keeps/going/and/going/for/a_file_that_was_read_again.dart', 'count': 4, 'first_ms': at(9, 0), 'last_ms': at(9, 30), 'samples': [], 'request_id': 4, 'request_day': to},
        ],
        'not_available': ['Tokens or time lost to a repeat: the log holds the number of calls, not the size of each result.', 'Stopping an agent: this only reports; no call is blocked.'],
      });
    }
    if (path == '/api/agents') {
      final to = r.url.queryParameters['to']!;
      final quiet = agentsMode == 'quiet';
      int at(int h, int m) => DateTime(2026, 12, 12, h, m).millisecondsSinceEpoch;
      return _json({
        'from': to,
        'to': to,
        'days': 7,
        'models': quiet ? [] : [
          {'model': 'model-a', 'requests': 40, 'tokens_in': 120000, 'tokens_out': 30000, 'tokens_cache': 4000000},
          {'model': 'model-b', 'requests': 5, 'tokens_in': 900, 'tokens_out': 400, 'tokens_cache': 0},
        ],
        'actors': quiet ? [] : [
          {'session': 'abcdef123456', 'actor': 'agent', 'agent_type': null, 'requests': 45, 'models': ['model-a', 'model-b'], 'context': {'max': 366956, 'last': 120000, 'avg': 200000}, 'compactions': 2, 'retries': 3, 'tool_calls': 60, 'failed_calls': 4, 'skills': [{'name': 'run', 'uses': 2}]},
          {'session': 'abcdef123456', 'actor': 'subagent:x1', 'agent_type': 'Explore', 'requests': 5, 'models': ['model-b'], 'context': {'max': 30000, 'last': 30000, 'avg': 20000}, 'compactions': 0, 'retries': 0, 'tool_calls': 9, 'failed_calls': 0, 'skills': []},
          {'session': 'abcdef123456', 'actor': 'subagent:x2', 'agent_type': null, 'requests': 0, 'models': [], 'context': {'max': 0, 'last': 0, 'avg': 0}, 'compactions': 0, 'retries': 0, 'tool_calls': 2, 'failed_calls': 0, 'skills': []},
        ],
        'actors_total': quiet ? 0 : 3,
        'skills': quiet ? [] : [
          {'name': 'run', 'uses': 2, 'last_ms': at(10, 0)},
          {'name': 'figma:use', 'uses': 1, 'last_ms': at(9, 0)},
        ],
        'compactions': quiet ? [] : [
          {'ts_ms': at(11, 0), 'day': to, 'session': 'abcdef123456', 'actor': 'agent', 'trigger': 'auto', 'pre_tokens': 239209, 'post_tokens': 19093, 'duration_ms': 470},
          {'ts_ms': at(8, 0), 'day': to, 'session': 'abcdef123456', 'actor': 'agent', 'trigger': 'manual', 'pre_tokens': null, 'post_tokens': null, 'duration_ms': null},
        ],
        'compactions_total': quiet ? 0 : 5,
        'retries': {
          'total': quiet ? 0 : 7,
          'by_source': quiet ? [] : [{'source': 'connection_retry', 'count': 7}],
          'latest': quiet ? [] : [
            {'ts_ms': at(11, 5), 'session': 'abcdef123456', 'actor': 'agent', 'attempt': 2, 'max': 10, 'wait_ms': 900, 'source': 'connection_retry', 'message': 'Connection error.'},
            {'ts_ms': at(11, 4), 'session': 'abcdef123456', 'actor': 'agent', 'attempt': null, 'max': null, 'wait_ms': null, 'source': 'connection_retry', 'message': ''},
          ],
        },
        'fallbacks': quiet ? [] : [
          {'ts_ms': at(10, 30), 'session': 'abcdef123456', 'from': 'model-b', 'to': 'model-a', 'trigger': 'refusal', 'scope': 'session'},
        ],
        'refusals': quiet ? 0 : 2,
        'permission_modes': quiet ? [] : [
          {'mode': 'default', 'events': 30, 'last_ms': at(11, 0)},
          {'mode': 'bypassPermissions', 'events': 2, 'last_ms': at(9, 0)},
        ],
        'instructions': [
          {'path': '/home/u/.claude/CLAUDE.md', 'scope': 'user', 'exists': true, 'bytes': 2048, 'modified_ms': at(7, 0)},
          {'path': '/p/CLAUDE.md', 'scope': 'project', 'exists': false, 'bytes': null, 'modified_ms': null},
        ],
        'memory': {
          'pattern': '/home/u/.claude/projects/-p/memory/*.md',
          'files': quiet ? [] : [
            {'path': '/home/u/.claude/projects/-p/memory/note.md', 'scope': 'memory', 'exists': true, 'bytes': 300, 'modified_ms': at(6, 0)},
          ],
        },
        'not_available': ['which instruction files an agent actually loaded for a request: only the files that exist are listed'],
      });
    }
    if (path == '/api/environment') {
      final to = r.url.queryParameters['to']!;
      final quiet = environmentMode == 'quiet';
      int at(int h, int m) => DateTime(2026, 12, 12, h, m).millisecondsSinceEpoch;
      return _json({
        'from': to,
        'to': to,
        'days': 7,
        'toolchains': [
          {'name': 'Rust', 'manifests': ['Cargo.toml'], 'version': 'rustc 1.90.0 (abc 2026-01-01)', 'version_error': null, 'runs': 12, 'last_ms': at(11, 20), 'in_project': true},
          {'name': 'Dart / Flutter', 'manifests': ['pubspec.yaml'], 'version': null, 'version_error': 'no answer within 3 seconds', 'runs': 0, 'last_ms': null, 'in_project': true},
          {'name': 'Git', 'manifests': [], 'version': 'git version 2.50.0', 'version_error': null, 'runs': 7, 'last_ms': at(11, 5), 'in_project': false},
          {'name': 'Node', 'manifests': [], 'version': null, 'version_error': null, 'runs': 2, 'last_ms': at(9, 40), 'in_project': false},
        ],
        'shell_calls': 31,
        'other_commands': [
          {'name': 'make', 'runs': 4},
          {'name': 'ls', 'runs': 3}
        ],
        'other_total': quiet ? 2 : 20,
        'config': [
          {'path': '/home/u/.claude/settings.json', 'scope': 'user', 'exists': true, 'bytes': 2048, 'modified_ms': at(10, 0), 'watching_since_ms': at(8, 0), 'changes': quiet ? 0 : 2, 'history': quiet ? [] : [{'seen_ms': at(10, 1), 'bytes': 2048}, {'seen_ms': at(9, 0), 'bytes': 1900}], 'removed_since_watched': false},
          {'path': '/p/CLAUDE.md', 'scope': 'project', 'exists': true, 'bytes': 300, 'modified_ms': at(7, 0), 'watching_since_ms': at(8, 0), 'changes': 0, 'history': [], 'removed_since_watched': false},
          {'path': '/p/.mcp.json', 'scope': 'project', 'exists': false, 'bytes': null, 'modified_ms': null, 'watching_since_ms': null, 'changes': 0, 'history': [], 'removed_since_watched': false},
          {'path': '/p/.claude/settings.local.json', 'scope': 'project', 'exists': false, 'bytes': null, 'modified_ms': null, 'watching_since_ms': at(8, 0), 'changes': 1, 'history': [], 'removed_since_watched': true},
        ],
        'edits': quiet
            ? []
            : [
                {'ts_ms': at(10, 0), 'day': to, 'path': '/home/u/.claude/settings.json', 'tool': 'Edit', 'actor': 'main', 'session': 's1', 'request_id': 5, 'request_day': to},
                {'ts_ms': at(9, 30), 'day': to, 'path': '/p/CLAUDE.md', 'tool': 'Write', 'actor': 'sub1', 'session': 's1', 'request_id': null, 'request_day': null},
              ],
        'edits_total': quiet ? 0 : 5,
        'not_available': ['when a config file changed outside an agent: Transcendence only sees that its content differs from the last time it looked', 'what changed inside a config file: only its size and hash are kept, never its content'],
      });
    }
    if (path == '/api/cost') {
      final to = r.url.queryParameters['to']!;
      final noPrices = costMode == 'noprices';
      final full = costMode == 'full';
      Map<String, dynamic> sum(int i, int o, int c, int e, double? spend, int unpriced) => {'tokens_in': i, 'tokens_out': o, 'tokens_cache': c, 'events': e, 'spend': noPrices ? null : spend, 'unpriced_events': noPrices ? 0 : unpriced};
      if (costMode == 'empty') return _json({'from': to, 'to': to, 'days': 7, 'totals': sum(0, 0, 0, 0, 0, 0), 'prices': {'present': true, 'path': '/p/.transcendence/prices.toml', 'currency': 'USD', 'models': 1}, 'actors': [], 'actors_total': 0, 'requests': [], 'requests_total': 0, 'unattributed': sum(0, 0, 0, 0, 0, 0), 'weeks': [], 'unpriced_models': [], 'not_available': []});
      return _json({
        'from': to,
        'to': to,
        'days': 7,
        'totals': sum(120000, 30000, 400000, 42, 1.2345, full ? 0 : 3),
        'prices': noPrices ? {'present': false, 'path': '/home/dev/shop/.transcendence/prices.toml'} : {'present': true, 'path': '/home/dev/shop/.transcendence/prices.toml', 'currency': 'USD', 'models': 2},
        'actors': [
          {'session': 'abcdef123456', 'actor': 'main', ...sum(90000, 20000, 300000, 30, 0.9, 0)},
          {'session': 'abcdef123456', 'actor': 'subagent:explore', ...sum(30000, 10000, 100000, 12, 0.3345, full ? 0 : 3)},
        ],
        'actors_total': 2,
        'requests': [
          {'id': 8000, 'day': requestsDay, 'text': 'Refactor the payment client', ...sum(100000, 25000, 350000, 35, 1.0, full ? 0 : 3)},
          {'id': 8001, 'day': requestsDay, 'text': 'Fix the typo in the readme', ...sum(20000, 5000, 50000, 7, 0.2345, 0)},
        ],
        'requests_total': 2,
        'unattributed': sum(0, 0, 0, 0, 0, 0),
        'weeks': [
          {'week': '2026-11-30', ...sum(120000, 30000, 400000, 42, 1.2345, full ? 0 : 3)},
        ],
        'unpriced_models': full || noPrices ? [] : [{'model': 'model-y', 'events': 3}],
        'not_available': ['savings versus raw reads: the log does not hold what a raw read would have cost', 'usage against a weekly cap: no source for the cap is available'],
      });
    }
    if (path == '/api/hooks/config') {
      const file = '/home/dev/.claude/settings.json';
      const all = ['UserPromptSubmit', 'PreToolUse', 'PostToolUse'];
      switch (hooksMode) {
        case 'notfound':
          return _json({'profiles': [{'profile': 'claude-code', 'file': file, 'status': 'not_found', 'events': [], 'not_connected': all}]});
        case 'invalid':
          return _json({'profiles': [{'profile': 'claude-code', 'file': file, 'status': 'invalid', 'error': 'expected value at line 1 column 1', 'events': [], 'not_connected': all}]});
      }
      final connected = hooksMode == 'connected';
      return _json({
        'profiles': [
          {
            'profile': 'claude-code',
            'file': file,
            'status': 'ok',
            'events': [
              {'event': 'PreToolUse', 'entries': [{'matcher': 'Bash', 'commands': ['python3 guard.py'], 'ours': false}, if (connected) {'matcher': '*', 'commands': ['transcendence hook --profile claude-code PreToolUse'], 'ours': true}]},
              if (connected) {'event': 'PostToolUse', 'entries': [{'matcher': '*', 'commands': ['transcendence hook --profile claude-code PostToolUse'], 'ours': true}]},
            ],
            'not_connected': connected ? [] : all,
          },
        ],
      });
    }
    if (path == '/api/hooks/firings') {
      final to = r.url.queryParameters['to']!;
      final d = DateTime.parse(requestsDay);
      int at(int s) => DateTime(d.year, d.month, d.day, 16, 0, s).millisecondsSinceEpoch;
      if (firingsMode == 'empty') return _json({'from': to, 'to': to, 'days': 7, 'total': 0, 'first_ms': null, 'by_event': [], 'recent': [], 'never_reported': 0, 'tool_calls': 0});
      return _json({
        'from': to,
        'to': to,
        'days': 7,
        'total': 120,
        'first_ms': at(0) - 86400000 * 3,
        'never_reported': 2,
        'tool_calls': 40,
        'by_event': [
          {'profile': 'claude-code', 'event': 'PostToolUse', 'count': 50, 'last_ms': at(40)},
          {'profile': 'claude-code', 'event': 'PreToolUse', 'count': 52, 'last_ms': at(39)},
          {'profile': 'claude-code', 'event': 'UserPromptSubmit', 'count': 18, 'last_ms': at(0)},
        ],
        'recent': [
          {'id': 3, 'ts_ms': at(40), 'day': requestsDay, 'profile': 'claude-code', 'event': 'PostToolUse', 'session': 'sess-req001', 'tool': 'Read', 'request_id': 8000, 'request_day': requestsDay},
          {'id': 2, 'ts_ms': at(39), 'day': requestsDay, 'profile': 'claude-code', 'event': 'Notification', 'session': 'sess-req001', 'tool': '', 'request_id': null, 'request_day': null},
        ],
      });
    }
    if (path == '/api/tools') {
      final to = r.url.queryParameters['to']!;
      if (toolsMode == 'empty') return _json({'from': to, 'to': to, 'days': 7, 'tools': [], 'tool_count': 0, 'servers': []});
      Map<String, dynamic> tool(String n, int calls, int failed, int timed, {String? server, int? avg, int? p95, int? max}) =>
          {'name': n, 'server': server, 'calls': calls, 'failed': failed, 'abandoned': 0, 'timed': timed, 'avg_ms': avg, 'p95_ms': p95, 'max_ms': max, 'last_ms': 0, 'sessions': 3};
      return _json({
        'from': to,
        'to': to,
        'days': 7,
        'tool_count': 4,
        'tools': [
          tool('Read', 30, 2, 30, avg: 120, p95: 400, max: 900),
          tool('Bash', 15, 0, 0),
          tool('mcp__figma__get_screenshot', 5, 1, 5, server: 'figma', avg: 1500, p95: 2000, max: 2000),
          tool('mcp__figma__whoami', 2, 0, 2, server: 'figma', avg: 50, p95: 60, max: 60),
        ],
        'servers': [
          {'name': 'figma', 'calls': 7, 'failed': 1, 'abandoned': 0, 'timed': 7, 'avg_ms': 1100, 'p95_ms': 2000, 'max_ms': 2000, 'last_ms': 0, 'tools': 2},
        ],
      });
    }
    if (path == '/api/tool-calls') {
      final name = r.url.queryParameters['name']!;
      final d = DateTime.parse(requestsDay);
      int at(int s) => DateTime(d.year, d.month, d.day, 16, 0, s).millisecondsSinceEpoch;
      Map<String, dynamic> call(int id, int sec, {bool? ok = true, int? ms, bool done = true, int abandoned = 0, int? req, String input = '{"file_path":"/work/a.dart"}'}) =>
          {'id': id, 'ts_ms': at(sec), 'day': requestsDay, 'session': 'sess-req001', 'actor': 'agent', 'input': input, 'output': '', 'ok': ok == null ? null : (ok ? 1 : 0), 'ms': ms, 'done': done ? 1 : 0, 'abandoned': abandoned, 'request_id': req, 'request_day': req == null ? null : requestsDay};
      return _json({
        'name': name,
        'from': requestsDay,
        'to': requestsDay,
        'total': 9,
        'items': [call(9001, 30, ms: 120, req: 8000), call(9002, 20, ok: false, ms: 80), call(9003, 10, ok: null, done: false, abandoned: 1)],
      });
    }
    if (path == '/api/sessions') {
      final all = [
        {'session': 's-alpha', 'project': '/work/payments-app', 'first_ms': DateTime(2026, 12, 11, 9).millisecondsSinceEpoch, 'last_ms': DateTime(2026, 12, 11, 10).millisecondsSinceEpoch, 'events': 120, 'tool_calls': 50, 'first_prompt': 'Fix the payment bug'},
        {'session': 's-beta', 'project': '/work/payments-app', 'first_ms': DateTime(2026, 12, 10, 9).millisecondsSinceEpoch, 'last_ms': DateTime(2026, 12, 10, 9, 30).millisecondsSinceEpoch, 'events': 80, 'tool_calls': 30, 'first_prompt': 'Add the refund screen'},
        {'session': 's-gamma', 'project': '/work/payments-app', 'first_ms': DateTime(2026, 12, 9, 9).millisecondsSinceEpoch, 'last_ms': DateTime(2026, 12, 9, 9, 5).millisecondsSinceEpoch, 'events': 10, 'tool_calls': 4, 'first_prompt': null},
      ];
      return _json({'items': sessionsMode == 'none' ? [] : (sessionsMode == 'one' ? all.take(1).toList() : all)});
    }
    if (path == '/api/compare') {
      final a = r.url.queryParameters['a']!, b = r.url.queryParameters['b']!;
      Map<String, dynamic> st(String id) {
        switch (id) {
          case 's-alpha':
            return {'id': id, 'found': true, 'events': 120, 'duration_ms': 3600000, 'prompts': 4, 'tool_calls': 50, 'failed': 3, 'abandoned': 1, 'subagents': 2, 'tokens_in': 90000, 'tokens_out': 30000, 'tokens_cache': 500000, 'with_tokens': 40, 'models': ['model-x'], 'files_read': 12, 'files_changed': 3, 'files_outside_project': 1};
          case 's-beta':
            return {'id': id, 'found': true, 'events': 80, 'duration_ms': 1800000, 'prompts': 2, 'tool_calls': 30, 'failed': 0, 'abandoned': 0, 'subagents': 0, 'tokens_in': 40000, 'tokens_out': 10000, 'tokens_cache': 100000, 'with_tokens': 20, 'models': ['model-x', 'model-y'], 'files_read': 8, 'files_changed': 5, 'files_outside_project': 0};
          case 's-gamma':
            return {'id': id, 'found': true, 'events': 10, 'duration_ms': 300000, 'prompts': 1, 'tool_calls': 4, 'failed': 0, 'abandoned': 0, 'subagents': 0, 'tokens_in': 0, 'tokens_out': 0, 'tokens_cache': 0, 'with_tokens': 0, 'models': [], 'files_read': 1, 'files_changed': 0, 'files_outside_project': 0};
        }
        return {'id': id, 'found': false};
      }
      return _json({
        'a': st(a),
        'b': st(b),
        'tools': [
          {'name': 'Read', 'a': 30, 'a_failed': 0, 'b': 15, 'b_failed': 0},
          {'name': 'Bash', 'a': 15, 'a_failed': 3, 'b': 0, 'b_failed': 0},
          {'name': 'Edit', 'a': 5, 'a_failed': 0, 'b': 15, 'b_failed': 0},
        ],
        'files': {'shared': 4, 'only_a': ['lib/pay.dart', 'lib/db.dart'], 'only_a_count': 8, 'only_b': ['lib/refund.dart'], 'only_b_count': 1},
      });
    }
    if (path == '/api/history') {
      switch (historyMode) {
        case 'nongit':
          return _json({'git': false, 'commits': [], 'pending': 0, 'depth': 2});
        case 'nested':
          return _json({'git': true, 'supported': false, 'reason': 'the project folder is inside a larger repository (/work); time travel needs the project to be the repository root', 'commits': [], 'pending': 0, 'depth': 2});
        case 'empty':
          return _json({'git': true, 'supported': true, 'commits': [], 'pending': 0, 'depth': 2});
      }
      Map<String, dynamic> snap(int ui, int data, int domain, List<List<Object>> deps, {List<List<String>> cycles = const [], int errors = 0}) => {
            'files': ui + data + domain,
            'lines': (ui + data + domain) * 100,
            'symbols': (ui + data + domain) * 7,
            'links': deps.fold<int>(0, (a, d) => a + (d[2] as int)),
            'languages': [{'name': 'dart', 'files': ui + data + domain}],
            'groups': [
              {'name': 'lib/ui', 'files': ui, 'lines': ui * 100},
              {'name': 'lib/data', 'files': data, 'lines': data * 100},
              if (domain > 0) {'name': 'lib/domain', 'files': domain, 'lines': domain * 100},
            ],
            'deps': [for (final d in deps) {'from': d[0], 'to': d[1], 'weight': d[2]}],
            'cycles': cycles,
            'rules': {'configured': true, 'errors': errors, 'warnings': 0, 'broken_rules': 0},
          };
      const ud = ['lib/ui', 'lib/data', 12], uo = ['lib/ui', 'lib/domain', 5], dm = ['lib/data', 'lib/domain', 4], back = ['lib/domain', 'lib/data', 1];
      Map<String, dynamic> commit(String sha, int ago, String subject, Map<String, dynamic>? snapshot, Map<String, dynamic>? drift, {bool baseline = false, String? error}) => {
            'sha': sha,
            'ts_ms': DateTime(2026, 12, 12, 9).subtract(Duration(days: ago)).millisecondsSinceEpoch,
            'author': 'Asha',
            'subject': subject,
            'snapshot': snapshot,
            'error': error,
            'drift': drift,
            'baseline': baseline,
          };
      final oldest = historyMode == 'normal' ? commit('c2' * 20, 9, 'first screens', snap(20, 10, 0, [ud]), null, baseline: true) : commit('c1' * 20, 12, 'initial import', null, null, baseline: true, error: historyMode == 'error' ? 'git archive failed: fatal: bad object' : null);
      return _json({
        'git': true,
        'supported': true,
        'depth': 2,
        'pending': historyMode == 'pending' ? 1 : 0,
        'commits': [
          commit('c5' * 20, 0, 'Let the domain read the db directly', snap(30, 20, 10, [ud, uo, dm, back], cycles: [['lib/data', 'lib/domain']], errors: 2), {
            'files': 3, 'lines': 260, 'symbols': 21, 'links': 1,
            'new_deps': [{'from': 'lib/domain', 'to': 'lib/data', 'weight': 1}],
            'removed_deps': [], 'new_cycles': ['lib/data <-> lib/domain'], 'resolved_cycles': [], 'added_groups': [], 'removed_groups': [],
            'alerts': [
              {'kind': 'new_dependency', 'detail': 'lib/domain now depends on lib/data (1 link)'},
              {'kind': 'new_cycle', 'detail': 'dependency cycle: lib/data <-> lib/domain'},
              {'kind': 'rule_errors_up', 'detail': 'rule errors went from 0 to 2 (current policy)'},
            ],
          }),
          commit('c4' * 20, 3, 'Add the domain layer', snap(30, 17, 10, [ud, uo, dm]), {
            'files': 10, 'lines': 1000, 'symbols': 70, 'links': 9,
            'new_deps': [{'from': 'lib/ui', 'to': 'lib/domain', 'weight': 5}, {'from': 'lib/data', 'to': 'lib/domain', 'weight': 4}],
            'removed_deps': [], 'new_cycles': [], 'resolved_cycles': [], 'added_groups': ['lib/domain'], 'removed_groups': [],
            'alerts': [
              {'kind': 'new_dependency', 'detail': 'lib/ui now depends on lib/domain (5 links)'},
              {'kind': 'new_dependency', 'detail': 'lib/data now depends on lib/domain (4 links)'},
            ],
          }),
          commit('c3' * 20, 6, 'Polish the tables', snap(30, 17, 0, [ud]), {
            'files': 7, 'lines': 700, 'symbols': 49, 'links': 0,
            'new_deps': [], 'removed_deps': [], 'new_cycles': [], 'resolved_cycles': [], 'added_groups': [], 'removed_groups': [], 'alerts': [],
          }),
          oldest,
        ],
      });
    }
    if (path == '/api/rules') {
      const file = '/work/payments-app/.transcendence/rules.toml';
      switch (rulesMode) {
        case 'none':
          return _json({'configured': false, 'path': file, 'rules': [], 'violations': []});
        case 'invalid':
          return _json({'configured': true, 'path': file, 'error': 'rules.toml is not valid: expected newline at line 2', 'rules': [], 'violations': []});
        case 'empty':
          return _json({'configured': true, 'path': file, 'files_checked': 40, 'errors': 0, 'warnings': 0, 'broken_rules': 0, 'rules': [], 'violations': [], 'truncated': false});
      }
      final clean = rulesMode == 'clean';
      return _json({
        'configured': true,
        'path': file,
        'files_checked': 212,
        'errors': clean ? 0 : 2,
        'warnings': clean ? 0 : 1,
        'broken_rules': clean ? 0 : 1,
        'rules': [
          {'id': 'ui-not-data', 'kind': 'forbidden_import', 'severity': 'error', 'path': 'lib/ui/**', 'message': 'UI goes through a repository', 'violations': clean ? 0 : 2},
          {'id': 'class-names', 'kind': 'naming', 'severity': 'warn', 'path': '**', 'message': null, 'violations': clean ? 0 : 1},
          if (!clean) {'id': 'mystery', 'kind': 'telepathy', 'severity': 'error', 'path': '**', 'message': null, 'violations': 0, 'error': "unknown rule kind 'telepathy' (known: forbidden_import, naming, max_lines)"},
        ],
        'violations': clean
            ? []
            : [
                {'rule': 'ui-not-data', 'severity': 'error', 'file': 'lib/ui/home.dart', 'line': null, 'detail': "import 'package:app/data/db.dart';"},
                {'rule': 'ui-not-data', 'severity': 'error', 'file': 'lib/ui/pay.dart', 'line': null, 'detail': "import 'package:app/data/api.dart';"},
                {'rule': 'class-names', 'severity': 'warn', 'file': 'lib/util/x.dart', 'line': 7, 'detail': "class 'bad_name' does not match ^[A-Z]"},
              ],
        'truncated': false,
      });
    }
    if (path == '/api/ledger') {
      final to = DateTime.parse(r.url.queryParameters['to']!);
      final n = int.parse(r.url.queryParameters['days']!);
      final from = to.subtract(Duration(days: n - 1));
      String ymd(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
      // Scripted tokens per day: the busy day, today, and a day that has events but no token counts.
      const tokens = {busyDay: [90000, 30000, 500000], '2026-12-12': [40000, 10000, 100000], '2026-12-08': [20000, 5000, 0]};
      final byDay = [for (var i = 0; i < n; i++) ymd(from.add(Duration(days: i)))];
      final t = [for (final d in byDay) tokens[d] ?? [0, 0, 0]];
      int sum(int k) => t.fold(0, (a, x) => a + x[k]);
      final hasEvents = byDay.any((d) => tokens.containsKey(d) || d == requestsDay);
      final hasTokens = byDay.any((d) => tokens.containsKey(d));
      return _json({
        'from': byDay.first,
        'to': byDay.last,
        'days': n,
        'totals': {
          'tokens_in': hasTokens ? sum(0) : 0,
          'tokens_out': hasTokens ? sum(1) : 0,
          'tokens_cache': hasTokens ? sum(2) : 0,
          'events': hasEvents ? 500 : 0,
          'with_tokens': hasTokens ? 320 : 0,
          'sessions': hasEvents ? 4 : 0,
        },
        'by_day': [for (var i = 0; i < n; i++) {'day': byDay[i], 'tokens_in': t[i][0], 'tokens_out': t[i][1], 'tokens_cache': t[i][2]}],
        'by_model': hasTokens
            ? [
                {'model': 'model-x', 'tokens_in': (sum(0) * 0.8).round(), 'tokens_out': (sum(1) * 0.8).round(), 'tokens_cache': sum(2), 'events': 250},
                {'model': 'unknown', 'tokens_in': (sum(0) * 0.2).round(), 'tokens_out': (sum(1) * 0.2).round(), 'tokens_cache': 0, 'events': 70},
              ]
            : [],
        'by_role': hasTokens
            ? [
                {'role': 'agent', 'tokens_in': (sum(0) * 0.7).round(), 'tokens_out': (sum(1) * 0.7).round(), 'tokens_cache': sum(2), 'agents': 1},
                {'role': 'subagent', 'tokens_in': (sum(0) * 0.3).round(), 'tokens_out': (sum(1) * 0.3).round(), 'tokens_cache': 0, 'agents': 3},
              ]
            : [],
        'by_session': hasTokens
            ? [
                {'session': 'sess-abcdef', 'project': '/work/payments-app', 'day': busyDay, 'tokens_in': sum(0), 'tokens_out': sum(1), 'tokens_cache': sum(2)},
                {'session': 'sess-zzz', 'project': null, 'day': '2026-12-12', 'tokens_in': 100, 'tokens_out': 50, 'tokens_cache': 0},
              ]
            : [],
      });
    }
    final one = RegExp(r'^/api/event/(\d+)$').firstMatch(path);
    if (one != null) {
      if (failEventDetail) return http.Response('boom', 500);
      final id = int.parse(one.group(1)!);
      for (final day in [reasoningDay, unstoredDay, requestsDay]) {
        for (final e in eventsOf(day)) {
          if (e['id'] == id) {
            return _json({
              ..._public(e),
              'input': e['_full'],
              'output': e['_full_out'] ?? e['output'],
              'day': day,
              'meta': e['kind'] == 'thinking' ? {'stored': (e['_full'] as String).isNotEmpty, 'duration_ms': e['_think_ms']} : {},
            });
          }
        }
      }
      return http.Response(jsonEncode({'error': 'no such event'}), 400, headers: {'content-type': 'application/json'});
    }
    final netd = RegExp(r'^/api/day/(\d{4}-\d{2}-\d{2})/network$').firstMatch(path);
    if (netd != null) {
      final q = r.url.queryParameters;
      final all = netd.group(1) == requestsDay ? netCalls : <Map<String, dynamic>>[];
      var items = all.where((c) {
        if ((q['kind'] ?? '').isNotEmpty && c['kind'] != q['kind']) return false;
        if ((q['q'] ?? '').isNotEmpty && !'${c['path']} ${c['query']} ${c['method']}'.contains(q['q']!)) return false;
        if (q['failed'] == '1' && (c['status'] as int? ?? 0) < 400) return false;
        return true;
      }).toList()
        ..sort((a, b) => (b['id'] as int).compareTo(a['id'] as int));
      items = items.take(int.tryParse(q['limit'] ?? '') ?? 200).toList();
      return _json({'day': netd.group(1), 'items': [for (final c in items) {...c}..removeWhere((k, _) => k.startsWith('req_b') && k != 'req_bytes' || k.startsWith('resp_b') && k != 'resp_bytes' || k.endsWith('_headers'))], 'total': all.length, 'next': null});
    }
    final netone = RegExp(r'^/api/network/(\d+)$').firstMatch(path);
    if (netone != null) {
      final id = int.parse(netone.group(1)!);
      for (final c in netCalls) {
        if (c['id'] == id) return _json(c);
      }
      return http.Response(jsonEncode({'error': 'no such call'}), 400, headers: {'content-type': 'application/json'});
    }
    final rq = RegExp(r'^/api/request/(\d+)$').firstMatch(path);
    if (rq != null) {
      final id = int.parse(rq.group(1)!);
      for (final day in [requestsDay, busyDay, '2026-12-12']) {
        for (final w in _windows(eventsOf(day))) {
          if (w.first['id'] == id) return _json({'request': _summary(w), 'items': w.map(_public).toList(), 'truncated': false});
        }
      }
      return http.Response(jsonEncode({'error': 'no such request'}), 404, headers: {'content-type': 'application/json'});
    }
    final m = RegExp(r'^/api/day/(\d{4}-\d{2}-\d{2})(/\w+)?$').firstMatch(path);
    if (m == null) return http.Response('{}', 404);
    final day = m.group(1)!;
    final all = eventsOf(day);
    switch (m.group(2)) {
      case null:
        final errors = all.where((e) => e['ok'] == 0).length;
        return _json({
          'day': day,
          'totals': {
            'events': all.length,
            'sessions': all.isEmpty ? 0 : 3,
            'tokens_in': all.isEmpty ? null : 90000,
            'tokens_out': all.isEmpty ? null : 30000,
            'tokens_cache': all.isEmpty ? null : 500000,
            'prompts': all.where((e) => e['kind'] == 'prompt').length,
            'tool_calls': all.where((e) => e['kind'] == 'tool_call').length,
            'errors': all.isEmpty ? null : errors,
            'abandoned': all.isEmpty ? null : 0,
            'thinking_blocks': all.isEmpty ? null : (day == reasoningDay || day == unstoredDay ? all.where((e) => e['kind'] == 'thinking').length : 12),
            'thinking_with_text': all.isEmpty ? null : (day == reasoningDay || day == unstoredDay ? all.where((e) => e['kind'] == 'thinking' && (e['_full'] as String).isNotEmpty).length : 2),
            'first_ms': all.isEmpty ? null : all.first['ts_ms'],
            'last_ms': all.isEmpty ? null : all.last['ts_ms'],
          },
          'tools': all.isEmpty
              ? []
              : [
                  {'name': 'Bash', 'calls': 130, 'errors': 9, 'avg_ms': 480},
                  {'name': 'Read', 'calls': 260, 'errors': 0, 'avg_ms': 14},
                ],
          'actors': all.isEmpty ? [] : [{'actor': 'agent', 'events': 300, 'agents': 1, 'tokens_in': 1, 'tokens_out': 2}],
        });
      case '/hours':
        final buckets = List.generate(24, (h) => {'hour': h, 'events': 0, 'errors': 0});
        for (final e in all) {
          final h = DateTime.fromMillisecondsSinceEpoch(e['ts_ms'] as int).hour;
          buckets[h]['events'] = (buckets[h]['events'] as int) + 1;
          if (e['ok'] == 0) buckets[h]['errors'] = (buckets[h]['errors'] as int) + 1;
        }
        return _json({'day': day, 'items': buckets});
      case '/requests':
        return _json({'day': day, 'items': _windows(all).map(_summary).toList()});
      case '/tree':
        if (all.isEmpty) return _json({'day': day, 'sessions': []});
        final t0 = all.first['ts_ms'] as int;
        Map<String, dynamic> agent(String actor, String role, String status, int events, {String type = '', Map<String, dynamic>? spawn, int errors = 0, int abandoned = 0, int first = 1000}) => {
              'actor': actor,
              'role': role,
              'agent_id': actor.startsWith('subagent:') ? actor.substring(9) : '',
              'agent_type': type.isEmpty ? null : type,
              'status': status,
              'events': events,
              'tool_calls': events - 2,
              'errors': errors,
              'abandoned': abandoned,
              'tokens_in': events * 100,
              'tokens_out': events * 20,
              'first_ms': t0 + first,
              'last_ms': t0 + 600000,
              'parent': role == 'subagent' ? 'agent' : null,
              'spawned_by': spawn,
            };
        return _json({
          'day': day,
          'sessions': [
            {
              'session': 'sess-abcdef',
              'project': '/work/payments-app',
              'first_ms': t0,
              'last_ms': t0 + 900000,
              'prompts': 4,
              'events': 300,
              'tokens_in': 30000,
              'tokens_out': 6000,
              'agents': [
                agent('agent', 'main', 'main', 200, errors: 3),
                agent('subagent:a1b2c3d4e5', 'subagent', 'finished', 60, type: 'reviewer', spawn: {'id': 5001, 'name': 'Agent', 'ts_ms': t0 + 900, 'link': 'inferred'}),
                agent('subagent:f0e1d2c3b4', 'subagent', 'running', 30, first: 3000, type: 'tester', spawn: {'id': 5002, 'name': 'Agent', 'ts_ms': t0 + 800, 'link': 'ambiguous'}),
                agent('subagent:q9r8s7t6u5', 'subagent', 'no stop seen', 10, first: 2000, abandoned: 2),
              ],
            },
            {
              'session': 'sess-other01',
              'project': '/work/docs-site',
              'first_ms': t0 + 1200000,
              'last_ms': t0 + 1500000,
              'prompts': 1,
              'events': 12,
              'tokens_in': 900,
              'tokens_out': 100,
              'agents': [agent('agent', 'main', 'main', 12)],
            },
          ],
        });
      case '/actors':
        return _json({
          'items': all.isEmpty
              ? []
              : [
                  {'actor': 'agent', 'session': 'sess-abcdef', 'events': 300, 'tool_calls': 250, 'errors': 12, 'abandoned': 1, 'tokens_in': 5000, 'tokens_out': 800, 'first_ms': all.first['ts_ms'], 'last_ms': all.last['ts_ms']},
                  {'actor': 'subagent:a1b2c3d4e5', 'session': 'sess-abcdef', 'events': 60, 'tool_calls': 58, 'errors': 0, 'abandoned': 0, 'tokens_in': 900, 'tokens_out': 100, 'first_ms': all.first['ts_ms'], 'last_ms': all.last['ts_ms']},
                ],
        });
      case '/events':
        var rows = all.where((e) {
          final a = q['actor'];
          if (a != null && !(e['actor'] as String).startsWith(a)) return false;
          final sn = q['session'];
          if (sn != null && e['session'] != sn) return false;
          final k = q['kind'];
          if (k != null && e['kind'] != k) return false;
          if (q['has_text'] == '1' && (e['input'] as String).isEmpty) return false;
          final from = int.tryParse(q['from_ms'] ?? '');
          final to = int.tryParse(q['to_ms'] ?? '');
          if (from != null && (e['ts_ms'] as int) < from) return false;
          if (to != null && (e['ts_ms'] as int) >= to) return false;
          return true;
        }).toList();
        final total = rows.length;
        final desc = q['order'] == 'desc';
        if (desc) rows = rows.reversed.toList(); // the fake events are stored oldest first
        final aid = int.tryParse(q['after_id'] ?? '');
        if (aid != null) rows = rows.where((e) => desc ? (e['id'] as int) < aid : (e['id'] as int) > aid).toList();
        final limit = int.parse(q['limit'] ?? '500');
        final page = rows.take(limit).map(_public).toList();
        return _json({'day': day, 'total': total, 'items': page, 'next': page.length == limit && rows.length > limit ? {'ts_ms': page.last['ts_ms'], 'id': page.last['id']} : null});
    }
    return http.Response('{}', 404);
  }

  ApiClient client() => ApiClient(const ApiSettings(baseUrl: 'http://127.0.0.1:7878', token: 't'), MockClient(handle));
}

List<Override> coreOverrides(FakeCore core, {MemMirror? mirror, DateTime Function()? now}) {
  final m = mirror ?? MemMirror();
  return [
    repositoryProvider.overrideWith((ref) async => Repository(core.client(), m, now: now)),
  ];
}
