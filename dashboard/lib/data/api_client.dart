import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../core/config/api_settings.dart';

/// Typed failures so screens can say what is wrong instead of showing a stack trace.
sealed class ApiException implements Exception {
  const ApiException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// The core is not running or not reachable. The only failure the offline mirror may answer for.
class ApiUnreachable extends ApiException {
  const ApiUnreachable(super.message);
}

/// 401/403: wrong or missing token, or a blocked Host/Origin. Never masked by cached data.
class ApiUnauthorized extends ApiException {
  const ApiUnauthorized(super.message);
}

class ApiBadRequest extends ApiException {
  const ApiBadRequest(super.message);
}

class ApiServerError extends ApiException {
  const ApiServerError(super.message);
}

final _dayRe = RegExp(r'^\d{4}-\d{2}-\d{2}$');

/// Thin, typed-by-parsing-later client for the local API. Returns decoded JSON maps.
class ApiClient {
  ApiClient(this.settings, this._http, {this.timeout = const Duration(seconds: 8)});

  final ApiSettings settings;
  final http.Client _http;
  final Duration timeout;

  Future<Map<String, dynamic>> _get(String path, [Map<String, String>? query]) => _send('GET', path, query);

  Future<Map<String, dynamic>> _post(String path, [Map<String, String>? query]) => _send('POST', path, query);

  Future<Map<String, dynamic>> _send(String method, String path, Map<String, String>? query) async {
    if (!settings.hasToken) throw const ApiUnauthorized('No API token. Start `transcendence serve`, or paste the token in Settings.');
    final http.Response r;
    try {
      final u = settings.uri(path, query);
      r = await (method == 'POST' ? _http.post(u, headers: settings.authHeaders) : _http.get(u, headers: settings.authHeaders)).timeout(timeout);
    } on TimeoutException {
      throw const ApiUnreachable('The Transcendence core did not answer in time.');
    } on http.ClientException catch (e) {
      throw ApiUnreachable('Cannot reach the Transcendence core (${e.message}).');
    } catch (e) {
      // SocketException and friends (dart:io is not importable on web, so match broadly).
      throw ApiUnreachable('Cannot reach the Transcendence core ($e).');
    }
    if (r.statusCode == 401 || r.statusCode == 403) throw ApiUnauthorized('The core refused the request (${r.statusCode}): ${r.body}');
    if (r.statusCode >= 500) throw ApiServerError('Core error ${r.statusCode}: ${r.body}');
    Object? body;
    try {
      body = jsonDecode(r.body);
    } on FormatException {
      throw ApiServerError('The core sent something that is not JSON (HTTP ${r.statusCode}).');
    }
    if (r.statusCode >= 400) throw ApiBadRequest(body is Map && body['error'] != null ? '${body['error']}' : 'Bad request (${r.statusCode})');
    if (body is! Map<String, dynamic>) throw const ApiServerError('Unexpected response shape from the core.');
    return body;
  }

  static String _day(String d) {
    if (!_dayRe.hasMatch(d)) throw ArgumentError.value(d, 'day', 'expected yyyy-MM-dd');
    return d;
  }

