<p align="center">
  <img src="assets/images/zivybb_logo.png" width="130" alt="Zivybb Logo" />
</p>

<h1 align="center">Zivybb</h1>

<p align="center">
  <strong>A mood-aware, beat-reactive local music player engineered for personal music libraries on Android.</strong>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/Version-1.15.0%2B31-673AB7?style=for-the-badge" alt="Version 1.15.0+31" />
  <img src="https://img.shields.io/badge/Flutter-3.x-02569B?style=for-the-badge&logo=flutter&logoColor=white" alt="Flutter" />
  <img src="https://img.shields.io/badge/Dart-3.x-0175C2?style=for-the-badge&logo=dart&logoColor=white" alt="Dart" />
  <img src="https://img.shields.io/badge/Android-API%2026%2B-3DDC84?style=for-the-badge&logo=android&logoColor=white" alt="Android" />
  <img src="https://img.shields.io/badge/Architecture-Clean%20%2F%20Riverpod%20%2B%20Drift-purple?style=for-the-badge" alt="Architecture" />
  <img src="https://img.shields.io/badge/Tests-Passing-brightgreen?style=for-the-badge" alt="Tests Passing" />
</p>

<p align="center">
  <a href="#-screenshots">Screenshots</a> •
  <a href="#-key-features">Key Features</a> •
  <a href="#-rhythm-mode">Rhythm Mode</a> •
  <a href="#-architecture--tech-stack">Architecture</a> •
  <a href="#-audio-visualizer--permissions">Audio Visualizer</a> •
  <a href="#-getting-started">Getting Started</a> •
  <a href="#-documentation">Documentation</a>
</p>

---

## 🌟 Overview

**Zivybb** transforms offline listening on Android from a static file player into an expressive, interactive experience. Built with Flutter, Riverpod, and Drift SQLite, it pairs audiophile-grade playback (gapless, crossfade, independent speed & pitch, equalizer with preamp boost) with dynamic sound visualization, mood-based playlist intelligence, listening statistics, and a full-screen **Rhythm Mode** that generates playable rhythm boards in real time from your music.

---

## 📱 Screenshots

| Now Playing | Rhythm Mode (Game) | Library & Search |
| :---: | :---: | :---: |
| <img src="screenshots/now_playing.png" width="270" alt="Now Playing Screen" /> | <img src="screenshots/rhythm_mode.png" width="270" alt="Rhythm Mode Screen" /> | <img src="screenshots/library.png" width="270" alt="Library Screen" /> |
| *Real-time wave visualizer, mood chips, fluid scrubber, and quick controls* | *4-lane beat-reactive falling tiles, multi-touch hold tiles, and combo counter* | *Fast unified search, multi-select batch bar, mood tags, and persistent mini-player* |

<br />

| Listening Insights & Wrapped | Playback & Customization |
| :---: | :---: |
| <img src="screenshots/listening_insights.png" width="340" alt="Listening Insights Screen" /> | <img src="screenshots/playback_settings.png" width="340" alt="Playback Settings Screen" /> |
| *Listening duration, total plays, vibe profile breakdown, and top songs* | *Crossfade slider, seek step chips, rhythm difficulty, and full-screen toggle* |

---

## 🚀 Key Features

### 🎵 Audiophile Playback Engine
- **Seamless Transitions:** Gapless playback and customizable crossfade ($1\text{s} - 10\text{s}$) with smooth audio fading.
- **Speed & Independent Pitch:** Adjust playback speed ($0.5\times - 2.0\times$) and shift musical pitch without altering playback tempo.
- **Skip Silence:** Intelligently skips silent gaps in recordings and acoustic tracks.
- **Equalizer & Preamp Loudness:** 5-band frequency equalizer with custom presets and hardware-backed loudness gain booster (`AndroidLoudnessEnhancer`).
- **Sleep Timer:** Sleep timer with gentle fade-out and customizable countdown durations.

### 🎮 Rhythm Mode (Gamified Music Player)
- **Beat-Reactive Gameplay:** Real-time spectral onset detection analyzes frequency flux and spawns rhythmic beat tiles across 4 balanced lanes.
- **Tap-and-Hold Tiles:** Sustained beats ($\ge 280\text{ ms}$) generate elongated hold tiles. Hold with multi-touch tracking to trigger animated electric coronas, white-hot laser contact cores, and continuous hold tick points.
- **Difficulty Tiers:** Quick-select `Easy`, `Medium`, and `Hard` difficulty scaling tile fall speed, onset sensitivity thresholds, and refractory cooldowns.
- **Full-Screen & Half-Screen Views:** Toggle between full-screen mode (tiles cascade from the very top edge behind a transparent AppBar) and half-screen mode (artwork panel anchored on top).
- **Zero Phantom Beats:** Frequency-tilt compensation and energy-gated silence suppression keep silent intros and fading outros free of premature or trailing tiles.

