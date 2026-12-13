import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../core/database/local_database.dart';
import '../../catalog/data/catalog_repository.dart';

class DownloadManager extends StateNotifier<List<DownloadedRecord>> {
  DownloadManager(this._catalogRepo) : super(const []) {
    loadDownloads();
  }

  final CatalogRepository? _catalogRepo;
  final Dio _dio = Dio();
  final Map<String, CancelToken> _activeTokens = {};

  Future<void> loadDownloads() async {
    final records = await LocalDatabase.instance.getAllDownloads();
    state = records;
  }

  DownloadedRecord? findById(String id) {
    for (final item in state) {
      if (item.id == id) return item;
    }
    return null;
  }

  Future<Directory> _downloadsDir() async {
    final supportDir = await getApplicationSupportDirectory();
    final dir = Directory(p.join(supportDir.path, 'offline_media'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<void> startOrResumeDownload({
    required String mediaItemId,
    String? episodeId,
    required String title,
    required String subtitle,
    String? posterUrl,
  }) async {
    final repo = _catalogRepo;
    if (repo == null) return;

    final recordId = episodeId ?? mediaItemId;
    if (_activeTokens.containsKey(recordId)) return;

    final dir = await _downloadsDir();
    final existing = await LocalDatabase.instance.getDownloadById(recordId);
    final localPath = existing?.localPath ?? p.join(dir.path, '$recordId.video');
    final file = File(localPath);
    var downloadedBytes = await file.exists() ? await file.length() : 0;

    final session = await repo.createStreamSession(
      mediaItemId: episodeId == null ? mediaItemId : null,
      episodeId: episodeId,
    );

    final totalBytes = session.fileSizeBytes ?? existing?.totalBytes ?? 0;

    var record = DownloadedRecord(
      id: recordId,
      mediaItemId: mediaItemId,
      episodeId: episodeId,
      title: title,
      subtitle: subtitle,
      posterUrl: posterUrl,
      localPath: localPath,
      totalBytes: totalBytes,
      downloadedBytes: downloadedBytes,
      status: 'downloading',
      createdAt: existing?.createdAt ?? DateTime.now().toUtc().toIso8601String(),
    );

    await LocalDatabase.instance.upsertDownload(record);
    await loadDownloads();

    final cancelToken = CancelToken();
    _activeTokens[recordId] = cancelToken;

    try {
      final response = await _dio.get<ResponseBody>(
        session.streamUrl,
        cancelToken: cancelToken,
        options: Options(
          responseType: ResponseType.stream,
          headers: {
            'Authorization': 'Bearer ${session.accessToken}',
            if (downloadedBytes > 0) 'Range': 'bytes=$downloadedBytes-',
          },
          validateStatus: (status) =>
              status != null && (status == 200 || status == 206),
        ),
      );

      final isPartial = response.statusCode == 206;
      if (!isPartial && downloadedBytes > 0) {
        downloadedBytes = 0;
      }

      final contentLengthHeader =
          response.headers.value(Headers.contentLengthHeader);
      final parsedLength =
          contentLengthHeader != null ? int.tryParse(contentLengthHeader) : null;
      final resolvedTotal = parsedLength != null
          ? (isPartial ? downloadedBytes + parsedLength : parsedLength)
          : totalBytes;

      final sink = file.openWrite(
        mode: isPartial ? FileMode.append : FileMode.write,
      );

      var lastUiEmit = DateTime.now();
      try {
        await for (final chunk in response.data!.stream) {
          sink.add(chunk);
          downloadedBytes += chunk.length;

          final now = DateTime.now();
          if (now.difference(lastUiEmit).inMilliseconds >= 350) {
            lastUiEmit = now;
            record = record.copyWith(
              totalBytes: resolvedTotal,
              downloadedBytes: downloadedBytes,
              status: 'downloading',
            );
            state = [
              for (final item in state)
                if (item.id == recordId) record else item,
            ];
          }
        }
        await sink.flush();
      } finally {
        await sink.close();
      }

      record = record.copyWith(
        totalBytes: resolvedTotal > 0 ? resolvedTotal : downloadedBytes,
        downloadedBytes: downloadedBytes,
        status: 'completed',
      );
      await LocalDatabase.instance.upsertDownload(record);
      await loadDownloads();
    } on DioException catch (e) {
      final isCancelled = CancelToken.isCancel(e);
      record = record.copyWith(
        downloadedBytes: await file.exists() ? await file.length() : 0,
        status: isCancelled ? 'paused' : 'failed',
      );
      await LocalDatabase.instance.upsertDownload(record);
      await loadDownloads();
    } catch (_) {
      record = record.copyWith(
        downloadedBytes: await file.exists() ? await file.length() : 0,
        status: 'failed',
      );
      await LocalDatabase.instance.upsertDownload(record);
      await loadDownloads();
    } finally {
      _activeTokens.remove(recordId);
    }
  }

  Future<void> pauseDownload(String recordId) async {
    final token = _activeTokens.remove(recordId);
    token?.cancel('Paused by user');
  }

  Future<void> deleteDownload(String recordId) async {
    await pauseDownload(recordId);
    final existing = await LocalDatabase.instance.getDownloadById(recordId);
    if (existing != null) {
      final file = File(existing.localPath);
      if (await file.exists()) {
        await file.delete();
      }
    }
    await LocalDatabase.instance.deleteDownload(recordId);
    await loadDownloads();
  }
}

final downloadManagerProvider =
    StateNotifierProvider<DownloadManager, List<DownloadedRecord>>((ref) {
  final catalogRepo = ref.watch(catalogRepositoryProvider);
  return DownloadManager(catalogRepo);
});
