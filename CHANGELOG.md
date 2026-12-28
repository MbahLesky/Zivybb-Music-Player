# Changelog

Notable changes to Zivybb, newest first.

Versions follow the rules in `docs/Coding-Standards.md` §10.1: patch for fixes,
minor for additive features, major for a break in continuity. Entries are grouped
by what they do for the user rather than by the files touched.

The 1.0.0 and 1.1.0 sections below are reconstructed from git history — the version
number was not maintained per-change before this policy existed, so they summarise a
range of work rather than a single release.

## 1.15.2 — 2026-12-27

### Added
- Backups include rhythm-mode bests (format version 6). Older backups restore as
  before, and a restore never lowers a better score.

### Changed
- **Rewinding or repeating a song in rhythm mode starts a new run**, so a high
  score always comes from a single playthrough.
- **Rhythm mode is playable with two thumbs.** No more than two tiles ever need
  a finger at once, and fewer come down together.
- **The shortest tiles are taller** (48 dp, was 36), so they are easier to hit.
- **A long tile turns gold with a white outline while you hold it**, so you can
  see the press was caught.
- A missing file is only re-linked to one of the same length, so two different
  tracks both called `01.mp3` are no longer mistaken for each other.

### Fixed
- **Skipping a song with crossfade on no longer stops the music** on phones that
  refuse a second equalizer (seen on a Galaxy S20 FE). The equalizer failure was
  taken for a broken file, so songs were passed over until playback gave up.
- **Skipping quickly with crossfade on** no longer leaves the player paused, and
  pausing or playing while a track is changing is respected.
- Rhythm tiles in the same lane no longer land on top of each other.
- The visualizer's bars no longer stick at full height when the music swells.
- Restoring a backup that holds two playlists with the same name keeps both,
  instead of folding them into one.
- A moved file that the device has renumbered no longer shows up twice. The
  copies are merged, keeping likes, vibes, playlists, lyrics, play counts and
  rhythm scores.
- An open playlist follows songs being added, removed or reordered.
- Importing a JSON file that isn't a Zivybb backup says so.

## 1.15.1 — 2026-11-25

### Fixed
- **Queue, playback, and crossfade stability:**
  - Copied loaded queues defensively, guarded empty queues and out-of-range indices, and fixed duplicate-track key collisions in `QueueScreen` and duplicate-track index tracking during reorder/remove/sort operations.
  - Stopped leaking `AndroidEqualizer` and `AndroidLoudnessEnhancer` handles when switching between gapless and crossfade engines, avoided deadlocking on uninitialized standby equalizers, serialized engine switches, paused crossfade ramps when playback pauses, scaled ramp timing with playback speed, and eliminated stale async ramp races via monotonic ramp generations.
  - Fixed false play-count inflation on paused session restores and queue reorders/removals, cleared persisted playback sessions when emptying the queue, and ensured `shuffleAndPlay` starts on the chosen shuffled track.
  - Added full `content://` URI playback and missing-file handling for Android MediaStore videos, and hid "Set as ringtone" for video and content-URI items.
  - Moved Android video MediaStore queries off the UI thread in `MainActivity.kt`, cleaned up Activity-scoped channels/executors on destroy, improved quarter-octave FFT banding in `AudioVisualizerBridge.kt`, and fixed `VisualizerSourceController` disconnect recovery.
  - Expanded lock-screen/notification controls (`ZivybbAudioHandler`) with instant liked-state seeding, repeat/shuffle state sync, queue-item jump, fast-forward, and rewind.
- **Data safety, backup/restore, and database hardening:**
  - Made backup restore atomic inside a SQLite transaction with upfront schema validation, added custom lyrics round-tripping in backups, added error notifications and delete confirmations on `BackupRestoreScreen`, and guarded malformed JSON/enum rows across settings, presets, and playback sessions.
  - Chunked SQLite `.isIn(...)` queries for libraries exceeding 999 tracks and preserved lyrics, `lastPlayedAt`, and Rhythm high scores when relinking duplicate song rows.
  - Fixed `Song.copyWith` so nullable fields (`lyrics`, `lastPlayedAt`, `dateAdded`) can be explicitly cleared to `null`.
  - Fixed `LibraryViewSheet` crashing when a previously selected vibe folder was deleted, and ensured tapping Reset visibly resets both folder dropdowns.
  - Added `UIBackgroundModes` (`audio`) and `NSPhotoLibraryUsageDescription` to iOS `Info.plist`, validated all four keystore properties in `android/app/build.gradle.kts`, and removed deprecated Jetifier flag.
