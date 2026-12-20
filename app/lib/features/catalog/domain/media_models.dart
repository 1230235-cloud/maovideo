class MediaItem {
  const MediaItem({
    required this.id,
    required this.type,
    required this.tmdbId,
    required this.title,
    required this.originalTitle,
    required this.overview,
    required this.releaseYear,
    required this.posterUrl,
    required this.backdropUrl,
    required this.genres,
    required this.rating,
    required this.driveFileId,
    required this.fileSizeBytes,
    required this.durationSeconds,
  });

  final String id;
  final String type; // movie | series
  final int? tmdbId;
  final String title;
  final String? originalTitle;
  final String overview;
  final int? releaseYear;
  final String? posterUrl;
  final String? backdropUrl;
  final List<String> genres;
  final double? rating;
  final String? driveFileId;
  final int? fileSizeBytes;
  final int? durationSeconds;

  bool get isMovie => type == 'movie';
  bool get isSeries => type == 'series';
  bool get isAnime => type == 'anime';
  bool get hasEpisodes => isSeries || isAnime;

  String get typeLabel {
    if (isAnime) return 'Anime';
    if (isSeries) return 'Serie';
    return 'Película';
  }

  factory MediaItem.fromJson(Map<String, dynamic> json) {
    final rawGenres = json['genres'];
    return MediaItem(
      id: json['id'] as String,
      type: (json['type'] as String?) ?? 'movie',
      tmdbId: json['tmdb_id'] as int?,
      title: (json['title'] as String?) ?? '',
      originalTitle: json['original_title'] as String?,
      overview: (json['overview'] as String?) ?? '',
      releaseYear: json['release_year'] as int?,
      posterUrl: json['poster_url'] as String?,
      backdropUrl: json['backdrop_url'] as String?,
      genres: rawGenres is List
          ? rawGenres.map((e) => e.toString()).toList()
          : const [],
      rating: (json['rating'] as num?)?.toDouble(),
      driveFileId: json['drive_file_id'] as String?,
      fileSizeBytes: (json['file_size_bytes'] as num?)?.toInt(),
      durationSeconds: json['duration_seconds'] as int?,
    );
  }
}

class Season {
  const Season({
    required this.id,
    required this.mediaItemId,
    required this.seasonNumber,
    required this.title,
    required this.overview,
    required this.posterUrl,
    required this.episodes,
  });

  final String id;
  final String mediaItemId;
  final int seasonNumber;
  final String title;
  final String overview;
  final String? posterUrl;
  final List<Episode> episodes;

  factory Season.fromJson(Map<String, dynamic> json) {
    final rawEpisodes = (json['episodes'] as List<dynamic>?) ?? const [];
    final parsedEpisodes = rawEpisodes
        .map((e) => Episode.fromJson(e as Map<String, dynamic>))
        .toList()
      ..sort((a, b) => a.episodeNumber.compareTo(b.episodeNumber));

    return Season(
      id: json['id'] as String,
      mediaItemId: json['media_item_id'] as String,
      seasonNumber: (json['season_number'] as int?) ?? 1,
      title: (json['title'] as String?) ?? '',
      overview: (json['overview'] as String?) ?? '',
      posterUrl: json['poster_url'] as String?,
      episodes: parsedEpisodes,
    );
  }
}

class Episode {
  const Episode({
    required this.id,
    required this.seasonId,
    required this.episodeNumber,
    required this.title,
    required this.overview,
    required this.stillUrl,
    required this.driveFileId,
    required this.fileSizeBytes,
    required this.durationSeconds,
  });

  final String id;
  final String seasonId;
  final int episodeNumber;
  final String title;
  final String overview;
  final String? stillUrl;
  final String driveFileId;
  final int? fileSizeBytes;
  final int? durationSeconds;

  factory Episode.fromJson(Map<String, dynamic> json) {
    return Episode(
      id: json['id'] as String,
      seasonId: json['season_id'] as String,
      episodeNumber: (json['episode_number'] as int?) ?? 1,
      title: (json['title'] as String?) ?? '',
      overview: (json['overview'] as String?) ?? '',
      stillUrl: json['still_url'] as String?,
      driveFileId: (json['drive_file_id'] as String?) ?? '',
      fileSizeBytes: (json['file_size_bytes'] as num?)?.toInt(),
      durationSeconds: json['duration_seconds'] as int?,
    );
  }
}

