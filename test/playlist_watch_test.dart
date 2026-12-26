import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zivybb/data/datasources/app_database.dart';
import 'package:zivybb/data/models/song.dart';
import 'package:zivybb/data/repositories/playlist_repository.dart';
import 'package:zivybb/data/repositories/song_repository.dart';

import 'support/fake_scanner.dart';

/// An open playlist has to follow changes made to it from other screens.
void main() {
  test('an open playlist follows adds, reorders, edits and removals', () async {
    final database = AppDatabase.connect(NativeDatabase.memory());
    addTearDown(database.close);
    final playlists = PlaylistRepository(database: database);
    final songs = SongRepository(
      database: database,
      scanner: FakeScanner([
        for (final id in ['a', 'b'])
          Song(
            id: id,
            filePath: '/$id.mp3',
            title: id,
            artist: 'Artist',
            album: 'Album',
            duration: const Duration(minutes: 3),
          ),
      ]),
    );
    await songs.refreshFromDevice();
    final playlist = await playlists.createPlaylist('Mix');

    List<String>? titles;
    final subscription = playlists
        .watchPlaylistWithSongs(playlist.id)
        .listen(
          (value) => titles = value?.songs.map((song) => song.title).toList(),
        );
    addTearDown(subscription.cancel);
    Future<void> expectTitles(List<String>? expected) async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(titles, expected);
    }

    await expectTitles([]);
    await playlists.addSong(playlist.id, 'a');
    await expectTitles(['a']);
    await playlists.addSong(playlist.id, 'b');
    await playlists.reorderSongs(playlist.id, ['b', 'a']);
    await expectTitles(['b', 'a']);
    await songs.updateMetadata('b', title: 'B2', artist: 'x', album: 'y');
    await expectTitles(['B2', 'a']);
    await playlists.removeSong(playlist.id, 'a');
    await expectTitles(['B2']);
    await playlists.deletePlaylist(playlist.id);
    await expectTitles(null);
  });
}