- **Rhythm Mode, Playlists, Lyrics, Sleep Timer & UI polish:**
  - Wired live per-frame hold state into `RhythmTilePainter` so held notes stay pinned, shrink smoothly, and render live beams/coronas/sparks; ignored taps while paused; stopped silently overriding `realVisualizerEnabled` on screen open; synced the game clock to mid-song positions on start; and tied `WakelockPlus` to active playback in Rhythm Mode and Full-Screen Visualizer.
  - Made playlist cover updates atomic with versioned filenames (fixing stale image cache and pre-copy deletion), added broken-cover fallbacks, protected auto-generated vibe playlists from manual add/remove/reorder, stopped Vibe Blender from overwriting existing playlists with the same name, regenerated vibe playlists and pruned queued tracks after deletions or library source changes, and disposed dialog controllers cleanly.
  - Added `[offset:]` LRC tag support, live track-following, and active-line auto-scrolling in `LyricsSheet`; added `H:MM:SS` duration formatting for hour-long tracks across Now Playing, Lyrics, and song tiles.
  - Anchored `SleepTimerController` to wall-clock time, supported `RepeatMode.one` with "Finish current track", allowed toggling "Finish current track" on an active timer, and fixed the `"Pausing in when this track ends"` wording.
  - Restored live audio preview while dragging Equalizer sliders without writing to SQLite mid-drag, fixed volume-gesture async races in `NowPlayingGestureArea`, added cancel/tap-to-seek handling and live scrub time preview on visualizer seek bars, added automatic 6 AM / 7 PM adaptive dark-mode transitions, prevented blank tag titles, normalized artist casing/unknowns in Discovery and Listening Insights, and improved `onPrimary` contrast for light custom theme seeds.

### Performance
- **LRU artwork cache (`ArtworkCacheService`):** Replaced stateless `QueryArtworkWidget` calls with a bounded LRU bitmap + miss cache with in-flight deduplication and tiered resolutions (160px thumbnails, 512px Now Playing art) while preserving rounded-square clipping.
- **60fps visualizer & painter optimization:** Drove `WaveVisualizer` via `CustomPainter(repaint: ...)` instead of 60fps `setState`, deduplicated ~20Hz capture frames at 60Hz, batched glow blur passes into a single `Path` per frame across bar/mirror/radial/particle painters, precomputed accent colors, and removed the offscreen `Opacity` `saveLayer` in `MiniPlayer`.
- **SQLite indexes, WAL mode & batched writes (schema v21):** Added secondary indexes on hot query/join columns, enabled SQLite WAL mode, eliminated N+1 queries in `allManualPlaylistsWithSongs`, skipped redundant auto-playlist rewrites, and batched multi-song playlist adds, vibe tagging, and library removals.

## 1.15.0 — 2026-11-08

### Added
- **Version and build number in Settings:**
  Added runtime version and build number detection powered by `package_info_plus` (`appInfoProvider`). Displayed prominently in `SettingsScreen` both in a dedicated "About" category card (`Version 1.15.0 (Build 31) • Licenses & app details`) and in a neat brand footer below settings cards.
- **In-app About dialog & license viewer:**
  Tapping the About card in `SettingsScreen` presents Flutter's native `AboutDialog` with the Zivybb application icon, release tag `v1.15.0+31`, copyright, application description, and open-source licenses viewer.

## 1.14.0 — 2026-11-03

### Added
- **Rhythm game full-screen mode option:**
  Added `rhythmFullScreen` setting to `AppSettings` and database table `settings` (schema v20), toggleable in `SettingsScreen` (*Playback → Rhythm game full screen*). Displays Rhythm Mode across the entire display height with tiles falling from the screen top edge behind a transparent AppBar, or in half-screen mode showing the artwork panel.
- **Tap-and-hold tiles for sustained / stressed beats:**
  Sustained beats (`sustain >= 280ms`) now spawn hold tiles featuring an illuminated center track and cap. Players tap and hold the tile as it passes the hit line, earning continuous hold tick points (every 100ms) with a white-hot laser contact core, animated energy corona, electric sparks, and column beam illumination.
