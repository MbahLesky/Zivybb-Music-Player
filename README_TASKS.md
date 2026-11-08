# Zivybb Task Tracker

This document tracks all active, upcoming, and completed tasks for Zivybb. Every change must update the build number and version in `pubspec.yaml` according to `docs/Coding-Standards.md` §10.1, and record changes in `CHANGELOG.md`.

---

## Active Milestone: v1.6.x – v1.15.x Feature Additions & Refinements

### Tasks Overview

| # | Task | Status | Scale / Type | Version | Notes |
|---|---|---|---|---|---|
| 1 | Play Next & Add to Queue Actions | [Completed] | Feature (Minor) | `1.6.0+22` | Added `AudioPlayerService.insertQueueItems`, `PlaybackController.playNext`/`addToQueue`, expanded `SongListTile` long-press sheet, and added queue actions to `SongDiscoveryScreen`. |
| 2 | Multi-Select Batch Actions in Library & Playlists | [Completed] | Feature (Minor) | `1.7.0+23` | Added `LibrarySelectionController`, `_BatchSelectionBar`, `SaveToPlaylistSheet.showMultiple`, and `VibeTaggingSheet.showBatch` for batch queue, playlist, vibe-tag, and remove actions. |
| 3 | Audio Effects Expansion: Pitch, Skip Silence & Loudness Boost | [Completed] | Feature (Minor) | `1.8.0+24` | Added `setPitch`, `setSkipSilenceEnabled`, and `setLoudnessGainDb` (`AndroidLoudnessEnhancer`), unified Speed & Pitch sheet on `NowPlayingScreen`, and Audio Effects card on `EqualizerScreen`. |
| 4 | Synchronized / Embedded Lyrics Viewer (`.lrc` & Manual Lyrics) | [Completed] | Feature (Minor) | `1.9.0+25` | Added `lyrics_parser.dart`, `LyricsSheet` with live highlight & tap-to-seek, sidecar `.lrc`/`.txt` detection, SQLite schema v18 `lyrics` column, and Tag Editor support. |
| 5 | Multi-Vibe Smart Mix Builder ("Vibe Blender") | [Completed] | Feature (Minor) | `1.10.0+26` | Added `VibeBlenderSheet` (`blendVibeSongs`) on `PlaylistListScreen` to combine multiple vibes (`ANY`/`ALL`, exclude vibes, liked filter) and play, shuffle, or save as a playlist. |
| 6 | Listening Stats & "Your Vibe Wrapped" Insights Dashboard | [Completed] | Feature (Minor) | `1.11.0+27` | Added `ListeningStatsScreen` (`computeListeningStats`) and `GameScoreRepository.watchTopScores` showing total plays, listening duration, vibe profile bars, top songs/artists, and Rhythm Mode high scores. |
| 7 | Android Home Screen Media Widget (`TODO 2`) | [Completed] | Feature (Minor) | `1.12.0+28` | Added `ZivybbHomeWidgetProvider`, `HomeWidgetService`, XML layout/provider resources, and `ZivybbAudioHandler` sync (`DONE 2` in `lib/main.dart`). |
| 8 | Rhythm Mode Overhaul: Difficulty Levels, AppBar Points, Bottom Seek Bar & Beat-Energy Sync | [Completed] | Feature & Fix (Minor) | `1.13.0+29` | Added `RhythmDifficulty` (`Easy`, `Medium`, `Hard`, SQLite schema v19), moved points/combo into `RhythmGameScreen` AppBar, added bottom seek bar, gated silent intro FFT noise in `AudioVisualizerBridge.kt` & `BeatDetector`, and scaled tile count/height to track beat energy. |
| 9 | Rhythm Mode: Full-Screen Mode, Hold Tiles, Treble Tilt Balance & Bottom Controls | [Completed] | Feature & Fix (Minor) | `1.14.0+30` | Added `rhythmFullScreen` setting (schema v20), tap-and-hold tiles with multi-touch tracking and electric corona/sparks, balanced visualizer treble tilt (`TREBLE_TILT = 2.5`), bottom transport controls, transparent AppBar with top-edge falling tiles, smooth local drag on main player seek bar, and outro silence cutoff. |
| 10 | Settings Screen: Version & Build Number Display + About Dialog | [Completed] | Feature (Minor) | `1.15.0+31` | Added `package_info_plus` integration via `appInfoProvider`, dynamic version and build number display on `SettingsScreen` ("About" category card and footer), and native `AboutDialog` with app logo and licenses. |

---

## Completed Milestone: v1.5.2 – v1.5.12 (Builds 11–21) — Bug & Glitch Fixes

### Tasks Overview

