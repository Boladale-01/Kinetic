import 'dart:convert';
import 'dart:io';
import 'package:shared_preferences/shared_preferences.dart';
import 'native_alarm_bridge.dart';

class GithubReleaseAsset {
  final String name;
  final String downloadUrl;
  final int size;

  const GithubReleaseAsset({
    required this.name,
    required this.downloadUrl,
    required this.size,
  });

  factory GithubReleaseAsset.fromJson(Map<String, dynamic> json) {
    return GithubReleaseAsset(
      name: (json['name'] ?? '').toString(),
      downloadUrl: (json['browser_download_url'] ?? '').toString(),
      size: (json['size'] as num?)?.toInt() ?? 0,
    );
  }
}

class GithubReleaseInfo {
  final String version;
  final String notes;
  final String releaseUrl;
  final String? downloadUrl;
  final String? assetName;
  final int assetSize;
  final bool isNewer;

  const GithubReleaseInfo({
    required this.version,
    required this.notes,
    required this.releaseUrl,
    required this.downloadUrl,
    required this.assetName,
    required this.assetSize,
    required this.isNewer,
  });
}

/// Tsukiyomi-style GitHub Releases OTA updater for Kinetic.
/// Fetches `/releases/latest` (with fallback to `/releases`), selects the best
/// ABI-matching APK asset, downloads with progress, and invokes Android's package installer.
class GithubUpdaterService {
  static const String currentVersion = '9.1.1';
  static const String defaultRepo = 'Boladale-01/Kinetic';
  static const String _repoPrefKey = 'kinetic_github_updater_repo';

