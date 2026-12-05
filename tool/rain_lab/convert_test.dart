import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rainclash/subscriptions/imports/import.dart';

void main() {
  final root = Platform.environment['RAIN_LAB_DIR'];
  if (root == null || root.isEmpty) {
    test('converter corpus', () {
      fail('RAIN_LAB_DIR is not set');
    });
    return;
  }

  final casesFile = File('$root/cases/cases.json');
  Directory('$root/out').createSync(recursive: true);

  test('converter corpus', () {
    final cases = (jsonDecode(casesFile.readAsStringSync()) as List)
        .cast<Map<String, Object?>>();
    final results = <String, Object?>{};
    for (final entry in cases) {
      final id = entry['id'] as String;
      final output = File('$root/out/$id.yaml');
      if (output.existsSync()) output.deleteSync();
      final body = switch (entry['body_b64']) {
        final String encoded => base64Decode(encoded),
        _ => utf8.encode(entry['body'] as String),
      };
      try {
        final result = convertSubscriptionImport(
          Uint8List.fromList(body),
          encrypted: entry['encrypted'] == true,
        );
        output.writeAsBytesSync(result.bytes);
        results[id] = {
          'format': result.format.name,
          'summary': {
            'nodes': result.summary.nodes,
            'groups': result.summary.groups,
            'remoteProviders': result.summary.remoteProviders,
            'skipped': result.summary.skipped,
            'undialable': result.summary.undialable,
            'skippedNodes': [
              for (final node in result.summary.skippedNodes)
                {
                  'name': node.name,
                  'kind': node.kind,
                  'reason': node.reason.name,
                },
            ],
            'ignoredSections': result.summary.ignoredSections,
            'hasLosses': result.summary.hasLosses,
            'hasOtherLosses': result.summary.hasOtherLosses,
            'hasSecurityLoss': result.summary.hasSecurityLoss,
            'rejectCoreFallback': result.summary.rejectCoreFallback,
          },
        };
      } catch (error, stack) {
        results[id] = {'error': '$error', 'stack': '$stack'};
      }
    }
    File(
      '$root/out/summary.json',
    ).writeAsStringSync(const JsonEncoder.withIndent('  ').convert(results));
  });
}
