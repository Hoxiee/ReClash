import 'package:flutter_test/flutter_test.dart';
import 'package:rainclash/models/tool_route.dart';
import 'package:rainclash/views/config/advanced.dart';
import 'package:rainclash/views/theme.dart';
import 'package:rainclash/views/config/custom_resources.dart';
import 'package:rainclash/views/config/dns.dart';
import 'package:rainclash/views/config/general.dart';
import 'package:rainclash/views/config/network.dart';
import 'package:rainclash/views/config/on_demand.dart';
import 'package:rainclash/views/config/user_agents.dart';
import 'package:rainclash/views/application_setting.dart';

void main() {
  final specs = [
    ...ApplicationSettings.all,
    ...GeneralSettings.all,
    ...advancedToolSettings,
    ...networkToolSettings,
    ...dnsToolSettings,
    ...onDemandToolSettings,
    ...userAgentToolSettings,
    ...customResourceToolSettings,
    ...themeToolSettings,
  ];

  test('view setting specs have unique IDs and routes preserve identity', () {
    final ids = specs.map((spec) => spec.id).toList();
    expect(ids.toSet(), hasLength(ids.length));

    for (final spec in specs) {
      expect(
        spec.route,
        ToolRoute(spec.page, settingId: spec.id),
        reason: spec.id,
      );
      expect(spec.route.page, spec.page, reason: spec.id);
      expect(spec.route.settingId, spec.id, reason: spec.id);
    }
  });
}
