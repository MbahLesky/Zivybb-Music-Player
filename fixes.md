# Completed Fixes

## 1. Performance Bottlenecks & UI Lag

- [x] **1.1 Full-Screen Rebuilds on Every Playback Position Tick (~5–10+ Hz)**
  - Scoped `playbackControllerProvider` watches using `.select(...)` in `NowPlayingScreen`, `_MediaCenterpiece`, `_TransportSection`, `_ProgressSlider`, `MiniPlayer`, `WaveVisualizer`, `visualizer_source_controller.dart`, `QueueScreen`, `FullScreenVisualizerScreen`, and `NowPlayingMoreSheet` so widgets only rebuild when their specific dependencies change.
- [x] **1.2 Artwork Flicker & Platform Channel Spam**
  - Enabled `keepOldArtwork: true` on `QueryArtworkWidget` in `SongArtwork` to prevent placeholder flashes and redundant platform channel artwork reloads during widget rebuilds.
- [x] **1.3 Unmemoized Library Filtering/Sorting & Track-Change DB Churn**
  - Added memoized `filteredLibraryProvider` and `filteredLikedSongsProvider` in `library_view_controller.dart` and updated `LibraryScreen`, `_AllSongsTab`, `_LikedSongsTab`, and `_SongList` to consume them instead of running `applyLibraryView` twice per build.
  - Added `Song.hasSameDisplayFields` deduplication to `filteredLibraryProvider` and `filteredLikedSongsProvider` so `recordPlayed` database updates on track changes do not force full song list rebuilds when the visible order and row fields are unchanged.
- [x] **1.4 Sequential File I/O & Unbatched SQLite Updates on Startup**
  - Parallelized `File.exists()` checks in bounded chunks of 32 in `SongRepository.detectMissingFiles()` and batched all `isMissing` updates into a single SQLite batch operation.
- [x] **1.5 All-Song Rebuild When Tagging a Single Song**
  - Scoped `vibesForSongProvider` to watch `songVibeIdsStreamProvider.select((v) => v.value?[songId])` and preserved unchanged per-song `List<String>` instances in `VibeTagRepository.watchSongVibeIds()` so tagging one song only invalidates that song's `VibeChips`.
- [x] **1.6 Equalizer Slider Writes to SQLite on Every Drag Frame**
  - Updated `EqualizerScreen` so `_onBandChanged` only updates local `_dragGains` state during slider drags and persists `updateBandGains` to SQLite once in `_onBandSettled` (`onChangeEnd`).
- [x] **1.7 Heavy Stacked BackdropFilter Blurs**
  - Made `BackdropFilter` opt-in (`enableBlur = false` by default) in `GlassCard` so stacked cards over flat surface gradients no longer trigger multiple offscreen GPU Gaussian blur passes alongside the 60fps `WaveVisualizer`, and scoped `settingsStreamProvider` watches in `VisualizerSettingsScreen`.

## 2. Functional & Logic Bugs

- [x] **2.1 Real-Audio Visualizer Never Attaches in Gapless Mode (Dropped Audio Session ID)**
  - Cached `_lastSessionId` in `AudioPlayerService` and replayed it to new subscribers via `Stream<int?>.multi` on `androidAudioSessionIdStream` (as well as emitting the active player's current `androidAudioSessionId` on engine bind) so late-subscribing UI providers receive the gapless player's audio session ID.
- [x] **2.2 Playlist Detail Screen & Add Songs Sheet Don't Update When Songs Change**
  - Replaced the `playlists`-only `watchSingleOrNull().asyncMap(...)` in `PlaylistRepository.watchPlaylistWithSongs` with a single reactive joined `watch()` across `playlists`, `playlist_songs`, and `songs` so adding, removing, reordering, or editing tracks updates the UI immediately.
- [x] **2.3 Startup Race Condition Deletes Imported Videos & Custom Folder Songs**
  - Updated `LibraryController.refresh` to await `settingsRepositoryProvider.currentSettings()` when `settingsStreamProvider.value` has not yet emitted on the first startup frame, preventing `refreshFromDevice` from falling back to `includeVideos: false` and default `LibrarySourceFilter()` on launch.
- [x] **2.4 Double-Skip on Playback Error in Crossfade Mode**
  - Consolidated error-skipping (bounded by `shouldKeepSkippingAfterError`) inside `AudioPlayerService` and removed the duplicate `_player.seekToNext()` call from `PlaybackController._onPlaybackError` so crossfade playback errors only advance one track and standby preload errors do not skip the active track.
- [x] **2.5 Edited Metadata Doesn't Refresh on NowPlayingScreen**
  - Updated `NowPlayingScreen` to use the live `Song` emitted by `songStreamProvider(queuedSong.id)` (falling back to `queuedSong`) for `title`, `artist`, `album`, `isLiked`, and downstream sheets/screens (`TagEditorScreen`, `SaveToPlaylistSheet`, `VibeTaggingSheet`).
- [x] **2.6 Uncancellable Sleep Timer When Waiting for Track End**
  - Stored `_trackEndSubscription` on `SleepTimerController`, scoped its listener via `.select((s) => (s.currentIndex, s.isPlaying))`, and ensured `cancel()`, `start()`, and `onDispose` close it so cancelling or restarting a timer after `0:00` properly disarms the track-end pause listener.
