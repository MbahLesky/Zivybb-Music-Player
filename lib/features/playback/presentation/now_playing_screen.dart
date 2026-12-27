import 'dart:io';
import 'dart:math' as math;

// Flutter's own animation `RepeatMode` (repeating_animation_builder.dart) is
// hidden here since it collides with our playback `RepeatMode` — nothing in
// this app uses the animation one.
import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:ringtone_set_plus/ringtone_set_plus.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/services/audio_player_service.dart';
import '../../../core/theme/app_gradients.dart';
import '../../../core/utils/duration_format.dart';
import '../../../data/models/app_settings.dart';
import '../../../data/models/song.dart';
import '../../../data/repositories/playlist_repository.dart';
import '../../../data/repositories/song_repository.dart';
import '../../../routes/app_routes.dart';
import '../../../shared/widgets/app_bar_icon_action.dart';
import '../../../shared/widgets/gradient_app_bar.dart';
import '../../../shared/widgets/seek_step_icon.dart';
import '../../../shared/widgets/song_artwork.dart';
import '../../../shared/widgets/gradient_button.dart';
import '../../../shared/widgets/vibe_chips.dart';
import '../../game/presentation/rhythm_game_screen.dart';
import '../../library/presentation/song_delete_actions.dart';
import '../../playlists/presentation/save_to_playlist_sheet.dart';
import '../../settings/application/settings_controller.dart';
import '../../settings/presentation/equalizer_screen.dart';
import '../../tag_editor/presentation/tag_editor_screen.dart';
import '../../vibe_tagging/presentation/vibe_tagging_screen.dart';
import '../../visualizer/presentation/fullscreen_visualizer_screen.dart';
import '../../visualizer/presentation/visualizer_seek_bar.dart';
import '../../visualizer/presentation/wave_visualizer.dart';
import '../application/playback_controller.dart';
import 'lyrics_sheet.dart';
import 'now_playing_gestures.dart';
import 'now_playing_more_sheet.dart';
import 'queue_screen.dart';
import 'sleep_timer_sheet.dart';

const _speedOptions = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0];
const _pitchPresets = <(String, double)>[
  ('-6 st', 0.71),
  ('-3 st', 0.84),
  ('Normal (1.0x)', 1.0),
  ('+3 st', 1.19),
  ('+6 st', 1.41),
];

/// Full playback experience for the current track.
///
/// Fills the whole view: artwork/visualizer flex in the middle and the
/// controls anchor at the bottom. Two layouts, toggled from the app bar and
/// remembered in settings:
///
///  - the full one shows one main transport row (seek-back / previous /
///    play / next / seek-forward, with the seek step configurable in
///    Settings ▸ Playback) and one secondary row (shuffle / repeat / like /
///    save / vibes / more), under the title, artist and vibe chips;
///  - the compact one keeps the artwork, the title, the three transport
///    buttons and the vibes/more pair, and hands shuffle, repeat, like and
///    save to playlist to the "more" sheet rather than dropping them.
///
/// Swiping across the artwork area changes track sideways and the device
/// volume vertically — see [NowPlayingGestureArea]. Everything else — share,
/// speed, edit tags, ringtone, remove, delete — lives in the "more" sheet,
/// and the queue and full-screen visualizer sit in the app bar.
class NowPlayingScreen extends ConsumerWidget {
  const NowPlayingScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (
      queuedSong,
      isPlaying,
      shuffleEnabled,
      repeatMode,
      previewModeEnabled,
      sourcePlaylistId,
    ) = ref.watch(
      playbackControllerProvider.select(
        (s) => (
          s.currentSong,
          s.isPlaying,
          s.shuffleEnabled,
          s.repeatMode,
          s.previewModeEnabled,
          s.sourcePlaylistId,
        ),
      ),
    );
    final (
      seekStep,
      compact,
      effectivePlacement,
      visualizerIsSeekBar,
      visualizerIsCircularSeekBar,
    ) = ref.watch(
      settingsStreamProvider.select((s) {
        final v = s.value ?? const AppSettings();
        return (
          v.seekStep,
          v.compactNowPlaying,
          v.effectiveVisualizerPlacement,
          v.visualizerIsSeekBar,
          v.visualizerIsCircularSeekBar,
        );
      }),
    );
    // Watched separately so the like state and edited metadata (title, artist,
    // album) reflect live changes, since `queuedSong` is a snapshot taken when
    // the queue was loaded.
    final song = queuedSong == null
        ? null
        : ref.watch(songStreamProvider(queuedSong.id)).value ?? queuedSong;
    final isLiked = song?.isLiked ?? false;
    final seekSeconds = seekStep.inSeconds;

