import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path/path.dart' as p;
import 'package:zivybb/core/services/audio_player_service.dart';
import 'package:zivybb/core/theme/adaptive_theme.dart';
import 'package:zivybb/core/theme/app_theme.dart';
import 'package:zivybb/core/utils/duration_format.dart';
import 'package:zivybb/data/datasources/app_database.dart';
import 'package:zivybb/data/models/app_settings.dart';
import 'package:zivybb/data/models/equalizer_preset.dart';
import 'package:zivybb/data/models/song.dart';
import 'package:zivybb/data/repositories/backup_repository.dart';
import 'package:zivybb/data/repositories/equalizer_preset_repository.dart';
import 'package:zivybb/data/repositories/game_score_repository.dart';
import 'package:zivybb/data/repositories/playback_session_repository.dart';
import 'package:zivybb/data/repositories/playlist_repository.dart';
import 'package:zivybb/data/repositories/settings_repository.dart';
import 'package:zivybb/data/repositories/song_repository.dart';
import 'package:zivybb/data/repositories/vibe_tag_repository.dart';
import 'package:zivybb/features/library/application/library_view_controller.dart';
import 'package:zivybb/features/library/presentation/library_view_sheet.dart';
import 'package:zivybb/features/library/presentation/listening_stats_screen.dart';
import 'package:zivybb/features/playback/application/lyrics_parser.dart';
import 'package:zivybb/features/playback/application/playback_controller.dart';
import 'package:zivybb/features/playback/presentation/queue_screen.dart';

import 'support/fake_playback.dart';
import 'support/fake_scanner.dart';

class _MinimalAudioPlayer implements AudioPlayer {
  final _errors = Stream<PlayerException>.empty();
  final _pos = Stream<Duration>.empty();
  final _dur = Stream<Duration?>.empty();
  final _playing = Stream<bool>.empty();
  final _index = Stream<int?>.empty();
  final _state = Stream<PlayerState>.empty();
  final _session = Stream<int?>.empty();

  final List<AudioSource> sources = [];
  int? _currentIndex = 0;

  @override
  Stream<PlayerException> get errorStream => _errors;
  @override
  Stream<Duration> get positionStream => _pos;
  @override
  Stream<Duration?> get durationStream => _dur;
  @override
  Stream<bool> get playingStream => _playing;
  @override
  Stream<int?> get currentIndexStream => _index;
  @override
  Stream<PlayerState> get playerStateStream => _state;
  @override
  Stream<int?> get androidAudioSessionIdStream => _session;
  @override
  int? get androidAudioSessionId => null;
  @override
  bool get playing => false;
  @override
  Duration get position => Duration.zero;
  @override
  Duration? get duration => const Duration(minutes: 3);
  @override
  int? get currentIndex => _currentIndex;
  @override
  bool get shuffleModeEnabled => false;
  @override
  ProcessingState get processingState => ProcessingState.ready;

  @override
  Future<Duration?> setAudioSources(
    List<AudioSource> children, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
    ShuffleOrder? shuffleOrder,
  }) async {
    sources
      ..clear()
      ..addAll(children);
    _currentIndex = initialIndex;
    return duration;
  }

  @override
  Future<Duration?> setAudioSource(
    AudioSource source, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
  }) async {
    sources
      ..clear()
      ..add(source);
    return duration;
  }

  @override
  Future<void> moveAudioSource(int currentIndex, int newIndex) async {
    final item = sources.removeAt(currentIndex);
    sources.insert(newIndex, item);
  }

  @override
  Future<void> removeAudioSourceAt(int index) async {
    sources.removeAt(index);
  }

  @override
  Future<void> pause() async {}
  @override
  Future<void> play() async {}
  @override
  Future<void> seek(Duration? position, {int? index}) async {
    if (index != null) _currentIndex = index;
  }

  @override
  Future<void> setVolume(double volume) async {}
  @override
  Future<void> setSpeed(double speed) async {}
  @override
  Future<void> dispose() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Remembers whether it is playing and holds each load until released, so a
/// test can act while a track change is still in progress.
class _SlowAudioPlayer extends _MinimalAudioPlayer {
  static Completer<void>? gate;
  static final all = <_SlowAudioPlayer>[];

  _SlowAudioPlayer() {
    all.add(this);
  }

  bool _isPlaying = false;
  final _changes = StreamController<bool>.broadcast(sync: true);

