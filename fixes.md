# Completed Fixes

## 1. Performance Bottlenecks & UI Lag

- [x] **1.1 Full-Screen Rebuilds on Every Playback Position Tick (~5–10+ Hz)**
  - Scoped `playbackControllerProvider` watches using `.select(...)` in `NowPlayingScreen`, `_MediaCenterpiece`, `_TransportSection`, `_ProgressSlider`, `MiniPlayer`, `WaveVisualizer`, `visualizer_source_controller.dart`, `QueueScreen`, `FullScreenVisualizerScreen`, and `NowPlayingMoreSheet` so widgets only rebuild when their specific dependencies change.
- [x] **1.2 Artwork Flicker & Platform Channel Spam**
  - Enabled `keepOldArtwork: true` on `QueryArtworkWidget` in `SongArtwork` to prevent placeholder flashes and redundant platform channel artwork reloads during widget rebuilds.