- **Bottom playback transport controls in Rhythm Mode:**
  Replaced the game seek bar with bottom transport controls (`skip_previous`, `play/pause`, `skip_next`) and song title/artist info at the base of `RhythmGameScreen`.

### Fixed
- **Visualizer frequency balance & 4-lane distribution:**
  Applied a `TREBLE_TILT = 2.5` slope in `AudioVisualizerBridge.kt` and relative lane gate weights in `BeatDetector` and `VisualizerMath` so upper bands and lanes 1, 2, and 3 are not starved by bass dominance, giving balanced dynamic movement across all 4 visualizer bands and rhythm lanes.
- **Main player seek bar dragging glitch:**
  Fixed seek bar jumping/fighting while dragging back and forth on `NowPlayingScreen` by maintaining local dragging state and only committing playback seeks on touch release (`onChangeEnd`).
- **Transparent AppBar with z-index falling tiles:**
  Converted `RhythmGameScreen` to a transparent `AppBar` with `extendBodyBehindAppBar: true`, keeping back button, high-contrast score/combo pill, and difficulty badge visible while tiles cascade underneath from the top edge.
- **Outro silence & beat-gating cutoff:**
  Suppressed tile generation during quiet song outros and low-energy gaps so concluding songs clear the board naturally rather than generating phantom beats.

## 1.13.0 — 2026-11-03

### Added
- **Rhythm Mode difficulty levels (`Easy`, `Medium`, `Hard`).**
  Added `RhythmDifficulty` to `AppSettings` and SQLite `Settings` (schema v19), configurable in
  `SettingsScreen` (*Playback → Rhythm game difficulty*) and directly from `RhythmGameScreen`'s
  app bar. Scales tile fall speed (`1650ms` / `1300ms` / `1000ms`), beat refractory windows,
  onset thresholds, and maximum concurrent tiles.
- **Seek bar and AppBar score header in Rhythm Mode (`RhythmGameScreen`).**
  Moved live points (`Score`, `Best`, `NEW BEST!`, and `Combo`) into `RhythmGameScreen`'s
  `GradientAppBar` alongside a quick-select difficulty badge, and added a bottom `_RhythmSeekBar`
  with current/total time labels and scrubbing below the game board.

### Fixed
- **Rhythm Mode beat and sound energy synchronization.**
  Gated out 1–2 LSB FFT quantization noise in `AudioVisualizerBridge.kt` and added `minimumEnergy`
  and energy-scaled refractory windows in `BeatDetector` and `SimulatedBeatSource` so silent
  track intros never spawn premature tiles and low-beat/quiet songs produce fewer, shorter tiles
  than high-beat/loud songs.

## 1.12.0 — 2026-11-03

### Added
- **Android home screen media control widget (`TODO 2` in `lib/main.dart`).**
  Added `ZivybbHomeWidgetProvider` (`zivybb_home_widget.xml`, `zivybb_home_widget_info.xml`,
  `zivybb_widget_bg.xml`), `HomeWidgetService`, and `com.lespa.zivybb/home_widget` channel
  wiring in `MainActivity.kt` and `ZivybbAudioHandler`. Displays live track title, artist, and
  play/pause state on the Android home screen and routes Previous, Play/Pause, and Next taps
  directly to `MediaButtonReceiver`.

## 1.11.0 — 2026-11-03

### Added
- **Listening Insights & "Your Vibe Profile" dashboard (`ListeningStatsScreen`).**
  Added `ListeningStatsScreen` (`computeListeningStats`) and `GameScoreRepository.watchTopScores`,
  reachable from the `LibraryScreen` app bar. Displays total plays, estimated listening time,
  liked and vibe-tagged ratios, a colored *Your Vibe Profile* breakdown, *Most Played Songs*
  (with one-tap playback), *Top Artists*, and a *Rhythm Mode Leaderboard*.

## 1.10.0 — 2026-11-03

### Added
- **Multi-vibe smart mix builder ("Vibe Blender").**
  Added `VibeBlenderSheet` (`blendVibeSongs`) accessible from `PlaylistListScreen`. Lets users
  combine multiple included vibes (*Match ANY* vs *Match ALL*), exclude specific vibes, and
  filter to liked tracks, with live track counts and one-tap actions to *Play*, *Shuffle*, or
  *Save as Playlist*.

