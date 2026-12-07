import 'package:flutter_test/flutter_test.dart';
import 'package:kinetic_app/services/github_updater_service.dart';

void main() {
  group('GithubUpdaterService.isNewerVersion', () {
    test('detects newer major/minor/patch versions', () {
      expect(GithubUpdaterService.isNewerVersion('v9.1.0', '9.0.0'), isTrue);
      expect(GithubUpdaterService.isNewerVersion('v10.0.0', '9.0.0'), isTrue);
      expect(GithubUpdaterService.isNewerVersion('9.0.1', '9.0.0'), isTrue);
      expect(GithubUpdaterService.isNewerVersion('v10', '9.0.0'), isTrue);
    });

    test('returns false for equal or older versions', () {
      expect(GithubUpdaterService.isNewerVersion('v9.0.0', '9.0.0'), isFalse);
      expect(GithubUpdaterService.isNewerVersion('v8.9.9', '9.0.0'), isFalse);
      expect(GithubUpdaterService.isNewerVersion('9.0.0+9', '9.0.0'), isFalse);
    });
  });

  group('GithubUpdaterService.selectApkAsset', () {
    const assets = [
      GithubReleaseAsset(
        name: 'Kinetic-v9-armeabi.apk',
        downloadUrl: 'https://example.com/armeabi.apk',
        size: 35000000,
      ),
      GithubReleaseAsset(
        name: 'Kinetic-v9-arm64.apk',
        downloadUrl: 'https://example.com/arm64.apk',
        size: 39000000,
      ),
      GithubReleaseAsset(
        name: 'Kinetic-v9-FAT.apk',
        downloadUrl: 'https://example.com/fat.apk',
        size: 81000000,
      ),
      GithubReleaseAsset(
        name: 'checksums.txt',
        downloadUrl: 'https://example.com/checksums.txt',
        size: 512,
      ),
    ];

    test('matches exact ABI first', () {
      final pick = GithubUpdaterService.selectApkAsset(assets, 'arm64-v8a');
      expect(pick?.name, 'Kinetic-v9-arm64.apk');
    });

    test('falls back to FAT/universal APK for unknown ABI', () {
      final pick = GithubUpdaterService.selectApkAsset(assets, 'riscv64');
      expect(pick?.name, 'Kinetic-v9-FAT.apk');
    });

    test('ignores non-apk assets', () {
      final pick = GithubUpdaterService.selectApkAsset(
        [assets.last],
        'arm64-v8a',
      );
      expect(pick, isNull);
    });
  });
}
