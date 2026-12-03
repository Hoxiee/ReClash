import 'package:rainclash/common/common.dart';
import 'package:rainclash/common/update.dart';
import 'package:rainclash/enum/enum.dart';
import 'package:flutter/widgets.dart';
import 'package:test/test.dart';

void main() {
  group('getDateStringLast2', () {
    test('pads single digit', () {
      expect(getDateStringLast2(5), '05');
    });

    test('returns last 2 chars of double digit', () {
      expect(getDateStringLast2(12), '12');
    });

    test('handles zero', () {
      expect(getDateStringLast2(0), '00');
    });
  });

  group('uuidV4', () {
    test('produces valid UUID v4 format', () {
      final uuid = uuidV4;
      expect(
        RegExp(
          r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
        ).hasMatch(uuid),
        isTrue,
      );
    });

    test('produces unique values', () {
      final uuid1 = uuidV4;
      final uuid2 = uuidV4;
      expect(uuid1, isNot(equals(uuid2)));
    });
  });

  group('getTimeText', () {
    test('returns 00:00:00 for null', () {
      expect(getTimeText(null), '00:00:00');
    });

    test('formats zero milliseconds', () {
      expect(getTimeText(0), '00:00:00');
    });

    test('formats seconds only', () {
      expect(getTimeText(5000), '00:00:05');
    });

    test('formats minutes and seconds', () {
      expect(getTimeText(125000), '00:02:05');
    });

    test('formats hours', () {
      expect(getTimeText(3661000), '01:01:01');
    });

    test('formats three digit hours', () {
      expect(getTimeText(100 * 3600 * 1000), '100:00:00');
    });

    test('caps at 999:59:59', () {
      expect(getTimeText(1000 * 3600 * 1000), '999:59:59');
    });
  });

  group('uniqueLabelFor', () {
    String unique(String name, Set<String> taken) =>
        uniqueLabelFor(name, fallback: 'Fallback', taken: taken.contains);

    test('keeps a free label', () {
      expect(unique('foo', {}), 'foo');
    });

    test('appends (1) to label without number', () {
      expect(unique('foo', {'foo'}), 'foo(1)');
    });

    test('increments existing number', () {
      expect(unique('foo(1)', {'foo(1)'}), 'foo(2)');
    });

    test('increments higher numbers', () {
      expect(unique('foo(9)', {'foo(9)'}), 'foo(10)');
    });

    test('increments a two-digit suffix into three digits', () {
      expect(unique('foo(99)', {'foo(99)'}), 'foo(100)');
    });

    test('increments an existing three-digit suffix', () {
      expect(unique('foo(100)', {'foo(100)'}), 'foo(101)');
    });

    test('increments a bare parenthesized number', () {
      expect(unique('(1)', {'(1)'}), '(2)');
    });

    test('increments a single-character label', () {
      expect(unique('a(1)', {'a(1)'}), 'a(2)');
    });

    test('steps past numbers already taken', () {
      expect(unique('foo', {'foo', 'foo(1)', 'foo(2)'}), 'foo(3)');
    });
  });

  group('compareVersions', () {
    test('equal versions', () {
      expect(compareVersions('1.0.0', '1.0.0'), 0);
    });

    test('major version difference', () {
      expect(compareVersions('2.0.0', '1.0.0'), greaterThan(0));
      expect(compareVersions('1.0.0', '2.0.0'), lessThan(0));
    });

    test('minor version difference', () {
      expect(compareVersions('1.2.0', '1.1.0'), greaterThan(0));
    });

    test('patch version difference', () {
      expect(compareVersions('1.0.2', '1.0.1'), greaterThan(0));
    });

    test('handles build number', () {
      expect(compareVersions('1.0.0+1', '1.0.0+2'), lessThan(0));
      expect(compareVersions('1.0.0+2', '1.0.0+1'), greaterThan(0));
    });

    test('handles missing minor/patch', () {
      expect(compareVersions('1', '1.0.0'), 0);
    });

    test('orders prerelease identifiers by SemVer rules', () {
      expect(compareVersions('1.0.0-pre.10', '1.0.0-pre.2'), greaterThan(0));
      expect(compareVersions('1.0.0', '1.0.0-pre.10'), greaterThan(0));
      expect(compareVersions('1.0.0-alpha', '1.0.0-1'), greaterThan(0));
    });

    test('rejects invalid versions', () {
      expect(
        () => compareVersions('1.0.0-pre.01', '1.0.0'),
        throwsFormatException,
      );
    });

    test(
      'defaults the update channel from the build and honors saved choices',
      () {
        expect(defaultUpdateChannel(isPreBuild: true), UpdateChannel.pre);
        expect(defaultUpdateChannel(isPreBuild: false), UpdateChannel.release);
        expect(
          effectiveUpdateChannel(
            configured: UpdateChannel.release,
            isPreBuild: true,
          ),
          UpdateChannel.release,
        );
      },
    );

    test('release selection filters channels and sorts prereleases', () {
      final prerelease = {'tag_name': 'v0.2.0-pre.10', 'prerelease': true};
      final lowerPrerelease = {'tag_name': 'v0.2.0-pre.2', 'prerelease': true};
      final stable = {'tag_name': 'v0.2.0', 'prerelease': false};
      expect(
        selectUpdateRelease(
          [prerelease, lowerPrerelease],
          installedVersion: '0.1.0',
          channel: UpdateChannel.release,
        ),
        isNull,
      );
      expect(
        selectUpdateRelease(
          [lowerPrerelease, prerelease],
          installedVersion: '0.1.0',
          channel: UpdateChannel.pre,
        ),
        same(prerelease),
      );
      expect(
        selectUpdateRelease(
          [prerelease, stable],
          installedVersion: '0.1.0-pre.1',
          channel: UpdateChannel.pre,
        ),
        same(stable),
      );
      final legacyTag = {'tag_name': 'v0.9.1-pre.3', 'prerelease': true};
      expect(
        selectUpdateRelease(
          [legacyTag],
          installedVersion: '0.1.0-pre.1',
          channel: UpdateChannel.pre,
        ),
        same(legacyTag),
      );
    });

    test('selectIntermediateReleases lists skipped releases newest first', () {
      final releases = [
        {'tag_name': 'v0.1.0'},
        {'tag_name': 'v0.3.0'},
        {'tag_name': 'v0.2.0'},
        {'tag_name': 'v0.4.0-pre.1', 'prerelease': true},
        {'tag_name': 'v0.2.5', 'draft': true},
        {'tag_name': 'v0.5.0'},
      ];
      List<String> tags(UpdateChannel channel) => selectIntermediateReleases(
        releases,
        installedVersion: '0.1.0',
        channel: channel,
        selected: 'v0.5.0',
      ).map((release) => release['tag_name'] as String).toList();
      expect(tags(UpdateChannel.release), ['v0.3.0', 'v0.2.0']);
      expect(tags(UpdateChannel.pre), ['v0.4.0-pre.1', 'v0.3.0', 'v0.2.0']);
    });
  });

  group('getViewMode', () {
    test('mobile for small width', () {
      expect(getViewMode(400).name, 'mobile');
    });

    test('laptop for medium width', () {
      expect(getViewMode(700).name, 'laptop');
    });

    test('desktop for large width', () {
      expect(getViewMode(1000).name, 'desktop');
    });
  });

  group('canExpandSidebar', () {
    test('expands only in the desktop view mode', () {
      expect(canExpandSidebar(getViewMode(maxLaptopWidth + 1)), isTrue);
      expect(canExpandSidebar(getViewMode(maxLaptopWidth.toDouble())), isFalse);
      expect(canExpandSidebar(ViewMode.mobile), isFalse);
    });
  });

  group('windowControlsOverSidebar', () {
    test('only macOS 11 and later draw the traffic lights over it', () {
      expect(
        windowControlsOverSidebar(isMacOS: true, version: 15),
        macOSTrafficLightsArea,
      );
      expect(windowControlsOverSidebar(isMacOS: true, version: 10), Size.zero);
      expect(windowControlsOverSidebar(isMacOS: false, version: 11), Size.zero);
    });
  });

  group('windowControlsOverPage', () {
    test('a wide macOS window meets the traffic lights at its top left', () {
      expect(
        windowControlsOverPage(isMacOS: true, version: 15, isMobileView: false),
        macOSTrafficLightsArea,
      );
    });

    test('a window header or a native title bar keeps them off the page', () {
      for (final (isMacOS, version, isMobileView) in [
        (true, 15, true),
        (true, 10, false),
        (false, 11, false),
      ]) {
        expect(
          windowControlsOverPage(
            isMacOS: isMacOS,
            version: version,
            isMobileView: isMobileView,
          ),
          Size.zero,
          reason: 'macOS=$isMacOS $version mobileView=$isMobileView',
        );
      }
    });
  });

  group('getProxiesColumns', () {
    test('minimum 2 columns', () {
      expect(getProxiesColumns(100, ProxiesLayout.standard), 2);
    });

    test('scales with width', () {
      expect(getProxiesColumns(500, ProxiesLayout.standard), 2);
      expect(getProxiesColumns(800, ProxiesLayout.standard), 4);
    });

    test('tight layout adds column', () {
      final standard = getProxiesColumns(500, ProxiesLayout.standard);
      final tight = getProxiesColumns(500, ProxiesLayout.tight);
      expect(tight, standard + 1);
    });

    test('loose layout removes column', () {
      final standard = getProxiesColumns(800, ProxiesLayout.standard);
      final loose = getProxiesColumns(800, ProxiesLayout.loose);
      expect(loose, standard - 1);
    });
  });

  group('getProfilesColumns', () {
    test('minimum 1 column', () {
      expect(getProfilesColumns(100), 1);
    });

    test('scales with width', () {
      expect(getProfilesColumns(300), 1);
      expect(getProfilesColumns(700), 2);
      expect(getProfilesColumns(960), 3);
    });

    test('caps at three columns', () {
      expect(getProfilesColumns(1300), 3);
      expect(getProfilesColumns(2400, spacing: 14), 3);
    });

    test('spacing costs a column at the breakpoint', () {
      expect(getProfilesColumns(600), 2);
      expect(getProfilesColumns(600, spacing: 14), 1);
    });

    test('fits two padded cards, not three, near 900 dp', () {
      expect(getProfilesColumns(868, spacing: 12), 2);
    });

    test('every card keeps at least the minimum width', () {
      const spacing = 14.0;
      for (var viewWidth = 200.0; viewWidth <= 4000; viewWidth += 1) {
        final columns = getProfilesColumns(viewWidth, spacing: spacing);
        if (columns == 1) continue;
        final itemWidth = (viewWidth + spacing) / columns - spacing;
        expect(
          itemWidth,
          greaterThanOrEqualTo(profileItemMinWidth),
          reason: 'viewWidth $viewWidth gave $columns columns',
        );
      }
    });

    test('a larger minimum yields fewer columns', () {
      expect(getProfilesColumns(1000, minItemWidth: 320), 3);
      expect(getProfilesColumns(1000, minItemWidth: 480), 2);
    });
  });

  group('parseReleaseBody', () {
    test('extracts bullet points', () {
      const body = '- Feature 1\n- Feature 2\n- Bug fix';
      final result = parseReleaseBody(body);
      expect(result, ['Feature 1', 'Feature 2', 'Bug fix']);
    });

    test('returns empty for null', () {
      expect(parseReleaseBody(null), isEmpty);
    });

    test('ignores non-bullet lines', () {
      const body = 'Header\n- Item 1\nFooter\n- Item 2';
      final result = parseReleaseBody(body);
      expect(result, ['Item 1', 'Item 2']);
    });

    test('stops at the changelog markers', () {
      const body =
          '$releaseNotesBeginMarker\n'
          '### Features\n'
          '- Item 1\n'
          '$releaseNotesEndMarker\n'
          '<a href="RainClash-0.8.96-android-arm64-v8a.apk">APK</a>\n'
          '- Not part of the notes\n';

      expect(parseReleaseBody(body), ['Item 1']);
    });

    test('ignores inline dashes in the download template', () {
      const body =
          '- Item 1\n'
          '<img src="https://img.shields.io/badge/APK-ARMv8-168039.svg">\n'
          '<td>Windows</td>\n';

      expect(parseReleaseBody(body), ['Item 1']);
    });
  });

  group('generateRandomString', () {
    test('respects the requested length bounds', () {
      for (var attempt = 0; attempt < 20; attempt++) {
        final value = generateRandomString(minLength: 5, maxLength: 9);
        expect(value.length, inInclusiveRange(5, 9));
      }
    });

    test('can produce a fixed length', () {
      expect(generateRandomString(minLength: 7, maxLength: 7).length, 7);
    });

    test('produces different values across calls', () {
      final values = List.generate(
        8,
        (_) => generateRandomString(minLength: 30, maxLength: 30),
      ).toSet();
      expect(values.length, greaterThan(1));
    });
  });

  group('getLocaleForString', () {
    test('returns null for null input', () {
      expect(getLocaleForString(null), isNull);
    });

    test('parses a bare language code', () {
      expect(getLocaleForString('en'), const Locale('en'));
    });

    test('parses language and country', () {
      expect(getLocaleForString('zh_CN'), const Locale('zh', 'CN'));
    });

    test('parses language, script and country', () {
      expect(
        getLocaleForString('zh_Hans_CN'),
        const Locale.fromSubtags(
          languageCode: 'zh',
          scriptCode: 'Hans',
          countryCode: 'CN',
        ),
      );
    });

    test('returns null for more subtags than it understands', () {
      expect(getLocaleForString('a_b_c_d'), isNull);
    });
  });

  group('getFileNameForDisposition', () {
    test('returns null for null input', () {
      expect(getFileNameForDisposition(null), isNull);
    });

    test('reads a plain filename parameter', () {
      expect(
        getFileNameForDisposition('attachment; filename="profile.yaml"'),
        'profile.yaml',
      );
    });

    test('prefers the encoded filename* parameter', () {
      expect(
        getFileNameForDisposition(
          "attachment; filename=\"fallback.yaml\"; filename*=UTF-8''%E9%85%8D%E7%BD%AE.yaml",
        ),
        '配置.yaml',
      );
    });

    test('falls back to filename when filename* is malformed', () {
      expect(
        getFileNameForDisposition(
          'attachment; filename*=broken; filename="fallback.yaml"',
        ),
        'fallback.yaml',
      );
    });

    test('reads an encoded filename with a language tag', () {
      expect(
        getFileNameForDisposition(
          "attachment; filename*=UTF-8'ru'%D0%BF%D1%80%D0%BE%D1%84%D0%B8%D0%BB%D1%8C.yaml",
        ),
        'профиль.yaml',
      );
    });

    test('keeps literal plus signs in encoded filenames', () {
      expect(
        getFileNameForDisposition("attachment; filename*=UTF-8''a+b%2Bc.yaml"),
        'a+b+c.yaml',
      );
    });

    test('reads ISO-8859-1 encoded filenames', () {
      expect(
        getFileNameForDisposition(
          "attachment; filename*=ISO-8859-1''caf%E9.yaml",
        ),
        'café.yaml',
      );
    });

    for (final encoded in [
      "UTF-8''broken%",
      "UTF-8''%FF.yaml",
      "UTF-16''profile.yaml",
      "UTF-8''",
    ]) {
      test('falls back to filename for invalid encoding $encoded', () {
        expect(
          getFileNameForDisposition(
            'attachment; filename="fallback.yaml"; filename*=$encoded',
          ),
          'fallback.yaml',
        );
      });
    }

    test('ignores a malformed disposition header', () {
      expect(
        getFileNameForDisposition('attachment; filename="unterminated'),
        isNull,
      );
    });

    test('ignores invalid encoding without a fallback filename', () {
      expect(
        getFileNameForDisposition("attachment; filename*=UTF-8''broken%"),
        isNull,
      );
    });

    test('returns null when no filename parameter is present', () {
      expect(getFileNameForDisposition('attachment'), isNull);
    });
  });
}
