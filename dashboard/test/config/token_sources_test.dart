import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:transcendence_dashboard/core/config/token_source_io.dart' as io;
import 'package:transcendence_dashboard/core/config/token_source_web.dart' as web;

void main() {
  group('desktop token source', () {
    late Directory home;
    setUp(() => home = Directory.systemTemp.createTempSync('cr_home_'));
    tearDown(() => home.deleteSync(recursive: true));

    test('reads the token file the core wrote, trimmed', () async {
      Directory('${home.path}/.transcendence').createSync();
      File('${home.path}/.transcendence/token').writeAsStringSync('abc123\n');
      final s = await io.loadApiSettings(environment: {'HOME': home.path});
      expect(s.token, 'abc123');
      expect(s.baseUrl, 'http://127.0.0.1:7878');
      expect(s.hasToken, isTrue);
    });

    test('no token file means hasToken is false (no invention)', () async {
      final s = await io.loadApiSettings(environment: {'HOME': home.path});
      expect(s.hasToken, isFalse);
    });

    test('TRANSCENDENCE_API overrides the address', () async {
      final s = await io.loadApiSettings(environment: {'HOME': home.path, 'TRANSCENDENCE_API': 'http://127.0.0.1:9999'});
      expect(s.baseUrl, 'http://127.0.0.1:9999');
    });
  });

  group('web token source', () {
    test('API is the page origin; token comes from the URL fragment', () {
      final s = web.settingsFromUri(Uri.parse('http://127.0.0.1:7878/#token=tok99'));
      expect(s.baseUrl, 'http://127.0.0.1:7878');
      expect(s.token, 'tok99');
    });

    test('falls back to a query token, and to empty when absent', () {
      expect(web.settingsFromUri(Uri.parse('http://localhost:7878/?token=q1')).token, 'q1');
      expect(web.settingsFromUri(Uri.parse('http://localhost:7878/')).hasToken, isFalse);
    });
  });
}
