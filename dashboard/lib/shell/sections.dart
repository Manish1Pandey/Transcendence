import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../features/agents/agents_screen.dart';
import '../features/waste/waste_screen.dart';
import '../features/budgets/budgets_screen.dart';
import '../features/docs/docs_screen.dart';
import '../features/plugins/plugins_screen.dart';
import '../features/day/day_screen.dart';
import '../features/live/live_screen.dart';
import '../features/network/network_screen.dart';
import '../features/reasoning/reasoning_screen.dart';
import '../features/ledger/ledger_screen.dart';
import '../features/radar/radar_screen.dart';
import '../features/requests/requests_screen.dart';
import '../features/compare/compare_screen.dart';
import '../features/hooks/hooks_screen.dart';
import '../features/rules/rules_screen.dart';
import '../features/background/background_screen.dart';
import '../features/cost/cost_screen.dart';
import '../features/agent_profile/agent_profile_screen.dart';
import '../features/environment/environment_screen.dart';
import '../features/code/code_screen.dart';
import '../features/core/core_screen.dart';
import '../features/tools/tools_screen.dart';
import '../features/time_travel/time_travel_screen.dart';
import '../features/security/security_screen.dart';
import '../features/running/running_screen.dart';

/// One screen the user can open from the navigation. Only screens that exist are listed.
class Section {
  const Section({required this.id, required this.label, required this.icon, required this.builder});
  final String id;
  final String label;
  final IconData icon;
  final WidgetBuilder builder;
}

final sectionsProvider = Provider<List<Section>>((ref) => [
      Section(id: 'live', label: 'Live', icon: Icons.sensors, builder: (_) => const LiveScreen()),
      Section(id: 'day', label: 'Day', icon: Icons.calendar_month_outlined, builder: (_) => const DayScreen()),
      Section(id: 'radar', label: 'Radar', icon: Icons.radar, builder: (_) => const RadarScreen()),
      Section(id: 'requests', label: 'Requests', icon: Icons.forum_outlined, builder: (_) => const RequestsScreen()),
      Section(id: 'tokens', label: 'Tokens', icon: Icons.toll_outlined, builder: (_) => const LedgerScreen()),
      Section(id: 'network', label: 'Network', icon: Icons.swap_vert, builder: (_) => const NetworkScreen()),
      Section(id: 'agents', label: 'Agents', icon: Icons.account_tree_outlined, builder: (_) => const AgentsScreen()),
      Section(id: 'reasoning', label: 'Reasoning', icon: Icons.psychology_outlined, builder: (_) => const ReasoningScreen()),
      Section(id: 'tools', label: 'Tools', icon: Icons.build_outlined, builder: (_) => const ToolsScreen()),
      Section(id: 'hooks', label: 'Hooks', icon: Icons.webhook_outlined, builder: (_) => const HooksScreen()),
      Section(id: 'cost', label: 'Cost', icon: Icons.payments_outlined, builder: (_) => const CostScreen()),
      Section(id: 'background', label: 'Background', icon: Icons.schedule, builder: (_) => const BackgroundScreen()),
      Section(id: 'environment', label: 'Environment', icon: Icons.build_circle_outlined, builder: (_) => const EnvironmentScreen()),
      Section(id: 'agent-profile', label: 'Agent profile', icon: Icons.psychology_alt_outlined, builder: (_) => const AgentProfileScreen()),
      Section(id: 'waste', label: 'Waste', icon: Icons.recycling_outlined, builder: (_) => const WasteScreen()),
      Section(id: 'budgets', label: 'Budgets', icon: Icons.speed_outlined, builder: (_) => const BudgetsScreen()),
      Section(id: 'docs', label: 'Documents', icon: Icons.description_outlined, builder: (_) => const DocsScreen()),
      Section(id: 'plugins', label: 'Plugins', icon: Icons.extension_outlined, builder: (_) => const PluginsScreen()),
      Section(id: 'code', label: 'Code', icon: Icons.code, builder: (_) => const CodeScreen()),
      Section(id: 'core', label: 'Core', icon: Icons.memory_outlined, builder: (_) => const CoreScreen()),
      Section(id: 'compare', label: 'Compare', icon: Icons.compare_arrows, builder: (_) => const CompareScreen()),
      Section(id: 'history', label: 'Time travel', icon: Icons.history, builder: (_) => const TimeTravelScreen()),
      Section(id: 'rules', label: 'Rules', icon: Icons.rule_outlined, builder: (_) => const RulesScreen()),
      Section(id: 'security', label: 'Security', icon: Icons.shield_outlined, builder: (_) => const SecurityScreen()),
      Section(id: 'running', label: 'Running now', icon: Icons.play_circle_outline, builder: (_) => const RunningScreen()),
    ]);

final selectedSectionProvider = NotifierProvider<SelectedSection, String>(SelectedSection.new);

class SelectedSection extends Notifier<String> {
  @override
  String build() => ref.read(sectionsProvider).first.id;

  void select(String id) {
    if (ref.read(sectionsProvider).any((s) => s.id == id)) state = id;
  }
}
