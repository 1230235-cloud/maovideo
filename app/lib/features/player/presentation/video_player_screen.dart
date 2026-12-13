import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../../core/theme/app_theme.dart';
import '../../catalog/data/catalog_repository.dart';
import '../../catalog/domain/media_models.dart';

class PlaybackTarget {
  const PlaybackTarget({
    required this.mediaItemId,
    required this.title,
    this.subtitle,
    this.episodeId,
    this.initialPositionSeconds = 0,
    this.localFilePath,
    this.nextEpisode,
  });

  final String mediaItemId;
  final String title;
  final String? subtitle;
  final String? episodeId;
  final int initialPositionSeconds;
  final String? localFilePath;
  final PlaybackTarget? nextEpisode;
}

class VideoPlayerScreen extends ConsumerStatefulWidget {
  const VideoPlayerScreen({super.key, required this.target});

  final PlaybackTarget target;

  @override
  ConsumerState<VideoPlayerScreen> createState() => _VideoPlayerScreenState();
}

class _VideoPlayerScreenState extends ConsumerState<VideoPlayerScreen> {
  late final Player _player;
  late final VideoController _controller;

  late PlaybackTarget _currentTarget;
  StreamSession? _activeSession;
  bool _loading = true;
  String? _error;
  bool _showNextEpisodeBanner = false;
  bool _hasAppliedInitialSeek = false;
  double _lastVolume = 100;

  Timer? _progressTimer;
  Timer? _tokenRefreshTimer;
  StreamSubscription<bool>? _completedSub;
  StreamSubscription<Duration>? _positionSub;
  StreamSubscription<Duration>? _durationSub;

  @override
  void initState() {
    super.initState();
    _currentTarget = widget.target;
    _player = Player(
      configuration: const PlayerConfiguration(
        bufferSize: 64 * 1024 * 1024,
      ),
    );
    _controller = VideoController(_player);

    if (Platform.isAndroid) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    }

