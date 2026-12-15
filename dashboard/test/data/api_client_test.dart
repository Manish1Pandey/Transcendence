import 'dart:convert';

import 'package:transcendence_dashboard/core/config/api_settings.dart';
import 'package:transcendence_dashboard/data/api_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _s = ApiSettings(baseUrl: 'http://127.0.0.1:7878', token: 'tok');

ApiClient _c(MockClient m, {ApiSettings s = _s, Duration timeout = const Duration(seconds: 2)}) => ApiClient(s, m, timeout: timeout);

http.Response _j(Object o, [int code = 200]) => http.Response(jsonEncode(o), code, headers: {'content-type': 'application/json'});

void main() {
  test('sends the bearer token and parses the body', () async {
    late http.Request seen;
    final c = _c(MockClient((r) async {
      seen = r;
      return _j({'ok': true});
    }));
    expect(await c.health(), {'ok': true});
    expect(seen.headers['Authorization'], 'Bearer tok');
    expect(seen.url.path, '/api/health');
  });

  test('401 and 403 map to ApiUnauthorized', () async {
    for (final code in [401, 403]) {
      await expectLater(_c(MockClient((_) async => _j({'error': 'x'}, code))).calendar(), throwsA(isA<ApiUnauthorized>()));
    }
  });

  test('5xx, non-JSON and wrong shape map to ApiServerError; 4xx to ApiBadRequest', () async {
    await expectLater(_c(MockClient((_) async => http.Response('boom', 500))).calendar(), throwsA(isA<ApiServerError>()));
    await expectLater(_c(MockClient((_) async => http.Response('<html>', 200))).calendar(), throwsA(isA<ApiServerError>()));
    await expectLater(_c(MockClient((_) async => _j([1, 2]))).calendar(), throwsA(isA<ApiServerError>()));
    await expectLater(_c(MockClient((_) async => _j({'error': 'bad day'}, 400))).calendar(), throwsA(isA<ApiBadRequest>().having((e) => e.message, 'message', 'bad day')));
  });

  test('network failure and timeout map to ApiUnreachable', () async {
    await expectLater(_c(MockClient((_) async => throw http.ClientException('refused'))).calendar(), throwsA(isA<ApiUnreachable>()));
    await expectLater(_c(MockClient((_) async => throw Exception('socket'))).calendar(), throwsA(isA<ApiUnreachable>()));
    final slow = MockClient((_) async {
      await Future<void>.delayed(const Duration(milliseconds: 300));
      return _j({});
    });
    await expectLater(_c(slow, timeout: const Duration(milliseconds: 20)).calendar(), throwsA(isA<ApiUnreachable>()));
  });

  test('no token fails before any request is made', () async {
    var calls = 0;
    final c = _c(MockClient((_) async {
      calls++;
      return _j({});
    }), s: const ApiSettings(baseUrl: 'http://127.0.0.1:7878', token: ' '));
    await expectLater(c.calendar(), throwsA(isA<ApiUnauthorized>()));
    expect(calls, 0);
  });

  test('day must be yyyy-MM-dd (no path injection)', () {
    final c = _c(MockClient((_) async => _j({})));
    for (final bad in ['../x', '2026-1-1', '', '2026-12-12/events']) {
      expect(() => c.day(bad), throwsArgumentError);
    }
  });

  test('query parameters are passed through', () async {
    late Uri u;
    final c = _c(MockClient((r) async {
      u = r.url;
      return _j({});
    }));
    await c.dayEvents('2026-12-12', session: 's1', kind: 'prompt', limit: 20);
    expect(u.path, '/api/day/2026-12-12/events');
    expect(u.queryParameters, {'session': 's1', 'kind': 'prompt', 'limit': '20'});
    await c.codeImpact('Foo', all: true);
    expect(u.queryParameters, {'symbol': 'Foo', 'all': '1'});
  });
}
