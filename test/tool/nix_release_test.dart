import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/nix_release.dart';

void main() {
  test('release assets and URLs follow the published names', () {
    expect(
      assetName('0.1.0-pre.15', 'amd64'),
      'RainClash-0.1.0-pre.15-linux-amd64.deb',
    );
    expect(
      assetUrl('0.1.0', 'arm64'),
      'https://github.com/Hoxiee/RainClash/releases/download/v0.1.0/'
      'RainClash-0.1.0-linux-arm64.deb',
    );
  });

  test('release tags carry no build metadata', () {
    expect(releaseVersion('v0.1.0-pre.15'), '0.1.0-pre.15');
    expect(releaseVersion('0.1.0'), '0.1.0');
    expect(() => releaseVersion('0.1.0+2026120301'), throwsFormatException);
    expect(() => releaseVersion('v0.1.0-pre.0'), throwsFormatException);
    expect(
      () => releaseVersion('0.1.0-pre.15+2026120301'),
      throwsFormatException,
    );
  });

  test('release.nix round-trips its version and hashes', () {
    const hashes = {
      'x86_64-linux': 'sha256-ungWv48Bz+pBQUDeXa4iI7ADYaOWF3qctBD/YfIAFa0=',
      'aarch64-linux': 'sha256-47DEQpj8HBSa+/TImW+5JCeuQeRkm5NMpJWZG3hSuFU=',
    };
    final source = renderReleaseNix('0.1.0-pre.4', hashes);
    expect(source, contains('assetPrefix = "RainClash";'));
    expect(pinnedVersion(source), '0.1.0-pre.4');
    expect(pinnedHash(source, 'x86_64-linux'), hashes['x86_64-linux']);
    expect(pinnedHash(source, 'aarch64-linux'), hashes['aarch64-linux']);
  });

  test('local assets hash to the SRI form Nix expects', () async {
    final directory = await Directory.systemTemp.createTemp('rainclash-nix-');
    try {
      final asset = File('${directory.path}/asset.deb');
      await asset.writeAsString('abc');
      expect(
        await hashFile(asset.path),
        'sha256-ungWv48Bz+pBQUDeXa4iI7ADYaOWF3qctBD/YfIAFa0=',
      );
    } finally {
      await directory.delete(recursive: true);
    }
  });
}