    _attachListeners();
    _openTarget(_currentTarget);
  }

  void _attachListeners() {
    _durationSub = _player.stream.duration.listen((duration) {
      if (!_hasAppliedInitialSeek &&
          duration.inSeconds > 0 &&
          _currentTarget.initialPositionSeconds > 5) {
        _hasAppliedInitialSeek = true;
        final safeSeek = _currentTarget.initialPositionSeconds
            .clamp(0, (duration.inSeconds - 10).clamp(0, duration.inSeconds));
        _player.seek(Duration(seconds: safeSeek));
      }
    });

    _positionSub = _player.stream.position.listen((position) {
      final duration = _player.state.duration;
      if (_currentTarget.nextEpisode != null &&
          duration.inSeconds > 60 &&
          (duration.inSeconds - position.inSeconds) <= 25) {
        if (!_showNextEpisodeBanner && mounted) {
          setState(() => _showNextEpisodeBanner = true);
        }
      }
    });

    _completedSub = _player.stream.completed.listen((completed) {
      if (!completed) return;
      _persistProgress();
      if (_currentTarget.nextEpisode != null && mounted) {
        _playNextEpisode();
      }
    });

    _progressTimer = Timer.periodic(
      const Duration(seconds: 15),
      (_) => _persistProgress(),
    );
  }

  Future<void> _openTarget(PlaybackTarget target) async {
    _tokenRefreshTimer?.cancel();
    setState(() {
      _currentTarget = target;
      _loading = true;
      _error = null;
      _showNextEpisodeBanner = false;
      _hasAppliedInitialSeek = false;
    });

    try {
      if (target.localFilePath != null &&
          await File(target.localFilePath!).exists()) {
        await _player.open(Media(target.localFilePath!), play: true);
        if (mounted) setState(() => _loading = false);
        return;
      }

      final repo = ref.read(catalogRepositoryProvider);
      if (repo == null) {
        throw Exception('Supabase no está configurado.');
      }

      final session = await repo.createStreamSession(
        mediaItemId: target.episodeId == null ? target.mediaItemId : null,
        episodeId: target.episodeId,
      );
      _activeSession = session;

      await _player.open(
        Media(
          session.streamUrl,
          httpHeaders: {'Authorization': 'Bearer ${session.accessToken}'},
        ),
        play: true,
      );

      // Renew Google Drive OAuth2 token proactively at 50 minutes to avoid 401
      _tokenRefreshTimer = Timer.periodic(
        const Duration(minutes: 50),
        (_) => _refreshDriveToken(),
      );

      if (mounted) setState(() => _loading = false);
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'No se pudo iniciar la reproducción: $e';
        });
      }
    }
  }

  Future<void> _refreshDriveToken() async {
    if (_currentTarget.localFilePath != null) return;
    final repo = ref.read(catalogRepositoryProvider);
    if (repo == null) return;

    try {
      final currentPos = _player.state.position;
      final session = await repo.createStreamSession(
        mediaItemId:
            _currentTarget.episodeId == null ? _currentTarget.mediaItemId : null,
        episodeId: _currentTarget.episodeId,
      );
      _activeSession = session;

      await _player.open(
        Media(
          session.streamUrl,
          httpHeaders: {'Authorization': 'Bearer ${session.accessToken}'},
          start: currentPos,
        ),
        play: _player.state.playing,
      );
    } catch (_) {
      // Keep current buffer playing if refresh temporarily fails
    }
  }

  Future<void> _persistProgress() async {
    final repo = ref.read(catalogRepositoryProvider);
    if (repo == null) return;
    final position = _player.state.position.inSeconds;
    final duration = _player.state.duration.inSeconds;
    if (position <= 0 || duration <= 0) return;

    await repo.saveWatchProgress(
      mediaItemId: _currentTarget.mediaItemId,
      episodeId: _currentTarget.episodeId,
      positionSeconds: position,
      durationSeconds: duration,
    );
  }

  void _playNextEpisode() {
    final next = _currentTarget.nextEpisode;
    if (next == null) return;
    _persistProgress();
    _openTarget(next);
  }

  Future<void> _showTrackSelector() async {
    final audioTracks = _player.state.tracks.audio
        .where((t) => t.id != 'auto' && t.id != 'no')
        .toList();
    final subtitleTracks = _player.state.tracks.subtitle
        .where((t) => t.id != 'auto' && t.id != 'no')
        .toList();
    final externalSubs = _activeSession?.externalSubtitles ?? const [];

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppTheme.surface,
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'Audio y Subtítulos',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'Pistas de audio',
                    style: TextStyle(
                      color: AppTheme.textSecondary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (audioTracks.isEmpty)
                    const Text(
                      'Pista de audio predeterminada',
                      style: TextStyle(color: AppTheme.textSecondary),
                    ),
                  for (final track in audioTracks)
                    ListTile(
                      dense: true,
                      title: Text(
                        track.title ??
                            track.language ??
                            'Audio ${track.id}',
                      ),
                      trailing: _player.state.track.audio.id == track.id
                          ? const Icon(Icons.check, color: AppTheme.accent)
                          : null,
                      onTap: () {
                        _player.setAudioTrack(track);
                        Navigator.of(ctx).pop();
                      },
                    ),
                  const Divider(height: 24),
                  const Text(
                    'Subtítulos',
                    style: TextStyle(
                      color: AppTheme.textSecondary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 8),
                  ListTile(
                    dense: true,
                    title: const Text('Desactivados'),
                    trailing: _player.state.track.subtitle.id == 'no'
                        ? const Icon(Icons.check, color: AppTheme.accent)
                        : null,
                    onTap: () {
                      _player.setSubtitleTrack(SubtitleTrack.no());
                      Navigator.of(ctx).pop();
                    },
                  ),
                  for (final sub in subtitleTracks)
                    ListTile(
                      dense: true,
                      title: Text(
                        sub.title ?? sub.language ?? 'Subtítulos ${sub.id}',
                      ),
                      trailing: _player.state.track.subtitle.id == sub.id
                          ? const Icon(Icons.check, color: AppTheme.accent)
                          : null,
                      onTap: () {
                        _player.setSubtitleTrack(sub);
                        Navigator.of(ctx).pop();
                      },
                    ),
                  for (final extSub in externalSubs)
                    ListTile(
                      dense: true,
                      title: Text('${extSub.label} (externo)'),
                      onTap: () {
                        _player.setSubtitleTrack(
                          SubtitleTrack.uri(
                            extSub.downloadUrl,
                            title: extSub.label,
                            language: extSub.languageCode,
                          ),
                        );
                        Navigator.of(ctx).pop();
                      },
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  KeyEventResult _handleKeyEvent(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;

    if (event.logicalKey == LogicalKeyboardKey.space) {
      _player.playOrPause();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
      _player.seek(_player.state.position + const Duration(seconds: 10));
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
      final target = _player.state.position - const Duration(seconds: 10);
      _player.seek(target.isNegative ? Duration.zero : target);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.keyM) {
      if (_player.state.volume > 0) {
        _lastVolume = _player.state.volume;
        _player.setVolume(0);
      } else {
        _player.setVolume(_lastVolume > 0 ? _lastVolume : 100);
      }
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      Navigator.of(context).maybePop();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  void dispose() {
    _progressTimer?.cancel();
    _tokenRefreshTimer?.cancel();
    _completedSub?.cancel();
    _positionSub?.cancel();
    _durationSub?.cancel();
    _persistProgress();
    _player.dispose();

    if (Platform.isAndroid) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    }

    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      autofocus: true,
      onKeyEvent: _handleKeyEvent,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          children: [
            if (_error != null)
              Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.error_outline,
                        color: AppTheme.accent,
                        size: 48,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        _error!,
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 16),
                      FilledButton(
                        onPressed: () => _openTarget(_currentTarget),
                        child: const Text('Reintentar'),
                      ),
                    ],
                  ),
                ),
              )
            else
              Center(
                child: Video(
                  controller: _controller,
                ),
              ),
            if (_loading)
              const Center(
                child: CircularProgressIndicator(color: AppTheme.accent),
              ),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: SafeArea(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Colors.black87, Colors.transparent],
                    ),
                  ),
                  child: Row(
                    children: [
                      IconButton(
                        icon: const Icon(Icons.arrow_back, color: Colors.white),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              _currentTarget.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            if (_currentTarget.subtitle != null &&
                                _currentTarget.subtitle!.isNotEmpty)
                              Text(
                                _currentTarget.subtitle!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white70,
                                  fontSize: 12,
                                ),
                              ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Audio y Subtítulos',
                        icon: const Icon(
                          Icons.subtitles_outlined,
                          color: Colors.white,
                        ),
                        onPressed: _showTrackSelector,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (_showNextEpisodeBanner && _currentTarget.nextEpisode != null)
              Positioned(
                right: 24,
                bottom: 76,
                child: FilledButton.icon(
                  onPressed: _playNextEpisode,
                  icon: const Icon(Icons.skip_next),
                  label: Text(
                    'Siguiente: ${_currentTarget.nextEpisode!.subtitle ?? _currentTarget.nextEpisode!.title}',
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
