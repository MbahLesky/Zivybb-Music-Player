import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/models/app_settings.dart';
import '../../data/models/song.dart';
import '../../data/repositories/song_repository.dart';
import '../../features/playback/application/playback_controller.dart'
    as playback;
import '../../features/settings/application/settings_controller.dart';
import 'audio_player_service.dart';
import 'home_widget_service.dart';

/// Custom action name for the notification's like button, round-tripped
/// through `audio_service` back into [ZivybbAudioHandler.customAction].
const toggleLikeAction = 'zivybb.toggleLike';

/// Bridges [playback.PlaybackController] to `audio_service` so playback
/// keeps running in the background/lock screen with a system media
/// notification (SRS: background playback + notification controls).
///
/// This is a bridge, not a second source of truth: it mirrors the
/// controller's state out to the system (via [mediaItem]/[queue]/
/// [playbackState]) and routes system-initiated commands (notification
/// taps, lock-screen buttons, headset buttons) straight back into the same
/// controller the in-app UI drives, so the two surfaces never disagree.
class ZivybbAudioHandler extends BaseAudioHandler
    with QueueHandler, SeekHandler {
  ZivybbAudioHandler(this._ref) {
    _ref.listen<playback.PlaybackState>(
      playback.playbackControllerProvider,
      _sync,
      fireImmediately: true,
    );
    _ref.onDispose(() => _likedSubscription?.cancel());
  }

  final Ref _ref;

  /// Whether the current song is liked, plus its latest database snapshot.
  /// Tracked separately from [playback.PlaybackState] because its `queue`
  /// holds [Song] snapshots taken when the queue was loaded — liking a song
  /// or editing its tags from anywhere in the app updates the database, not
  /// those snapshots.
  bool _isLiked = false;
  String? _likedSongId;
  Song? _liveSong;
  StreamSubscription<Song?>? _likedSubscription;

  void _sync(playback.PlaybackState? previous, playback.PlaybackState next) {
    if (previous?.queue != next.queue) {
      queue.add([for (final song in next.queue) _toMediaItem(song)]);
    }

    final song = next.currentSong;
    if (song == null) {
      if (previous?.currentSong != null) {
        mediaItem.add(null);
      }
    } else if (previous?.currentSong != song ||
        previous?.duration != next.duration) {
      if (_liveSong?.id != song.id) {
        _liveSong = song;
      }
      mediaItem.add(
        _toMediaItem(_liveSong ?? song, resolvedDuration: next.duration),
      );
    }
    _watchLikedState(song);

    // Position ticks (many times a second during playback) don't need a
    // fresh broadcast — the system extrapolates position from the last
    // reported `updatePosition` + playing/speed, per audio_service's own
    // guidance. Only push when something the notification actually
    // displays has changed (including playback speed, repeat/shuffle mode, or
    // discontinuous position jumps from in-app seeks).
    //
    // The current song is part of that test, not just the index: restoring a
    // saved session loads a track at index 0 while paused, so neither
    // `isPlaying` nor `currentIndex` moves, and without this the handler
    // stayed at `AudioProcessingState.idle` — which audio_service reads as
    // "nothing to show" — until the user pressed play.
    final sameSong =
        previous != null &&
        previous.currentIndex == next.currentIndex &&
        previous.currentSong?.id == next.currentSong?.id;
    final positionJumped =
        sameSong &&
        (next.position - previous.position).abs() > const Duration(seconds: 1);

    final shouldBroadcast =
        previous == null ||
        previous.isPlaying != next.isPlaying ||
        previous.speed != next.speed ||
        previous.repeatMode != next.repeatMode ||
        previous.shuffleEnabled != next.shuffleEnabled ||
        previous.currentIndex != next.currentIndex ||
        previous.currentSong != next.currentSong ||
        positionJumped;
    if (!shouldBroadcast) return;

    _broadcast(next);
  }

  /// Re-points the live song subscription at [song], so the heart and
  /// metadata in the notification track likes and tag edits made anywhere in
  /// the app (or from the notification itself).
  void _watchLikedState(Song? song) {
    final songId = song?.id;
    if (songId == _likedSongId) return;
    _likedSongId = songId;
    _likedSubscription?.cancel();
    _likedSubscription = null;

    if (song == null) {
      _isLiked = false;
      _liveSong = null;
      return;
    }
    // Seed immediately from the queue snapshot so the notification heart does
    // not flash the previous track's liked state while the DB stream attaches.
    _isLiked = song.isLiked;
    _likedSubscription = _ref
        .read(songRepositoryProvider)
        .watchSong(song.id)
        .listen((live) {
          if (live != null) {
            final metadataChanged =
                _liveSong == null ||
                live.title != _liveSong!.title ||
                live.artist != _liveSong!.artist ||
                live.album != _liveSong!.album ||
                live.duration != _liveSong!.duration;
            _liveSong = live;
            if (metadataChanged) {
              final currentState = _ref.read(
                playback.playbackControllerProvider,
              );
              mediaItem.add(
                _toMediaItem(live, resolvedDuration: currentState.duration),
              );
              unawaited(
                HomeWidgetService.update(
                  title: live.title,
                  artist: live.displayArtist,
                  isPlaying: currentState.isPlaying,
                ),
              );
            }
          }

          final isLiked = live?.isLiked ?? false;
          if (isLiked == _isLiked) return;
          _isLiked = isLiked;
          _broadcast(_ref.read(playback.playbackControllerProvider));
        });
  }

  void _broadcast(playback.PlaybackState state) {
    playbackState.add(
      playbackState.value.copyWith(
        controls: [
          MediaControl.custom(
            androidIcon: _isLiked
                ? 'drawable/ic_notification_favorite'
                : 'drawable/ic_notification_favorite_border',
            label: _isLiked ? 'Unlike' : 'Like',
            name: toggleLikeAction,
          ),
          MediaControl.skipToPrevious,
          state.isPlaying ? MediaControl.pause : MediaControl.play,
          MediaControl.skipToNext,
        ],
        systemActions: const {
          MediaAction.seek,
          MediaAction.fastForward,
          MediaAction.rewind,
          MediaAction.skipToQueueItem,
          MediaAction.setRepeatMode,
          MediaAction.setShuffleMode,
        },
        // The collapsed notification only fits three actions, so it keeps
        // the transport controls; the heart shows once expanded and on the
        // lock screen, where all four are visible.
        androidCompactActionIndices: const [1, 2, 3],
        processingState: state.currentSong == null
            ? AudioProcessingState.idle
            : AudioProcessingState.ready,
        playing: state.isPlaying,
        updatePosition: state.position,
        speed: state.speed,
        queueIndex: state.currentIndex,
        repeatMode: switch (state.repeatMode) {
          RepeatMode.off => AudioServiceRepeatMode.none,
          RepeatMode.one => AudioServiceRepeatMode.one,
          RepeatMode.all => AudioServiceRepeatMode.all,
        },
        shuffleMode: state.shuffleEnabled
            ? AudioServiceShuffleMode.all
            : AudioServiceShuffleMode.none,
      ),
    );
    final activeSong = _liveSong ?? state.currentSong;
    unawaited(
      HomeWidgetService.update(
        title: activeSong?.title,
        artist: activeSong?.displayArtist,
        isPlaying: state.isPlaying,
      ),
    );
  }

  MediaItem _toMediaItem(Song song, {Duration? resolvedDuration}) {
    final duration =
        (resolvedDuration != null && resolvedDuration > Duration.zero)
        ? resolvedDuration
        : song.duration;
    return MediaItem(
      id: song.id,
      title: song.title,
      artist: song.displayArtist,
      album: song.displayAlbum,
      duration: duration,
    );
  }

  playback.PlaybackController get _controller =>
      _ref.read(playback.playbackControllerProvider.notifier);

  @override
  Future<void> play() => _controller.play();

  @override
  Future<void> pause() => _controller.pause();

  @override
  Future<void> skipToNext() => _controller.next();

  @override
  Future<void> skipToPrevious() => _controller.previous();

  @override
  Future<void> skipToQueueItem(int index) => _controller.playAt(index);

  @override
  Future<void> fastForward() {
    final step =
        (_ref.read(settingsStreamProvider).value ?? const AppSettings())
            .seekStep;
    return _controller.seekBy(step);
  }

  @override
  Future<void> rewind() {
    final step =
        (_ref.read(settingsStreamProvider).value ?? const AppSettings())
            .seekStep;
    return _controller.seekBy(-step);
  }

  @override
  Future<void> setRepeatMode(AudioServiceRepeatMode repeatMode) {
    final mapped = switch (repeatMode) {
      AudioServiceRepeatMode.none => RepeatMode.off,
      AudioServiceRepeatMode.one => RepeatMode.one,
      AudioServiceRepeatMode.all ||
      AudioServiceRepeatMode.group => RepeatMode.all,
    };
    return _controller.setRepeatMode(mapped);
  }

  @override
  Future<void> setShuffleMode(AudioServiceShuffleMode shuffleMode) {
    return _controller.setShuffleModeEnabled(
      shuffleMode != AudioServiceShuffleMode.none,
    );
  }

  @override
  Future<void> seek(Duration position) async {
    await _controller.seek(position);
    _broadcast(
      _ref
          .read(playback.playbackControllerProvider)
          .copyWith(position: position),
    );
  }

  @override
  Future<void> setSpeed(double speed) => _controller.setSpeed(speed);

  @override
  Future<void> customAction(String name, [Map<String, dynamic>? extras]) async {
    if (name != toggleLikeAction) {
      return super.customAction(name, extras);
    }
    final songId = _likedSongId;
    if (songId == null) return;
    // No local state update: the write lands in the database, and the
    // watchSong subscription above pushes the new heart back out.
    await _ref.read(songRepositoryProvider).setLiked(songId, !_isLiked);
  }

  @override
  Future<void> stop() async {
    await _controller.pause();
    await super.stop();
  }
}

final audioHandlerProvider = Provider<ZivybbAudioHandler>(
  (ref) => ZivybbAudioHandler(ref),
);