## 1.9.0 — 2026-11-03

### Added
- **Synchronized `.lrc` & custom lyrics viewer and editor.**
  Added `lyrics_parser.dart` (`parseLyrics`, `loadLyricsForSong`), `LyricsSheet`, and a `lyrics`
  column on `Songs` (SQLite schema v18). Supports synchronized `[mm:ss.xx]` `.lrc` lyrics with
  live active-line highlighting and tap-to-seek, automatic sidecar `.lrc`/`.txt` discovery next
  to audio files, and inline or Tag Editor lyrics editing.

## 1.8.0 — 2026-11-03

### Added
- **Audio effects expansion: independent pitch control, skip-silence toggle, and preamp loudness boost.**
  Added `setPitch`, `setSkipSilenceEnabled`, and `setLoudnessGainDb` (backed by
  `AndroidLoudnessEnhancer`) to `AudioPlayerService` and `PlaybackController`. Upgraded Now
  Playing's speed picker into a unified *Speed & Pitch* sheet with semitone presets and fine
  sliders, and added an *Audio Effects* card on `EqualizerScreen` with a `0` to `+15 dB` preamp
  loudness boost slider and *Skip silence* toggle.

## 1.7.0 — 2026-11-03

### Added
- **Multi-select batch actions in the Library.**
  Added `LibrarySelectionController` (`librarySelectionProvider`), `SaveToPlaylistSheet.showMultiple`,
  `VibeTaggingSheet.showBatch`, and a contextual `_BatchSelectionBar` in `LibraryScreen`.
  Long-pressing any song and choosing *Select multiple* enters selection mode with checkboxes,
  *Select all*, and one-tap batch actions for *Play next*, *Add to queue*, *Save to playlist*,
  *Batch vibe tagging*, and *Remove from library*.

## 1.6.0 — 2026-11-03

### Added
- **"Play next" and "Add to queue" actions across song lists and Discovery.**
  Added `AudioPlayerService.insertQueueItems`, `PlaybackController.playNext`, and
  `PlaybackController.addToQueue` so songs can be slipped directly after the current track or
  appended to the end of the queue without interrupting playback (preserving play order even in
  shuffle and crossfade modes). Expanded `SongListTile`'s long-press sheet with *Play next*,
  *Add to queue*, *Save to playlist*, *Vibe tags*, and *Edit tags*, and added quick queue
  actions to `SongDiscoveryScreen`.

## 1.5.12 — 2026-11-03

### Fixed
- **Misleading empty-state message on `SongDiscoveryScreen` and artist discovery ordering.**
  `SongDiscoveryScreen` previously displayed *"Play a few songs to unlock discovery picks"*
  when the library was empty, and `DiscoveryController` did not prioritize lesser-played
  tracks by artists the user had already played or liked (nor auto-refresh when an initially
  empty library finished scanning). `DiscoveryController` now prioritizes lesser-played tracks
  from familiar artists and refreshes when an empty library populates, and
  `SongDiscoveryScreen` distinguishes an empty library from having no playable tracks.

## 1.5.11 — 2026-11-03

### Fixed
- **Filter badge count on `FolderSongsScreen` counting an ignored device-folder filter.**
  `LibraryViewButton` previously displayed `view.activeFilterCount` directly even when
  `showFolderFilter` was `false`, showing a non-zero filter badge for a `deviceFolder` filter
  that `FolderSongsScreen` ignores and hides from its filter sheet. `LibraryViewButton` now
  excludes `deviceFolder` from the badge count when `showFolderFilter` is `false`.

## 1.5.10 — 2026-11-03

### Fixed
- **Shared search box (`LibraryViewControls`) displaying stale text across screens.**
  `_LibraryViewControlsState` previously initialized its `TextEditingController` only once on
  mount, so editing or clearing the search query on a pushed screen (such as a folder or
  playlist) left earlier mounted search bars showing stale text out of sync with the filtered
  list. `LibraryViewControls` now keeps its `TextEditingController` synchronized with
  `librarySearchQueryProvider`.

## 1.5.9 — 2026-11-03