class WatchProgress {
  const WatchProgress({
    required this.mediaItemId,
    required this.episodeId,
    required this.positionSeconds,
    required this.durationSeconds,
    required this.isCompleted,
    required this.updatedAt,
  });

  final String mediaItemId;
  final String? episodeId;
  final int positionSeconds;
  final int durationSeconds;
  final bool isCompleted;
  final DateTime updatedAt;

  double get progressRatio => durationSeconds > 0
      ? (positionSeconds / durationSeconds).clamp(0.0, 1.0)
      : 0.0;

  factory WatchProgress.fromJson(Map<String, dynamic> json) {
    return WatchProgress(
      mediaItemId: json['media_item_id'] as String,
      episodeId: json['episode_id'] as String?,
      positionSeconds: (json['position_seconds'] as int?) ?? 0,
      durationSeconds: (json['duration_seconds'] as int?) ?? 0,
      isCompleted: (json['is_completed'] as bool?) ?? false,
      updatedAt: DateTime.tryParse((json['updated_at'] as String?) ?? '') ??
          DateTime.now(),
    );
  }
}

class ContinueWatchingItem {
  const ContinueWatchingItem({
    required this.progress,
    required this.mediaItem,
    required this.episode,
  });

  final WatchProgress progress;
  final MediaItem mediaItem;
  final Episode? episode;
}

class ExternalSubtitleTrack {
  const ExternalSubtitleTrack({
    required this.id,
    required this.languageCode,
    required this.label,
    required this.downloadUrl,
  });

  final String id;
  final String languageCode;
  final String label;
  final String downloadUrl;

  factory ExternalSubtitleTrack.fromJson(Map<String, dynamic> json) {
    return ExternalSubtitleTrack(
      id: (json['id'] as String?) ?? '',
      languageCode: (json['languageCode'] as String?) ?? 'und',
      label: (json['label'] as String?) ?? 'Subtítulos',
      downloadUrl: (json['downloadUrl'] as String?) ?? '',
    );
  }
}

class StreamSession {
  const StreamSession({
    required this.driveFileId,
    required this.streamUrl,
    required this.accessToken,
    required this.expiresAt,
    required this.fileSizeBytes,
    required this.externalSubtitles,
  });

  final String driveFileId;
  final String streamUrl;
  final String accessToken;
  final DateTime expiresAt;
  final int? fileSizeBytes;
  final List<ExternalSubtitleTrack> externalSubtitles;

  factory StreamSession.fromJson(Map<String, dynamic> json) {
    final rawSubs = (json['externalSubtitles'] as List<dynamic>?) ?? const [];
    return StreamSession(
      driveFileId: (json['driveFileId'] as String?) ?? '',
      streamUrl: (json['streamUrl'] as String?) ?? '',
      accessToken: (json['accessToken'] as String?) ?? '',
      expiresAt: DateTime.tryParse((json['expiresAt'] as String?) ?? '') ??
          DateTime.now().add(const Duration(minutes: 55)),
      fileSizeBytes: (json['fileSizeBytes'] as num?)?.toInt(),
      externalSubtitles: rawSubs
          .map((e) => ExternalSubtitleTrack.fromJson(e as Map<String, dynamic>))
          .toList(),
    );
  }
}

class TmdbSearchResult {
  const TmdbSearchResult({
    required this.tmdbId,
    required this.title,
    required this.year,
    required this.posterUrl,
    required this.overview,
  });

  final int tmdbId;
  final String title;
  final String? year;
  final String? posterUrl;
  final String overview;

  factory TmdbSearchResult.fromJson(Map<String, dynamic> json) {
    return TmdbSearchResult(
      tmdbId: json['tmdbId'] as int,
      title: (json['title'] as String?) ?? '',
      year: json['year'] as String?,
      posterUrl: json['posterUrl'] as String?,
      overview: (json['overview'] as String?) ?? '',
    );
  }
}
