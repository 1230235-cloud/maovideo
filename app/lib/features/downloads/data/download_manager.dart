import 'dart:async';
import 'dart:io';

import 'package:background_downloader/background_downloader.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../core/database/local_database.dart';
import '../../catalog/data/catalog_repository.dart';

class DownloadManager extends StateNotifier<List<DownloadedRecord>> {
  DownloadManager(this._catalogRepo) : super(const []) {
    _initialize();
  }

  final CatalogRepository? _catalogRepo;
  StreamSubscription<TaskUpdate>? _updatesSub;

  Future<void> _initialize() async {
    await loadDownloads();

    await FileDownloader().configure(
      androidConfig: [
        (Config.runInForeground, Config.always),
      ],
    );

    FileDownloader().configureNotification(
      running: const TaskNotification(
        'Descargando {displayName}',
        '{progress} · En segundo plano',
      ),
      complete: const TaskNotification(
        'Descarga completada',
        '{displayName} está listo para ver sin conexión',
      ),
      error: const TaskNotification(
        'Error en la descarga',
        'No se pudo completar {displayName}',
      ),
      paused: const TaskNotification(
        'Descarga pausada',
        '{displayName}',
      ),
      progressBar: true,
    );

    _updatesSub = FileDownloader().updates.listen(_handleTaskUpdate);
    await FileDownloader().start();
  }

  Future<void> _handleTaskUpdate(TaskUpdate update) async {
    final recordId = update.task.taskId;
    final existing = await LocalDatabase.instance.getDownloadById(recordId);
    if (existing == null) return;

    if (update is TaskProgressUpdate) {
      final totalBytes = update.expectedFileSize > 0
          ? update.expectedFileSize
          : existing.totalBytes;
      final downloadedBytes = totalBytes > 0 && update.progress >= 0
          ? (totalBytes * update.progress).round()
          : existing.downloadedBytes;

      final updated = existing.copyWith(
        totalBytes: totalBytes,
        downloadedBytes: downloadedBytes,
        status: 'downloading',
      );
      state = [
        for (final item in state)
          if (item.id == recordId) updated else item,
      ];
      return;
    }

    if (update is TaskStatusUpdate) {
      String nextStatus = existing.status;
      var downloadedBytes = existing.downloadedBytes;
      var totalBytes = existing.totalBytes;

      switch (update.status) {
        case TaskStatus.enqueued:
          nextStatus = 'queued';
        case TaskStatus.running:
          nextStatus = 'downloading';
        case TaskStatus.paused:
          nextStatus = 'paused';
        case TaskStatus.complete:
          nextStatus = 'completed';
          final file = File(existing.localPath);
          if (await file.exists()) {
            final actualSize = await file.length();
            downloadedBytes = actualSize;
            if (totalBytes <= 0) totalBytes = actualSize;
          }
        case TaskStatus.canceled:
          nextStatus = 'paused';
        case TaskStatus.failed:
        case TaskStatus.notFound:
          nextStatus = 'failed';
        case TaskStatus.waitingToRetry:
          nextStatus = 'queued';
      }

      final updated = existing.copyWith(
        totalBytes: totalBytes,
        downloadedBytes: downloadedBytes,
        status: nextStatus,
      );
      await LocalDatabase.instance.upsertDownload(updated);
      await loadDownloads();
    }
  }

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

    if (Platform.isAndroid) {
      final status = await FileDownloader().permissions.status(
            PermissionType.notifications,
          );
      if (status != PermissionStatus.granted) {
        await FileDownloader().permissions.request(
          PermissionType.notifications,
        );
      }
    }

    // Try resuming an already-paused native background task first
    final existingTask = await FileDownloader().taskForId(recordId);
    if (existingTask is DownloadTask) {
      final canResume = await FileDownloader().taskCanResume(existingTask);
      if (canResume) {
        await FileDownloader().resume(existingTask);
        return;
      }
    }

    final session = await repo.createStreamSession(
      mediaItemId: episodeId == null ? mediaItemId : null,
      episodeId: episodeId,
    );

    final supportDir = await getApplicationSupportDirectory();
    const subDirectory = 'offline_media';
    final fileName = '$recordId.video';
    final localPath = p.join(supportDir.path, subDirectory, fileName);

    final existing = await LocalDatabase.instance.getDownloadById(recordId);
    final totalBytes = session.fileSizeBytes ?? existing?.totalBytes ?? 0;

    final record = DownloadedRecord(
      id: recordId,
      mediaItemId: mediaItemId,
      episodeId: episodeId,
      title: title,
      subtitle: subtitle,
      posterUrl: posterUrl,
      localPath: localPath,
      totalBytes: totalBytes,
      downloadedBytes: existing?.downloadedBytes ?? 0,
      status: 'queued',
      createdAt: existing?.createdAt ?? DateTime.now().toUtc().toIso8601String(),
    );

    await LocalDatabase.instance.upsertDownload(record);
    await loadDownloads();

    final displayName = subtitle.isNotEmpty ? '$title · $subtitle' : title;
    final task = DownloadTask(
      taskId: recordId,
      url: session.streamUrl,
      headers: {'Authorization': 'Bearer ${session.accessToken}'},
      filename: fileName,
      directory: subDirectory,
      baseDirectory: BaseDirectory.applicationSupport,
      displayName: displayName,
      updates: Updates.statusAndProgress,
      allowPause: true,
      retries: 3,
      requiresWiFi: false,
    );

    await FileDownloader().enqueue(task);
  }

  Future<void> pauseDownload(String recordId) async {
    final task = await FileDownloader().taskForId(recordId);
    if (task is DownloadTask) {
      final paused = await FileDownloader().pause(task);
      if (!paused) {
        await FileDownloader().cancelTaskWithId(recordId);
      }
    }
  }

  Future<void> deleteDownload(String recordId) async {
    await FileDownloader().cancelTaskWithId(recordId);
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

  @override
  void dispose() {
    _updatesSub?.cancel();
    super.dispose();
  }
}

final downloadManagerProvider =
    StateNotifierProvider<DownloadManager, List<DownloadedRecord>>((ref) {
  final catalogRepo = ref.watch(catalogRepositoryProvider);
  return DownloadManager(catalogRepo);
});