| # | Task | Status | Scale / Type | Version | Notes |
|---|---|---|---|---|---|
| 0 | Change App ID to `com.iamlespa.zivybb` | [Completed] | Configuration | `1.5.2+11` | Updated Android `applicationId` & `namespace`, moved Kotlin package to `com/iamlespa/zivybb`, updated iOS `PRODUCT_BUNDLE_IDENTIFIER`, and updated notification channel ID to `com.iamlespa.zivybb.audio`. |
| 1 | Rhythm Game: Fix `nowMs` passed by value to `RhythmTilePainter` | [Completed] | Bug Fix (Critical) | `1.5.2+11` | Changed `RhythmTilePainter.nowMs` to `double Function() nowMs` so tiles, lane flashes, receptor pulses, and hit effects read the live game clock on every repaint. Added regression test in `test/rhythm_game_test.dart`. |
| 2 | Crossfade: Fix preload error & `_hardSwapTo` error handling | [Completed] | Bug Fix (Critical) | `1.5.3+12` | Advance `_orderPos`/`_currentIndex` properly and emit failed index on `_hardSwapTo` / preload errors; preload next track without cutting off active song. Added regression tests in `test/crossfade_test.dart`. |
| 3 | Crossfade: Fix `RangeError` switching from gapless after queue edits | [Completed] | Bug Fix (Critical) | `1.5.4+13` | Rebuilt `_order` and clamped `_currentIndex` on gapless queue edits and in `_switchToCrossfadeEngine()`. Added regression test in `test/crossfade_test.dart`. |
| 4 | Playback Queue: Remove deleted/removed songs from active queue | [Completed] | Bug Fix (High) | `1.5.5+14` | Added `PlaybackController.removeSongById`, wired into `confirmAndRemoveFromLibrary`, `confirmAndDeleteFromDevice`, `MissingFilesScreen`, and `NowPlayingScreen`. Added regression test in `test/media_delete_test.dart`. |
| 5 | Theme Settings: Persist `AppThemeStyle` across restarts | [Completed] | Bug Fix (Medium) | `1.5.6+15` | Added `theme_style_name` column to `Settings` table (schema v17), `SettingsRepository`, `BackupRepository`, and derived `appThemeStyleProvider` from `settingsStreamProvider`. Added regression tests in `test/theme_test.dart` and `test/migration_test.dart`. |
| 6 | Backup/Restore: Prevent duplicating manual playlists on restore | [Completed] | Bug Fix (Medium) | `1.5.7+16` | Serialized playlist `id` in `BackupRepository.createBackup` and added `PlaylistRepository.upsertManualPlaylist` so restores update existing manual playlists in place. Added regression test in `test/backup_test.dart`. |
| 7 | System Notification: Sync lock screen progress on seek, speed & tag edits | [Completed] | Bug Fix (Medium) | `1.5.8+17` | Updated `ZivybbAudioHandler` to broadcast `speed`, re-sync `updatePosition` on seek jumps, and push live `MediaItem` updates when song tags change in SQLite. Added regression test in `test/audio_handler_test.dart`. |
| 8 | Missing Files: Pass `includeVideos` & deduplicate on `relink` | [Completed] | Bug Fix (Medium) | `1.5.9+18` | Forwarded `includeVideos` in `MissingFileService.autoRelinkAll` and merged/removed duplicate `filePath` rows in `SongRepository.relink`. Added regression tests in `test/missing_files_test.dart`. |
| 9 | Library Search: Sync shared search box across screens | [Completed] | Bug Fix (Low) | `1.5.10+19` | Synchronized `_LibraryViewControlsState._controller` with `librarySearchQueryProvider` on rebuilds. Added widget regression test in `test/library_view_test.dart`. |
| 10 | Folder Songs: Exclude ignored folder filter from badge count | [Completed] | Bug Fix (Low) | `1.5.11+20` | Excluded `deviceFolder` from `LibraryViewButton` badge count when `showFolderFilter` is `false`. Added widget regression test in `test/library_view_test.dart`. |
| 11 | Song Discovery: Fix empty library message & artist discovery ordering | [Completed] | Bug Fix (Low) | `1.5.12+21` | Prioritized lesser-played tracks from familiar artists, auto-refreshed when an empty library populates, and updated `SongDiscoveryScreen` empty-library message. Added regression tests in `test/discovery_test.dart`. |

---

## Completed Milestone: v1.5.1 (Build 10)

### Tasks Overview

| # | Task | Status | Scale / Type | Notes |
|---|---|---|---|---|
| 1 | Backup/Restore: Fix vibes and vibe folders restore | [Completed] | Bug Fix (Patch) | Updated `upsertVibeTag` and `upsertVibeCategory` to use `insertOnConflictUpdate` instead of `insertOrIgnore`, properly restoring names, colors, folder associations, and sort orders while preserving newer additions. Added explicit `sortOrder` serialization and updated dialog text and tests. |
| 2 | Version & Build Bump, Documentation & Tests | [Completed] | Chore / Release | Bumped to `1.5.1+10`, documented changes in `CHANGELOG.md`, verified analyzer & test suite. |

