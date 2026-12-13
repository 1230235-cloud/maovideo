import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/local_database.dart';
import '../../../core/theme/app_theme.dart';
import '../../player/presentation/video_player_screen.dart';
import '../data/download_manager.dart';

class DownloadsScreen extends ConsumerWidget {
  const DownloadsScreen({super.key});

  String _formatBytes(int bytes) {
    if (bytes <= 0) return '0 MB';
    final gb = bytes / (1024 * 1024 * 1024);
    if (gb >= 1) return '${gb.toStringAsFixed(2)} GB';
    final mb = bytes / (1024 * 1024);
    return '${mb.toStringAsFixed(0)} MB';
  }

  String _statusLabel(DownloadedRecord record) {
    switch (record.status) {
      case 'completed':
        return 'Disponible sin conexión · ${_formatBytes(record.totalBytes)}';
      case 'downloading':
        return 'Descargando ${(record.progress * 100).toStringAsFixed(0)}% · ${_formatBytes(record.downloadedBytes)} / ${_formatBytes(record.totalBytes)}';
      case 'paused':
        return 'Pausada · ${(record.progress * 100).toStringAsFixed(0)}%';
      case 'failed':
        return 'Error en la descarga · Toca reanudar';
      default:
        return 'En cola';
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final downloads = ref.watch(downloadManagerProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Mis Descargas')),
      body: downloads.isEmpty
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.download_for_offline_outlined,
                      size: 56,
                      color: AppTheme.textSecondary,
                    ),
                    SizedBox(height: 12),
                    Text(
                      'No tienes descargas guardadas',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    SizedBox(height: 6),
                    Text(
                      'Descarga películas o episodios para verlos sin conexión a internet.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: AppTheme.textSecondary),
                    ),
                  ],
                ),
              ),
            )
          : ListView.separated(
              padding: const EdgeInsets.all(16),
              itemCount: downloads.length,
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (context, index) {
                final item = downloads[index];
                final manager = ref.read(downloadManagerProvider.notifier);

                return Card(
                  child: ListTile(
                    contentPadding: const EdgeInsets.all(12),
                    leading: ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: SizedBox(
                        width: 56,
                        height: 80,
                        child: item.posterUrl != null
                            ? CachedNetworkImage(
                                imageUrl: item.posterUrl!,
                                fit: BoxFit.cover,
                              )
                            : Container(
                                color: AppTheme.surfaceElevated,
                                child: const Icon(Icons.movie_outlined),
                              ),
                      ),
                    ),
                    title: Text(
                      item.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (item.subtitle.isNotEmpty) Text(item.subtitle),
                        const SizedBox(height: 4),
                        Text(
                          _statusLabel(item),
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                        if (item.status == 'downloading' ||
                            item.status == 'paused') ...[
                          const SizedBox(height: 6),
                          LinearProgressIndicator(
                            value: item.progress,
                            color: AppTheme.accent,
                          ),
                        ],
                      ],
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (item.isCompleted)
                          IconButton(
                            tooltip: 'Reproducir sin conexión',
                            icon: const Icon(
                              Icons.play_arrow,
                              color: AppTheme.accent,
                            ),
                            onPressed: () {
                              Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => VideoPlayerScreen(
                                    target: PlaybackTarget(
                                      mediaItemId: item.mediaItemId,
                                      episodeId: item.episodeId,
                                      title: item.title,
                                      subtitle: item.subtitle,
                                      localFilePath: item.localPath,
                                    ),
                                  ),
                                ),
                              );
                            },
                          )
                        else if (item.status == 'downloading')
                          IconButton(
                            tooltip: 'Pausar',
                            icon: const Icon(Icons.pause),
                            onPressed: () => manager.pauseDownload(item.id),
                          )
                        else
                          IconButton(
                            tooltip: 'Reanudar',
                            icon: const Icon(Icons.play_arrow),
                            onPressed: () => manager.startOrResumeDownload(
                              mediaItemId: item.mediaItemId,
                              episodeId: item.episodeId,
                              title: item.title,
                              subtitle: item.subtitle,
                              posterUrl: item.posterUrl,
                            ),
                          ),
                        IconButton(
                          tooltip: 'Eliminar descarga',
                          icon: const Icon(Icons.delete_outline),
                          onPressed: () => manager.deleteDownload(item.id),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
    );
  }
}
