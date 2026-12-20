import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../downloads/data/download_manager.dart';
import '../../player/presentation/video_player_screen.dart';
import '../data/catalog_repository.dart';
import '../domain/media_models.dart';

class MediaDetailScreen extends ConsumerStatefulWidget {
  const MediaDetailScreen({super.key, required this.mediaItemId});

  final String mediaItemId;

  @override
  ConsumerState<MediaDetailScreen> createState() => _MediaDetailScreenState();
}

class _MediaDetailScreenState extends ConsumerState<MediaDetailScreen> {
  MediaItem? _item;
  List<Season> _seasons = const [];
  Map<String, WatchProgress> _progressMap = const {};
  int _selectedSeasonIndex = 0;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    final repo = ref.read(catalogRepositoryProvider);
    if (repo == null) return;

    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final item = await repo.fetchMediaById(widget.mediaItemId);
      if (item == null) {
        setState(() {
          _loading = false;
          _error = 'Contenido no encontrado.';
        });
        return;
      }

      final seasons = item.hasEpisodes
          ? await repo.fetchSeasonsWithEpisodes(item.id)
          : const <Season>[];
      final progress = await repo.fetchProgressForMedia(item.id);

      if (mounted) {
        setState(() {
          _item = item;
          _seasons = seasons;
          _progressMap = progress;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Error al cargar detalles: $e';
        });
      }
    }
  }

  void _playMovie(MediaItem item) {
    final downloads = ref.read(downloadManagerProvider);
    final offline = downloads.where((d) => d.id == item.id && d.isCompleted);
    final progress = _progressMap[item.id];

    Navigator.of(context)
        .push(
      MaterialPageRoute<void>(
        builder: (_) => VideoPlayerScreen(
          target: PlaybackTarget(
            mediaItemId: item.id,
            title: item.title,
            initialPositionSeconds: progress?.positionSeconds ?? 0,
            localFilePath: offline.isNotEmpty ? offline.first.localPath : null,
          ),
        ),
      ),
    )
        .then((_) {
      _loadData();
      ref.invalidate(continueWatchingProvider);
    });
  }

  PlaybackTarget _buildEpisodeTarget(
    MediaItem series,
    Season season,
    int episodeIndex,
  ) {
    final ep = season.episodes[episodeIndex];
    final downloads = ref.read(downloadManagerProvider);
    final offline = downloads.where((d) => d.id == ep.id && d.isCompleted);
    final progress = _progressMap[ep.id];

    PlaybackTarget? nextTarget;
    if (episodeIndex + 1 < season.episodes.length) {
      nextTarget = _buildEpisodeTarget(series, season, episodeIndex + 1);
    }

    return PlaybackTarget(
      mediaItemId: series.id,
      episodeId: ep.id,
      title: series.title,
      subtitle: 'T${season.seasonNumber} E${ep.episodeNumber} · ${ep.title}',
      initialPositionSeconds: progress?.positionSeconds ?? 0,
      localFilePath: offline.isNotEmpty ? offline.first.localPath : null,
      nextEpisode: nextTarget,
    );
  }

  @override
  Widget build(BuildContext context) {
    final watchlistIds = ref.watch(watchlistIdsProvider).valueOrNull ?? const {};
    final downloads = ref.watch(downloadManagerProvider);

    if (_loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    if (_error != null || _item == null) {
      return Scaffold(
        appBar: AppBar(),
        body: Center(child: Text(_error ?? 'No disponible')),
      );
    }

    final item = _item!;
    final isSaved = watchlistIds.contains(item.id);
    final movieDownload =
        downloads.where((d) => d.id == item.id).firstOrNull;
    final movieProgress = _progressMap[item.id];

    return Scaffold(
      body: CustomScrollView(
        slivers: [
          SliverAppBar(
            expandedHeight: 300,
            pinned: true,
            flexibleSpace: FlexibleSpaceBar(
              background: Stack(
                fit: StackFit.expand,
                children: [
                  if (item.backdropUrl != null || item.posterUrl != null)
                    CachedNetworkImage(
                      imageUrl: item.backdropUrl ?? item.posterUrl!,
                      fit: BoxFit.cover,
                    ),
                  Container(
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Colors.black26, AppTheme.background],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.all(20),
            sliver: SliverList(
              delegate: SliverChildListDelegate([
                Text(
                  item.title,
                  style: const TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    if (item.releaseYear != null)
                      Chip(label: Text('${item.releaseYear}')),
                    if (item.rating != null && item.rating! > 0)
                      Chip(
                        avatar: const Icon(
                          Icons.star,
                          size: 16,
                          color: Colors.amber,
                        ),
                        label: Text(item.rating!.toStringAsFixed(1)),
                      ),
                    for (final genre in item.genres) Chip(label: Text(genre)),
                  ],
                ),
                if (item.overview.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  Text(
                    item.overview,
                    style: const TextStyle(
                      color: AppTheme.textSecondary,
                      height: 1.5,
                    ),
                  ),
                ],
                const SizedBox(height: 20),
                Wrap(
                  spacing: 12,
                  runSpacing: 10,
                  children: [
                    if (item.isMovie)
                      FilledButton.icon(
                        onPressed: () => _playMovie(item),
                        icon: const Icon(Icons.play_arrow),
                        label: Text(
                          movieProgress != null &&
                                  movieProgress.positionSeconds > 10 &&
                                  !movieProgress.isCompleted
                              ? 'Continuar reproducción'
                              : 'Reproducir',
                        ),
                      ),
                    OutlinedButton.icon(
                      onPressed: () async {
                        await ref
                            .read(catalogRepositoryProvider)
                            ?.toggleWatchlist(
                              mediaItemId: item.id,
                              currentlySaved: isSaved,
                            );
                        ref.invalidate(watchlistIdsProvider);
                      },
                      icon: Icon(isSaved ? Icons.check : Icons.add),
                      label: Text(isSaved ? 'En Mi Lista' : 'Mi Lista'),
                    ),
                    if (item.isMovie)
                      OutlinedButton.icon(
                        onPressed: () {
                          final manager =
                              ref.read(downloadManagerProvider.notifier);
                          if (movieDownload?.status == 'downloading') {
                            manager.pauseDownload(item.id);
                          } else {
                            manager.startOrResumeDownload(
                              mediaItemId: item.id,
                              title: item.title,
                              subtitle: 'Película',
                              posterUrl: item.posterUrl,
                            );
                          }
                        },
                        icon: Icon(
                          movieDownload?.isCompleted == true
                              ? Icons.download_done
                              : movieDownload?.status == 'downloading'
                                  ? Icons.pause
                                  : Icons.download_outlined,
                        ),
                        label: Text(
                          movieDownload?.isCompleted == true
                              ? 'Descargada'
                              : movieDownload?.status == 'downloading'
                                  ? '${(movieDownload!.progress * 100).toStringAsFixed(0)}%'
                                  : 'Descargar',
                        ),
                      ),
                  ],
                ),
                if (item.hasEpisodes && _seasons.isNotEmpty) ...[
                  const SizedBox(height: 28),
                  Row(
                    children: [
                      const Text(
                        'Temporadas',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(width: 16),
                      DropdownButton<int>(
                        value: _selectedSeasonIndex,
                        dropdownColor: AppTheme.surfaceElevated,
                        items: [
                          for (var i = 0; i < _seasons.length; i++)
                            DropdownMenuItem(
                              value: i,
                              child: Text(_seasons[i].title),
                            ),
                        ],
                        onChanged: (value) {
                          if (value != null) {
                            setState(() => _selectedSeasonIndex = value);
                          }
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  for (var epIdx = 0;
                      epIdx < _seasons[_selectedSeasonIndex].episodes.length;
                      epIdx++)
                    _EpisodeTile(
                      series: item,
                      season: _seasons[_selectedSeasonIndex],
                      episode: _seasons[_selectedSeasonIndex].episodes[epIdx],
                      progress: _progressMap[
                          _seasons[_selectedSeasonIndex].episodes[epIdx].id],
                      onPlay: () {
                        final target = _buildEpisodeTarget(
                          item,
                          _seasons[_selectedSeasonIndex],
                          epIdx,
                        );
                        Navigator.of(context)
                            .push(
                          MaterialPageRoute<void>(
                            builder: (_) => VideoPlayerScreen(target: target),
                          ),
                        )
                            .then((_) {
                          _loadData();
                          ref.invalidate(continueWatchingProvider);
                        });
                      },
                    ),
                ],
              ]),
            ),
          ),
        ],
      ),
    );
  }
}

class _EpisodeTile extends ConsumerWidget {
  const _EpisodeTile({
    required this.series,
    required this.season,
    required this.episode,
    required this.progress,
    required this.onPlay,
  });

  final MediaItem series;
  final Season season;
  final Episode episode;
  final WatchProgress? progress;
  final VoidCallback onPlay;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final downloads = ref.watch(downloadManagerProvider);
    final download = downloads.where((d) => d.id == episode.id).firstOrNull;

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onPlay,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SizedBox(
                  width: 120,
                  height: 68,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (episode.stillUrl != null || series.backdropUrl != null)
                        CachedNetworkImage(
                          imageUrl: episode.stillUrl ?? series.backdropUrl!,
                          fit: BoxFit.cover,
                        )
                      else
                        Container(
                          color: AppTheme.surfaceElevated,
                          child: const Icon(Icons.play_circle_outline),
                        ),
                      if (progress != null && progress!.progressRatio > 0)
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          child: LinearProgressIndicator(
                            value: progress!.progressRatio,
                            minHeight: 4,
                            color: AppTheme.accent,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${episode.episodeNumber}. ${episode.title}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    if (episode.overview.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        episode.overview,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Descargar episodio',
                icon: Icon(
                  download?.isCompleted == true
                      ? Icons.download_done
                      : download?.status == 'downloading'
                          ? Icons.pause_circle_outline
                          : Icons.download_outlined,
                  color: download?.isCompleted == true
                      ? Colors.greenAccent
                      : null,
                ),
                onPressed: () {
                  final manager = ref.read(downloadManagerProvider.notifier);
                  if (download?.status == 'downloading') {
                    manager.pauseDownload(episode.id);
                  } else {
                    manager.startOrResumeDownload(
                      mediaItemId: series.id,
                      episodeId: episode.id,
                      title: series.title,
                      subtitle:
                          'T${season.seasonNumber} E${episode.episodeNumber} · ${episode.title}',
                      posterUrl: episode.stillUrl ?? series.posterUrl,
                    );
                  }
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}