---

## Completed Milestone: v1.5.0 (Build 9)

### Tasks Overview

| # | Task | Status | Scale / Type | Notes |
|---|---|---|---|---|
| 1 | Backup/Restore: Add "Restore from file(s)" option | [Completed] | Feature (Minor) | Added `file_picker`, implemented `restoreFromFile` in `BackupRepository`, added "Restore File" button with confirmation & history recording in `BackupRestoreScreen`. |
| 2 | Gamification: Enhance functionality and rendering | [Completed] | Enhancement / Polish | Added animated hit ripples & particles, lane receptors at hit line, direct tile tap detection, visible miss judgements, combo pops, and paused state badge. |
| 3 | Change App ID to `com.iamlespa.app.zivybb` | [Completed] | Configuration (Minor) | Updated Android `applicationId`, `namespace`, Kotlin package path (`com/iamlespa/app/zivybb`), iOS bundle ID, and audio notification channel. |
| 4 | Version & Build Bump, Documentation & Tests | [Completed] | Chore / Release | Bumped to `1.5.0+9`, documented changes in `CHANGELOG.md` & `README.md`, verified analyzer & test suite. |

---

### Detailed Task Tracking

#### 1. Backup / Restore: Restore from File Option
- [x] Add `file_picker` dependency to `pubspec.yaml`.
- [x] In `lib/data/repositories/backup_repository.dart`:
  - Added `restoreFromFile(File file, {bool recordToHistory = true})`.
  - Added `restoreFromJsonData(Map<String, dynamic> data)`.
  - Validates JSON format and schema.
  - Applies equalizer preset, settings, vibe categories, vibe tags, song likes/vibes, and playlists.
  - Automatically imports the backup file to local app backup directory and records entry in SQLite `backups` table for history tracking.
- [x] In `lib/features/settings/presentation/backup_restore_screen.dart`:
  - Added "Restore File" button side-by-side with "Back Up Now".
  - Uses `FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: ['json'])`.
  - Added confirmation dialog with file name display.
  - Added error handling and success SnackBars.
- [x] Unit and regression tests in `test/backup_test.dart` verifying file restoration, history recording, and corrupt file rejection.

#### 2. Gamification: Functionality & Rendering
- [x] **Miss Feedback**: When a tile expires past `goodWindow`, `_showJudgement(HitJudgement.miss)` is triggered so users receive immediate visible feedback.
- [x] **Direct Tile Tap Detection**: Checked physical tile boundaries (`top` to `head`) along each lane in addition to hit-line time window, allowing players to tap tiles directly as they descend (Piano Tiles gameplay).
- [x] **Hit Visual Effects**:
  - Rendered lane receptor pads at `hitLineY` with accent glow and illumination on tap.
  - Added `HitEffect` animation with expanding ripple rings and glow bursts in `RhythmTilePainter`.
- [x] **HUD & Scoring Polish**:
  - `_JudgementOverlay` now displays dynamic combo counter (`{combo} COMBO`) with pop scaling animation.
  - `_TransportAndScores` displays a `NEW BEST!` badge when current score beats stored high score.
  - Added centered `PAUSED` overlay badge on the board when playback is paused.
- [x] Verified `test/rhythm_game_test.dart` test suite (17 tests passing).

#### 3. App ID Update
- [x] Updated `applicationId = "com.iamlespa.app.zivybb"` in `android/app/build.gradle.kts`.
- [x] Updated `namespace = "com.iamlespa.app.zivybb"` in `android/app/build.gradle.kts`.
- [x] Moved Kotlin files from `com/lespa/zivybb/zivybb/` to `com/iamlespa/app/zivybb/`.
- [x] Updated package declarations in all Kotlin bridges (`MainActivity.kt`, `AudioVisualizerBridge.kt`, `MediaDeleteBridge.kt`, `SystemVolumeBridge.kt`).
- [x] Updated iOS `PRODUCT_BUNDLE_IDENTIFIER` across release and test targets in `ios/Runner.xcodeproj/project.pbxproj`.
- [x] Updated Android notification channel ID to `com.iamlespa.app.zivybb.audio` in `lib/main.dart`.

#### 4. Verification & Release
- [x] Bumped version in `pubspec.yaml` to `1.5.0+9`.
- [x] Added release entry in `CHANGELOG.md` under `## 1.5.0 — 2026-10-24`.
- [x] Referenced `README_TASKS.md` in `README.md`.
- [x] Code formatting verified with `dart format`.
- [x] Ran `flutter analyze` with 0 issues.
- [x] Ran full test suite with 100% passing tests.