### Fixed
- **Relocated file auto-relink creating duplicate song entries and ignoring video tracks.**
  `SongRepository.relink` previously updated a missing song's `filePath` without checking
  whether a subsequent device scan had already inserted a fresh row at the relocated path,
  leaving two rows pointing to the same file. `relink` now merges any state from duplicate
  rows at the target path and removes the duplicates in a transaction, and
  `MissingFileService.autoRelinkAll` now includes videos when scanning for relocated tracks.

## 1.5.8 — 2026-11-03

### Fixed
- **System media notification and lock screen progress bar desyncing on seek, speed changes, and tag edits.**
  `ZivybbAudioHandler` previously omitted `speed` from `playbackState`, ignored discontinuous
  position jumps from in-app seeks, and did not update `mediaItem` when a song's tags were
  edited in `TagEditorScreen`. `ZivybbAudioHandler` now broadcasts `state.speed`, re-broadcasts
  `updatePosition` on seek jumps, and updates `mediaItem` whenever the active song's metadata
  changes in SQLite.

## 1.5.7 — 2026-11-03

### Fixed
- **Restoring a backup duplicating manual playlists.**
  `BackupRepository.restoreFromJsonData` previously called `createPlaylist` unconditionally on
  every restore, creating duplicate playlists with identical names whenever a backup was
  restored over an existing library. Added playlist `id` serialization in `createBackup` and
  `PlaylistRepository.upsertManualPlaylist` (matching by `id` or falling back to `name` for
  older backups) so restores update existing manual playlists in place while preserving newer
  playlists created since the backup.

## 1.5.6 — 2026-11-03

### Fixed
- **Theme family selection (`AppThemeStyle`) resetting to Aurora on app restart.**
  `appThemeStyleProvider` previously held an in-memory `StateProvider` without writing to
  SQLite. Added `theme_style_name` to the `settings` table (schema v17), wired
  `SettingsRepository.setThemeStyleName`, `replaceAll`, and `BackupRepository` serialization,
  and derived `appThemeStyleProvider` from the persisted settings stream.

## 1.5.5 — 2026-11-03

### Fixed
- **Deleted or removed songs remaining in the active playback queue.**
  Removing a song from the library or deleting it from the device previously left it in
  `PlaybackState.queue` and the underlying player, and deleting from `NowPlayingScreen` called
  `next()` without removing the track from the queue. Added `PlaybackController.removeSongById`
  and wired it into `confirmAndRemoveFromLibrary`, `confirmAndDeleteFromDevice`, and
  `MissingFilesScreen`, automatically adjusting `currentIndex` or stopping playback when the
  queue becomes empty.

## 1.5.4 — 2026-11-03

### Fixed
- **Out-of-bounds `RangeError` when switching from gapless to crossfade after editing the queue.**
  Queue mutations (`moveQueueItem`, `removeQueueItem`, `setQueueOrder`) in gapless mode previously
  did not rebuild `_order` or clamp `_currentIndex`, leaving stale indices in `_order` when
  switching live to the crossfade engine. Queue mutations now keep `_currentIndex` and `_order`
  synchronized in both engines, and `_switchToCrossfadeEngine()` clamps `_currentIndex` and
  rebuilds `_order` before starting the crossfade players.

## 1.5.3 — 2026-11-03

### Fixed
- **Crossfade preload errors cutting off the current song or failing to skip broken tracks.**
  - When preloading the incoming track during a crossfade ramp failed (`_beginCrossfadeRamp`),
    `AudioPlayerService` previously called `seekToNext()` while `_orderPos` still pointed at
    the outgoing song, cutting off the playing song and attempting to load the same broken
    file again. It now keeps the active track playing, reports the failed index once, advances
    `_orderPos` past the broken track, and immediately preloads the next track in the queue.
  - When a manual skip or completion swap (`_hardSwapTo`) encountered an unplayable track,
    `standby.setAudioSource` threw before `_orderPos` and `_currentIndex` updated and while
    `_standbyIndex` was `null`, swallowing the error or leaving the queue stuck. `_hardSwapTo`
    now updates `_orderPos` and `_currentIndex`, reports the failed track to
    `playbackErrorIndexStream`, and skips forward within the consecutive error retry budget.

## 1.5.2 — 2026-11-03

