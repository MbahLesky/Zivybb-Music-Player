import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zivybb/core/services/audio_player_service.dart';
import 'package:zivybb/core/services/media_scanner_service.dart';
import 'package:zivybb/data/datasources/app_database.dart';
import 'package:zivybb/data/models/song.dart';
import 'package:zivybb/features/discovery/application/discovery_controller.dart';
import 'package:zivybb/features/discovery/presentation/song_discovery_screen.dart';
import 'package:zivybb/features/library/application/library_controller.dart';
import 'package:zivybb/features/playback/application/playback_controller.dart';

import 'support/fake_scanner.dart';

class _EmptyDiscoveryController extends DiscoveryController {
  @override
  Future<List<Song>> build() async => const [];
}

class _NoopAudioPlayerService implements AudioPlayerService {
  @override
  Stream<Duration> get positionStream => const Stream.empty();

  @override
  Stream<Duration?> get durationStream => const Stream.empty();

  @override
  Stream<bool> get playingStream => const Stream.empty();

  @override
  Stream<int?> get currentIndexStream => const Stream.empty();

  @override
  Stream<int> get playbackErrorIndexStream => const Stream.empty();

  @override
  Future<void> setCrossfadeSettings({
    required bool enabled,
    required Duration duration,
  }) async {}

  @override
  Future<void> disableEqualizer() async {}

  @override
  Future<void> dispose() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  Future<void> insertSong(
    AppDatabase database, {
    required String id,
    required String artist,
    int playCount = 0,
    bool isLiked = false,
    bool isMissing = false,
  }) {
    return database
        .into(database.songs)
        .insert(
          SongsCompanion.insert(
            id: id,
            filePath: '/music/$id.mp3',
            title: 'Title $id',
            artist: artist,
            album: 'Album',
            durationMs: 180000,
            playCount: Value(playCount),
            isLiked: Value(isLiked),
            isMissing: Value(isMissing),
          ),
        );
  }

  test(
    'DiscoveryController prioritizes lesser-played tracks from familiar artists',
    () async {
      final database = AppDatabase.connect(NativeDatabase.memory());
      addTearDown(database.close);

      await insertSong(
        database,
        id: 'fav-heavy',
        artist: 'Daft Punk',
        playCount: 20,
      );
      await insertSong(
        database,
        id: 'fav-deep-cut',
        artist: 'Daft Punk',
        playCount: 0,
      );
      await insertSong(
        database,
        id: 'other-1',
        artist: 'Unknown Artist',
        playCount: 0,
      );
      await insertSong(
        database,
        id: 'other-2',
        artist: 'Unknown Artist',
        playCount: 10,
      );

      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(database),
          mediaScannerServiceProvider.overrideWithValue(FakeScanner()),
        ],
      );
      addTearDown(container.dispose);

      final feed = await container.read(discoveryControllerProvider.future);
      expect(feed, isNotEmpty);
      // The first pick comes from the lesser-played half of familiar artists ('Daft Punk').
      expect(feed.first.id, 'fav-deep-cut');
    },
  );

  test(
    'DiscoveryController automatically refreshes when an initially empty library is populated',
    () async {
      final database = AppDatabase.connect(NativeDatabase.memory());
      addTearDown(database.close);

      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(database),
          mediaScannerServiceProvider.overrideWithValue(FakeScanner()),
        ],
      );
      addTearDown(container.dispose);

      final initial = await container.read(discoveryControllerProvider.future);
      expect(initial, isEmpty);

      await insertSong(database, id: 'new-1', artist: 'Board of Canada');
      await Future<void>.delayed(const Duration(milliseconds: 50));

      final updated = await container.read(discoveryControllerProvider.future);
      expect(updated.map((s) => s.id).toList(), ['new-1']);
    },
  );

  testWidgets(
    'SongDiscoveryScreen displays an empty-library message when no songs are scanned yet',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            audioPlayerServiceProvider.overrideWithValue(
              _NoopAudioPlayerService(),
            ),
            libraryStreamProvider.overrideWith((ref) => Stream.value(const [])),
            discoveryControllerProvider.overrideWith(
              _EmptyDiscoveryController.new,
            ),
          ],
          child: const MaterialApp(home: SongDiscoveryScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.textContaining('No songs in your library yet'),
        findsOneWidget,
      );
    },
  );
}