  static Future<String> getConfiguredRepo() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_repoPrefKey)?.trim();
    return (saved != null && saved.contains('/')) ? saved : defaultRepo;
  }

  static Future<void> setConfiguredRepo(String repo) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_repoPrefKey, repo.trim());
  }

  /// Parse a version tag like `v9.1.2`, `9.0.0+9`, or `v10` into integer parts.
  static List<int> parseVersionParts(String raw) {
    final cleaned = raw
        .trim()
        .replaceFirst(RegExp(r'^[vV]'), '')
        .split('+')
        .first
        .split('-')
        .first;
    final parts = cleaned
        .split('.')
        .map((p) => int.tryParse(p.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0)
        .toList();
    while (parts.length < 3) {
      parts.add(0);
    }
    return parts;
  }

  /// Deterministic semver comparison: returns true if [latest] > [current].
  static bool isNewerVersion(String latest, String current) {
    final a = parseVersionParts(latest);
    final b = parseVersionParts(current);
    final len = a.length > b.length ? a.length : b.length;
    for (int i = 0; i < len; i++) {
      final av = i < a.length ? a[i] : 0;
      final bv = i < b.length ? b[i] : 0;
      if (av > bv) return true;
      if (av < bv) return false;
    }
    return false;
  }

  /// Tsukiyomi ABI matcher: picks exact ABI APK first, then universal/FAT, then first .apk.
  static GithubReleaseAsset? selectApkAsset(
    List<GithubReleaseAsset> assets,
    String deviceAbi,
  ) {
    final apks = assets
        .where((a) => a.name.toLowerCase().endsWith('.apk') && a.downloadUrl.isNotEmpty)
        .toList();
    if (apks.isEmpty) return null;

    final abiLower = deviceAbi.toLowerCase();
    final abiTokens = <String>[
      abiLower,
      if (abiLower.contains('arm64')) 'arm64',
      if (abiLower.contains('armeabi')) 'armeabi',
      if (abiLower.contains('x86_64')) 'x86_64',
    ];

    for (final token in abiTokens) {
      for (final asset in apks) {
        if (asset.name.toLowerCase().contains(token)) {
          return asset;
        }
      }
    }

    for (final fallbackToken in const ['universal', 'fat']) {
      for (final asset in apks) {
        if (asset.name.toLowerCase().contains(fallbackToken)) {
          return asset;
        }
      }
    }

    return apks.first;
  }

  /// Check GitHub Releases for a newer Kinetic build.
  static Future<GithubReleaseInfo?> checkForUpdate({String? repoOverride}) async {
    final repo = (repoOverride != null && repoOverride.trim().contains('/'))
        ? repoOverride.trim()
        : await getConfiguredRepo();
    final deviceAbi = await NativeAlarmBridge.getDeviceAbi();

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 12);
    try {
      Map<String, dynamic>? releaseJson = await _fetchJsonObject(
        client,
        'https://api.github.com/repos/$repo/releases/latest',
      );

      if (releaseJson == null) {
        final list = await _fetchJsonList(
          client,
          'https://api.github.com/repos/$repo/releases',
        );
        if (list != null && list.isNotEmpty && list.first is Map<String, dynamic>) {
          releaseJson = list.first as Map<String, dynamic>;
        }
      }

      if (releaseJson == null) return null;

      final tag = (releaseJson['tag_name'] ?? '').toString();
      if (tag.isEmpty) return null;

      final body = (releaseJson['body'] ?? '').toString().split('<!-->').first.trim();
      final htmlUrl = (releaseJson['html_url'] ?? '').toString();
      final rawAssets = (releaseJson['assets'] as List<dynamic>? ?? const []);
      final assets = rawAssets
          .whereType<Map<String, dynamic>>()
          .map(GithubReleaseAsset.fromJson)
          .toList();

      final bestAsset = selectApkAsset(assets, deviceAbi);

      return GithubReleaseInfo(
        version: tag,
        notes: body.isEmpty ? 'Bug fixes, notification upgrades, and performance improvements.' : body,
        releaseUrl: htmlUrl,
        downloadUrl: bestAsset?.downloadUrl,
        assetName: bestAsset?.name,
        assetSize: bestAsset?.size ?? 0,
        isNewer: isNewerVersion(tag, currentVersion),
      );
    } finally {
      client.close(force: true);
    }
  }

  /// Download the selected APK into app cache and trigger Android's package installer.
  static Future<bool> downloadAndInstall(
    GithubReleaseInfo release, {
    void Function(double progress)? onProgress,
  }) async {
    final url = release.downloadUrl;
    if (url == null || url.isEmpty) return false;

    final cacheDir = await NativeAlarmBridge.getUpdateCacheDir();
    if (cacheDir == null || cacheDir.isEmpty) return false;

    final fileName = (release.assetName?.isNotEmpty == true)
        ? release.assetName!
        : 'Kinetic-${release.version}.apk';
    final outFile = File('$cacheDir/$fileName');

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
    try {
      final request = await client.getUrl(Uri.parse(url));
      request.headers.set('User-Agent', 'Kinetic-Android/$currentVersion');
      final response = await request.close();
      if (response.statusCode < 200 || response.statusCode >= 300) {
        return false;
      }

      final totalBytes = response.contentLength > 0 ? response.contentLength : release.assetSize;
      int received = 0;
      final sink = outFile.openWrite();
      try {
        await for (final chunk in response) {
          sink.add(chunk);
          received += chunk.length;
          if (totalBytes > 0 && onProgress != null) {
            onProgress((received / totalBytes).clamp(0.0, 1.0));
          }
        }
        await sink.flush();
      } finally {
        await sink.close();
      }

      onProgress?.call(1.0);
      return await NativeAlarmBridge.installApk(outFile.path);
    } finally {
      client.close(force: true);
    }
  }

  static Future<Map<String, dynamic>?> _fetchJsonObject(HttpClient client, String url) async {
    try {
      final req = await client.getUrl(Uri.parse(url));
      req.headers.set('Accept', 'application/vnd.github+json');
      req.headers.set('User-Agent', 'Kinetic-Android/$currentVersion');
      final res = await req.close();
      if (res.statusCode != 200) return null;
      final body = await res.transform(utf8.decoder).join();
      final decoded = jsonDecode(body);
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }

  static Future<List<dynamic>?> _fetchJsonList(HttpClient client, String url) async {
    try {
      final req = await client.getUrl(Uri.parse(url));
      req.headers.set('Accept', 'application/vnd.github+json');
      req.headers.set('User-Agent', 'Kinetic-Android/$currentVersion');
      final res = await req.close();
      if (res.statusCode != 200) return null;
      final body = await res.transform(utf8.decoder).join();
      final decoded = jsonDecode(body);
      return decoded is List<dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }
}
