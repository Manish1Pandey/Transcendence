import 'api_settings.dart';

/// Web: served by the core itself, so the API is the page origin; the token arrives in the URL fragment (`#token=...`).
Future<ApiSettings> loadApiSettings({Map<String, String>? environment}) async => settingsFromUri(Uri.base);

ApiSettings settingsFromUri(Uri u) {
  final frag = u.fragment.isEmpty ? <String, String>{} : Uri.splitQueryString(u.fragment);
  final token = frag['token'] ?? u.queryParameters['token'] ?? '';
  return ApiSettings(baseUrl: u.origin, token: token);
}
