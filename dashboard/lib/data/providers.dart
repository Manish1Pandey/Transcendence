import 'package:hive_ce_flutter/hive_ce_flutter.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;

import '../core/config/api_settings.dart';
import 'api_client.dart';
import 'mirror.dart';
import 'models.dart';
import 'repository.dart';

/// Riverpod 3 retries failed providers by default. A refused token or a stopped core must show immediately.
Duration? noRetry(int retryCount, Object error) => null;

final httpClientProvider = Provider<http.Client>((ref) {
  final c = http.Client();
  ref.onDispose(c.close);
  return c;
});

final apiClientProvider = FutureProvider<ApiClient>((ref) async {
  final s = await ref.watch(apiSettingsProvider.future);
  return ApiClient(s, ref.watch(httpClientProvider));
}, retry: noRetry);

/// The offline mirror. Overridden in tests; on devices it is a Hive box.
final mirrorProvider = FutureProvider<Mirror>((ref) async {
  await Hive.initFlutter('transcendence');
  return HiveMirror(await Hive.openBox<String>('mirror'));
}, retry: noRetry);

final repositoryProvider = FutureProvider<Repository>((ref) async {
  return Repository(await ref.watch(apiClientProvider.future), await ref.watch(mirrorProvider.future));
}, retry: noRetry);

final calendarProvider = FutureProvider<Cached<Calendar>>((ref) async => (await ref.watch(repositoryProvider.future)).calendar(), retry: noRetry);

final daySummaryProvider = FutureProvider.family<Cached<DaySummary>, String>((ref, day) async => (await ref.watch(repositoryProvider.future)).day(day), retry: noRetry);

final dayEventsProvider =
    FutureProvider.family<Cached<EventPage>, DayEventsQuery>((ref, q) async => (await ref.watch(repositoryProvider.future)).events(q), retry: noRetry);

final dayHoursProvider = FutureProvider.family<Cached<List<HourBucket>>, String>((ref, day) async => (await ref.watch(repositoryProvider.future)).hours(day), retry: noRetry);

/// The complete text of one event (lists carry only the first 300 characters).
final eventFullProvider = FutureProvider.autoDispose.family<Cached<EventFull>, int>((ref, id) async => (await ref.watch(repositoryProvider.future)).event(id), retry: noRetry);

final daySecurityProvider = FutureProvider.family<Cached<DaySecurity>, String>((ref, day) async => (await ref.watch(repositoryProvider.future)).daySecurity(day), retry: noRetry);

final codeSecurityProvider = FutureProvider<Cached<CodeTags>>((ref) async => (await ref.watch(repositoryProvider.future)).codeSecurity(), retry: noRetry);

final dayRadarProvider = FutureProvider.family<Cached<RadarMap>, String>((ref, day) async => (await ref.watch(repositoryProvider.future)).radar(day), retry: noRetry);

