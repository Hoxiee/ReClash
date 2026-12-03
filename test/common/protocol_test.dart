import 'package:rainclash/common/protocol.dart';
import 'package:test/test.dart';

void main() {
  group('ProtocolRegistrationPlan', () {
    test('separates the app ProgID from the shared scheme key', () {
      const plan = ProtocolRegistrationPlan(
        scheme: 'rainclash',
        executable: r'C:\Program Files\RainClash\RainClash.exe',
      );
      expect(plan.protocolKey, r'Software\Classes\rainclash');
      expect(plan.progIdKey, r'Software\Classes\RainClash.Url.rainclash');
      expect(plan.applicationKey, r'Software\RainClash\UrlHandler');
      expect(plan.commandKey, r'shell\open\command');
      expect(plan.protocolValueName, 'URL Protocol');
      expect(plan.protocolValue, '');
      expect(plan.command, r'"C:\Program Files\RainClash\RainClash.exe" "%1"');
    });

    test('claims defaults only for Clash configuration schemes', () {
      for (final scheme in protocolSchemes) {
        final plan = ProtocolRegistrationPlan(
          scheme: scheme,
          executable: 'RainClash.exe',
        );
        expect(
          plan.claimsDefault,
          configProtocolSchemes.contains(scheme),
          reason: scheme,
        );
        expect(plan.progId, 'RainClash.Url.$scheme');
      }
    });
  });

  group('LinuxProtocolRegistrationPlan', () {
    const plan = LinuxProtocolRegistrationPlan(
      schemes: protocolSchemes,
      executable: '/home/me/Apps/RainClash.AppImage',
      applicationsDir: '/home/me/.local/share/applications',
    );

    test('advertises every supported scheme without becoming a visible app', () {
      expect(
        plan.desktopPath,
        '/home/me/.local/share/applications/rainclash-url-handler.desktop',
      );
      expect(
        plan.desktopEntry,
        '[Desktop Entry]\nType=Application\nName=RainClash\n'
        'NoDisplay=true\nExec="/home/me/Apps/RainClash.AppImage" %u\n'
        'MimeType=${protocolSchemes.map((s) => 'x-scheme-handler/$s').join(';')};\n',
      );
    });

    test('sets defaults for config schemes but not third-party links', () {
      expect(plan.xdgMimeArguments, [
        'default',
        'rainclash-url-handler.desktop',
        for (final scheme in configProtocolSchemes) 'x-scheme-handler/$scheme',
      ]);
      for (final scheme in [
        ...deepLinkProtocolSchemes,
        ...shareProtocolSchemes,
      ]) {
        expect(plan.mimeTypes, contains('x-scheme-handler/$scheme'));
        expect(
          plan.xdgMimeArguments,
          isNot(contains('x-scheme-handler/$scheme')),
        );
      }
    });

    test('escapes reserved characters in the executable path', () {
      const plan = LinuxProtocolRegistrationPlan(
        schemes: ['rainclash'],
        executable: r'/opt/my "apps"/$HOME/100%/Re`Clash\bin',
        applicationsDir: '/tmp',
      );
      expect(plan.exec, r'"/opt/my \"apps\"/\$HOME/100%%/Re\`Clash\\bin" %u');
    });
  });

  test('registered schemes are unique and cover all import families', () {
    expect(protocolSchemes.toSet(), hasLength(protocolSchemes.length));
    expect(
      protocolSchemes,
      containsAll([
        'rainclash',
        'clash',
        'clashmeta',
        'incy',
        'happ',
        'vmess',
        'vless',
        'ss',
        'ssr',
        'trojan',
        'hysteria',
        'hysteria2',
        'hy2',
        'tuic',
        'anytls',
      ]),
    );
  });
}
