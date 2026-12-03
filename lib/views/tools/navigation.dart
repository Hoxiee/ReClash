import 'package:rainclash/views/config/override.dart';
import 'package:rainclash/models/tools.dart';
import 'package:rainclash/views/about.dart';
import 'package:rainclash/views/access.dart';
import 'package:rainclash/views/application_notification.dart';
import 'package:rainclash/views/application_setting.dart';
import 'package:rainclash/views/backup_and_restore.dart';
import 'package:rainclash/views/config/advanced.dart';
import 'package:rainclash/views/config/custom_resources.dart';
import 'package:rainclash/views/config/dns.dart';
import 'package:rainclash/views/config/filters.dart';
import 'package:rainclash/views/config/general.dart';
import 'package:rainclash/views/config/icon_sets.dart';
import 'package:rainclash/views/config/web_dashboard.dart';
import 'package:rainclash/views/config/network.dart';
import 'package:rainclash/views/config/on_demand.dart';
import 'package:rainclash/views/config/providers.dart';
import 'package:rainclash/views/config/routing.dart';
import 'package:rainclash/views/config/rules.dart';
import 'package:rainclash/views/config/scripts.dart';
import 'package:rainclash/views/config/user_agents.dart';
import 'package:rainclash/features/features.dart';
import 'package:rainclash/views/connection/requests.dart';
import 'package:rainclash/views/developer.dart';
import 'package:rainclash/views/disclaimer.dart';
import 'package:rainclash/views/hotkey.dart';
import 'package:rainclash/views/hotkey_desktop.dart';
import 'package:rainclash/views/language.dart';
import 'package:rainclash/views/logs.dart';
import 'package:rainclash/views/lovense.dart';
import 'package:rainclash/views/telegram_proxy.dart';
import 'package:rainclash/views/profiles/custom/custom_proxies.dart';
import 'package:rainclash/views/region.dart';
import 'package:rainclash/views/resources.dart';
import 'package:rainclash/views/theme.dart';
import 'package:rainclash/views/tools/core.dart';
import 'package:rainclash/views/url_scheme.dart';
import 'package:material_ui/material_ui.dart';

ToolPage? toolPageOf(Widget widget) => switch (widget) {
  ApplicationSettingView() => ToolPage.application,
  GeneralView() => ToolPage.general,
  WebDashboardView() => ToolPage.webDashboard,
  AdvancedConfigView() => ToolPage.advanced,
  NetworkView() || NetworkListView() => ToolPage.network,
  DnsView(spec: final spec) when spec.target is PatchOverrideTarget =>
    ToolPage.dns,
  OnDemandView() => ToolPage.onDemand,
  TelegramProxyView() => ToolPage.telegram,
  LovenseView() => ToolPage.lovense,
  RegionView() => ToolPage.appRegion,
  NotificationSettingsView() => ToolPage.notifications,
  UserAgentsView() => ToolPage.userAgents,
  ThemeView() => ToolPage.theme,
  LanguageView() => ToolPage.locale,
  HotKeyView() => ToolPage.hotkey,
  HotkeyDesktopView() => ToolPage.hotkeyDesktop,
  UrlSchemeView() => ToolPage.urlScheme,
  AccessView() => ToolPage.access,
  ResourcesView() => ToolPage.resources,
  CustomResourcesView() => ToolPage.customResources,
  CustomProxiesView() => ToolPage.customProxies,
  ClashProvidersView() => ToolPage.ruleProviders,
  FiltersView() => ToolPage.filters,
  IconSetsView() => ToolPage.iconSets,
  BackupAndRestore() => ToolPage.backup,
  AboutView() => ToolPage.about,
  DisclaimerView() => ToolPage.disclaimer,
  DeveloperView() => ToolPage.developer,
  RequestsView(segment: RequestsSegment.dns) => ToolPage.dnsQueries,
  RequestsView(status: ConnectionStatus.active) => ToolPage.connections,
  RequestsView() => ToolPage.requests,
  LogsView() => ToolPage.logs,
  AddedRulesView() => ToolPage.rules,
  ScriptsView() => ToolPage.scripts,
  RoutingScenariosView() => ToolPage.routing,
  ScriptedGroupsView() => ToolPage.scriptedGroups,
  CoreDetailView() => ToolPage.coreDetails,
  CoreRuntimeConfigView() => ToolPage.coreRuntimeConfig,
  _ => null,
};

Widget buildToolPage(ToolPage page, BuildContext context) => switch (page) {
  ToolPage.application => const ApplicationSettingView(),
  ToolPage.general => const GeneralView(),
  ToolPage.webDashboard => const WebDashboardView(),
  ToolPage.advanced => const AdvancedConfigView(),
  ToolPage.network => const NetworkView(),
  ToolPage.dns => const DnsView(),
  ToolPage.onDemand => const OnDemandView(),
  ToolPage.telegram => const TelegramProxyView(),
  ToolPage.lovense => const LovenseView(),
  ToolPage.appRegion => const RegionView(),
  ToolPage.notifications => const NotificationSettingsView(),
  ToolPage.userAgents => const UserAgentsView(),
  ToolPage.theme => const ThemeView(),
  ToolPage.locale => const LanguageView(),
  ToolPage.hotkey => const HotKeyView(),
  ToolPage.hotkeyDesktop => const HotkeyDesktopView(),
  ToolPage.urlScheme => const UrlSchemeView(),
  ToolPage.access => const AccessView(),
  ToolPage.resources => const ResourcesView(),
  ToolPage.customResources => const CustomResourcesView(),
  ToolPage.customProxies => const CustomProxiesView(),
  ToolPage.ruleProviders => const ClashProvidersView(),
  ToolPage.filters => const FiltersView(),
  ToolPage.iconSets => const IconSetsView(),
  ToolPage.backup => const BackupAndRestore(),
  ToolPage.about => const AboutView(),
  ToolPage.disclaimer => const DisclaimerView(),
  ToolPage.developer => const DeveloperView(),
  ToolPage.requests => const RequestsView(),
  ToolPage.connections => const RequestsView(status: ConnectionStatus.active),
  ToolPage.dnsQueries => const RequestsView(segment: RequestsSegment.dns),
  ToolPage.logs => const LogsView(),
  ToolPage.rules => const AddedRulesView(),
  ToolPage.scripts => const ScriptsView(),
  ToolPage.routing => const RoutingScenariosView(),
  ToolPage.scriptedGroups => const ScriptedGroupsView(),
  ToolPage.coreDetails => const CoreDetailView(),
  ToolPage.coreRuntimeConfig => const CoreRuntimeConfigView(),
};