final historyProvider = FutureProvider<Cached<HistoryReport>>((ref) async => (await ref.watch(repositoryProvider.future)).history(), retry: noRetry);
final sessionsProvider = FutureProvider<Cached<List<SessionBrief>>>((ref) async => (await ref.watch(repositoryProvider.future)).sessions(), retry: noRetry);
final compareProvider = FutureProvider.family<Cached<Comparison>, ({String a, String b})>((ref, k) async => (await ref.watch(repositoryProvider.future)).compare(k.a, k.b), retry: noRetry);
final toolsProvider = FutureProvider.family<Cached<ToolsOverview>, LedgerKey>((ref, k) async => (await ref.watch(repositoryProvider.future)).tools(k.to, k.days), retry: noRetry);
final toolCallsProvider = FutureProvider.family<Cached<ToolCalls>, ({String name, String to, int days})>((ref, k) async => (await ref.watch(repositoryProvider.future)).toolCalls(k.name, k.to, k.days), retry: noRetry);
final dayCodeProvider = FutureProvider.family<Cached<CodeDay>, String>((ref, day) async => (await ref.watch(repositoryProvider.future)).dayCode(day), retry: noRetry);
final backgroundProvider = FutureProvider.family<Cached<BackgroundWork>, LedgerKey>((ref, k) async => (await ref.watch(repositoryProvider.future)).background(k.to, k.days), retry: noRetry);
/// A document kind (srs, frd, dfd) or the day report (day, which also needs a day).
typedef DocKey = ({String kind, String? day});
final docProvider = FutureProvider.family<Cached<DocPayload>, DocKey>((ref, k) async => (await ref.watch(repositoryProvider.future)).doc(k.kind, k.day), retry: noRetry);
final pluginsProvider = FutureProvider<Cached<PluginsList>>((ref) async => (await ref.watch(repositoryProvider.future)).plugins(), retry: noRetry);
final pluginPanelProvider = FutureProvider.family<Cached<PluginTable>, ({String name, String id})>((ref, k) async => (await ref.watch(repositoryProvider.future)).pluginPanel(k.name, k.id), retry: noRetry);
final budgetsProvider = FutureProvider.family<Cached<BudgetsReport>, LedgerKey>((ref, k) async => (await ref.watch(repositoryProvider.future)).budgets(k.to, k.days), retry: noRetry);
final wasteProvider = FutureProvider.family<Cached<WasteReport>, LedgerKey>((ref, k) async => (await ref.watch(repositoryProvider.future)).waste(k.to, k.days), retry: noRetry);
final agentsReportProvider = FutureProvider.family<Cached<AgentsReport>, LedgerKey>((ref, k) async => (await ref.watch(repositoryProvider.future)).agents(k.to, k.days), retry: noRetry);
final environmentProvider = FutureProvider.family<Cached<EnvironmentReport>, LedgerKey>((ref, k) async => (await ref.watch(repositoryProvider.future)).environment(k.to, k.days), retry: noRetry);
final costProvider = FutureProvider.family<Cached<CostReport>, LedgerKey>((ref, k) async => (await ref.watch(repositoryProvider.future)).cost(k.to, k.days), retry: noRetry);
final coreProvider = FutureProvider<Cached<CoreHealth>>((ref) async => (await ref.watch(repositoryProvider.future)).core(), retry: noRetry);
final hooksConfigProvider = FutureProvider<Cached<HooksConfig>>((ref) async => (await ref.watch(repositoryProvider.future)).hooksConfig(), retry: noRetry);
final hookFiringsProvider = FutureProvider.family<Cached<HookFirings>, LedgerKey>((ref, k) async => (await ref.watch(repositoryProvider.future)).hookFirings(k.to, k.days), retry: noRetry);
final rulesProvider = FutureProvider<Cached<RulesReport>>((ref) async => (await ref.watch(repositoryProvider.future)).rules(), retry: noRetry);

/// Token ledger for `days` days ending at the key's day.
typedef LedgerKey = ({String to, int days});
final ledgerProvider = FutureProvider.family<Cached<Ledger>, LedgerKey>((ref, k) async => (await ref.watch(repositoryProvider.future)).ledger(k.to, k.days), retry: noRetry);

final dayRequestsProvider = FutureProvider.family<Cached<List<RequestSummary>>, String>((ref, day) async => (await ref.watch(repositoryProvider.future)).requests(day), retry: noRetry);

final requestDetailProvider = FutureProvider.autoDispose.family<Cached<RequestDetail>, int>((ref, id) async => (await ref.watch(repositoryProvider.future)).request(id), retry: noRetry);

/// Filters of the Network screen.
typedef NetKey = ({String day, String? kind, String q, bool failed, int limit});

final networkProvider = FutureProvider.family<Cached<NetPage>, NetKey>((ref, k) async => (await ref.watch(repositoryProvider.future)).network(k.day, kind: k.kind, q: k.q, failed: k.failed, limit: k.limit), retry: noRetry);

final networkCallProvider = FutureProvider.autoDispose.family<Cached<NetDetail>, int>((ref, id) async => (await ref.watch(repositoryProvider.future)).networkCall(id), retry: noRetry);

final dayTreeProvider = FutureProvider.family<Cached<List<SessionNode>>, String>((ref, day) async => (await ref.watch(repositoryProvider.future)).tree(day), retry: noRetry);

final dayActorsProvider = FutureProvider.family<Cached<List<ActorStat>>, String>((ref, day) async => (await ref.watch(repositoryProvider.future)).actors(day), retry: noRetry);

final codeStatsProvider = FutureProvider<Cached<CodeStats>>((ref) async => (await ref.watch(repositoryProvider.future)).codeStats(), retry: noRetry);

/// How often live state (tools in flight) is re-read.
final pollIntervalProvider = Provider<Duration>((ref) => const Duration(seconds: 2));

/// Tools currently in flight. `offline` means the core could not be reached: the last known list is kept, flagged.
class RunningSnapshot {
  const RunningSnapshot({required this.calls, required this.offline});
  final List<RunningCall> calls;
  final bool offline;
}

final runningProvider = StreamProvider.autoDispose<RunningSnapshot>((ref) async* {
  final repo = await ref.watch(repositoryProvider.future);
  final every = ref.watch(pollIntervalProvider);
  var last = const <RunningCall>[];
  while (true) {
    try {
      last = await repo.running();
      yield RunningSnapshot(calls: last, offline: false);
    } on ApiUnreachable {
      yield RunningSnapshot(calls: last, offline: true);
    }
    await Future<void>.delayed(every);
  }
}, retry: noRetry);
