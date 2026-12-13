import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/database/local_database.dart';
import '../../auth/data/auth_repository.dart';
import '../domain/media_models.dart';

class CatalogRepository {
  CatalogRepository(this._client);

  final SupabaseClient _client;

  Future<List<MediaItem>> fetchCatalog() async {
    final rows = await _client
        .from('media_items')
        .select()
        .order('created_at', ascending: false);

    return (rows as List<dynamic>)
        .map((e) => MediaItem.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<MediaItem?> fetchMediaById(String id) async {
    final row = await _client
        .from('media_items')
        .select()
        .eq('id', id)
        .maybeSingle();
    if (row == null) return null;
    return MediaItem.fromJson(row);
  }

  Future<List<Season>> fetchSeasonsWithEpisodes(String mediaItemId) async {
    final rows = await _client
        .from('seasons')
        .select('*, episodes(*)')
        .eq('media_item_id', mediaItemId)
        .order('season_number', ascending: true);

    return (rows as List<dynamic>)
        .map((e) => Season.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<Set<String>> fetchWatchlistIds() async {
    final userId = _client.auth.currentUser?.id;
    if (userId == null) return {};

    final rows = await _client
        .from('watchlist')
        .select('media_item_id')
        .eq('user_id', userId);

    return (rows as List<dynamic>)
        .map((e) => (e as Map<String, dynamic>)['media_item_id'] as String)
        .toSet();
  }

  Future<void> toggleWatchlist({
    required String mediaItemId,
    required bool currentlySaved,
  }) async {
    final userId = _client.auth.currentUser?.id;
    if (userId == null) return;

    if (currentlySaved) {
      await _client
          .from('watchlist')
          .delete()
          .eq('user_id', userId)
          .eq('media_item_id', mediaItemId);
    } else {
      await _client.from('watchlist').upsert(
        {'user_id': userId, 'media_item_id': mediaItemId},
        onConflict: 'user_id,media_item_id',
      );
    }
  }

  Future<List<ContinueWatchingItem>> fetchContinueWatching() async {
    final userId = _client.auth.currentUser?.id;
    if (userId == null) return [];

    final rows = await _client
        .from('watch_progress')
        .select('*, media_items(*), episodes(*)')
        .eq('user_id', userId)
        .eq('is_completed', false)
        .gt('position_seconds', 5)
        .order('updated_at', ascending: false)
        .limit(20);

    final items = <ContinueWatchingItem>[];
    for (final raw in rows as List<dynamic>) {
      final map = raw as Map<String, dynamic>;
      final mediaJson = map['media_items'];
      if (mediaJson == null) continue;
      final episodeJson = map['episodes'];
      items.add(
        ContinueWatchingItem(
          progress: WatchProgress.fromJson(map),
          mediaItem: MediaItem.fromJson(mediaJson as Map<String, dynamic>),
          episode: episodeJson != null
              ? Episode.fromJson(episodeJson as Map<String, dynamic>)
              : null,
        ),
      );
    }
    return items;
  }

  Future<Map<String, WatchProgress>> fetchProgressForMedia(
    String mediaItemId,
  ) async {
    final userId = _client.auth.currentUser?.id;
    if (userId == null) return {};

    final rows = await _client
        .from('watch_progress')
        .select()
        .eq('user_id', userId)
        .eq('media_item_id', mediaItemId);

    final map = <String, WatchProgress>{};
    for (final raw in rows as List<dynamic>) {
      final progress = WatchProgress.fromJson(raw as Map<String, dynamic>);
      final key = progress.episodeId ?? progress.mediaItemId;
      map[key] = progress;
    }
    return map;
  }

  Future<void> saveWatchProgress({
    required String mediaItemId,
    String? episodeId,
    required int positionSeconds,
    required int durationSeconds,
  }) async {
    final isCompleted = durationSeconds > 0 &&
        (positionSeconds / durationSeconds) >= 0.92;
    final key = episodeId ?? mediaItemId;

    try {
      final userId = _client.auth.currentUser?.id;
      if (userId == null) return;

      final existing = await _client
          .from('watch_progress')
          .select('id')
          .eq('user_id', userId)
          .eq('media_item_id', mediaItemId)
          .filter(
            'episode_id',
            episodeId == null ? 'is' : 'eq',
            episodeId,
          )
          .maybeSingle();

      final payload = {
        'user_id': userId,
        'media_item_id': mediaItemId,
        'episode_id': episodeId,
        'position_seconds': positionSeconds,
        'duration_seconds': durationSeconds,
        'is_completed': isCompleted,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      };

      if (existing != null) {
        await _client
            .from('watch_progress')
            .update(payload)
            .eq('id', existing['id'] as String);
      } else {
        await _client.from('watch_progress').insert(payload);
      }

      await LocalDatabase.instance.deletePendingProgress(key);
    } catch (_) {
      // Offline fallback: store locally and sync when connection returns
      await LocalDatabase.instance.upsertPendingProgress(
        PendingProgressRecord(
          key: key,
          mediaItemId: mediaItemId,
          episodeId: episodeId,
          positionSeconds: positionSeconds,
          durationSeconds: durationSeconds,
          isCompleted: isCompleted,
          updatedAt: DateTime.now().toUtc().toIso8601String(),
        ),
      );
    }
  }

  Future<void> syncPendingOfflineProgress() async {
    final pending = await LocalDatabase.instance.getPendingProgress();
    for (final item in pending) {
      await saveWatchProgress(
        mediaItemId: item.mediaItemId,
        episodeId: item.episodeId,
        positionSeconds: item.positionSeconds,
        durationSeconds: item.durationSeconds,
      );
    }
  }

  Future<StreamSession> createStreamSession({
    String? mediaItemId,
    String? episodeId,
  }) async {
    final res = await _client.functions.invoke(
      'get-stream-session',
      body: {
        'mediaItemId': ?mediaItemId,
        'episodeId': ?episodeId,
      },
    );

    if (res.status != 200 || res.data == null) {
      throw Exception('No se pudo obtener la sesión de reproducción.');
    }

    return StreamSession.fromJson(res.data as Map<String, dynamic>);
  }

  Future<Map<String, dynamic>> triggerDriveSync() async {
    final res = await _client.functions.invoke(
      'sync-drive-catalog',
      body: {'action': 'sync'},
    );
    if (res.status != 200 || res.data == null) {
      throw Exception('Error al sincronizar el catálogo de Google Drive.');
    }
    return res.data as Map<String, dynamic>;
  }

  Future<List<TmdbSearchResult>> searchTmdb({
    required String query,
    required String type,
  }) async {
    final res = await _client.functions.invoke(
      'sync-drive-catalog',
      body: {'action': 'search_tmdb', 'query': query, 'type': type},
    );
    if (res.status != 200 || res.data == null) {
      throw Exception('No se pudo consultar TMDB.');
    }
    final data = res.data as Map<String, dynamic>;
    final list = (data['results'] as List<dynamic>?) ?? const [];
    return list
        .map((e) => TmdbSearchResult.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<void> remapTmdb({
    required String mediaItemId,
    required int tmdbId,
    required String type,
  }) async {
    final res = await _client.functions.invoke(
      'sync-drive-catalog',
      body: {
        'action': 'remap_tmdb',
        'mediaItemId': mediaItemId,
        'tmdbId': tmdbId,
        'type': type,
      },
    );
    if (res.status != 200) {
      throw Exception('No se pudo actualizar la ficha de TMDB.');
    }
  }
}

final catalogRepositoryProvider = Provider<CatalogRepository?>((ref) {
  final client = ref.watch(supabaseClientProvider);
  if (client == null) return null;
  return CatalogRepository(client);
});

final catalogListProvider = FutureProvider<List<MediaItem>>((ref) async {
  final repo = ref.watch(catalogRepositoryProvider);
  if (repo == null) return const [];
  return repo.fetchCatalog();
});

final continueWatchingProvider =
    FutureProvider<List<ContinueWatchingItem>>((ref) async {
  final repo = ref.watch(catalogRepositoryProvider);
  if (repo == null) return const [];
  return repo.fetchContinueWatching();
});

final watchlistIdsProvider = FutureProvider<Set<String>>((ref) async {
  final repo = ref.watch(catalogRepositoryProvider);
  if (repo == null) return const {};
  return repo.fetchWatchlistIds();
});