    return Scaffold(
      appBar: GradientAppBar(
        title: const Text('Now Playing'),
        actions: [
          AppBarIconAction(
            icon: const Icon(Icons.timelapse),
            iconColor: previewModeEnabled
                ? Theme.of(context).colorScheme.primary
                : Theme.of(context).colorScheme.onSurfaceVariant,
            tooltip: previewModeEnabled
                ? 'Preview mode on (30s clips)'
                : 'Preview mode off',
            onPressed: () => ref
                .read(playbackControllerProvider.notifier)
                .togglePreviewMode(),
          ),
          AppBarIconAction(
            icon: Icon(compact ? Icons.unfold_more : Icons.unfold_less),
            tooltip: compact ? 'Full layout' : 'Compact layout',
            onPressed: () => ref
                .read(settingsControllerProvider.notifier)
                .setCompactNowPlaying(!compact),
          ),
          AppBarIconAction(
            icon: const Icon(Icons.videogame_asset_outlined),
            tooltip: 'Rhythm mode',
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(
                settings: const RouteSettings(name: AppRoutes.rhythmGame),
                builder: (_) => const RhythmGameScreen(),
              ),
            ),
          ),
          AppBarIconAction(
            icon: const Icon(Icons.queue_music),
            tooltip: 'Queue',
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(
                settings: const RouteSettings(name: AppRoutes.queue),
                builder: (_) => const QueueScreen(),
              ),
            ),
          ),
          AppBarIconAction(
            icon: const Icon(Icons.fullscreen),
            tooltip: 'Full-screen visualizer',
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(
                settings: const RouteSettings(
                  name: AppRoutes.fullScreenVisualizer,
                ),
                builder: (_) => const FullScreenVisualizerScreen(),
              ),
            ),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: DecoratedBox(
        decoration: BoxDecoration(
          gradient: AppGradients.surface(Theme.of(context).colorScheme),
        ),
        child: song == null
            ? const Center(child: Text('Nothing is playing.'))
            : SafeArea(
                // Fills the whole view — media flexes in the middle and the
                // controls pin to the bottom — falling back to scrolling
                // only when the viewport is too short to fit the controls
                // (e.g. landscape).
                child: LayoutBuilder(
                  builder: (context, viewport) => SingleChildScrollView(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        minHeight: viewport.maxHeight,
                      ),
                      child: IntrinsicHeight(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(24, 16, 24, 16),
                          child: Column(
                            children: [
                              // Artwork and titles share one swipe surface:
                              // it has to reach past the artwork itself to
                              // be comfortable, and everything below is
                              // either the seek bar or a button.
                              Expanded(
                                child: NowPlayingGestureArea(
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Flexible(
                                        child: _MediaCenterpiece(song: song),
                                      ),
                                      const SizedBox(height: 16),
                                      Text(
                                        song.title,
                                        style: Theme.of(
                                          context,
                                        ).textTheme.headlineSmall,
                                        textAlign: TextAlign.center,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                      if (!compact) ...[
                                        const SizedBox(height: 4),
                                        Text(
                                          song.displaySubtitle,
                                          style: Theme.of(
                                            context,
                                          ).textTheme.bodyMedium,
                                          textAlign: TextAlign.center,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                        VibeChips(
                                          songId: song.id,
                                          compact: false,
                                          padding: const EdgeInsets.only(
                                            top: 8,
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ),
                              const _CrossfadeIndicator(),
                              const SizedBox(height: 8),
                              _ProgressSection(
                                visualizerIsSeekBar: visualizerIsSeekBar,
                                visualizerIsCircularSeekBar:
                                    visualizerIsCircularSeekBar,
                                onSeek: (value) => ref
                                    .read(playbackControllerProvider.notifier)
                                    .seek(value),
                              ),
                              const SizedBox(height: 8),
                              // Main transport: the play button as the single
                              // large control, flanked by track skips and the
                              // configurable seek-step jumps.
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceEvenly,
                                children: [
                                  if (!compact)
                                    IconButton(
                                      iconSize: 28,
                                      icon: SeekStepIcon(
                                        seconds: seekSeconds,
                                        forward: false,
                                      ),
                                      tooltip: 'Back ${seekSeconds}s',
                                      onPressed: () => ref
                                          .read(
                                            playbackControllerProvider.notifier,
                                          )
                                          .seekBy(-seekStep),
                                    ),
                                  IconButton(
                                    iconSize: 36,
                                    icon: const Icon(Icons.skip_previous),
                                    tooltip: 'Previous',
                                    onPressed: () => ref
                                        .read(
                                          playbackControllerProvider.notifier,
                                        )
                                        .previous(),
                                  ),
                                  GradientFab(
                                    size: 72,
                                    icon: isPlaying
                                        ? Icons.pause
                                        : Icons.play_arrow,
                                    tooltip: isPlaying ? 'Pause' : 'Play',
                                    onPressed: () => ref
                                        .read(
                                          playbackControllerProvider.notifier,
                                        )
                                        .togglePlayPause(),
                                  ),
                                  IconButton(
                                    iconSize: 36,
                                    icon: const Icon(Icons.skip_next),
                                    tooltip: 'Next',
                                    onPressed: () => ref
                                        .read(
                                          playbackControllerProvider.notifier,
                                        )
                                        .next(),
                                  ),
                                  if (!compact)
                                    IconButton(
                                      iconSize: 28,
                                      icon: SeekStepIcon(
                                        seconds: seekSeconds,
                                        forward: true,
                                      ),
                                      tooltip: 'Forward ${seekSeconds}s',
                                      onPressed: () => ref
                                          .read(
                                            playbackControllerProvider.notifier,
                                          )
                                          .seekBy(seekStep),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              // Secondary row: playback modes and utilities;
                              // everything else is in the "more" sheet — and
                              // in the compact layout, so is most of this row.
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceEvenly,
                                children: [
                                  if (!compact) ...[
                                    IconButton(
                                      icon: Icon(
                                        shuffleEnabled
                                            ? Icons.shuffle_on_outlined
                                            : Icons.shuffle,
                                      ),
                                      color: shuffleEnabled
                                          ? Theme.of(
                                              context,
                                            ).colorScheme.primary
                                          : null,
                                      tooltip: shuffleEnabled
                                          ? 'Shuffle on'
                                          : 'Shuffle off',
                                      onPressed: () => ref
                                          .read(
                                            playbackControllerProvider.notifier,
                                          )
                                          .toggleShuffle(),
                                    ),
                                    IconButton(
                                      icon: Icon(
                                        repeatMode == RepeatMode.one
                                            ? Icons.repeat_one
                                            : Icons.repeat,
                                      ),
                                      color: repeatMode == RepeatMode.off
                                          ? null
                                          : Theme.of(
                                              context,
                                            ).colorScheme.primary,
                                      tooltip: switch (repeatMode) {
                                        RepeatMode.off => 'Repeat off',
                                        RepeatMode.all => 'Repeat all',
                                        RepeatMode.one => 'Repeat one',
                                      },
                                      onPressed: () => ref
                                          .read(
                                            playbackControllerProvider.notifier,
                                          )
                                          .cycleRepeatMode(),
                                    ),
                                    IconButton(
                                      icon: Icon(
                                        isLiked
                                            ? Icons.favorite
                                            : Icons.favorite_border,
                                      ),
                                      tooltip: isLiked ? 'Unlike' : 'Like',
                                      onPressed: () => ref
                                          .read(songRepositoryProvider)
                                          .setLiked(song.id, !isLiked),
                                    ),
                                    IconButton(
                                      icon: const Icon(Icons.playlist_add),
                                      tooltip: 'Save to playlist',
                                      onPressed: () => SaveToPlaylistSheet.show(
                                        context,
                                        song,
                                      ),
                                    ),
                                  ],
                                  IconButton(
                                    icon: const Icon(Icons.lyrics_outlined),
                                    tooltip: 'Lyrics',
                                    onPressed: () =>
                                        LyricsSheet.show(context, song),
                                  ),
                                  IconButton(
                                    icon: const Icon(Icons.mood),
                                    tooltip: 'Tag vibes',
                                    onPressed: () =>
                                        VibeTaggingSheet.show(context, song),
                                  ),
                                  IconButton(
                                    icon: const Icon(Icons.more_horiz),
                                    tooltip: 'More',
                                    onPressed: () => _showMoreMenu(
                                      context,
                                      ref,
                                      song,
                                      sourcePlaylistId,
                                      compact: compact,
                                    ),
                                  ),
                                ],
                              ),
                              if (effectivePlacement ==
                                  VisualizerPlacement.belowControls) ...[
                                const SizedBox(height: 16),
                                WaveVisualizer(
                                  color: ref.watch(visualizerColorProvider),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
      ),
    );
  }

  void _showSpeedPicker(BuildContext context, WidgetRef ref, double current) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => const _SpeedAndPitchSheet(),
    );
  }

  Future<void> _showMoreMenu(
    BuildContext context,
    WidgetRef ref,
    Song song,
    String? sourcePlaylistId, {
    required bool compact,
  }) async {
    final action = await NowPlayingMoreSheet.show(
      context,
      canRemoveFromPlaylist: sourcePlaylistId != null,
      showTransportExtras: compact,
      canSetRingtone: !song.isVideo && !song.filePath.startsWith('content://'),
    );
    if (!context.mounted || action == null) return;

    final playbackController = ref.read(playbackControllerProvider.notifier);
    switch (action) {
      case NowPlayingMoreAction.toggleLike:
        // Read fresh rather than reusing the screen's snapshot: the sheet was
        // open long enough for the like state to have moved under it.
        final current =
            ref.read(songStreamProvider(song.id)).value?.isLiked ??
            song.isLiked;
        await ref.read(songRepositoryProvider).setLiked(song.id, !current);
      case NowPlayingMoreAction.saveToPlaylist:
        await SaveToPlaylistSheet.show(context, song);
      case NowPlayingMoreAction.toggleShuffle:
        await playbackController.toggleShuffle();
      case NowPlayingMoreAction.cycleRepeat:
        await playbackController.cycleRepeatMode();
      case NowPlayingMoreAction.sleepTimer:
        await SleepTimerSheet.show(context);
      case NowPlayingMoreAction.share:
        await SharePlus.instance.share(
          ShareParams(
            text: 'Listening to "${song.title}" by ${song.displayArtist}',
          ),
        );
      case NowPlayingMoreAction.playbackSpeed:
        _showSpeedPicker(
          context,
          ref,
          ref.read(playbackControllerProvider).speed,
        );
      case NowPlayingMoreAction.editTags:
        await Navigator.of(
          context,
        ).push(MaterialPageRoute(builder: (_) => TagEditorScreen(song: song)));
      case NowPlayingMoreAction.equalizer:
        await Navigator.of(
          context,
        ).push(MaterialPageRoute(builder: (_) => const EqualizerScreen()));
      case NowPlayingMoreAction.setRingtone:
        await _setAsRingtone(context, song);
      case NowPlayingMoreAction.removeFromPlaylist:
        if (sourcePlaylistId != null) {
          await ref
              .read(playlistRepositoryProvider)
              .removeSong(sourcePlaylistId, song.id);
        }
      case NowPlayingMoreAction.removeFromLibrary:
        if (await confirmAndRemoveFromLibrary(context, ref, song)) {
          if (ref.read(playbackControllerProvider).currentSong == null &&
              context.mounted) {
            Navigator.of(context).maybePop();
          }
        }
      case NowPlayingMoreAction.deleteFromDevice:
        if (await confirmAndDeleteFromDevice(context, ref, song)) {
          if (ref.read(playbackControllerProvider).currentSong == null &&
              context.mounted) {
            Navigator.of(context).maybePop();
          }
        }
    }
  }

  Future<void> _setAsRingtone(BuildContext context, Song song) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final granted = await RingtoneSet.isWriteSettingsGranted;
      if (!granted) {
        if (!context.mounted) return;
        final openSettings = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Permission needed'),
            content: const Text(
              'Setting a ringtone needs the "Modify system settings" '
              'permission. Open Settings and enable it for Zivybb, then '
              'try again.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('Cancel'),
              ),
              TextButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('Open settings'),
              ),
            ],
          ),
        );
        if (openSettings == true) await openAppSettings();
        return;
      }

      final success = await RingtoneSet.setRingtoneFromFile(
        File(song.filePath),
      );
      messenger.showSnackBar(
        SnackBar(
          content: Text(success ? 'Set as ringtone' : 'Could not set ringtone'),
        ),
      );
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(content: Text('Could not set ringtone: $e')),
      );
    }
  }
}

/// Artwork and/or visualizer, centered in whatever vertical space the
/// transport controls leave over.
///
/// Which of the two appears is [VisualizerPlacement]'s call: the visualizer
/// can take the artwork's slot outright, sit in a slim band beneath it, or
/// stay out of this area entirely.
class _MediaCenterpiece extends ConsumerWidget {
  const _MediaCenterpiece({required this.song});

  final Song song;

  /// Height of the band drawn under the artwork. Deliberately short — the
  /// artwork above it is the main event in that placement.
  static const _underArtworkHeight = 64.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (
      placement,
      showAlbumArt,
      isCircularSeekBar,
      visualizerAsArtworkFallback,
    ) = ref.watch(
      settingsStreamProvider.select((s) {
        final v = s.value ?? const AppSettings();
        return (
          v.effectiveVisualizerPlacement,
          v.showAlbumArtInNowPlaying,
          v.visualizerIsCircularSeekBar,
          v.visualizerAsArtworkFallback,
        );
      }),
    );
    // Sized from the screen rather than a LayoutBuilder because this sits
    // inside an IntrinsicHeight, which LayoutBuilder doesn't support; the
    // FittedBox below absorbs any squeeze from short viewports.
    final screen = MediaQuery.sizeOf(context);
    final artSize = math.min(screen.width - 72, screen.height * 0.30);
    final showsArtworkSlot = showAlbumArt || !placement.showsArtwork;

    // A circular style standing in for the seek bar takes the artwork slot
    // outright: the ring is the progress bar and the artwork sits inside it.
    if (isCircularSeekBar) {
      final (position, duration) = ref.watch(
        playbackControllerProvider.select((s) => (s.position, s.duration)),
      );
      return Center(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: VisualizerRingSeekBar(
            song: song,
            size: artSize,
            position: position,
            duration: duration,
            showArtwork: showAlbumArt,
            onSeek: (value) =>
                ref.read(playbackControllerProvider.notifier).seek(value),
          ),
        ),
      );
    }

    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (showsArtworkSlot)
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: placement.showsArtwork
                  ? SongArtwork(
                      song: song,
                      size: artSize,
                      borderRadius: 20,
                      iconSize: 64,
                      // Only handed a visualizer when the user asked for the
                      // fallback; otherwise the icon placeholder stands.
                      fallback: visualizerAsArtworkFallback
                          ? _ArtworkSlotVisualizer(size: artSize)
                          : null,
                    )
                  : _ArtworkSlotVisualizer(size: artSize),
            ),
          ),
        if (placement == VisualizerPlacement.underArtwork) ...[
          if (showsArtworkSlot) const SizedBox(height: 12),
          WaveVisualizer(
            color: ref.watch(visualizerColorProvider),
            height: _underArtworkHeight,
          ),
        ],
      ],
    );
  }
}

