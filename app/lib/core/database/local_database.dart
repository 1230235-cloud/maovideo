import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class DownloadedRecord {
  const DownloadedRecord({
    required this.id,
    required this.mediaItemId,
    required this.episodeId,
    required this.title,
    required this.subtitle,
    required this.posterUrl,
    required this.localPath,
    required this.totalBytes,
    required this.downloadedBytes,
    required this.status,
    required this.createdAt,
  });

  final String id;
  final String mediaItemId;
  final String? episodeId;
  final String title;
  final String subtitle;
  final String? posterUrl;
  final String localPath;
  final int totalBytes;
  final int downloadedBytes;
  final String status; // queued | downloading | paused | completed | failed
  final String createdAt;

  double get progress =>
      totalBytes > 0 ? (downloadedBytes / totalBytes).clamp(0.0, 1.0) : 0.0;

  bool get isCompleted => status == 'completed';

  Map<String, Object?> toMap() => {
        'id': id,
        'media_item_id': mediaItemId,
        'episode_id': episodeId,
        'title': title,
        'subtitle': subtitle,
        'poster_url': posterUrl,
        'local_path': localPath,
        'total_bytes': totalBytes,
        'downloaded_bytes': downloadedBytes,
        'status': status,
        'created_at': createdAt,
      };

  factory DownloadedRecord.fromMap(Map<String, Object?> map) {
    return DownloadedRecord(
      id: map['id'] as String,
      mediaItemId: map['media_item_id'] as String,
      episodeId: map['episode_id'] as String?,
      title: map['title'] as String,
      subtitle: (map['subtitle'] as String?) ?? '',
      posterUrl: map['poster_url'] as String?,
      localPath: map['local_path'] as String,
      totalBytes: (map['total_bytes'] as int?) ?? 0,
      downloadedBytes: (map['downloaded_bytes'] as int?) ?? 0,
      status: (map['status'] as String?) ?? 'queued',
      createdAt: (map['created_at'] as String?) ?? '',
    );
  }

  DownloadedRecord copyWith({
    int? totalBytes,
    int? downloadedBytes,
    String? status,
  }) {
    return DownloadedRecord(
      id: id,
      mediaItemId: mediaItemId,
      episodeId: episodeId,
      title: title,
      subtitle: subtitle,
      posterUrl: posterUrl,
      localPath: localPath,
      totalBytes: totalBytes ?? this.totalBytes,
      downloadedBytes: downloadedBytes ?? this.downloadedBytes,
      status: status ?? this.status,
      createdAt: createdAt,
    );
  }
}

class PendingProgressRecord {
  const PendingProgressRecord({
    required this.key,
    required this.mediaItemId,
    required this.episodeId,
    required this.positionSeconds,
    required this.durationSeconds,
    required this.isCompleted,
    required this.updatedAt,
  });

  final String key;
  final String mediaItemId;
  final String? episodeId;
  final int positionSeconds;
  final int durationSeconds;
  final bool isCompleted;
  final String updatedAt;

  Map<String, Object?> toMap() => {
        'key': key,
        'media_item_id': mediaItemId,
        'episode_id': episodeId,
        'position_seconds': positionSeconds,
        'duration_seconds': durationSeconds,
        'is_completed': isCompleted ? 1 : 0,
        'updated_at': updatedAt,
      };

  factory PendingProgressRecord.fromMap(Map<String, Object?> map) {
    return PendingProgressRecord(
      key: map['key'] as String,
      mediaItemId: map['media_item_id'] as String,
      episodeId: map['episode_id'] as String?,
      positionSeconds: (map['position_seconds'] as int?) ?? 0,
      durationSeconds: (map['duration_seconds'] as int?) ?? 0,
      isCompleted: ((map['is_completed'] as int?) ?? 0) == 1,
      updatedAt: (map['updated_at'] as String?) ?? '',
    );
  }
}

class LocalDatabase {
  LocalDatabase._();

  static final LocalDatabase instance = LocalDatabase._();
  Database? _db;

  Future<Database> get database async {
    if (_db != null) return _db!;

    if (Platform.isLinux || Platform.isWindows) {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    }

    final supportDir = await getApplicationSupportDirectory();
    final dbPath = p.join(supportDir.path, 'drive_stream_local.db');

    _db = await openDatabase(
      dbPath,
      version: 1,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE downloaded_items (
            id TEXT PRIMARY KEY,
            media_item_id TEXT NOT NULL,
            episode_id TEXT,
            title TEXT NOT NULL,
            subtitle TEXT NOT NULL DEFAULT '',
            poster_url TEXT,
            local_path TEXT NOT NULL,
            total_bytes INTEGER NOT NULL DEFAULT 0,
            downloaded_bytes INTEGER NOT NULL DEFAULT 0,
            status TEXT NOT NULL DEFAULT 'queued',
            created_at TEXT NOT NULL
          )
        ''');

        await db.execute('''
          CREATE TABLE pending_progress_sync (
            key TEXT PRIMARY KEY,
            media_item_id TEXT NOT NULL,
            episode_id TEXT,
            position_seconds INTEGER NOT NULL DEFAULT 0,
            duration_seconds INTEGER NOT NULL DEFAULT 0,
            is_completed INTEGER NOT NULL DEFAULT 0,
            updated_at TEXT NOT NULL
          )
        ''');
      },
    );

    return _db!;
  }

  Future<List<DownloadedRecord>> getAllDownloads() async {
    final db = await database;
    final rows = await db.query(
      'downloaded_items',
      orderBy: 'created_at DESC',
    );
    return rows.map(DownloadedRecord.fromMap).toList();
  }

  Future<DownloadedRecord?> getDownloadById(String id) async {
    final db = await database;
    final rows = await db.query(
      'downloaded_items',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return DownloadedRecord.fromMap(rows.first);
  }

  Future<void> upsertDownload(DownloadedRecord record) async {
    final db = await database;
    await db.insert(
      'downloaded_items',
      record.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteDownload(String id) async {
    final db = await database;
    await db.delete('downloaded_items', where: 'id = ?', whereArgs: [id]);
  }

  Future<void> upsertPendingProgress(PendingProgressRecord record) async {
    final db = await database;
    await db.insert(
      'pending_progress_sync',
      record.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<PendingProgressRecord>> getPendingProgress() async {
    final db = await database;
    final rows = await db.query('pending_progress_sync');
    return rows.map(PendingProgressRecord.fromMap).toList();
  }

  Future<void> deletePendingProgress(String key) async {
    final db = await database;
    await db.delete(
      'pending_progress_sync',
      where: 'key = ?',
      whereArgs: [key],
    );
  }
}