  void _set(bool playing) => _changes.add(_isPlaying = playing);

  @override
  bool get playing => _isPlaying;
  @override
  Stream<bool> get playingStream => Stream.multi((listener) {
    listener.add(_isPlaying);
    final sub = _changes.stream.listen(listener.add);
    listener.onCancel = sub.cancel;
  });
  @override
  Future<void> play() async => _set(true);
  @override
  Future<void> pause() async => _set(false);

  @override
  Future<Duration?> setAudioSource(
    AudioSource source, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
  }) async {
    await gate?.future;
    return super.setAudioSource(source);
  }
}

/// Fails to load the way just_audio does when Android won't create the
/// player's equalizer: every track, until the player is replaced.
class _BrokenEffectsPlayer extends _SlowAudioPlayer {
  @override
  Future<Duration?> setAudioSource(
    AudioSource source, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
  }) async => throw PlatformException(
    code: 'error',
    message: 'AudioEffect: set/get parameter error',
    stacktrace: 'at android.media.audiofx.Equalizer.<init>',
  );
}

Song _song(String id, {String? filePath, String artist = 'Artist'}) => Song(
  id: id,
  filePath: filePath ?? '/music/$id.mp3',
  title: 'Title $id',
  artist: artist,
  album: 'Album',
  duration: const Duration(minutes: 3),
);