### 🎨 Reactive Audio Visualizers
- **7 Waveform Styles:** Bars, Wave, Mirrored, Circular ring, Line, and Block visualizers.
- **Real-Time Capture:** Optional hardware capture via `android.media.audiofx.Visualizer` calibrated with treble-tilt compensation to ensure balanced activity across both low-end kick frequencies and high-end melodies.
- **Custom Color Theming:** Dynamically follows your selected theme palette with customizable visualizer color overrides.

### 🌈 Mood & Vibe Intelligence
- **Vibe Tagging:** Tag tracks with energetic, emotional, or situational vibe tags (Chill, Energetic, Somber, Happy, Motivation).
- **Vibe Blender (Smart Mix Builder):** Combine multiple vibes using Boolean matching (`ANY` / `ALL`), exclude unwanted vibes, filter favorites, and instantly launch a blended queue or export to a playlist.
- **Instant Preview Clips:** Quick 30-second highlight auditioning for rapid mood discovery.

### 📊 Listening Insights & "Your Vibe Wrapped"
- **Personal Listening Analytics:** Track total plays, cumulative listening time, liked track counts, and tagged song percentages.
- **Vibe Profile:** Visual distribution bar illustrating your mood listening tendencies over time.
- **Top Tracks & Artists:** Leaderboards ranking your most-played songs, favorite artists, and Rhythm Mode high scores.

### 📑 Lyrics & Metadata Tagging
- **Synchronized Lyrics (`.lrc`):** Live synced lyrics highlighting and tap-to-seek, with automatic sidecar file discovery and fallback to unsynced lyrics.
- **Tag Editor:** Direct ID3 tag editing for track titles, artists, albums, and embedded lyrics persisted straight to SQLite.

### 📱 Android Home Screen Widget & Notifications
- **Home Screen Media Widget:** Native Android widget displaying active track artwork, title, artist, and play/pause/skip controls.
- **Media Notification:** Lock screen and system shade integration with responsive seek scrubbing, favorite button, and transport controls.

### 🛡️ Library Protection & Resilience
- **Smart Folder Filtering:** Exclude voice notes, ringtones, and call recordings with minimum duration thresholds and folder-specific filters.
- **Self-Healing Relinker:** Gracefully flags missing or moved files and automatically relocates and reconnects them across storage changes.
- **Complete Backup & Restore:** Export and restore playlists, favorites, vibes, and application preferences as portable JSON backups.

---

## 🏗️ Architecture & Tech Stack

Zivybb is built according to **Clean Architecture** and strict reactive programming patterns:

```
lib/
├── core/                  # Services, themes, constants, design tokens
│   ├── services/          # AudioVisualizerService, HomeWidgetService, Native bridges
│   └── theme/             # Aurora, Velvet, Emerald, Cyberpunk theme schemes
├── data/                  # Data layer: SQLite (Drift), DAOs, Repositories
│   ├── datasources/       # AppDatabase (Drift SQLite, schema v20)
│   ├── models/            # AppSettings, Song, VibeTag, Playlist
│   └── repositories/      # Settings, Song, Playlist, Backup, GameScore repos
├── features/              # Feature-first modular presentation & application layer
│   ├── discovery/         # Song discovery & artist recommendations
│   ├── equalizer/         # Equalizer presets, loudness boost, audio FX
│   ├── game/              # Rhythm Mode: BeatDetector, GameClock, RhythmTilePainter
│   ├── library/           # Songs, playlists, folders, batch multi-select bar
│   ├── lyrics/            # LRC parsing, synced lyrics presentation
│   ├── playback/          # AudioPlayerService, PlaybackController, NowPlayingScreen
│   ├── playlist/          # Playlist management, VibeBlender smart mix builder
│   ├── settings/          # Grouped settings, theme customization, folder filters
│   ├── stats/             # Listening Insights dashboard & analytics
│   └── visualizer/        # WaveVisualizer, VisualizerMath, FFT tilt correction
└── shared/                # Reusable widgets: SongArtwork, MiniPlayer, ZivybbLogo
```

### Core Technologies
- **Flutter & Dart:** UI framework with compile-time type safety.
- **Riverpod:** Predictable, reactive state management using code generation and stream providers.
- **Drift (SQLite):** Strongly typed local database with relational schemas and versioned migrations.
- **just_audio & audio_service:** Robust background audio playback powered by Android's ExoPlayer.
- **Android Platform Channels & JNI:** Custom Kotlin bridges (`AudioVisualizerBridge.kt`, `ZivybbHomeWidgetProvider.kt`) for direct audio capture and native widget communication.

