import 'dart:io';

import 'api_settings.dart';

/// Desktop: API address from TRANSCENDENCE_API (default loopback), token from ~/.transcendence/token written by the core.
Future<ApiSettings> loadApiSettings({Map<String, String>? environment}) async {
  final env = environment ?? Platform.environment;
  final base = env['TRANSCENDENCE_API'] ?? 'http://127.0.0.1:7878';
  final home = env['HOME'] ?? env['USERPROFILE'] ?? '';
  var token = '';
  if (home.isNotEmpty) {
    final f = File('$home${Platform.pathSeparator}.transcendence${Platform.pathSeparator}token');
    if (await f.exists()) token = (await f.readAsString()).trim();
  }
  return ApiSettings(baseUrl: base, token: token);
}
