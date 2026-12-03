import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:rainclash/common/protocol.dart';
import 'package:rainclash/common/url_scheme.dart';

Matcher _issue(UrlSchemeIssue issue) =>
    isA<UrlSchemeException>().having((error) => error.issue, 'issue', issue);

void main() {
  group('parseUrlSchemeLink', () {
    test('parses every application command without parameters', () {
      for (final command in RainClashCommand.values.where(
        (c) =>
            !c.isProfile &&
            c != RainClashCommand.routing &&
            c != RainClashCommand.fix,
      )) {
        for (final suffix in ['', '/']) {
          final result = parseUrlSchemeLink(
            'rainclash://${command.host}$suffix',
          )!;
          expect(result.command, command);
          expect(result.payload, isNull);
          expect(result.name, isNull);
        }
      }
    });

    test('keeps Clash schemes limited to install-config', () {
      for (final scheme in configProtocolSchemes) {
        final result = parseUrlSchemeLink(
          '$scheme://install-config?url=https%3A%2F%2Fexample.com%2Fsub&name=Home',
        )!;
        expect(result.command, RainClashCommand.installConfig);
        expect(result.payload, 'https://example.com/sub');
        expect(result.name, 'Home');
      }
      for (final scheme in ['clash', 'clashmeta']) {
        expect(
          () => parseUrlSchemeLink('$scheme://connect'),
          throwsA(_issue(UrlSchemeIssue.unknownCommand)),
        );
      }
    });

    test('unrelated schemes do not become application commands', () {
      for (final link in [
        'https://example.com/sub',
        'vmess://AbCdEf',
        'other://open',
      ]) {
        expect(parseUrlSchemeLink(link), isNull);
      }
    });

    test('reads query and path payloads exactly once', () {
      const url =
          'https://user:secret@example.com/a%2Fb?token=a%2Bb&next=%23#part';
      final encoded = Uri.encodeComponent(url);
      for (final input in [
        'rainclash://add?url=$encoded',
        'rainclash://add/$encoded',
        'rainclash://add/$url',
      ]) {
        expect(parseUrlSchemeLink(input)!.payload, url);
      }
    });

    test('profile names support Unicode and reserved URL characters', () {
      const name = 'Дом 🦊 & 工作 # % +';
      final link = Uri(
        scheme: 'rainclash',
        host: 'add',
        queryParameters: {'url': 'https://example.com/sub', 'name': name},
      ).toString();
      expect(parseUrlSchemeLink(link)!.name, name);
    });

    test('rejects unknown commands and authority modifiers', () {
      expect(
        () => parseUrlSchemeLink('rainclash://launch'),
        throwsA(_issue(UrlSchemeIssue.unknownCommand)),
      );
      for (final link in [
        'rainclash://user@connect',
        'rainclash://connect:443',
      ]) {
        expect(
          () => parseUrlSchemeLink(link),
          throwsA(_issue(UrlSchemeIssue.invalidLink)),
        );
      }
    });

    test('rejects arguments on action commands and ambiguous profile inputs', () {
      for (final link in [
        'rainclash://connect?confirm=false',
        'rainclash://close#trusted',
        'rainclash://open/extra',
        'rainclash://add?url=https%3A%2F%2Fexample.com&url=https%3A%2F%2Fother.com',
        'rainclash://add?url=https%3A%2F%2Fexample.com&name=a&name=b',
        'rainclash://add?url=https%3A%2F%2Fexample.com&trusted=true',
        'rainclash://add/https%3A%2F%2Fexample.com?url=https%3A%2F%2Fother.com',
        'rainclash://install-config/https%3A%2F%2Fexample.com',
        'rainclash://import?data=YQ%3D%3D#part',
      ]) {
        expect(
          () => parseUrlSchemeLink(link),
          throwsA(_issue(UrlSchemeIssue.invalidLink)),
          reason: link,
        );
      }
    });

    test('reports missing payloads', () {
      for (final link in [
        'rainclash://add',
        'rainclash://add?url=',
        'rainclash://import?data=%20',
        'rainclash://install-config/',
      ]) {
        expect(
          () => parseUrlSchemeLink(link),
          throwsA(_issue(UrlSchemeIssue.missingPayload)),
        );
      }
    });

    test('rejects malformed percent encoding and invalid UTF-8 parameters', () {
      for (final input in [
        'rainclash://add?url=%',
        'rainclash://add?url=%ZZ',
        'rainclash://add?url=%FF',
        'rainclash://import/%FF',
        'rainclash://add?url=https%3A%2F%2Fexample.com&name=%C0%AF',
      ]) {
        expect(
          () => parseUrlSchemeLink(input),
          throwsA(_issue(UrlSchemeIssue.invalidLink)),
        );
      }
    });

    test('limits names by Unicode scalars and rejects controls', () {
      expect(
        checkedLinkName('🦊' * urlSchemeMaxNameLength),
        '🦊' * urlSchemeMaxNameLength,
      );
      expect(checkedLinkName('  Home  '), 'Home');
      expect(checkedLinkName('  '), isNull);
      for (final input in [
        'a' * (urlSchemeMaxNameLength + 1),
        'a\u0000b',
        'a\nb',
      ]) {
        expect(
          () => checkedLinkName(input),
          throwsA(_issue(UrlSchemeIssue.invalidName)),
        );
      }
    });

    test('rejects non-HTTP sources and malformed subscription URLs', () {
      for (final url in [
        'file:///etc/config',
        'ftp://example.com/sub',
        'https://',
        'relative/path',
        'https://example.com/a b',
      ]) {
        expect(isSubscriptionUrl(url), isFalse);
        expect(
          () => parseUrlSchemeLink(
            'rainclash://add?url=${Uri.encodeComponent(url)}',
          ),
          throwsA(_issue(UrlSchemeIssue.invalidUrl)),
        );
      }
    });

    test('enforces the original input bound before trimming', () {
      expect(
        () => parseUrlSchemeLink(' ' * urlSchemeMaxLength + 'rainclash://open'),
        throwsA(_issue(UrlSchemeIssue.tooLarge)),
      );
      expect(
        isProfileLinkInput('rainclash://import/${'a' * urlSchemeMaxLength}'),
        isFalse,
      );
    });
  });

  group('routing links', () {
    test('carry a payload or an https url only under rainclash', () {
      final inline = parseUrlSchemeLink('rainclash://routing?p=abc_-')!;
      expect(inline.command, RainClashCommand.routing);
      expect(inline.payload, 'abc_-');
      expect(inline.command.isProfile, isFalse);
      expect(inline.command.changesConnection, isFalse);
      final remote = parseUrlSchemeLink(
        'rainclash://routing?url=${Uri.encodeComponent('https://example.com/r.yaml')}',
      )!;
      expect(remote.payload, 'https://example.com/r.yaml');
      expect(
        () => parseUrlSchemeLink('clash://routing?p=abc'),
        throwsA(_issue(UrlSchemeIssue.unknownCommand)),
      );
    });

    test('reject malformed shapes', () {
      final cases = {
        'rainclash://routing': UrlSchemeIssue.invalidLink,
        'rainclash://routing?p=a&url=https%3A%2F%2Fa.com':
            UrlSchemeIssue.invalidLink,
        'rainclash://routing?p=a&p=b': UrlSchemeIssue.invalidLink,
        'rainclash://routing?x=a': UrlSchemeIssue.invalidLink,
        'rainclash://routing/extra?p=a': UrlSchemeIssue.invalidLink,
        'rainclash://routing?p=a#f': UrlSchemeIssue.invalidLink,
        'rainclash://routing?p=': UrlSchemeIssue.missingPayload,
        'rainclash://routing?url=http%3A%2F%2Fa.com%2Fr':
            UrlSchemeIssue.invalidUrl,
        'rainclash://routing?url=ftp%3A%2F%2Fa.com': UrlSchemeIssue.invalidUrl,
        'rainclash://routing?p=${'a' * urlSchemeMaxRoutingPayloadLength}a':
            UrlSchemeIssue.tooLarge,
      };
      for (final MapEntry(:key, :value) in cases.entries) {
        expect(
          () => parseUrlSchemeLink(key),
          throwsA(_issue(value)),
          reason: key,
        );
      }
    });

    test('are built and parsed back', () async {
      final inline = await buildUrlSchemeLink(
        RainClashCommand.routing,
        payload: 'abc',
      );
      expect(inline, 'rainclash://routing?p=abc');
      final remote = await buildUrlSchemeLink(
        RainClashCommand.routing,
        payload: 'https://example.com/r.yaml',
      );
      expect(
        (await readUrlSchemeLink(remote))!.payload,
        'https://example.com/r.yaml',
      );
    });
  });

  group('doctor links', () {
    test('open the doctor with or without a finding to show', () {
      final plain = parseUrlSchemeLink('rainclash://doctor')!;
      expect(plain.command, RainClashCommand.doctor);
      expect(plain.payload, isNull);

      final check = parseUrlSchemeLink(
        'rainclash://doctor?check=tunnel.otherVpn',
      )!;
      expect(check.command, RainClashCommand.doctor);
      expect(check.payload, 'tunnel.otherVpn');
    });

    test('accept a finding id up to the length limit', () {
      final longest = 'a' * 64;
      expect(
        parseUrlSchemeLink('rainclash://doctor?check=$longest')!.payload,
        longest,
      );
    });

    test('reject a check that is not a finding id', () {
      for (final link in [
        'rainclash://doctor?check=1bad',
        'rainclash://doctor?check=../x',
        'rainclash://doctor?check=${'a' * 65}',
        'rainclash://doctor?check=',
        'rainclash://doctor?check=tunnel.otherVpn&check=device.clockSkew',
      ]) {
        expect(
          () => parseUrlSchemeLink(link),
          throwsA(_issue(UrlSchemeIssue.invalidLink)),
          reason: link,
        );
      }
    });

    test('reject unknown parameters, path segments and fragments', () {
      for (final link in [
        'rainclash://doctor?check=tunnel.otherVpn&fix=true',
        'rainclash://doctor?fix=true',
        'rainclash://doctor/tunnel',
        'rainclash://doctor#tunnel',
      ]) {
        expect(
          () => parseUrlSchemeLink(link),
          throwsA(_issue(UrlSchemeIssue.invalidLink)),
          reason: link,
        );
      }
    });

    test('belong to the RainClash scheme alone', () {
      expect(
        () => parseUrlSchemeLink('clash://doctor'),
        throwsA(_issue(UrlSchemeIssue.unknownCommand)),
      );
    });
  });

  group('fix links', () {
    test('carry the whole link to the confirmation sheet', () {
      const link = 'rainclash://fix?p=e30&s=AA';
      final parsed = parseUrlSchemeLink(link)!;
      expect(parsed.command, RainClashCommand.fix);
      expect(parsed.payload, link);
    });

    test('need both the payload and the signature', () {
      for (final link in ['rainclash://fix', 'rainclash://fix?p=e30']) {
        expect(
          () => parseUrlSchemeLink(link),
          throwsA(_issue(UrlSchemeIssue.missingPayload)),
          reason: link,
        );
      }
      expect(
        () => parseUrlSchemeLink('clash://fix?p=e30&s=AA'),
        throwsA(_issue(UrlSchemeIssue.unknownCommand)),
      );
    });

    test('are never built locally', () {
      expect(
        buildUrlSchemeLink(RainClashCommand.fix, payload: 'x'),
        throwsA(_issue(UrlSchemeIssue.invalidLink)),
      );
    });
  });

  group('buildUrlSchemeLink', () {
    test('every command round-trips through the same parser', () async {
      const url = 'https://example.com/a%2Fb?token=a+b&part=%23#anchor';
      const config = 'proxies: []\nproxy-groups: []\nrules: [MATCH,DIRECT]\n';
      const name = 'Home 🦊 & 工作 # % +';
      for (final command in RainClashCommand.values.where(
        (c) => c != RainClashCommand.routing && c != RainClashCommand.fix,
      )) {
        final link = await buildUrlSchemeLink(
          command,
          payload: command.isProfile
              ? command == RainClashCommand.importProfile
                    ? config
                    : url
              : '',
          name: command.isProfile ? name : '',
        );
        final parsed = (await readUrlSchemeLink(link))!;
        expect(parsed.command, command);
        expect(parsed.name, command.isProfile ? name : isNull);
        if (command == RainClashCommand.importProfile) {
          expect(
            utf8.decode(await decodeUrlSchemeConfig(parsed.payload!)),
            config,
          );
        } else {
          expect(parsed.payload, command.isProfile ? url : isNull);
        }
      }
    });

    test('omits optional names and all arguments on action commands', () async {
      final action = await buildUrlSchemeLink(RainClashCommand.toggle);
      expect(action, 'rainclash://toggle');
      final link = await buildUrlSchemeLink(
        RainClashCommand.add,
        payload: 'https://example.com/sub',
        name: '  ',
      );
      expect(Uri.parse(link).queryParameters.containsKey('name'), isFalse);
    });

    test(
      'validates required payload and refuses irrelevant arguments',
      () async {
        for (final command in RainClashCommand.values.where(
          (c) => c.isProfile,
        )) {
          await expectLater(
            buildUrlSchemeLink(command),
            throwsA(_issue(UrlSchemeIssue.missingPayload)),
          );
        }
        await expectLater(
          buildUrlSchemeLink(RainClashCommand.connect, name: 'Home'),
          throwsA(_issue(UrlSchemeIssue.invalidLink)),
        );
        await expectLater(
          buildUrlSchemeLink(RainClashCommand.close, payload: 'true'),
          throwsA(_issue(UrlSchemeIssue.invalidLink)),
        );
        await expectLater(
          buildUrlSchemeLink(RainClashCommand.add, payload: 'not a URL'),
          throwsA(_issue(UrlSchemeIssue.invalidUrl)),
        );
      },
    );

    test(
      'applies the config limit to UTF-8 bytes rather than character count',
      () async {
        await expectLater(
          buildUrlSchemeLink(
            RainClashCommand.importProfile,
            payload: 'я' * (urlSchemeMaxContentBytes ~/ 2 + 1),
          ),
          throwsA(_issue(UrlSchemeIssue.tooLarge)),
        );
        final link = await buildUrlSchemeLink(
          RainClashCommand.importProfile,
          payload: 'a' * urlSchemeMaxContentBytes,
        );
        expect(link.length, lessThanOrEqualTo(urlSchemeMaxLength));
        expect(
          (await decodeUrlSchemeConfig(
            parseUrlSchemeLink(link)!.payload!,
          )).length,
          urlSchemeMaxContentBytes,
        );
      },
    );
  });

  group('decodeUrlSchemeConfig', () {
    test(
      'accepts standard and URL-safe Base64 with optional padding',
      () async {
        const content = '配置 🦊\nproxies: []';
        final bytes = utf8.encode(content);
        for (final payload in [
          base64.encode(bytes),
          base64Url.encode(bytes),
          base64Url.encode(bytes).replaceAll('=', ''),
        ]) {
          expect(utf8.decode(await decodeUrlSchemeConfig(payload)), content);
        }
      },
    );

    test('rejects invalid Base64 and non-UTF-8 decoded bytes', () async {
      for (final payload in [
        '!',
        'a',
        base64.encode([0xff, 0xfe]),
      ]) {
        await expectLater(
          decodeUrlSchemeConfig(payload),
          throwsA(_issue(UrlSchemeIssue.invalidBase64)),
        );
      }
      await expectLater(
        decodeUrlSchemeConfig(''),
        throwsA(_issue(UrlSchemeIssue.missingPayload)),
      );
    });

    test('rejects decoded configs over the byte limit', () async {
      await expectLater(
        decodeUrlSchemeConfig(
          base64.encode(List.filled(urlSchemeMaxContentBytes + 1, 97)),
        ),
        throwsA(_issue(UrlSchemeIssue.tooLarge)),
      );
    });
  });

  group('isProfileLinkInput', () {
    for (final input in [
      '%',
      '%2',
      'text%ZZ',
      'rainclash%3A%2F%2Fadd%2Fhttps%3A%2F%2Fexample.com%2Fsub%',
      '%FF',
    ]) {
      test('rejects malformed percent encoding $input', () {
        expect(isProfileLinkInput(input), isFalse);
      });
    }

    test('still accepts a percent-encoded profile link', () {
      expect(
        isProfileLinkInput(
          Uri.encodeComponent('rainclash://add/https://example.com/sub'),
        ),
        isTrue,
      );
    });
  });

  test(
    'profile source display redacts credentials, paths and query tokens',
    () {
      expect(
        profileLinkDisplaySource(
          'https://user:password@example.com:8443/private?token=secret#name',
        ),
        'https://example.com:8443',
      );
      expect(profileLinkDisplaySource('vmess://AbCdEfGh=='), 'vmess://');
      expect(
        const UrlSchemeException(UrlSchemeIssue.invalidBase64).toString(),
        'Invalid external link: invalidBase64',
      );
    },
  );
}
