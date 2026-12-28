import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:zivybb/core/services/media_scanner_service.dart';
import 'package:zivybb/data/datasources/app_database.dart';
import 'package:zivybb/data/models/song.dart';
import 'package:zivybb/data/repositories/song_repository.dart';
import 'package:zivybb/features/playback/application/lyrics_parser.dart';

class _NoopScanner extends MediaScannerService {
  @override
  Future<List<Song>> scanLibrary({bool includeVideos = false}) async =>
      const [];
}

void main() {
  group('parseLyrics', () {
    test(
      'parses synchronized .lrc lines and computes activeIndexAt position',
      () {
        const raw = '''
[ar:Zivybb Artist]
[ti:Night Drive]
[00:05.50]First line of the song
[00:12.00][00:24.25]Chorus line repeated
[00:18.00]Second verse line
''';

        final parsed = parseLyrics(raw);
        expect(parsed.isSynced, isTrue);
        expect(parsed.lines.length, 4);
        expect(parsed.lines[0].text, 'First line of the song');
        expect(
          parsed.lines[0].timestamp,
          const Duration(seconds: 5, milliseconds: 500),
        );
        expect(parsed.lines[1].text, 'Chorus line repeated');
        expect(parsed.lines[1].timestamp, const Duration(seconds: 12));
        expect(parsed.lines[2].text, 'Second verse line');
        expect(parsed.lines[2].timestamp, const Duration(seconds: 18));
        expect(parsed.lines[3].text, 'Chorus line repeated');
        expect(
          parsed.lines[3].timestamp,
          const Duration(seconds: 24, milliseconds: 250),
        );

        expect(parsed.activeIndexAt(const Duration(seconds: 2)), -1);
        expect(parsed.activeIndexAt(const Duration(seconds: 6)), 0);
        expect(parsed.activeIndexAt(const Duration(seconds: 15)), 1);
        expect(parsed.activeIndexAt(const Duration(seconds: 20)), 2);
        expect(parsed.activeIndexAt(const Duration(seconds: 30)), 3);
      },
    );

    test('parses plain unsynced lyrics when no timestamps are present', () {
      const raw = '''
Line one
Line two
Line three
''';
      final parsed = parseLyrics(raw);
      expect(parsed.isSynced, isFalse);
      expect(parsed.lines.map((l) => l.text).toList(), [
        'Line one',
        'Line two',
        'Line three',
      ]);
      expect(parsed.activeIndexAt(const Duration(seconds: 10)), -1);
    });
  });

  group('loadLyricsForSong & SQLite persistence', () {
    test(
      'prefers embedded SQLite lyrics and falls back to sidecar .lrc',
      () async {
        final tempDir = await Directory.systemTemp.createTemp('zivybb_lyrics_');
        addTearDown(() => tempDir.delete(recursive: true));

        final audioPath = p.join(tempDir.path, 'track.mp3');
        final lrcPath = p.join(tempDir.path, 'track.lrc');
        await File(audioPath).writeAsString('audio');
        await File(lrcPath).writeAsString('[00:01.00]From sidecar file');

        final songWithoutEmbedded = Song(
          id: '1',
          filePath: audioPath,
          title: 'Track',
          artist: 'Artist',
          album: 'Album',
          duration: const Duration(minutes: 3),
        );
        final fromSidecar = await loadLyricsForSong(songWithoutEmbedded);
        expect(fromSidecar.isSynced, isTrue);
        expect(fromSidecar.lines.single.text, 'From sidecar file');

        final db = AppDatabase.connect(NativeDatabase.memory());
        addTearDown(db.close);
        final repo = SongRepository(database: db, scanner: _NoopScanner());
        await db.into(db.songs).insert(songWithoutEmbedded.toCompanion());

        await repo.updateLyrics('1', '[00:02.00]Custom DB lyrics');
        final updated = (await repo.allSongs()).single;
        expect(updated.lyrics, '[00:02.00]Custom DB lyrics');

        final fromDb = await loadLyricsForSong(updated);
        expect(fromDb.isSynced, isTrue);
        expect(fromDb.lines.single.text, 'Custom DB lyrics');
      },
    );
  });
}