### Changed
- **Application ID updated to `com.iamlespa.zivybb`.** Updated Android `applicationId`
  and `namespace`, moved Kotlin package to `com.iamlespa.zivybb`, updated iOS
  bundle identifiers, and updated the foreground audio notification channel ID to
  `com.iamlespa.zivybb.audio`.

### Fixed
- **Rhythm game tiles, lane flashes, and hit effects frozen at `t = 0`.**
  `RhythmTilePainter` previously received `_clock.nowMs` by value (`double`) when
  `_TileField` built (`0.0`), while frame ticks triggered repaints via `_repaint`
  without calling `setState`. `RhythmTilePainter` now reads the live game clock via
  a `double Function() nowMs` callback on every paint pass so falling tiles, lane
  receptor pulses, and hit burst animations advance smoothly each frame.

## 1.5.1 — 2026-10-25

### Fixed
- **Vibes and vibe folders not updating on backup restore.** Restoring a backup previously
  used `InsertMode.insertOrIgnore` for vibe tags and vibe categories, causing existing rows
  to remain completely untouched. This meant that customized names, colors, sort orders, and
  folder assignments for existing or default vibes and folders were ignored on restore, and
  vibes unlinked from deleted folders were not re-filed. `upsertVibeTag` and `upsertVibeCategory`
  now perform upserts via `insertOnConflictUpdate`, restoring all backed-up vibe properties,
  colors, and folder relationships while safely preserving newer vibes and folders created since.
  Sort order indices are now also explicitly serialized and restored.

## 1.5.0 — 2026-10-24

### Added
- **Restore from files in Backup & Restore module.** Added a "Restore File" option
  in the Backup & Restore screen allowing users to pick external `.json` backup files
  from device storage (e.g., Downloads, Google Drive, SD card). The backup is
  validated, its settings, playlists, favorites, and vibe tags are restored, and a
  copy is automatically imported into the local backup history for future tracking.
- **Rhythm game visual receptors and hit burst animations.** Added glowing lane
  receptor pads at the hit line that illuminate on tap, animated expanding ripple
  rings and hit glow particles on successful hits, and floating combo indicators
  with dynamic scaling on judgements.
- **Direct tile tapping support in Rhythm mode.** Users can now tap directly on
  falling tiles along their lane as they descend, in addition to tapping at the hit line.
- **Miss feedback in Rhythm mode.** Expired tiles now immediately trigger visible
  Miss judgement feedback rather than failing silently.
- **Paused state HUD on Rhythm board.** Display a centered "PAUSED" badge when
  playback is paused during a rhythm game run.
- **Real-time high score celebration.** Display a prominent "NEW BEST!" badge
  in the HUD transport row as soon as the current run exceeds the previous best score.

### Changed
- **Application ID updated to `com.iamlespa.app.zivybb`.** Updated Android `applicationId`
  and `namespace`, moved Kotlin package to `com.iamlespa.app.zivybb`, updated iOS
  bundle identifier, and updated the foreground audio notification channel ID.

## 1.4.2 — 2026-10-23

### Fixed
- **Real-audio visualizer never attaching in gapless mode.** The gapless audio
  player emitted its Android audio session ID during app startup before any UI
  provider subscribed to the broadcast stream. The latest session ID is now
  cached and replayed to new subscribers so the real-audio visualizer attaches
  reliably in both gapless and crossfade modes.
- **Playlist detail screen and Add Songs sheet staying frozen after changes.**
  Watching a playlist previously observed only the `playlists` table, so adding,
  removing, or reordering tracks did not refresh the screen until it was closed
  and reopened. Playlist details now watch a reactive join across `playlists`,
  `playlist_songs`, and `songs`.
- **Startup scan wiping imported videos and custom-folder tracks.** The initial
  library refresh on frame 1 ran before the settings stream emitted from SQLite,
  falling back to `includeVideos: false` and the default folder filter. Startup
  scans now await persisted settings from the database when the stream has not
  emitted yet.
- **Double-skipping on playback errors in crossfade mode.** Both the crossfade
  engine and `PlaybackController` advanced the queue when a track failed to
  load, skipping two tracks instead of one (and skipping the active track if a
  standby preload failed). Error skipping is now handled solely by
  `AudioPlayerService` with a shared retry cap.