  Future<Map<String, dynamic>> health() => _get('/api/health');
  Future<Map<String, dynamic>> calendar() => _get('/api/calendar');
  Future<Map<String, dynamic>> day(String d) => _get('/api/day/${_day(d)}');
  Future<Map<String, dynamic>> dayEvents(String d, {String? session, String? kind, String? actor, int? fromMs, int? toMs, int? afterTs, int? afterId, bool newestFirst = false, bool withText = false, int limit = 500}) =>
      _get('/api/day/${_day(d)}/events', {
        'session': ?session,
        'kind': ?kind,
        'actor': ?actor,
        if (fromMs != null) 'from_ms': '$fromMs',
        if (toMs != null) 'to_ms': '$toMs',
        if (afterTs != null && afterId != null) ...{'after_ts': '$afterTs', 'after_id': '$afterId'},
        if (newestFirst) 'order': 'desc',
        if (withText) 'has_text': '1',
        'limit': '$limit',
      });
  Future<Map<String, dynamic>> dayNetwork(String d, {String? kind, String? q, bool failed = false, int limit = 300}) =>
      _get('/api/day/${_day(d)}/network', {'kind': ?kind, if (q != null && q.isNotEmpty) 'q': q, if (failed) 'failed': '1', 'order': 'desc', 'limit': '$limit'});
  Future<Map<String, dynamic>> networkCall(int id) => _get('/api/network/$id');
  Future<Map<String, dynamic>> event(int id) => _get('/api/event/$id');
  Future<Map<String, dynamic>> dayHours(String d) => _get('/api/day/${_day(d)}/hours');
  Future<Map<String, dynamic>> dayRequests(String d) => _get('/api/day/${_day(d)}/requests');
  Future<Map<String, dynamic>> request(int id) => _get('/api/request/$id');
  Future<Map<String, dynamic>> dayTree(String d) => _get('/api/day/${_day(d)}/tree');
  Future<Map<String, dynamic>> dayActors(String d, {int limit = 200}) => _get('/api/day/${_day(d)}/actors', {'limit': '$limit'});
  Future<Map<String, dynamic>> ledger(String to, {int days = 7}) => _get('/api/ledger', {'to': _day(to), 'days': '$days'});
  Future<Map<String, dynamic>> sessions({int limit = 30}) => _get('/api/sessions', {'limit': '$limit'});
  Future<Map<String, dynamic>> compare(String a, String b) => _get('/api/compare', {'a': a, 'b': b});
  Future<Map<String, dynamic>> tools(String to, {int days = 7}) => _get('/api/tools', {'to': _day(to), 'days': '$days'});
  Future<Map<String, dynamic>> toolCalls(String name, String to, {int days = 7, int limit = 50}) => _get('/api/tool-calls', {'name': name, 'to': _day(to), 'days': '$days', 'limit': '$limit'});
  Future<Map<String, dynamic>> dayCode(String d) => _get('/api/day/${_day(d)}/code');
  Future<Map<String, dynamic>> background(String to, {int days = 7}) => _get('/api/background', {'to': _day(to), 'days': '$days'});
  Future<Map<String, dynamic>> plugins() => _get('/api/plugins');
  Future<Map<String, dynamic>> pluginPanel(String name, String id) => _get('/api/plugins/${Uri.encodeComponent(name)}/panels/${Uri.encodeComponent(id)}');
  Future<Map<String, dynamic>> doc(String kind, {String? day}) => _get('/api/docs/$kind', {if (day != null) 'day': _day(day)});
  Future<Map<String, dynamic>> saveDoc(String kind, String format, {String? day}) => _post('/api/docs/$kind', {'format': format, if (day != null) 'day': _day(day)});
  Future<Map<String, dynamic>> budgets(String to, {int days = 7}) => _get('/api/budgets', {'to': _day(to), 'days': '$days'});
  Future<Map<String, dynamic>> waste(String to, {int days = 7}) => _get('/api/waste', {'to': _day(to), 'days': '$days'});
  Future<Map<String, dynamic>> agents(String to, {int days = 7}) => _get('/api/agents', {'to': _day(to), 'days': '$days'});
  Future<Map<String, dynamic>> environment(String to, {int days = 7}) => _get('/api/environment', {'to': _day(to), 'days': '$days'});
  Future<Map<String, dynamic>> cost(String to, {int days = 7}) => _get('/api/cost', {'to': _day(to), 'days': '$days'});
  Future<Map<String, dynamic>> core() => _get('/api/core');
  Future<Map<String, dynamic>> hooksConfig() => _get('/api/hooks/config');
  Future<Map<String, dynamic>> hookFirings(String to, {int days = 7, int limit = 50}) => _get('/api/hooks/firings', {'to': _day(to), 'days': '$days', 'limit': '$limit'});
  Future<Map<String, dynamic>> rules() => _get('/api/rules');
  Future<Map<String, dynamic>> history({int limit = 30, int depth = 2, int budget = 12}) => _get('/api/history', {'limit': '$limit', 'depth': '$depth', 'budget': '$budget'});
  Future<Map<String, dynamic>> daySecurity(String d) => _get('/api/day/${_day(d)}/security');
  Future<Map<String, dynamic>> codeSecurity() => _get('/api/security/code');
  Future<Map<String, dynamic>> dayRadar(String d) => _get('/api/day/${_day(d)}/radar');
  Future<Map<String, dynamic>> running() => _get('/api/running');
  Future<Map<String, dynamic>> codeStats() => _get('/api/code/stats');
  Future<Map<String, dynamic>> codeContext(String task) => _get('/api/code/context', {'task': task});
  Future<Map<String, dynamic>> codeImpact(String symbol, {bool all = false}) => _get('/api/code/impact', {'symbol': symbol, if (all) 'all': '1'});
}
