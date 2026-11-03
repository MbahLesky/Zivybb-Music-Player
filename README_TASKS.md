# Zivybb Task Tracker

This document tracks all active, upcoming, and completed tasks for Zivybb. Every change must update the build number and version in `pubspec.yaml` according to `docs/Coding-Standards.md` §10.1, and record changes in `CHANGELOG.md`.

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