- **Edited song metadata not updating on Now Playing.** `NowPlayingScreen` now
  uses the live song stream for title, artist, album, and downstream sheets
  (`TagEditorScreen`, `SaveToPlaylistSheet`, `VibeTaggingSheet`) instead of the
  stale queue snapshot.
- **Sleep timer "Finish current track" remaining armed after cancellation.**
  Cancelling or restarting the sleep timer after the countdown reached `0:00`
  now properly closes the track-end listener instead of still pausing on the
  next track change.
- **UI lag and redundant rebuilds during playback and scrolling.**
  - Scoped `playbackControllerProvider` watches with `.select(...)` across
    `NowPlayingScreen`, `MiniPlayer`, `WaveVisualizer`, `QueueScreen`,
    `FullScreenVisualizerScreen`, and `NowPlayingMoreSheet` so position ticks no
    longer rebuild full screens several times per second.
  - Enabled `keepOldArtwork: true` in `SongArtwork` to eliminate artwork
    flicker and redundant platform-channel queries.
  - Memoized filtered library and liked song lists (`filteredLibraryProvider`
    and `filteredLikedSongsProvider`) and deduplicated play-count updates so
    starting a track no longer forces all song lists to re-filter and rebuild.
  - Parallelized missing-file existence checks in chunks and batched SQLite
    updates in `SongRepository.detectMissingFiles()`.
  - Scoped `vibesForSongProvider` per song so tagging a single track no longer
    rebuilds `VibeChips` on every row in the library.
  - Deferred Equalizer band-gain SQLite writes until slider drag release.
  - Avoided stacked offscreen `BackdropFilter` GPU blurs in `GlassCard` over
    flat surface gradients and scoped settings watches in
    `VisualizerSettingsScreen`.

## 1.4.1 — 2026-08-31

### Fixed
- **Rhythm mode kept playing while the music was paused.** Game time was read
  straight off the frame ticker, which keeps counting when playback stops, so
  pausing a song left every tile in flight falling to the hit line, expiring,
  and being scored as a miss against a track that wasn't moving. Pausing now
  freezes the board, and resuming picks up exactly where it left off however
  long the pause.
- **Tiles jumped position mid-fall.** The fall time was one value for the whole
  board and was re-estimated as the beat became clearer, so every tile already
  on screen teleported the instant that estimate changed. Each tile now keeps
  the fall it spawned with.
- **The stand-in pattern could spawn the same beat twice**, stacking two tiles
  in one lane at one instant — only one of which could ever be tapped.
- Rhythm mode no longer repaints sixty times a second while paused.

### Added
- Each tap now says how it landed — Perfect, Great, Good or Miss — over the
  board, and the running combo shows next to the score once a streak is going.
  Before this the only feedback was a faint lane flash that looked the same
  whether or not anything had been hit.

## 1.4.0 — 2026-08-31

### Added
- **One set of sort and filter controls on every list.** All Songs, Liked, a
  device folder and a playlist now share the same search box and the same
  "Sort & filter" sheet, instead of each screen carrying its own smaller,
  differently-worded menus. Filters combine — Liked only, Has a vibe, No vibe,
  Never played, plus a vibe folder and a device folder — and the button carries
  a badge saying how many are narrowing the list.
- Sorting is now a field plus a direction: date added, title, length, artist,
  album, times played, or last played, each reversible. The direction is
  labelled in the words of the field it applies to ("Most played first",
  "Recently played first") rather than "ascending".
- **The visualizer can now genuinely be the seek bar.** The wide styles (bars,
  mirror, line, ribbon) become the progress track itself — played in colour,
  the rest grey — and scrub when dragged. The circular styles (radial,
  particles) become a ring around the artwork, with the artwork inside it.
  Bloom has no direction to read progress along, so the option is disabled and
  says why.

### Fixed
- **Rhythm mode showing an empty board.** With real-audio capture switched on
  but reporting nothing to follow — a silent passage, or a device whose capture
  attaches and then returns nothing — no tiles were ever spawned and the game
  sat empty. It now falls back to the stand-in pattern after a couple of
  seconds of silence, and hands control back the moment real beats arrive.
- The stand-in pattern's beats used to be generated in one burst that all
  landed on the same instant. They are now laid down ahead of the playhead, so
  each tile arrives when its beat does.
- Rhythm mode's banner said the tiles were following the song whenever a
  capture was merely attached. It now reports what the board is actually using.