/// The visualizer filling a square artwork slot, matching the artwork's
/// rounded corners and tinted plate so the swap reads as a substitution
/// rather than a hole in the layout.
class _ArtworkSlotVisualizer extends ConsumerWidget {
  const _ArtworkSlotVisualizer({required this.size});

  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(20),
      ),
      clipBehavior: Clip.antiAlias,
      child: Center(
        child: WaveVisualizer(
          color: ref.watch(visualizerColorProvider),
          // The square slot suits the radial styles as they are, and gives
          // the bar styles a taller-than-usual band to fill.
          height: size,
        ),
      ),
    );
  }
}

/// Isolates `position` and `duration` rebuilds to the seek bar and time labels
/// so the rest of [NowPlayingScreen] doesn't rebuild on every position tick.
class _ProgressSection extends ConsumerStatefulWidget {
  const _ProgressSection({
    required this.visualizerIsSeekBar,
    required this.visualizerIsCircularSeekBar,
    required this.onSeek,
  });

  final bool visualizerIsSeekBar;
  final bool visualizerIsCircularSeekBar;
  final ValueChanged<Duration> onSeek;

  @override
  ConsumerState<_ProgressSection> createState() => _ProgressSectionState();
}

class _ProgressSectionState extends ConsumerState<_ProgressSection> {
  double? _dragMs;

