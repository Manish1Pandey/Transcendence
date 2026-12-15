import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'package:transcendence_dashboard/core/config/api_settings.dart';

ProviderContainer containerWith(ApiSettings s) =>
    ProviderContainer(overrides: [apiSettingsLoaderProvider.overrideWithValue(() async => s)]);

void main() {
  test('settings come from the loader, nothing hardcoded', () async {
    final c = containerWith(const ApiSettings(baseUrl: 'http://127.0.0.1:9000', token: 'abc'));
    addTearDown(c.dispose);
    final s = await c.read(apiSettingsProvider.future);
    expect(s.baseUrl, 'http://127.0.0.1:9000');
    expect(s.hasToken, isTrue);
  });

  test('missing token is reported, not invented', () async {
    final c = containerWith(const ApiSettings(baseUrl: 'http://127.0.0.1:7878', token: '  '));
    addTearDown(c.dispose);
    expect((await c.read(apiSettingsProvider.future)).hasToken, isFalse);
  });

  test('manual token entry updates state', () async {
    final c = containerWith(const ApiSettings(baseUrl: 'http://127.0.0.1:7878', token: ''));
    addTearDown(c.dispose);
    await c.read(apiSettingsProvider.future);
    c.read(apiSettingsProvider.notifier).setManual(token: ' tok ');
    expect(c.read(apiSettingsProvider).value!.token, 'tok');
    expect(c.read(apiSettingsProvider).value!.baseUrl, 'http://127.0.0.1:7878');
  });

  test('URLs: query is preserved, websocket carries the token, https maps to wss', () {
    const s = ApiSettings(baseUrl: 'http://127.0.0.1:7878', token: 'T');
    expect(s.uri('/api/day/2026-12-03/events', {'kind': 'prompt'}).toString(), 'http://127.0.0.1:7878/api/day/2026-12-03/events?kind=prompt');
    expect(s.wsUri('/api/stream', {'after': '5'}).toString(), 'ws://127.0.0.1:7878/api/stream?after=5&token=T');
    expect(const ApiSettings(baseUrl: 'https://h:1', token: 'T').wsUri('/x').scheme, 'wss');
    expect(s.authHeaders, {'Authorization': 'Bearer T'});
  });
}