- **The visualizer barely reacting to the beat.** The stand-in waveform was two
  fixed sine waves — identical for every track. It is now shaped like a drum
  pattern: low bars carry the kick and high bars the hats, at a pace seeded
  from the track, so a slow song and a driving one no longer look the same. On
  real audio, rises are emphasised so a hit stands out from a sustained note,
  and levels are scaled against a rolling loudness so quiet and loud masters
  both fill the display and what shows is the track's own dynamics.
- Bars now build in at the start of a track and drop away across its last
  seconds, rather than stopping dead.

### Changed
- Rhythm mode puts the title, scores and transport buttons above the board.

## 1.3.0 — 2026-08-31

### Added
- **Library sources** (Settings ▸ Library). Zivybb no longer treats every audio
  file on the device as a song. WhatsApp voice notes, call recordings,
  ringtones, notification blips and alarms are left out by default — going by
  the folder they sit in and by a minimum track length — and every folder on
  the device is listed with a switch, so anything the guess gets wrong can be
  put back. Ringtones, notifications, alarms, podcasts and audiobooks the media
  store has labelled as such are always skipped.
- **Swipe gestures on Now Playing.** Across the artwork: sideways to change
  track, up and down for the device volume, with an on-screen readout. The
  gesture area stops above the seek bar so it never fights the slider or the
  buttons.
- **A compact Now Playing layout**, toggled from the app bar or Settings ▸
  Display: artwork, title, and previous/play/next, plus vibes and "more".
  Shuffle, repeat, like and save to playlist move into the "more" sheet rather
  than disappearing.
- The mini player now follows you into Settings and every screen under it.

### Changed
- Turning a source off, or raising the minimum track length, clears the songs
  it excludes out of the library rather than only affecting later scans — along
  with their playlist entries and vibe assignments.
- Backup format version 5 carries the library-source filter and the Now Playing
  layout choice. Older backups restore as before.

## 1.2.1 — 2026-08-27

### Fixed
- Crossfade landing on the wrong track. The outgoing player reaches its end
  just after the swap has already moved the queue on, so its "finished" event
  was read as the *current* track ending and advanced a second time — playing
  the track after the one that had just faded in.
- A short track following a long one being skipped through. The overlap was
  capped against the outgoing track only, so a short incoming track arrived
  already past its own fade point and immediately faded out again.
- The player wedging silently when the next file failed to load. The failure
  left the crossfade mid-ramp forever, which disables the automatic advance
  and every control that checks it.
- A run of unplayable tracks racing through the queue instead of stopping.

## 1.2.0 — 2026-08-27

### Added
- **Rhythm mode**, reached from a new icon on the Now Playing app bar: tiles driven
  by the music that you tap for points, with a per-song high score. Tiles take their
  colour and feel from the visualizer settings.
- High scores are stored per song and cleared with the song when it leaves the library.

### Changed
- The equalizer moved off the Now Playing app bar into the "more" sheet, under
  Edit tags, freeing the app-bar slot for rhythm mode. It is still reachable from
  Settings as before.

### Known limitations
- Rhythm mode follows the real audio only when **Settings ▸ Visualizer ▸ real audio**
  is on (Android, opt-in, needs the microphone permission). With it off the game runs
  against the simulated waveform and says so on screen — the tiles are not tracking
  the beat in that mode.

## 1.1.0 — 2026-08-04

### Added
- Branding and launcher artwork, playback queue screen, sleep timer, library search
  /sort/filter, and session resume on launch.
- Vibe tagging replaced single mood tags: a song can carry several vibes, and vibes
  can be filed into folders.
- Visualizer overhaul — seven styles, tuning controls, placement options, and opt-in
  real-audio capture on Android.
- Video files playable as audio, a custom colour picker, "newest added" sorting, and
  deleting a song from the device.

### Fixed
- The media notification never appearing (an adaptive launcher icon cannot be a
  notification small icon).
- Crossfade stalling on tracks shorter than the crossfade duration.
- Vibe chip labels being unreadable in light mode.

## 1.0.0 — 2026-07-21

### Added
- Initial release: local library scanning, playback with gapless and crossfade,
  playlists, folder browsing, liked songs, equalizer presets, adaptive dark mode,
  backup and restore, and missing-file detection with re-linking.
