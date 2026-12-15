import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'token_source.dart';

/// Where the local Transcendence API is and how to authenticate to it. Nothing here is hardcoded to a machine.
class ApiSettings {
  const ApiSettings({required this.baseUrl, required this.token});

  final String baseUrl;
  final String token;

  bool get hasToken => token.trim().isNotEmpty;

  Uri uri(String path, [Map<String, String>? query]) {
    final base = Uri.parse(baseUrl);
    return base.replace(path: path, queryParameters: query == null || query.isEmpty ? null : query);
  }

  Uri wsUri(String path, [Map<String, String>? query]) {
    final u = uri(path, {...?query, 'token': token});
    return u.replace(scheme: u.scheme == 'https' ? 'wss' : 'ws');
  }

  Map<String, String> get authHeaders => {'Authorization': 'Bearer $token'};

  ApiSettings copyWith({String? baseUrl, String? token}) => ApiSettings(baseUrl: baseUrl ?? this.baseUrl, token: token ?? this.token);

  @override
  bool operator ==(Object other) => other is ApiSettings && other.baseUrl == baseUrl && other.token == token;

  @override
  int get hashCode => Object.hash(baseUrl, token);
}

/// The platform loader (desktop reads the token file; web reads the page URL). Overridable in tests.
final apiSettingsLoaderProvider = Provider<Future<ApiSettings> Function()>((ref) => loadApiSettings);

class ApiSettingsNotifier extends AsyncNotifier<ApiSettings> {
  @override
  Future<ApiSettings> build() => ref.read(apiSettingsLoaderProvider)();

  /// Manual entry (shown when no token could be found automatically).
  void setManual({String? baseUrl, required String token}) {
    final cur = state.value ?? const ApiSettings(baseUrl: '', token: '');
    state = AsyncData(cur.copyWith(baseUrl: baseUrl, token: token.trim()));
  }
}

final apiSettingsProvider = AsyncNotifierProvider<ApiSettingsNotifier, ApiSettings>(ApiSettingsNotifier.new);
