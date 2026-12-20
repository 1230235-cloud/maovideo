import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

class AppUpdateInfo {
  const AppUpdateInfo({
    required this.currentVersion,
    required this.latestVersion,
    required this.releaseNotes,
    required this.downloadUrl,
    required this.releasePageUrl,
  });

  final String currentVersion;
  final String latestVersion;
  final String releaseNotes;
  final String downloadUrl;
  final String releasePageUrl;
}

class UpdateService {
  UpdateService({Dio? dio}) : _dio = dio ?? Dio();

  static const String githubOwner = '1230235-cloud';
  static const String githubRepo = 'maovideo';

  final Dio _dio;

  Future<String> getCurrentVersion() async {
    final info = await PackageInfo.fromPlatform();
    return info.version;
  }

  Future<AppUpdateInfo?> checkForUpdates() async {
    final currentVersion = await getCurrentVersion();
    final response = await _dio.get<Map<String, dynamic>>(
      'https://api.github.com/repos/$githubOwner/$githubRepo/releases/latest',
      options: Options(
        headers: const {'Accept': 'application/vnd.github+json'},
        validateStatus: (status) => status != null && status < 500,
      ),
    );

    if (response.statusCode != 200 || response.data == null) {
      return null;
    }

    final data = response.data!;
    final rawTag = (data['tag_name'] as String?) ?? '';
    final latestVersion = rawTag.replaceFirst(RegExp(r'^[vV]'), '').trim();
    if (latestVersion.isEmpty) return null;

    if (!_isNewerVersion(latestVersion, currentVersion)) {
      return null;
    }

    final releasePageUrl = (data['html_url'] as String?) ??
        'https://github.com/$githubOwner/$githubRepo/releases/latest';
    final releaseNotes = (data['body'] as String?)?.trim() ?? '';
    final assets = (data['assets'] as List<dynamic>?) ?? const [];

    final downloadUrl = _pickAssetUrl(assets) ?? releasePageUrl;

    return AppUpdateInfo(
      currentVersion: currentVersion,
      latestVersion: latestVersion,
      releaseNotes: releaseNotes,
      downloadUrl: downloadUrl,
      releasePageUrl: releasePageUrl,
    );
  }

  Future<void> openDownloadUrl(String url) async {
    final uri = Uri.parse(url);
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  String? _pickAssetUrl(List<dynamic> assets) {
    for (final raw in assets) {
      final asset = raw as Map<String, dynamic>;
      final name = ((asset['name'] as String?) ?? '').toLowerCase();
      final url = asset['browser_download_url'] as String?;
      if (url == null || url.isEmpty) continue;

      if (Platform.isAndroid && name.endsWith('.apk')) {
        return url;
      }
      if (Platform.isWindows &&
          (name.endsWith('.exe') ||
              (name.contains('windows') && name.endsWith('.zip')))) {
        return url;
      }
      if (Platform.isLinux &&
          (name.endsWith('.appimage') ||
              (name.contains('linux') && name.endsWith('.tar.gz')))) {
        return url;
      }
    }
    return null;
  }

  bool _isNewerVersion(String latest, String current) {
    final latestParts = _parseSemver(latest);
    final currentParts = _parseSemver(current);

    for (var i = 0; i < 3; i++) {
      if (latestParts[i] > currentParts[i]) return true;
      if (latestParts[i] < currentParts[i]) return false;
    }
    return false;
  }

  List<int> _parseSemver(String version) {
    final core = version.split('+').first.split('-').first;
    final parts = core.split('.');
    return [
      parts.isNotEmpty ? (int.tryParse(parts[0]) ?? 0) : 0,
      parts.length > 1 ? (int.tryParse(parts[1]) ?? 0) : 0,
      parts.length > 2 ? (int.tryParse(parts[2]) ?? 0) : 0,
    ];
  }
}

final updateServiceProvider = Provider<UpdateService>((ref) => UpdateService());