  @override
  Widget build(BuildContext context) {
    final (position, duration) = ref.watch(
      playbackControllerProvider.select((s) => (s.position, s.duration)),
    );
    final currentMs = _dragMs ?? position.inMilliseconds.toDouble();
    final displayPosition = Duration(
      milliseconds: currentMs.round().clamp(0, duration.inMilliseconds),
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _ProgressBar(
          position: position,
          duration: duration,
          dragMs: _dragMs,
          visualizerIsSeekBar: widget.visualizerIsSeekBar,
          visualizerIsCircularSeekBar: widget.visualizerIsCircularSeekBar,
          onDragChanged: (value) => setState(() => _dragMs = value),
          onSeek: (target) {
            setState(() => _dragMs = null);
            widget.onSeek(target);
          },
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                formatTrackDuration(displayPosition),
                style: Theme.of(context).textTheme.bodySmall,
              ),
              Text(
                formatTrackDuration(duration),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Whatever is showing progress and scrubbing right now.
///
/// Usually a plain slider. Under [VisualizerPlacement.seekBar] the visualizer
/// takes the job over instead of merely sitting behind it: a horizontal style
/// becomes the track itself, and a circular one has already become the ring
/// around the artwork further up the screen, so there is nothing left to draw
/// here.
class _ProgressBar extends ConsumerWidget {
  const _ProgressBar({
    required this.position,
    required this.duration,
    required this.dragMs,
    required this.visualizerIsSeekBar,
    required this.visualizerIsCircularSeekBar,
    required this.onDragChanged,
    required this.onSeek,
  });

  final Duration position;
  final Duration duration;
  final double? dragMs;
  final bool visualizerIsSeekBar;
  final bool visualizerIsCircularSeekBar;
  final ValueChanged<double?> onDragChanged;
  final ValueChanged<Duration> onSeek;

  static const _height = 56.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (visualizerIsCircularSeekBar) return const SizedBox.shrink();

    if (visualizerIsSeekBar) {
      return VisualizerTrackSeekBar(
        position: position,
        duration: duration,
        onDragPositionChanged: (dragPos) =>
            onDragChanged(dragPos?.inMilliseconds.toDouble()),
        onSeek: onSeek,
        height: _height,
      );
    }

    final maxMs = duration.inMilliseconds > 0
        ? duration.inMilliseconds.toDouble()
        : 1.0;
    final valueMs = (dragMs ?? position.inMilliseconds.toDouble()).clamp(
      0.0,
      maxMs,
    );

    return Slider(
      min: 0,
      max: maxMs,
      value: valueMs,
      onChanged: onDragChanged,
      onChangeEnd: (value) => onSeek(Duration(milliseconds: value.round())),
    );
  }
}

class _CrossfadeIndicator extends ConsumerWidget {
  const _CrossfadeIndicator();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final crossfade = ref.watch(
      settingsStreamProvider.select((s) {
        final v = s.value;
        if (v == null || !v.crossfadeEnabled) return null;
        return v.crossfadeDuration;
      }),
    );
    if (crossfade == null) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.compare_arrows,
            size: 16,
            color: Theme.of(context).colorScheme.primary,
          ),
          const SizedBox(width: 4),
          Text(
            'Crossfade ${crossfade.inSeconds}s',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

class _SpeedAndPitchSheet extends ConsumerStatefulWidget {
  const _SpeedAndPitchSheet();

  @override
  ConsumerState<_SpeedAndPitchSheet> createState() =>
      _SpeedAndPitchSheetState();
}

class _SpeedAndPitchSheetState extends ConsumerState<_SpeedAndPitchSheet> {
  double? _dragSpeed;
  double? _dragPitch;

  @override
  Widget build(BuildContext context) {
    final (savedSpeed, savedPitch) = ref.watch(
      playbackControllerProvider.select((s) => (s.speed, s.pitch)),
    );
    final speed = _dragSpeed ?? savedSpeed;
    final pitch = _dragPitch ?? savedPitch;
    final controller = ref.read(playbackControllerProvider.notifier);
    final theme = Theme.of(context);

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Speed & Pitch',
                    style: theme.textTheme.titleLarge,
                  ),
                ),
                if (speed != 1.0 || pitch != 1.0)
                  TextButton(
                    onPressed: () {
                      setState(() {
                        _dragSpeed = null;
                        _dragPitch = null;
                      });
                      controller.setSpeed(1.0);
                      controller.setPitch(1.0);
                    },
                    child: const Text('Reset'),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('Playback speed', style: theme.textTheme.titleSmall),
                Text(
                  '${speed.toStringAsFixed(2)}x',
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: theme.colorScheme.primary,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final option in _speedOptions)
                  ChoiceChip(
                    label: Text('${option}x'),
                    selected: (speed - option).abs() < 0.01,
                    onSelected: (_) {
                      setState(() => _dragSpeed = null);
                      controller.setSpeed(option);
                    },
                  ),
              ],
            ),
            Slider(
              min: 0.5,
              max: 2.0,
              divisions: 30,
              value: speed.clamp(0.5, 2.0),
              label: '${speed.toStringAsFixed(2)}x',
              onChanged: (value) {
                setState(() => _dragSpeed = value);
                // Preview live without hammering SQLite on every tick.
                controller.setSpeed(value, persist: false);
              },
              onChangeEnd: (value) {
                setState(() => _dragSpeed = null);
                controller.setSpeed(value);
              },
            ),
            const Divider(height: 24),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('Pitch', style: theme.textTheme.titleSmall),
                Text(
                  '${pitch.toStringAsFixed(2)}x',
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: theme.colorScheme.primary,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final (label, value) in _pitchPresets)
                  ChoiceChip(
                    label: Text(label),
                    selected: (pitch - value).abs() < 0.02,
                    onSelected: (_) {
                      setState(() => _dragPitch = null);
                      controller.setPitch(value);
                    },
                  ),
              ],
            ),
            Slider(
              min: 0.5,
              max: 2.0,
              divisions: 30,
              value: pitch.clamp(0.5, 2.0),
              label: '${pitch.toStringAsFixed(2)}x',
              onChanged: (value) {
                setState(() => _dragPitch = value);
                controller.setPitch(value);
              },
              onChangeEnd: (value) {
                setState(() => _dragPitch = null);
                controller.setPitch(value);
              },
            ),
          ],
        ),
      ),
    );
  }
}