void main() {
  group('AudioPlayerService queue safety & URIs', () {
    test('audioUriForPath preserves content:// URIs and wraps file paths', () {
      expect(
        audioUriForPath('content://media/external/video/media/42').toString(),
        'content://media/external/video/media/42',
      );
      expect(audioUriForPath('/music/song.mp3').scheme, 'file');
    });

    test(
      'loadQueue defensively copies unmodifiable queues and handles empty',
      () async {
        final player = _MinimalAudioPlayer();
        final service = AudioPlayerService(player: player);
        addTearDown(service.dispose);

        await service.loadQueue(
          List<Song>.unmodifiable([_song('a'), _song('b')]),
          initialIndex: 0,
        );
        await expectLater(service.moveQueueItem(0, 1), completes);
        await expectLater(service.removeQueueItem(0), completes);
        await expectLater(service.loadQueue(const []), completes);
      },
    );

    test(
      'moveQueueItem and removeQueueItem track duplicate occurrences by index',
      () async {
        final indices = <int?>[];
        final service = AudioPlayerService(
          player: _MinimalAudioPlayer(),
          fadePlayerFactory: _MinimalAudioPlayer.new,
        );
        addTearDown(service.dispose);
        final sub = service.currentIndexStream.listen(indices.add);
        addTearDown(sub.cancel);

        await service.setCrossfadeSettings(
          enabled: true,
          duration: const Duration(seconds: 3),
        );
        // Queue: [A(0), B(1), A(2)] with the second A playing (index 2).
        await service.loadQueue([
          _song('a'),
          _song('b'),
          _song('a'),
        ], initialIndex: 2);

        // Moving A(0) past B to index 1 must keep the second A at index 2.
        await service.moveQueueItem(0, 1);
        await Future<void>.delayed(Duration.zero);
        expect(indices.last, 2);

        // Removing B(0) shifts the second A from index 2 down to index 1.
        await service.removeQueueItem(0);
        await Future<void>.delayed(Duration.zero);
        expect(indices.last, 1);
      },
    );
  });

  group('skipping quickly with crossfade on', () {
    late AudioPlayerService service;

    setUp(() async {
      _SlowAudioPlayer.gate = null;
      _SlowAudioPlayer.all.clear();
      service = AudioPlayerService(
        player: _MinimalAudioPlayer(),
        fadePlayerFactory: _SlowAudioPlayer.new,
      );
      await service.setCrossfadeSettings(
        enabled: true,
        duration: const Duration(seconds: 3),
      );
      await service.loadQueue([_song('a'), _song('b'), _song('c')]);
      await service.play();
    });
    tearDown(() => service.dispose());

    /// The tracks playing now, by file name.
    List<String> playing() => [
      for (final player in _SlowAudioPlayer.all)
        if (player.playing)
          (player.sources.single as UriAudioSource).uri.pathSegments.last,
    ];

    Future<void> skipTwice({Future<void> Function()? during}) async {
      final gate = _SlowAudioPlayer.gate = Completer<void>();
      final first = service.seekToNext();
      await pumpEventQueue();
      final second = service.seekToNext();
      await pumpEventQueue();
      await during?.call();
      gate.complete();
      await Future.wait([first, second]);
    }

    test('keeps playing, on the last track asked for', () async {
      await skipTwice();
      expect(playing(), ['c.mp3']);
    });

    test('stays paused if paused while the track loads', () async {
      await skipTwice(during: service.pause);
      expect(playing(), isEmpty);
      await service.play();
      expect(playing(), ['c.mp3']);
    });

    test('never reports a pause that is only the track changing', () async {
      final reported = <bool>[];
      final sub = service.playingStream.listen(reported.add);
      addTearDown(sub.cancel);
      await skipTwice();
      await pumpEventQueue();
      expect(reported, everyElement(isTrue));
    });

    test('reports a pause made while the track changes', () async {
      final reported = <bool>[];
      final sub = service.playingStream.listen(reported.add);
      addTearDown(sub.cancel);
      await skipTwice(
        during: () async {
          await service.pause();
          await pumpEventQueue();
          expect(reported.last, isFalse);
        },
      );
      await pumpEventQueue();
      expect(reported.last, isFalse);
    });

    test('a skip while paused does not start playback', () async {
      await service.pause();
      await skipTwice();
      expect(playing(), isEmpty);
    });
  });

  group('a crossfade player whose equalizer cannot be created', () {
    for (final failures in [1, 2]) {
      test('is replaced, and the track still plays (x$failures)', () async {
        _SlowAudioPlayer.gate = null;
        _SlowAudioPlayer.all.clear();
        var created = 0;
        final service = AudioPlayerService(
          player: _MinimalAudioPlayer(),
          // The first player works; the second and its replacements are the
          // ones that fail.
          fadePlayerFactory: () {
            created++;
            return created > 1 && created <= 1 + failures
                ? _BrokenEffectsPlayer()
                : _SlowAudioPlayer();
          },
        );
        addTearDown(service.dispose);
        final errors = <int>[];
        final sub = service.playbackErrorIndexStream.listen(errors.add);
        addTearDown(sub.cancel);
        await service.setCrossfadeSettings(
          enabled: true,
          duration: const Duration(seconds: 3),
        );
        await service.loadQueue([_song('a'), _song('b'), _song('c')]);
        await service.play();

        await service.seekToNext();
        await pumpEventQueue();

        expect(errors, isEmpty, reason: 'the file was never the problem');
        final playing = _SlowAudioPlayer.all.where((p) => p.playing).toList();
        expect(playing, hasLength(1));
        expect(
          (playing.single.sources.single as UriAudioSource).uri.path,
          '/music/b.mp3',
        );
      });
    }
  });

  group('Song.copyWith nullable clearing', () {
    test(
      'explicitly passing null clears lyrics, lastPlayedAt, and dateAdded',
      () {
        final now = DateTime(2026, 11, 25);
        final song = Song(
          id: '1',
          filePath: '/music/1.mp3',
          title: 'T',
          artist: 'A',
          album: 'Al',
          duration: const Duration(minutes: 3),
          lyrics: '[00:01.00] Hello',
          lastPlayedAt: now,
          dateAdded: now,
        );

        final untouched = song.copyWith(title: 'T2');
        expect(untouched.lyrics, '[00:01.00] Hello');
        expect(untouched.lastPlayedAt, now);
        expect(untouched.dateAdded, now);

        final cleared = song.copyWith(
          lyrics: null,
          lastPlayedAt: null,
          dateAdded: null,
        );
        expect(cleared.lyrics, isNull);
        expect(cleared.lastPlayedAt, isNull);
        expect(cleared.dateAdded, isNull);
      },
    );

    test('displayArtist and displaySubtitle normalize <unknown> tags', () {
      final unknown = _song('u', artist: '<unknown>').copyWith(album: 'Muse');
      expect(unknown.displayArtist, 'Unknown Artist');
      expect(unknown.displaySubtitle, 'Muse');

      final bothUnknown = _song(
        'u2',
        artist: '<unknown>',
      ).copyWith(album: '<unknown>');
      expect(bothUnknown.displayAlbum, 'Unknown Album');
      expect(bothUnknown.displaySubtitle, 'Unknown Artist');

      final normal = _song('n', artist: 'Daft Punk').copyWith(album: 'Alive');
      expect(normal.displayArtist, 'Daft Punk');
      expect(normal.displaySubtitle, 'Daft Punk — Alive');
    });
  });

  group('Database resilience, indexes, chunking & relink', () {
    late AppDatabase database;

    setUp(() => database = AppDatabase.connect(NativeDatabase.memory()));
    tearDown(() => database.close());

    test('v21 creates expected secondary indexes', () async {
      final rows = await database
          .customSelect(
            "SELECT name FROM sqlite_master WHERE type = 'index' AND name LIKE 'idx_%'",
          )
          .get();
      final names = {for (final row in rows) row.read<String>('name')};
      expect(
        names,
        containsAll(<String>[
          'idx_songs_file_path',
          'idx_songs_is_liked',
          'idx_songs_is_missing',
          'idx_songs_is_video',
          'idx_song_vibes_vibe_tag_id',
          'idx_playlist_songs_song_id',
          'idx_playlists_source_vibe_tag_id',
          'idx_game_scores_high_score',
        ]),
      );
    });

    test(
      'deleteManyFromLibrary chunks beyond SQLite 999-parameter limit',
      () async {
        final repo = SongRepository(database: database, scanner: FakeScanner());
        final ids = [for (var i = 0; i < 1050; i++) 'song_$i'];
        await database.batch((batch) {
          batch.insertAll(database.songs, [
            for (final id in ids)
              SongsCompanion.insert(
                id: id,
                filePath: '/music/$id.mp3',
                title: id,
                artist: 'Artist',
                album: 'Album',
                durationMs: 180000,
              ),
          ]);
        });

        await expectLater(repo.deleteManyFromLibrary(ids), completes);
        expect(await repo.allSongs(), isEmpty);
      },
    );

    test('detectMissingFiles treats content:// URIs as present', () async {
      final repo = SongRepository(database: database, scanner: FakeScanner());
      await database
          .into(database.songs)
          .insert(
            SongsCompanion.insert(
              id: 'video:42',
              filePath: 'content://media/external/video/media/42',
              title: 'Clip',
              artist: 'Unknown Artist',
              album: 'Videos',
              durationMs: 60000,
              isVideo: const Value(true),
            ),
          );

      await repo.detectMissingFiles();
      final songs = await repo.allSongs();
      expect(songs.single.isMissing, isFalse);
    });

    test(
      'relink preserves lyrics, latest lastPlayedAt, and best game scores',
      () async {
        final songRepo = SongRepository(
          database: database,
          scanner: FakeScanner(),
        );
        final scoreRepo = GameScoreRepository(database: database);
        final earlier = DateTime(2026, 1, 1);
        final later = DateTime(2026, 6, 1);

        await database
            .into(database.songs)
            .insert(
              SongsCompanion.insert(
                id: 'old',
                filePath: '/old/a.mp3',
                title: 'A',
                artist: 'Artist',
                album: 'Album',
                durationMs: 180000,
                isMissing: const Value(true),
                lastPlayedAt: Value(earlier),
              ),
            );
        await database
            .into(database.songs)
            .insert(
              SongsCompanion.insert(
                id: 'dup',
                filePath: '/new/a.mp3',
                title: 'A',
                artist: 'Artist',
                album: 'Album',
                durationMs: 180000,
                lyrics: const Value('[00:01.00] Saved line'),
                lastPlayedAt: Value(later),
              ),
            );
        await scoreRepo.recordRun('old', score: 100, maxCombo: 5);
        await scoreRepo.recordRun('dup', score: 450, maxCombo: 22);

        await songRepo.relink('old', '/new/a.mp3');

        final merged = (await songRepo.allSongs()).single;
        expect(merged.id, 'old');
        expect(merged.lyrics, '[00:01.00] Saved line');
        expect(merged.lastPlayedAt, later);

        final mergedScore = await scoreRepo.scoreFor('old');
        expect(mergedScore.highScore, 450);
        expect(mergedScore.maxCombo, 22);
        expect(mergedScore.playCount, 2);
      },
    );

    test(
      'SettingsRepository, EqualizerPreset, and PlaybackSession tolerate corrupt DB values',
      () async {
        await database.customStatement(
          "INSERT INTO settings (id, manual_theme_override, visualizer_style) "
          "VALUES ('default', 'futureMode', 'futureStyle')",
        );
        final settings = await SettingsRepository(
          database: database,
        ).currentSettings();
        expect(settings.manualThemeOverride, isNull);
        expect(settings.visualizerStyle, VisualizerStyle.bars);

        final preset = EqualizerPreset.fromRow(
          const EqualizerPresetRow(
            id: 'bad',
            name: 'Bad',
            bandLevelsJson: '{not-a-list',
          ),
        );
        expect(preset.bandGains, isEmpty);

        await database.customStatement(
          "INSERT INTO playback_sessions (id, song_ids_json) "
          "VALUES ('default', 'corrupt-json')",
        );
        final session = await PlaybackSessionRepository(
          database: database,
        ).load();
        expect(session!.songIds, isEmpty);
      },
    );

    test(
      'BackupRepository validates structure atomically and round-trips lyrics',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'zivybb_bk_test_',
        );
        addTearDown(() => tempDir.delete(recursive: true));

        final songs = SongRepository(
          database: database,
          scanner: FakeScanner(),
        );
        final playlists = PlaylistRepository(database: database);
        final settings = SettingsRepository(database: database);
        final vibes = VibeTagRepository(database: database);
        final eq = EqualizerPresetRepository(database: database);
        final backups = BackupRepository(
          database: database,
          songRepository: songs,
          playlistRepository: playlists,
          settingsRepository: settings,
          vibeTagRepository: vibes,
          equalizerPresetRepository: eq,
          gameScoreRepository: GameScoreRepository(database: database),
        );

        await database
            .into(database.songs)
            .insert(
              SongsCompanion.insert(
                id: 's1',
                filePath: '/music/lyrics_only.mp3',
                title: 'Lyric Track',
                artist: 'Artist',
                album: 'Album',
                durationMs: 180000,
                lyrics: const Value('[00:05.00] Remember me'),
              ),
            );

        // Invalid payload rejects upfront with FormatException and touches nothing.
        await settings.setThemeSeedColor('#112233');
        await expectLater(
          backups.restoreFromJsonData({
            'settings': {'themeSeedColorHex': '#FFFFFF'},
            'songs': 'not-a-list',
          }),
          throwsFormatException,
        );
        expect((await settings.currentSettings()).themeSeedColorHex, '#112233');

        // Lyrics round-trip via restoreFromJsonData even without like/vibe state.
        final tagged = await songs.taggedOrLikedSongs(const {});
        expect(tagged.map((s) => s.id), ['s1']);

        await songs.updateLyrics('s1', null);
        expect((await songs.allSongs()).single.lyrics, isNull);

        final fakeBackupFile = File(p.join(tempDir.path, 'bk.json'));
        await fakeBackupFile.writeAsString(
          '{"version":5,"songs":[{"filePath":"/music/lyrics_only.mp3","isLiked":false,"vibeTagIds":[],"lyrics":"[00:05.00] Remember me"}]}',
        );
        await backups.restoreFromFile(fakeBackupFile, recordToHistory: false);
        expect(
          (await songs.allSongs()).single.lyrics,
          '[00:05.00] Remember me',
        );
      },
    );

    test(
      'PlaylistRepository.addSongs and VibeTagRepository.batchUpdateSongVibe work in batch',
      () async {
        final playlists = PlaylistRepository(database: database);
        final vibes = VibeTagRepository(database: database);
        await vibes.ensureSeeded();
        for (final id in const ['1', '2', '3']) {
          await database
              .into(database.songs)
              .insert(
                SongsCompanion.insert(
                  id: id,
                  filePath: '/music/$id.mp3',
                  title: id,
                  artist: 'Artist',
                  album: 'Album',
                  durationMs: 120000,
                ),
              );
        }

        final pl = await playlists.createPlaylist('Batch');
        await playlists.addSongs(pl.id, const ['1', '2', '2', '3']);
        final allManual = await playlists.allManualPlaylistsWithSongs();
        expect(allManual.single.songs.map((s) => s.id), ['1', '2', '3']);

        await vibes.batchUpdateSongVibe(
          const ['1', '2', '3'],
          'chill',
          add: true,
        );
        expect((await vibes.allSongVibeIds()).keys.toSet(), {'1', '2', '3'});

        await vibes.batchUpdateSongVibe(const ['1', '3'], 'chill', add: false);
        expect((await vibes.allSongVibeIds()).keys.toSet(), {'2'});
      },
    );
  });

  group('Lyrics offset, duration formatting, stats & theme', () {
    test('parseLyrics applies positive and negative [offset:] tags', () {
      final positive = parseLyrics(
        '[offset:500]\n[00:01.00] Early\n[00:00.20] Clamped',
      );
      expect(positive.lines[0].timestamp, Duration.zero);
      expect(positive.lines[1].timestamp, const Duration(milliseconds: 500));

      final negative = parseLyrics('[offset:-500]\n[00:01.00] Delayed');
      expect(
        negative.lines.single.timestamp,
        const Duration(milliseconds: 1500),
      );
    });

    test('formatTrackDuration renders H:MM:SS for hour-long tracks', () {
      expect(
        formatTrackDuration(const Duration(hours: 1, minutes: 5, seconds: 9)),
        '1:05:09',
      );
      expect(
        formatTrackDuration(const Duration(minutes: 3, seconds: 7)),
        '03:07',
      );
      expect(
        formatTrackDuration(
          const Duration(minutes: 3, seconds: 7),
          padMinutes: false,
        ),
        '3:07',
      );
    });

    test(
      'computeListeningStats groups artists case-insensitively and normalizes unknowns',
      () {
        final summary = computeListeningStats(
          songs: [
            _song('1', artist: 'Daft Punk').copyWith(playCount: 5),
            _song('2', artist: 'daft punk').copyWith(playCount: 3),
            _song('3', artist: '<unknown>').copyWith(playCount: 1),
            _song('4', artist: '').copyWith(playCount: 1),
          ],
          songVibeIds: const {},
          vibeTags: const [],
        );

        expect(summary.topArtists.first.artist, 'Daft Punk');
        expect(summary.topArtists.first.playCount, 8);
        expect(summary.topArtists.first.trackCount, 2);
        expect(summary.topArtists.last.artist, 'Unknown Artist');
        expect(summary.topArtists.last.trackCount, 2);
      },
    );

    test(
      'buildAppTheme picks legible dark onPrimary for very bright seeds',
      () {
        for (final seed in const [Color(0xFFFFFFFF), Color(0xFFFFEB3B)]) {
          final theme = buildAppTheme(
            brightness: Brightness.light,
            style: AppThemeStyle.minimal,
            seedColor: seed,
          );
          expect(theme.colorScheme.onPrimary, isNot(Colors.white));
        }
      },
    );

    test('durationUntilNextAdaptiveThemeBoundary targets 6 AM and 7 PM', () {
      expect(
        durationUntilNextAdaptiveThemeBoundary(DateTime(2026, 5, 1, 5, 0)),
        const Duration(hours: 1, seconds: 1),
      );
      expect(
        durationUntilNextAdaptiveThemeBoundary(DateTime(2026, 5, 1, 18, 0)),
        const Duration(hours: 1, seconds: 1),
      );
      expect(
        durationUntilNextAdaptiveThemeBoundary(DateTime(2026, 5, 1, 23, 0)),
        const Duration(hours: 7, seconds: 1),
      );
    });
  });

  group('Widget regressions', () {
    testWidgets(
      'QueueScreen renders duplicate songs without duplicate Key crash',
      (tester) async {
        final database = AppDatabase.connect(NativeDatabase.memory());
        addTearDown(database.close);
        final song = _song('dup');

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWithValue(database),
              playbackControllerProvider.overrideWith(
                () => FakePlaybackController(
                  initial: PlaybackState(queue: [song, song], currentIndex: 1),
                ),
              ),
            ],
            child: const MaterialApp(home: QueueScreen()),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text('Title dup'), findsNWidgets(2));

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 1));
      },
    );

    testWidgets(
      'LibraryViewSheet handles deleted vibeCategoryId without Dropdown assertion',
      (tester) async {
        final database = AppDatabase.connect(NativeDatabase.memory());
        addTearDown(database.close);
        await VibeTagRepository(database: database).ensureSeeded();

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWithValue(database),
              libraryViewProvider.overrideWith(
                (ref) => const LibraryView(vibeCategoryId: 'deleted-folder-id'),
              ),
            ],
            child: const MaterialApp(home: Scaffold(body: LibraryViewSheet())),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text('Vibe folder'), findsOneWidget);

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 1));
      },
    );
  });
}
