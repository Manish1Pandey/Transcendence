import 'package:transcendence_dashboard/data/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('calendar parses days and removed days, tolerating missing fields', () {
    final c = Calendar.fromJson({
      'removed_days': ['2026-01-01'],
      'items': [
        {'day': '2026-12-11', 'events': 5, 'tokens': 100, 'errors': 1},
        {'day': '2026-12-12'},
      ],
    });
    expect(c.days.length, 2);
    expect(c.days[0].events, 5);
    expect(c.days[1].events, 0);
    expect(c.removedDays, ['2026-01-01']);
    expect(Calendar.fromJson(const {}).days, isEmpty);
  });

  test('day summary parses totals, tools and roles; nulls become zeros', () {
    final s = DaySummary.fromJson({
      'day': '2026-12-12',
      'totals': {'events': 10, 'sessions': 2, 'tool_calls': 4, 'errors': 1, 'first_ms': null, 'last_ms': 99},
      'tools': [
        {'name': 'Bash', 'calls': 3, 'errors': 1, 'avg_ms': 12},
      ],
      'actors': [
        {'actor': 'agent', 'events': 6, 'agents': 1, 'tokens_in': 5, 'tokens_out': 7},
      ],
    });
    expect(s.totals.events, 10);
    expect(s.totals.firstMs, isNull);
    expect(s.totals.lastMs, 99);
    expect(s.totals.tokensIn, 0);
    expect(s.tools.single.name, 'Bash');
    expect(s.roles.single.role, 'agent');
    expect(DaySummary.fromJson(const {}).totals.events, 0);
  });

  test('event item keeps ok tri-state and abandoned flag', () {
    final e = EventItem.fromJson({'id': 7, 'uid': 'u', 'ts_ms': 1, 'kind': 'tool_call', 'name': 'Bash', 'ok': null, 'done': false, 'abandoned': true});
    expect(e.id, 7);
    expect(e.ok, isNull);
    expect(e.done, isFalse);
    expect(e.abandoned, isTrue);
    expect(EventItem.fromJson({'id': 1, 'ok': true}).ok, isTrue);
    expect(EventItem.fromJson({'id': 1, 'ok': 0}).ok, isNotNull); // integer booleans from SQLite must not crash
    expect(EventItem.fromJson(const {}).id, 0);
  });

  test('list parsers skip non-object entries', () {
    expect(parseEvents({'items': [1, 'x', {'id': 3}]}).single.id, 3);
    expect(parseEvents({'items': 'nope'}), isEmpty);
    expect(parseActors({'items': [{'actor': 'subagent:a1', 'events': 2}]}).single.actor, 'subagent:a1');
    expect(parseRunning({'items': [{'name': 'Bash', 'elapsed_ms': 5, 'state': 'stale'}]}).single.stale, isTrue);
  });

  test('code stats', () {
    final s = CodeStats.fromJson({'files': 3, 'symbols': 9, 'items': [{'lang': 'dart', 'files': 3}]});
    expect(s.languages['dart'], 3);
    expect(s.edges, 0);
  });
}