---

## 🔒 Audio Visualizer & Permissions

Zivybb is privacy-first:
- By default, visualizers run on a **deterministic simulated waveform** generated from track properties.
- When enabling **React to real audio** (*Settings → Theme → Theme Customization*), the app reads frequency bands from the active audio session via Android's `android.media.audiofx.Visualizer`.
- Android groups this API under the `RECORD_AUDIO` manifest permission because the audio session output is observable.

> [!NOTE]
> **Zivybb never records audio and never opens your device microphone.** The permission exists solely to read frequency levels from its own playback. If permission is declined, the visualizer automatically falls back to simulated mode with zero degradation of core functionality.

---

## 🎨 Brand Identity

The Zivybb mark is a gradient **Z** whose descending diagonal and dynamic kicked-up tail simultaneously form a **V** (Vibe).
- `assets/images/zivybb_logo.png` — Bare vector-rendered mark on transparency.
- `assets/images/zivybb_icon.png` — Adaptive launcher tile asset.
- Automatically resized and packaged into all Android launcher resolutions via [`tool/generate_icons.dart`](tool/generate_icons.dart).

---

## 🛠️ Getting Started

### Prerequisites
- [Flutter SDK](https://flutter.dev/docs/get-started/install) (`>= 3.24.0`)
- [Android SDK](https://developer.android.com/studio) (`API level 26+`)
- Java JDK 21

### Installation & Run

1. **Clone the repository:**
   ```bash
   git clone https://github.com/iamlespa/Zivybb-Music-Player.git
   cd Zivybb-Music-Player
   ```

2. **Install Flutter dependencies:**
   ```bash
   flutter pub get
   ```

3. **Run code generation (Drift & Riverpod):**
   ```bash
   dart run build_runner build --delete-conflicting-outputs
   ```

4. **Run the test suite:**
   ```bash
   flutter test
   ```

5. **Build and install on Android device:**
   ```bash
   flutter run -d <your-device-id>
   ```

### Building a Signed Release APK / App Bundle

1. Place your keystore in `android/key.properties` (see [`android/key.properties.example`](android/key.properties.example)).
2. Build the bundle:
   ```bash
   flutter build appbundle --release
   ```

---

## 📚 Project Documentation

Detailed technical and product documentation is available in the [`docs/`](docs) directory:

| Document | Purpose |
|---|---|
| [`README_TASKS.md`](README_TASKS.md) | Active sprint tracker, build milestones, and task checklists |
| [`CHANGELOG.md`](CHANGELOG.md) | Chronological release history and version notes |
| [`docs/Architecture-Overview.md`](docs/Architecture-Overview.md) | Layered system architecture, state flow, and persistence |
| [`docs/Screens.md`](docs/Screens.md) | Comprehensive catalog of all 15 app screens and navigation flows |
| [`docs/Interface-Design-Brand-Guide.md`](docs/Interface-Design-Brand-Guide.md) | Design tokens, color system, typography, and component styling |
| [`docs/Coding-Standards.md`](docs/Coding-Standards.md) | Architectural rules, naming conventions, and testing guidelines |
| [`docs/Entity-Diagrams-UML.md`](docs/Entity-Diagrams-UML.md) | Drift SQLite relational schema diagrams and sequence flows |
| [`docs/Folder-Structure.md`](docs/Folder-Structure.md) | Codebase file organization and directory guide |
| [`docs/Testing-Strategy.md`](docs/Testing-Strategy.md) | Unit, widget, and platform test specifications |
| [`docs/SRS.md`](docs/SRS.md) | Complete software requirements specification |

---

## 🗺️ Roadmap & Milestones

- [x] **v1.0.0 – v1.5.0:** Core playback engine, Drift database, playlist management, basic mood tags, and initial UI.
- [x] **v1.6.0 – v1.10.0:** Play next/queue management, multi-select batch actions, speed/pitch/loudness boost, synced `.lrc` lyrics viewer, and Vibe Blender.
- [x] **v1.11.0 – v1.12.0:** Listening Insights analytics dashboard and Android Home Screen Media Widget.
- [x] **v1.13.0 – v1.15.0:** Rhythm Mode overhaul with difficulty levels, full-screen mode, hold tiles with laser/corona VFX, and in-app version/build display with About dialog in Settings.
- [ ] **v1.16.0+ (Upcoming):** Cloud playlist sync/export, sleep timer shake-to-extend, and Android Auto support.

---

## 📄 License

Proprietary — All rights reserved. Created and maintained by Lespa.
