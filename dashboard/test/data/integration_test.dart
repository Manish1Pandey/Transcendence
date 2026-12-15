@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:transcendence_dashboard/core/config/token_source.dart';
import 'package:transcendence_dashboard/core/config/api_settings.dart';
import 'package:transcendence_dashboard/data/api_client.dart';
import 'package:transcendence_dashboard/data/live_feed.dart';
import 'package:transcendence_dashboard/data/mirror.dart';
import 'package:transcendence_dashboard/data/repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive_ce.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;

/// Runs the REAL core binary against a scratch HOME and a copy of a real captured event log.
/// Nothing from the user's own ~/.transcendence is read or written.
const _bin = '../crates/core/target/release/transcendence';
const _seed = '/private/tmp/claude-502/s/502619726313/scratchpad/livehook/live3.db';
const _payload = '../crates/core/tests/fixtures/hooks/prompt_user.json';

Future<int> _freePort() async {
  final s = await ServerSocket.bind('127.0.0.1', 0);
  final p = s.port;
  await s.close();
  return p;
}

void main() {
  late Directory tmp;
  late Process core;
  late int port;
  late String edb;
  late String home;
  late String root;
  late ApiSettings settings;

  setUpAll(() async {
    expect(File(_bin).existsSync(), isTrue, reason: 'build the core first: cargo build --release');
    expect(File(_seed).existsSync(), isTrue, reason: 'seed event log missing');
    tmp = await Directory.systemTemp.createTemp('cr_it');
    home = '${tmp.path}/home';
    root = '${tmp.path}/proj';
    await Directory(root).create(recursive: true);
    await Directory('$home/.transcendence').create(recursive: true);
    await File('$root/a.dart').writeAsString('class A { void run() { helper(); } }\nvoid helper() {}\n');
    await Directory('$root/.transcendence').create(recursive: true);
    await File('$root/.transcendence/rules.toml').writeAsString('''
[[rule]]
id = "tiny-files"
kind = "max_lines"
max = 1
message = "keep files tiny"

[[rule]]
id = "oops"
kind = "nonsense"
''');
    // A real git history: two commits, then b.dart is removed from the working tree so the live index keeps one file.
    Future<void> git(List<String> a) async {
      final r = await Process.run('git', ['-C', root, '-c', 'user.name=t', '-c', 'user.email=t@t', '-c', 'commit.gpgsign=false', ...a]);
      expect(r.exitCode, 0, reason: '${r.stderr}');
    }

    await git(['init', '-q']);
    await git(['add', 'a.dart']);
    await git(['commit', '-q', '-m', 'first']);
    await File('$root/b.dart').writeAsString('void other() { helper(); }\n');
    await git(['add', 'b.dart']);
    await git(['commit', '-q', '-m', 'second']);
    await git(['rm', '-q', 'b.dart']);
    edb = '${tmp.path}/events.db';
    await File(_seed).copy(edb);
    final an = await Process.run(_bin, ['--root', root, 'analyze'], environment: {'HOME': home});
    expect(an.exitCode, 0, reason: '${an.stderr}');
    port = await _freePort();
    core = await Process.start(_bin, ['--root', root, '--events-db', edb, 'serve', '--port', '$port'], environment: {'HOME': home});
    unawaited(core.stderr.drain<void>());
    unawaited(core.stdout.drain<void>());
    final deadline = DateTime.now().add(const Duration(seconds: 20));
    while (true) {
      try {
        final r = await http.get(Uri.parse('http://127.0.0.1:$port/api/health'));
        if (r.statusCode == 401 || r.statusCode == 200) break;
      } catch (_) {}
      if (DateTime.now().isAfter(deadline)) fail('core did not start');
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    // The real token loader, pointed at the scratch HOME.
    settings = await loadApiSettings(environment: {'HOME': home, 'TRANSCENDENCE_API': 'http://127.0.0.1:$port'});
    expect(settings.hasToken, isTrue);
  });

  tearDownAll(() async {
    core.kill();
    await core.exitCode;
    await tmp.delete(recursive: true);
  });

  test('wrong token is refused as ApiUnauthorized', () async {
    final c = ApiClient(settings.copyWith(token: 'wrong'), http.Client());
    await expectLater(c.calendar(), throwsA(isA<ApiUnauthorized>()));
  });

  test('every read endpoint parses real data', () async {
    final client = ApiClient(settings, http.Client());
    final repo = Repository(client, _Mem());
    final cal = (await repo.calendar()).value;
    expect(cal.days, isNotEmpty);
    final day = cal.days.last.day;
    final sum = (await repo.day(day)).value;
    expect(sum.totals.events, cal.days.last.events);
    expect(sum.tools, isNotEmpty);
    final page = (await repo.events(DayEventsQuery(day, limit: 50))).value;
    final evs = page.items;
    expect(evs, isNotEmpty);
    expect(page.total, sum.totals.events);
    expect(evs.every((e) => e.id > 0 && e.uid.isNotEmpty), isTrue);
    final actors = (await repo.actors(day)).value;
    expect(actors, isNotEmpty);
    expect(actors.fold<int>(0, (a, b) => a + b.events), sum.totals.events);
    expect(await repo.running(), isA<List>());
    final stats = (await repo.codeStats()).value;
    expect(stats.files, 1);
    expect(stats.languages.keys, contains('dart'));
    final h = await client.health();
    expect(h['last_event_id'], isA<num>());
  });

  test('paging, filters and hours work against the real core', () async {
    final repo = Repository(ApiClient(settings, http.Client()), _Mem());
    final day = (await repo.calendar()).value.days.reduce((a, b) => a.events >= b.events ? a : b).day;
    final total = (await repo.day(day)).value.totals.events;
    expect(total, greaterThan(3), reason: 'seed day must span several pages at limit 2');
    final seen = <int>{};
    var q = DayEventsQuery(day, limit: 2);
    var pages = 0;
    while (true) {
      final page = (await repo.events(q)).value;
      expect(page.total, total);
      for (final e in page.items) {
        expect(seen.add(e.id), isTrue, reason: 'event ${e.id} repeated across pages');
      }
      pages++;
      if (page.next == null) break;
      q = q.page(page.next!);
    }
    expect(seen.length, total);
    expect(pages, (total / 2).ceil());

    // Latest first: the same events walked from the end of the day, with the cursor going backwards.
    final back = <int>[];
    var qd = DayEventsQuery(day, limit: 2, newestFirst: true);
    while (true) {
      final page = (await repo.events(qd)).value;
      back.addAll(page.items.map((e) => e.id));
      if (page.next == null) break;
      qd = qd.page(page.next!);
    }
    expect(back.length, total);
    expect(back.toSet().length, total, reason: 'no repeats going backwards');
    expect(back.reversed.toList(), (await repo.events(DayEventsQuery(day, limit: 5000))).value.items.map((e) => e.id).toList(), reason: 'newest-first is exactly the oldest-first list reversed');

    final hours = (await repo.hours(day)).value;
    expect(hours.length, 24);
    expect(hours.fold<int>(0, (a, h) => a + h.events), total);
    final busy = hours.reduce((a, b) => a.events >= b.events ? a : b);
    final d = DateTime.parse(day);
    final inHour = (await repo.events(DayEventsQuery(day, fromMs: DateTime(d.year, d.month, d.day, busy.hour).millisecondsSinceEpoch, toMs: DateTime(d.year, d.month, d.day, busy.hour + 1).millisecondsSinceEpoch, limit: 1))).value;
    expect(inHour.total, busy.events, reason: 'hour bucket and hour filter agree');

    final subs = (await repo.events(DayEventsQuery(day, actor: 'subagent', limit: 5))).value;
    expect(subs.items.every((e) => e.actor.startsWith('subagent')), isTrue);
    final prompts = (await repo.events(DayEventsQuery(day, kind: 'prompt', limit: 5))).value;
    expect(prompts.items.every((e) => e.kind == 'prompt'), isTrue);
  });

  test('full event text and meta come from /api/event/{id}; unknown ids are a clear error', () async {
    final repo = Repository(ApiClient(settings, http.Client()), _Mem());
    final day = (await repo.calendar()).value.days.reduce((a, b) => a.events >= b.events ? a : b).day;
    final listed = (await repo.events(DayEventsQuery(day, limit: 5))).value.items;
    expect(listed, isNotEmpty);
    for (final e in listed) {
      final full = (await repo.event(e.id)).value;
      expect(full.item.id, e.id);
      expect(full.item.input.length, e.inputChars, reason: 'the list said how long the text really is; detail has all of it');
      expect(full.item.input.startsWith(e.input), isTrue);
      expect(full.item.truncated, isFalse);
    }
    await expectLater(repo.event(999999999), throwsA(isA<ApiBadRequest>()));
  });

  test('the agent tree from the real core adds up to the day', () async {
    final repo = Repository(ApiClient(settings, http.Client()), _Mem());
    final day = (await repo.calendar()).value.days.reduce((a, b) => a.events >= b.events ? a : b).day;
    final tree = (await repo.tree(day)).value;
    expect(tree, isNotEmpty);
    for (final s in tree) {
      expect(s.agents.where((a) => a.isMain).length, lessThanOrEqualTo(1));
      expect(s.agents.fold<int>(0, (n, a) => n + a.events), s.events, reason: 'agents account for every event of the session');
      for (final a in s.agents.where((a) => !a.isMain)) {
        expect(a.agentId, isNotEmpty);
      }
    }
  });

  test('requests from the real core: each prompt owns the events up to the next prompt', () async {
    final repo = Repository(ApiClient(settings, http.Client()), _Mem());
    final day = (await repo.calendar()).value.days.reduce((a, b) => a.events >= b.events ? a : b).day;
    final reqs = (await repo.requests(day)).value;
    final prompts = (await repo.day(day)).value.totals.prompts;
    expect(reqs.length, prompts, reason: 'one request per prompt');
    for (final r in reqs) {
      final d = (await repo.request(r.id)).value;
      expect(d.items.first.id, r.id, reason: 'a request starts with its prompt');
      expect(d.items.first.kind, 'prompt');
      expect(d.items.length, r.events);
      expect(d.items.where((e) => e.kind == 'prompt').length, 1, reason: 'the next prompt starts the next request');
      expect(d.items.map((e) => e.session).toSet().length, 1);
      for (var i = 1; i < d.items.length; i++) {
        expect(d.items[i].tsMs, greaterThanOrEqualTo(d.items[i - 1].tsMs));
      }
    }
    await expectLater(repo.request(999999999), throwsA(isA<ApiBadRequest>()));
  });

  test('ledger from the real core: totals equal the day totals and the per-day rows', () async {
    final repo = Repository(ApiClient(settings, http.Client()), _Mem());
    final day = (await repo.calendar()).value.days.reduce((a, b) => a.events >= b.events ? a : b).day;
    final totals = (await repo.day(day)).value.totals;
    final l = (await repo.ledger(day, 7)).value;
    expect(l.to, day);
    expect(l.byDay.length, 7, reason: 'every day of the range is present, empty ones as zeros');
    expect(l.byDay.last.key, day);
    expect(l.byDay.last.sums.tokensIn, totals.tokensIn);
    expect(l.byDay.last.sums.tokensOut, totals.tokensOut);
    expect(l.totals.tokensIn, l.byDay.fold<int>(0, (n, r) => n + r.sums.tokensIn), reason: 'range total is the sum of its days');
    expect(l.totals.tokensOut, l.byDay.fold<int>(0, (n, r) => n + r.sums.tokensOut));
    expect(l.byModel.fold<int>(0, (n, r) => n + r.sums.tokensIn), l.totals.tokensIn, reason: 'models account for every token');
    expect(l.byRole.fold<int>(0, (n, r) => n + r.sums.tokensIn), l.totals.tokensIn);
    expect(l.events, greaterThan(0));
    expect(l.withTokens == 0, l.totals.total + l.totals.tokensCache == 0, reason: 'events count as carrying tokens only when a count is non-zero (hooks record 0)');
    await expectLater(repo.ledger('nope', 7), throwsArgumentError);
  });

  test('rules from the real core: a real violation, and a rule that cannot run is reported, not passed', () async {
    final repo = Repository(ApiClient(settings, http.Client()), _Mem());
    final r = (await repo.rules()).value;
    expect(r.configured, isTrue);
    expect(r.error, isNull);
    expect(r.filesChecked, greaterThan(0));
    final tiny = r.rules.firstWhere((x) => x.id == 'tiny-files');
    expect(tiny.violations, 1, reason: 'a.dart has 2 lines');
    expect(r.violations.single.file, 'a.dart');
    expect(r.violations.single.detail, contains('2 lines'));
    final oops = r.rules.firstWhere((x) => x.id == 'oops');
    expect(oops.error, contains('unknown rule kind'));
    expect(r.errors, 1);
    expect(r.brokenRules, 1);
  });

  test('security from the real core: day facts and code tags parse; the quiet seed day has nothing flagged it cannot explain', () async {
    final repo = Repository(ApiClient(settings, http.Client()), _Mem());
    final day = (await repo.calendar()).value.days.reduce((a, b) => a.events >= b.events ? a : b).day;
    final totals = (await repo.day(day)).value.totals;
    final s = (await repo.daySecurity(day)).value;
    expect(s.events, totals.events);
    expect(s.toolCalls, totals.toolCalls);
    expect(s.sensitive.items.length, lessThanOrEqualTo(s.sensitive.count));
    expect(s.redactionTotal, s.redactions.fold<int>(0, (n, r) => n + r.count));
    expect(s.limits, isNotEmpty);
    final empty = (await repo.daySecurity('2001-01-01')).value;
    expect(empty.events, 0);
    final tags = (await repo.codeSecurity()).value;
    expect(tags.filesIndexed, greaterThan(0));
    expect(tags.tags.map((t) => t.tag), containsAll(['card', 'credential', 'token', 'identity', 'account']));
    expect(tags.tags.every((t) => t.symbols >= t.examples.length), isTrue);
  });

  test('radar from the real core: the indexed file is on the map, nothing is lit by hook-only events, and edges stay inside the map', () async {
    final repo = Repository(ApiClient(settings, http.Client()), _Mem());
    final day = (await repo.calendar()).value.days.reduce((a, b) => a.events >= b.events ? a : b).day;
    final m = (await repo.radar(day)).value;
    expect(m.filesIndexed, 1);
    expect(m.nodes.single.path, 'a.dart');
    expect(m.nodes.single.lines, 2);
    expect(m.truncated, isFalse);
    final paths = m.nodes.map((n) => n.path).toSet();
    expect(m.edges.every((e) => paths.contains(e.from) && paths.contains(e.to)), isTrue);
    expect(m.touched, m.nodes.where((n) => n.touched).length);
    expect((await repo.radar('2001-01-01')).value.touched, 0);
  });

  test('history from the real core: every commit indexed as it was, the older one is the baseline, drift only where something changed', () async {
    final repo = Repository(ApiClient(settings, http.Client()), _Mem());
    final h = (await repo.history()).value;
    expect(h.git, isTrue);
    expect(h.supported, isTrue);
    expect(h.pending, 0);
    expect(h.commits.map((c) => c.subject), ['second', 'first']);
    final (second, first) = (h.commits[0], h.commits[1]);
    expect(first.baseline, isTrue);
    expect(first.drift, isNull);
    expect(first.snapshot!.files, 1);
    expect(first.snapshot!.lines, 2);
    expect(second.snapshot!.files, 2, reason: 'b.dart exists in that commit even though it is gone from the working tree');
    expect(second.drift!.files, 1);
    expect(second.drift!.newCycles, isEmpty);
    expect(first.snapshot!.rulesConfigured, isTrue);
    expect(first.snapshot!.brokenRules, 1, reason: 'the nonsense rule cannot run, on every commit');
    expect(first.error, isNull);
    // The live index is not touched by time travel.
    expect((await repo.radar('2001-01-01')).value.filesIndexed, 1);
  });

  test('code and git from the real core: today\'s two real commits, the staged deletion, no Transcendence files, and agent totals that add up', () async {
    final repo = Repository(ApiClient(settings, http.Client()), _Mem());
    final today = '${DateTime.now().year.toString().padLeft(4, '0')}-${DateTime.now().month.toString().padLeft(2, '0')}-${DateTime.now().day.toString().padLeft(2, '0')}';
    final c = (await repo.dayCode(today)).value;
    expect(c.git.supported, isTrue, reason: c.git.reason);
    expect(c.git.commits.map((x) => x.subject), ['second', 'first']);
    final second = c.git.commits.first;
    expect(second.files, 1);
    expect(second.items.single.path, 'b.dart');
    expect(second.ins, greaterThan(0));
    final w = c.git.working!;
    expect(w.items.map((i) => '${i.status}:${i.path}'), ['deleted:b.dart'], reason: 'the staged removal is the only difference, and .transcendence is not listed');
    expect(w.count, w.items.length);
    expect(c.filesChanged, lessThanOrEqualTo(c.actors.fold<int>(0, (n, a) => n + a.changes)));
    for (final a in c.actors) {
      expect(a.files.where((f) => f.writes > 0).length, a.changes);
      expect(a.files.where((f) => f.reads > 0).length, a.reads);
    }
    expect((await repo.dayCode('2001-01-01')).value.actors, isEmpty);
  });

  test('background work from the real core: the profile is recognised, the hook-only seed started nothing, and counts always add up', () async {
    final repo = Repository(ApiClient(settings, http.Client()), _Mem());
    final today = '${DateTime.now().year.toString().padLeft(4, '0')}-${DateTime.now().month.toString().padLeft(2, '0')}-${DateTime.now().day.toString().padLeft(2, '0')}';
    final w = (await repo.background(today, 30)).value;
    expect(w.configured, isTrue, reason: 'the claude-code profile has a [background] section');
    expect(w.total, 0, reason: 'no seed tool call carried the background flag');
    expect(w.tasks, isEmpty);
    expect(w.byStatus.values.fold<int>(0, (n, v) => n + v), w.total);
    expect(w.byTool.values.fold<int>(0, (n, v) => n + v), w.total);
    expect(w.unmatched.length, lessThanOrEqualTo(w.unmatchedTotal));
    expect(w.to, today);
  });

  test('cost from the real core: the hook-only seed has no tokens, no prices file means no spend, and slices add up', () async {
    final repo = Repository(ApiClient(settings, http.Client()), _Mem());
    final today = '${DateTime.now().year.toString().padLeft(4, '0')}-${DateTime.now().month.toString().padLeft(2, '0')}-${DateTime.now().day.toString().padLeft(2, '0')}';
    final days = (await repo.calendar()).value.days.where((d) => d.events > 0).map((d) => d.day).toList()..sort();
    final r = (await repo.cost(days.last, 90)).value;
    expect(r.totals.events, 0, reason: 'hook events carry no tokens');
    expect(r.totals.spend, isNull, reason: 'no prices file exists, so spend is absent rather than 0');
    expect(r.pricesPresent, isFalse);
    expect(r.actors, isEmpty);
    expect(r.notAvailable, isNotEmpty);
    final l = (await repo.ledger(days.last, 90)).value;
    expect(r.totals.tokensIn, l.totals.tokensIn, reason: 'cost agrees with the token ledger');
    expect((await repo.cost(today, 7)).value.to, today);
  });

  test('environment from the real core: git is found with its version, config files are watched, a second look sees no change, and the seed has no agent edits', () async {
    final repo = Repository(ApiClient(settings, http.Client()), _Mem());
    final today = '${DateTime.now().year.toString().padLeft(4, '0')}-${DateTime.now().month.toString().padLeft(2, '0')}-${DateTime.now().day.toString().padLeft(2, '0')}';
    final a = (await repo.environment(today, 7)).value;
    final git = a.toolchains.firstWhere((t) => t.name == 'Git');
    expect(git.version, startsWith('git version'), reason: 'the real git was asked for its version');
    expect(git.versionError, isNull);
    expect(a.config, isNotEmpty);
    expect(a.config.every((f) => f.scope == 'user' || f.scope == 'project'), isTrue);
    expect(a.config.where((f) => f.exists).every((f) => f.bytes != null && f.watchingSinceMs != null), isTrue, reason: 'every file that exists is being watched from now');
    expect(a.config.where((f) => !f.exists).every((f) => f.bytes == null), isTrue);
    expect(a.edits, isEmpty, reason: 'the seed is hook-only and edits no config file');
    expect(a.notAvailable, isNotEmpty);
    final b = (await repo.environment(today, 7)).value;
    expect(b.config.map((f) => f.changes).fold<int>(0, (n, c) => n + c), a.config.map((f) => f.changes).fold<int>(0, (n, c) => n + c), reason: 'nothing changed between two looks');
  });

  test('documents from the real core: the SRS reads the real index and rules, the day report reads the real seed, saving writes a file, and unknowns are refused', () async {
    final repo = Repository(ApiClient(settings, http.Client()), _Mem());
    final srs = (await repo.doc('srs', null)).value;
    expect(srs.title, 'Software Requirements Specification');
    expect(srs.markdown, contains('| `(root)` | 1 | 2 |'), reason: 'the one indexed file is the only component');
    expect(srs.markdown, contains('| tiny-files | max_lines | error |'), reason: 'the project rules are in the constraints');
    expect(srs.markdown, contains('rule cannot run'), reason: 'a broken rule is said to be broken, not left out');
    expect(srs.markdown, contains('Not derivable from code'));
    final dfd = (await repo.doc('dfd', null)).value;
    expect(dfd.hasSvg, isTrue);
    expect((await repo.doc('frd', null)).value.hasSvg, isFalse);
    final days = (await repo.calendar()).value.days.where((d) => d.events > 0).map((d) => d.day).toList()..sort();
    final rep = (await repo.doc('day', days.last)).value;
    expect(rep.markdown, contains('Agent activity report, ${days.last}'));
    expect(rep.markdown, contains('| Requests |'));
    final path = await repo.saveDoc('srs', 'md', null);
    expect(path, endsWith('.transcendence/docs/srs.md'));
    expect(File(path).readAsStringSync(), startsWith('# '));
    await expectLater(repo.doc('nope', null), throwsA(isA<ApiBadRequest>()));
    await expectLater(repo.doc('day', '2001-01-01'), throwsA(isA<ApiBadRequest>()));
    await expectLater(repo.saveDoc('srs', 'exe', null), throwsA(isA<ApiBadRequest>()));
  });

  test('budgets from the real core: no budget file means nothing is limited, and the report says where to add one', () async {
    final repo = Repository(ApiClient(settings, http.Client()), _Mem());
    final today = '${DateTime.now().year.toString().padLeft(4, '0')}-${DateTime.now().month.toString().padLeft(2, '0')}-${DateTime.now().day.toString().padLeft(2, '0')}';
    final b = (await repo.budgets(today, 7)).value;
    expect(b.budgets, isEmpty);
    expect(b.file, isNull);
    expect(b.suggestedFile, endsWith('.transcendence/budget.toml'));
    expect(b.events, isEmpty);
    expect(b.notAvailable.any((n) => n.contains('Money budgets')), isTrue);
  });

  test('plugins from the real core: no plugins in the scratch HOME, the folders are named, and an unknown panel is a clear error', () async {
    final repo = Repository(ApiClient(settings, http.Client()), _Mem());
    final p = (await repo.plugins()).value;
    expect(p.items, isEmpty);
    expect(p.userDir, endsWith('.transcendence/plugins'));
    expect(p.projectDir, endsWith('.transcendence/plugins'));
    expect(p.trustFile, endsWith('.transcendence/plugins.toml'));
    await expectLater(repo.pluginPanel('nope', 'x'), throwsA(isA<ApiException>()));
  });

  test('network from the real core: earlier calls are in the log with bodies, newest first, headers as sent', () async {
    final repo = Repository(ApiClient(settings, http.Client()), _Mem());
    final today = '${DateTime.now().year.toString().padLeft(4, '0')}-${DateTime.now().month.toString().padLeft(2, '0')}-${DateTime.now().day.toString().padLeft(2, '0')}';
    final p = (await repo.network(today)).value;
    expect(p.items, isNotEmpty);
    expect(p.items.first.id, greaterThan(p.items.last.id), reason: 'newest first');
    final health = p.items.firstWhere((c) => c.path == '/api/health');
    final d = (await repo.networkCall(health.id)).value;
    expect(d.respBody, contains('"ok":true'));
    expect(d.reqHeaders, contains('Bearer ${settings.token}'), reason: 'headers are stored as sent');
    expect(p.items.any((c) => c.path.contains('network')), isFalse);
    await expectLater(repo.networkCall(999999999), throwsA(isA<ApiException>()));
  });

  test('waste from the real core: the report parses, the limits come from the core, and every finding meets them', () async {
    final repo = Repository(ApiClient(settings, http.Client()), _Mem());
    final today = '${DateTime.now().year.toString().padLeft(4, '0')}-${DateTime.now().month.toString().padLeft(2, '0')}-${DateTime.now().day.toString().padLeft(2, '0')}';
    final w = (await repo.waste(today, 30)).value;
    expect(w.repeatReads, 3);
    expect(w.repeatFailures, 3);
    expect(w.searchLoop, 5);
    expect(w.kinds.map((k) => k.kind), ['repeated_read', 'repeated_failure', 'search_loop']);
    expect(w.kinds.fold<int>(0, (n, k) => n + k.findings), w.total);
    final limit = {'repeated_read': 3, 'repeated_failure': 3, 'search_loop': 5};
    for (final f in w.findings) {
      expect(f.count, greaterThanOrEqualTo(limit[f.kind]!), reason: '${f.kind} ${f.target}');
      expect(f.lastMs, greaterThanOrEqualTo(f.firstMs));
    }
    expect(w.notAvailable.any((n) => n.contains('no call is blocked')), isTrue);
  });

  test('agent profile from the real core: the hook-only seed has no models or context, permission mode comes from the hooks, instruction files are listed', () async {
    final repo = Repository(ApiClient(settings, http.Client()), _Mem());
    final today = '${DateTime.now().year.toString().padLeft(4, '0')}-${DateTime.now().month.toString().padLeft(2, '0')}-${DateTime.now().day.toString().padLeft(2, '0')}';
    final days = (await repo.calendar()).value.days.where((d) => d.events > 0).map((d) => d.day).toList()..sort();
    final r = (await repo.agents(days.last, 90)).value;
    expect(r.models, isEmpty, reason: 'hook events carry no model or tokens');
    expect(r.actors.every((a) => a.requests == 0 && a.ctxMax == 0), isTrue, reason: 'no request has token counts, so no context size is claimed');
    expect(r.actors, isNotEmpty);
    expect(r.actors.fold<int>(0, (n, a) => n + a.toolCalls), greaterThan(0));
    expect(r.compactionsTotal, 0);
    expect(r.instructions, isNotEmpty);
    expect(r.instructions.every((f) => f.exists == (f.bytes != null)), isTrue);
    expect(r.memoryPattern, contains('memory'));
    expect(r.notAvailable, isNotEmpty);
    expect((await repo.agents(today, 7)).value.to, today);
  });

  test('sessions and compare from the real core: real sessions are listed, stats agree with the day totals, an unknown session is not found', () async {
    final repo = Repository(ApiClient(settings, http.Client()), _Mem());
    final list = (await repo.sessions()).value;
    expect(list, isNotEmpty);
    expect(list.every((x) => x.id.isNotEmpty && x.events > 0 && x.lastMs >= x.firstMs), isTrue);
    final one = list.first;
    final same = (await repo.compare(one.id, one.id)).value;
    expect(same.a.found, isTrue);
    expect(same.a.events, one.events, reason: 'the list and the comparison count the same events');
    expect(same.a.toolCalls, one.toolCalls);
    expect(same.a.events, same.b.events);
    expect(same.tools.fold<int>(0, (n, t) => n + t.a), same.a.toolCalls, reason: 'the per-tool rows add up to the total');
    expect(same.a.hasTokens, isFalse, reason: 'the seed log is hook-only: no token counts, so none are claimed');
    expect(same.onlyA, isEmpty);
    final gone = (await repo.compare(one.id, 'no-such-session')).value;
    expect(gone.b.found, isFalse);
    expect(gone.a.found, isTrue);
  });

  test('tools from the real core: counts add up to the day total, every call links to a real request, quiet ranges are empty', () async {
    final repo = Repository(ApiClient(settings, http.Client()), _Mem());
    final cal = (await repo.calendar()).value;
    final day = cal.days.reduce((a, b) => a.events >= b.events ? a : b).day;
    final o = (await repo.tools(day, 7)).value;
    expect(o.tools, isNotEmpty);
    expect(o.tools.every((x) => x.failed <= x.calls && x.timed <= x.calls), isTrue);
    expect(o.tools.every((x) => x.timed > 0 || x.avgMs == null), isTrue, reason: 'no timing recorded means no average, not 0');
    final sum = o.tools.fold<int>(0, (n, x) => n + x.calls);
    final sessions = (await repo.sessions()).value;
    expect(sum, lessThanOrEqualTo(sessions.fold<int>(0, (n, s) => n + s.toolCalls)), reason: 'the range cannot hold more calls than all sessions together');
    final top = o.tools.first;
    final calls = (await repo.toolCalls(top.name, day, 7)).value;
    expect(calls.total, top.calls);
    expect(calls.items, isNotEmpty);
    for (final c in calls.items.where((c) => c.requestId != null)) {
      final req = await ApiClient(settings, http.Client()).request(c.requestId!);
      expect(req['request']['id'], c.requestId, reason: 'the linked request exists');
    }
    expect((await repo.tools('2001-01-01', 7)).value.tools, isEmpty);
  });

  test('hooks from the real core: the scratch HOME has no agent settings so nothing is claimed as configured; the firing log is honest about being empty', () async {
    final repo = Repository(ApiClient(settings, http.Client()), _Mem());
    final cfg = (await repo.hooksConfig()).value;
    final cc = cfg.profiles.firstWhere((p) => p.profile == 'claude-code');
    expect(cc.status, 'not_found');
    expect(cc.events, isEmpty);
    expect(cc.notConnected.length, 9, reason: 'every event the profile listens to is still to connect');
    final day = (await repo.calendar()).value.days.reduce((a, b) => a.events >= b.events ? a : b).day;
    final f = (await repo.hookFirings(day, 30)).value;
    expect(f.recent.length, lessThanOrEqualTo(f.total));
    expect(f.byEvent.fold<int>(0, (n, e) => n + e.count), f.total, reason: 'per-event counts add up to the total');
    expect(f.neverReported, lessThanOrEqualTo(f.toolCalls));
    expect((await repo.hookFirings('2001-01-01', 7)).value.total, 0);
  });

  test('core health from the real core: store counts agree with the calendar, the index matches the working tree, rules agree with the rules endpoint', () async {
    final repo = Repository(ApiClient(settings, http.Client()), _Mem());
    final h = (await repo.core()).value;
    expect(h.version, matches(RegExp(r'^\d+\.\d+\.\d+')));
    final cal = (await repo.calendar()).value;
    expect(h.events.events, cal.days.fold<int>(0, (n, d) => n + d.events), reason: 'the event log total equals the calendar total');
    expect(h.events.days, cal.days.where((d) => d.events > 0).length);
    expect(h.events.bytes, greaterThan(0));
    expect(h.events.mapping.hookEvents, h.events.events, reason: 'the seed log is all hook events');
    expect(h.events.mapping.status, 'ok');
    expect(h.index.present, isTrue);
    expect(h.index.files, greaterThanOrEqualTo(1));
    expect(h.index.missingOnDisk, 0, reason: 'nothing indexed has been deleted');
    expect(h.index.resolved, lessThanOrEqualTo(h.index.edges));
    final r = (await repo.rules()).value;
    expect(h.rules.configured, r.configured);
    expect(h.rules.errors, r.errors);
    expect(h.rules.warnings, r.warnings);
    expect(h.history.present, isTrue, reason: 'the time-travel test already analysed commits in this project');
    expect(h.history.snapshots, greaterThan(0));
  });

  test('bad day is rejected by the core as ApiBadRequest or by the client', () async {
    final client = ApiClient(settings, http.Client());
    expect(() => client.day('nope'), throwsArgumentError);
  });

  test('stopped core: reads fall back to the Hive mirror, flagged', () async {
    final dir = await Directory.systemTemp.createTemp('cr_it_hive');
    addTearDown(() async {
      await Hive.close();
      await dir.delete(recursive: true);
    });
    Hive.init(dir.path);
    final box = await Hive.openBox<String>('it');
    final repo = Repository(ApiClient(settings, http.Client()), HiveMirror(box));
    final live = await repo.calendar();
    expect(live.fromCache, isFalse);
    final dead = Repository(ApiClient(settings.copyWith(baseUrl: 'http://127.0.0.1:${await _freePort()}'), http.Client()), HiveMirror(box));
    final off = await dead.calendar();
    expect(off.fromCache, isTrue);
    expect(off.value.days.length, live.value.days.length);
  });

  test('live feed: a real hook event reaches the dashboard exactly once, and a reconnect misses nothing', () async {
    final c = ProviderContainer(overrides: [
      apiSettingsLoaderProvider.overrideWithValue(() async => settings),
      feedBackoffProvider.overrideWithValue(const [Duration(milliseconds: 50)]),
    ]);
    addTearDown(c.dispose);
    c.listen(liveFeedProvider, (_, _) {});
    await _until(() => c.read(liveFeedProvider).status == FeedStatus.live);
    expect(c.read(liveFeedProvider).events, isEmpty); // starts at "now", not the whole history

    Future<void> hook(String sid) async {
      final payload = (jsonDecode(File(_payload).readAsStringSync()) as Map<String, dynamic>)..['session_id'] = sid;
      final p = await Process.start(_bin, ['--root', root, '--events-db', edb, 'hook', '--profile', 'claude-code', 'UserPromptSubmit'], environment: {'HOME': home});
      p.stdin.write(jsonEncode(payload));
      await p.stdin.close();
      expect(await p.exitCode, 0);
    }

    await hook('it-1');
    await _until(() => c.read(liveFeedProvider).events.any((e) => e.session == 'it-1'));
    final first = c.read(liveFeedProvider).events.where((e) => e.session == 'it-1').toList();
    expect(first.length, 1);
    expect(first.single.kind, 'prompt');

    // Kill the core, write an event while it is down is impossible (same DB, hook still works), then restart.
    core.kill();
    await core.exitCode;
    await _until(() => c.read(liveFeedProvider).status == FeedStatus.reconnecting);
    await hook('it-2'); // happens while the core is down
    core = await Process.start(_bin, ['--root', root, '--events-db', edb, 'serve', '--port', '$port'], environment: {'HOME': home});
    unawaited(core.stderr.drain<void>());
    unawaited(core.stdout.drain<void>());
    await _until(() => c.read(liveFeedProvider).events.any((e) => e.session == 'it-2'), seconds: 20);
    final ids = c.read(liveFeedProvider).events.map((e) => e.id).toList();
    expect(ids.toSet().length, ids.length, reason: 'no duplicates');
    expect(ids, orderedEquals([...ids]..sort()));
    expect(c.read(liveFeedProvider).status, FeedStatus.live);
  });
}

class _Mem implements Mirror {
  final _m = <String, MirrorEntry>{};
  @override
  Future<MirrorEntry?> read(String key) async => _m[key];
  @override
  Future<void> write(String key, String json, int atMs) async => _m[key] = MirrorEntry(json, atMs);
}

Future<void> _until(bool Function() ok, {int seconds = 10}) async {
  final end = DateTime.now().add(Duration(seconds: seconds));
  while (!ok()) {
    if (DateTime.now().isAfter(end)) fail('condition not reached in ${seconds}s');
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
}
