import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zivybb/core/services/audio_handler.dart';
import 'package:zivybb/core/services/audio_player_service.dart';
import 'package:zivybb/core/services/media_scanner_service.dart';
import 'package:zivybb/data/datasources/app_database.dart';
import 'package:zivybb/data/models/song.dart';
import 'package:zivybb/data/repositories/song_repository.dart';
import 'package:zivybb/features/playback/application/playback_controller.dart';

import 'support/fake_scanner.dart';

class _FakeAudioPlayerService implements AudioPlayerService {
  final positionController = StreamController<Duration>.broadcast();
  final durationController = StreamController<Duration?>.broadcast();
  final playingController = StreamController<bool>.broadcast();
  final currentIndexController = StreamController<int?>.broadcast();
  final playbackErrorController = StreamController<int>.broadcast();

  double lastSpeed = 1.0;
  Duration lastSeek = Duration.zero;

  @override
  Stream<Duration> get positionStream => positionController.stream;

  @override
  Stream<Duration?> get durationStream => durationController.stream;

  @override
  Stream<bool> get playingStream => playingController.stream;

  @override
  Stream<int?> get currentIndexStream => currentIndexController.stream;

  @override
  Stream<int> get playbackErrorIndexStream => playbackErrorController.stream;

  @override
  Future<void> loadQueue(List<Song> songs, {int initialIndex = 0}) async {
    currentIndexController.add(initialIndex);
  }

  @override
  Future<void> play() async {
    playingController.add(true);
  }

  @override
  Future<void> pause() async {
    playingController.add(false);
  }

  @override
  Future<void> seek(Duration position) async {
    lastSeek = position;
    positionController.add(position);
  }

  @override
  Future<void> setSpeed(double speed) async {
    lastSpeed = speed;
  }

  @override
  Future<void> setCrossfadeSettings({
    required bool enabled,
    required Duration duration,
  }) async {}

  @override
  Future<void> disableEqualizer() async {}

  @override
  Future<void> dispose() async {
    await positionController.close();
    await durationController.close();
    await playingController.close();
    await currentIndexController.close();
    await playbackErrorController.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late AppDatabase database;
  late _FakeAudioPlayerService fakePlayer;
  late ProviderContainer container;

  const songA = Song(
    id: 'song-1',
    filePath: '/music/a.mp3',
    title: 'Original Title',
    artist: 'Original Artist',
    album: 'Original Album',
    duration: Duration(minutes: 3),
  );

  setUp(() async {
    database = AppDatabase.connect(NativeDatabase.memory());
    await database.into(database.songs).insert(songA.toCompanion());
    fakePlayer = _FakeAudioPlayerService();
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        mediaScannerServiceProvider.overrideWithValue(FakeScanner()),
        audioPlayerServiceProvider.overrideWithValue(fakePlayer),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await database.close();
  });

  test(
    'ZivybbAudioHandler broadcasts speed changes, seek jumps, and live tag edits',
    () async {
      final handler = container.read(audioHandlerProvider);
      final controller = container.read(playbackControllerProvider.notifier);

      await controller.playQueue(const [songA], startIndex: 0);
      await Future<void>.delayed(Duration.zero);

      expect(handler.mediaItem.value?.title, 'Original Title');
      expect(handler.playbackState.value.speed, 1.0);

      // 1. Changing playback speed updates the broadcast speed in audio_service.
      await controller.setSpeed(1.5);
      await Future<void>.delayed(Duration.zero);
      expect(handler.playbackState.value.speed, 1.5);

      // 2. Seeking in-app (discontinuous position jump > 2s) updates updatePosition.
      await controller.seek(const Duration(seconds: 45));
      await Future<void>.delayed(Duration.zero);
      expect(
        handler.playbackState.value.updatePosition,
        const Duration(seconds: 45),
      );

      // 3. Editing tags in SongRepository updates the notification MediaItem live.
      await container
          .read(songRepositoryProvider)
          .updateMetadata(
            songA.id,
            title: 'Edited Title',
            artist: 'Edited Artist',
            album: 'Edited Album',
          );
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(handler.mediaItem.value?.title, 'Edited Title');
      expect(handler.mediaItem.value?.artist, 'Edited Artist');
      expect(handler.mediaItem.value?.album, 'Edited Album');
    },
  );
}
