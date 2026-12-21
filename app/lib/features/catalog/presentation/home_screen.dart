import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_theme.dart';
import '../../player/presentation/video_player_screen.dart';
import '../data/catalog_repository.dart';
import '../domain/media_models.dart';
import 'widgets/poster_card.dart';

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final catalogAsync = ref.watch(catalogListProvider);
    final continueAsync = ref.watch(continueWatchingProvider);

    return Scaffold(
      body: RefreshIndicator(
        onRefresh: () async {
          ref.invalidate(catalogListProvider);
          ref.invalidate(continueWatchingProvider);
          ref.invalidate(watchlistIdsProvider);
        },
        child: catalogAsync.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text('Error al cargar el catálogo: $e'),
            ),
          ),
          data: (items) {
            if (items.isEmpty) {
              return ListView(
                padding: const EdgeInsets.all(32),
                children: const [
                  SizedBox(height: 120),
                  Icon(
                    Icons.video_library_outlined,
                    size: 64,
                    color: AppTheme.textSecondary,
                  ),
                  SizedBox(height: 16),
                  Text(
                    'El catálogo está vacío',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                  ),
                  SizedBox(height: 8),
                  Text(
                    'Sube películas o series a tu carpeta de Google Drive y ejecuta la sincronización desde el Panel de Administración.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: AppTheme.textSecondary),
                  ),
                ],
              );
            }

            final featured = items.first;
            final movies = items.where((i) => i.isMovie).toList();
            final series = items.where((i) => i.isSeries).toList();
            final animes = items.where((i) => i.isAnime).toList();

            final genreBuckets = <String, List<MediaItem>>{};
            for (final item in items) {
              for (final genre in item.genres) {
                genreBuckets.putIfAbsent(genre, () => []).add(item);
              }
            }

            final continueItems = continueAsync.valueOrNull ?? const [];

            return ListView(
              padding: const EdgeInsets.only(bottom: 32),
              children: [
                _HeroBanner(item: featured),
                if (continueItems.isNotEmpty) ...[
                  const _SectionHeader('Seguir viendo'),
                  SizedBox(
                    height: 265,
                    child: ListView.separated(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      scrollDirection: Axis.horizontal,
                      itemCount: continueItems.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 12),
                      itemBuilder: (context, index) {
                        final entry = continueItems[index];
                        final ep = entry.episode;
                        return PosterCard(
                          item: entry.mediaItem,
                          progressRatio: entry.progress.progressRatio,
                          subtitle: ep != null
                              ? 'Ep. ${ep.episodeNumber} · ${ep.title}'
                              : null,
                          onTap: () {
                            Navigator.of(context, rootNavigator: true).push(
                              MaterialPageRoute<void>(
                                builder: (_) => VideoPlayerScreen(
                                  target: PlaybackTarget(
                                    mediaItemId: entry.mediaItem.id,
                                    episodeId: ep?.id,
                                    title: entry.mediaItem.title,
                                    subtitle: ep != null
                                        ? 'Episodio ${ep.episodeNumber}: ${ep.title}'
                                        : null,
                                    initialPositionSeconds:
                                        entry.progress.positionSeconds,
                                  ),
                                ),
                              ),
                            );
                          },
                        );
                      },
                    ),
                  ),
                ],
                if (movies.isNotEmpty) _MediaRow(title: 'Películas', items: movies),
                if (series.isNotEmpty) _MediaRow(title: 'Series', items: series),
                if (animes.isNotEmpty) _MediaRow(title: 'Animes', items: animes),
                for (final entry in genreBuckets.entries.take(6))
                  _MediaRow(title: entry.key, items: entry.value),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _HeroBanner extends StatelessWidget {
  const _HeroBanner({required this.item});

  final MediaItem item;

  @override
  Widget build(BuildContext context) {
    final imageUrl = item.backdropUrl ?? item.posterUrl;
    return SizedBox(
      height: 360,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (imageUrl != null)
            CachedNetworkImage(
              imageUrl: imageUrl,
              fit: BoxFit.cover,
              errorWidget: (_, _, _) => Container(color: AppTheme.surface),
            )
          else
            Container(color: AppTheme.surface),
          Container(
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.black26,
                  Colors.black54,
                  AppTheme.background,
                ],
              ),
            ),
          ),
          Positioned(
            left: 20,
            right: 20,
            bottom: 20,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  item.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                if (item.overview.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    item.overview,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: AppTheme.textSecondary),
                  ),
                ],
                const SizedBox(height: 14),
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: () => context.push('/media/${item.id}'),
                      icon: const Icon(Icons.play_arrow),
                      label: const Text('Ver ahora'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => context.push('/media/${item.id}'),
                      icon: const Icon(Icons.info_outline),
                      label: const Text('Detalles'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader(this.title);

  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 10),
      child: Text(
        title,
        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
      ),
    );
  }
}

class _MediaRow extends StatelessWidget {
  const _MediaRow({required this.title, required this.items});

  final String title;
  final List<MediaItem> items;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SectionHeader(title),
        SizedBox(
          height: 258,
          child: ListView.separated(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            scrollDirection: Axis.horizontal,
            itemCount: items.length,
            separatorBuilder: (_, _) => const SizedBox(width: 12),
            itemBuilder: (context, index) {
              final item = items[index];
              return PosterCard(
                item: item,
                onTap: () => context.push('/media/${item.id}'),
              );
            },
          ),
        ),
      ],
    );
  }
}
