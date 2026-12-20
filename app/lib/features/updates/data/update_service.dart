import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';

class AppUpdateInfo {
  const AppUpdateInfo({
    required this.currentVersion,
    required this.currentVersionCode,
    required this.latestVersion,
    required this.latestVersionCode,
    required this.releaseNotes,
    required this.downloadUrl,
    required this.releasePageUrl,
  });

  final String currentVersion;
  final int currentVersionCode;
  final String latestVersion;
  final int latestVersionCode;
  final String releaseNotes;
  final String downloadUrl;
  final String releasePageUrl;
}

class UpdateService {
  UpdateService({Dio? dio}) : _dio = dio ?? Dio();

  static const String githubOwner = '1230235-cloud';
  static const String githubRepo = 'maovideo';
  static const MethodChannel _androidChannel =
      MethodChannel('com.drivestream.drive_stream/updater');

  final Dio _dio;

  /// Deterministic integer version code matching Android Gradle:
  /// major * 10000 + minor * 100 + patch (e.g. 1.0.3 -> 10003).
  static int toDeterministicVersionCode(String version) {
    final clean = version
        .replaceFirst(RegExp(r'^[vV]'), '')
        .split('+')
        .first
        .split('-')
        .first
        .trim();
    final parts = clean.split('.');
    final major = parts.isNotEmpty ? (int.tryParse(parts[0]) ?? 0) : 0;
    final minor = parts.length > 1 ? (int.tryParse(parts[1]) ?? 0) : 0;
    final patch = parts.length > 2 ? (int.tryParse(parts[2]) ?? 0) : 0;
    return major * 10000 + minor * 100 + patch;
  }

  Future<String> getCurrentVersion() async {
    final info = await PackageInfo.fromPlatform();
    return info.version;
  }

  Future<AppUpdateInfo?> checkForUpdates() async {
    final currentVersion = await getCurrentVersion();
    final currentCode = toDeterministicVersionCode(currentVersion);

    final response = await _dio.get<Map<String, dynamic>>(
      'https://api.github.com/repos/$githubOwner/$githubRepo/releases/latest',
      options: Options(
        headers: const {
          'Accept': 'application/vnd.github+json',
          'User-Agent': 'Maovideo',
        },
        validateStatus: (status) => status != null && status < 500,
      ),
    );

    if (response.statusCode != 200 || response.data == null) {
      return null;
    }

    final data = response.data!;
    if (data['draft'] == true || data['prerelease'] == true) {
      return null;
    }

    final rawTag = (data['tag_name'] as String?) ?? '';
    final latestVersion = rawTag.replaceFirst(RegExp(r'^[vV]'), '').trim();
    if (latestVersion.isEmpty) return null;

    final latestCode = toDeterministicVersionCode(latestVersion);
    if (latestCode <= currentCode) {
      return null;
    }

    final releasePageUrl = (data['html_url'] as String?) ??
        'https://github.com/$githubOwner/$githubRepo/releases/latest';
    final releaseNotes = (data['body'] as String?)?.trim() ?? '';
    final assets = (data['assets'] as List<dynamic>?) ?? const [];

    final downloadUrl = _pickAssetUrl(assets);
    if (Platform.isAndroid && downloadUrl == null) {
      return null;
    }

    return AppUpdateInfo(
      currentVersion: currentVersion,
      currentVersionCode: currentCode,
      latestVersion: latestVersion,
      latestVersionCode: latestCode,
      releaseNotes: releaseNotes,
      downloadUrl: downloadUrl ?? releasePageUrl,
      releasePageUrl: releasePageUrl,
    );
  }

  /// Downloads APK atomically to Android cacheDir/updates/*.part, renames to .apk,
  /// and launches the native installer via FileProvider.
  /// Returns true if installer launched immediately, false if Android redirected
  /// the user to Settings to allow installing unknown apps (auto-resumes on return).
  Future<bool> downloadAndInstallAndroidApk({
    required AppUpdateInfo updateInfo,
    required void Function(double progress) onProgress,
    CancelToken? cancelToken,
  }) async {
    final updatesDirPath =
        await _androidChannel.invokeMethod<String>('getCacheUpdatesDir');
    if (updatesDirPath == null || updatesDirPath.isEmpty) {
      throw Exception('No se pudo acceder al directorio de caché de actualizaciones.');
    }

    final updatesDir = Directory(updatesDirPath);
    if (!await updatesDir.exists()) {
      await updatesDir.create(recursive: true);
    }

    // Clean stale update files before downloading
    await for (final entity in updatesDir.list()) {
      if (entity is File &&
          (entity.path.endsWith('.part') || entity.path.endsWith('.apk'))) {
        try {
          await entity.delete();
        } catch (_) {}
      }
    }

    final fileName = 'maovideo-${updateInfo.latestVersion}.apk';
    final partPath = p.join(updatesDirPath, '$fileName.part');
    final finalPath = p.join(updatesDirPath, fileName);

    try {
      await _dio.download(
        updateInfo.downloadUrl,
        partPath,
        cancelToken: cancelToken,
        options: Options(
          headers: const {'User-Agent': 'Maovideo'},
          followRedirects: true,
        ),
        onReceiveProgress: (received, total) {
          if (total > 0) {
            onProgress((received / total).clamp(0.0, 1.0));
          }
        },
      );

      final partFile = File(partPath);
      final finalFile = File(finalPath);
      if (await finalFile.exists()) {
        await finalFile.delete();
      }
      await partFile.rename(finalPath);
    } catch (e) {
      final partFile = File(partPath);
      if (await partFile.exists()) {
        try {
          await partFile.delete();
        } catch (_) {}
      }
      rethrow;
    }

    final launched = await _androidChannel.invokeMethod<bool>(
      'installApk',
      {'path': finalPath},
    );
    return launched ?? true;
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
}

final updateServiceProvider = Provider<UpdateService>((ref) => UpdateService());
