import 'package:flutter_test/flutter_test.dart';
import 'package:zivybb/data/models/song.dart';
import 'package:zivybb/features/playlists/presentation/vibe_blender_sheet.dart';

Song _song(String id, {bool isLiked = false, bool isMissing = false}) => Song(
  id: id,
  filePath: '/music/$id.mp3',
  title: 'Song $id',
  artist: 'Artist',
  album: 'Album',
  duration: const Duration(minutes: 3),
  isLiked: isLiked,
  isMissing: isMissing,
);

void main() {
  group('blendVibeSongs', () {
    final songs = [
      _song('1', isLiked: true),
      _song('2', isLiked: false),
      _song('3', isLiked: true),
      _song('4', isLiked: true, isMissing: true),
    ];

    final songVibeIds = <String, List<String>>{
      '1': ['chill', 'focus'],
      '2': ['chill', 'party'],
      '3': ['focus'],
      '4': ['chill', 'focus'],
    };

    test('returns empty when no criteria are selected', () {
      expect(
        blendVibeSongs(
          songs: songs,
          songVibeIds: songVibeIds,
          includeVibeIds: const {},
        ),
        isEmpty,
      );
    });

    test('matches ANY included vibe and excludes missing songs', () {
      final result = blendVibeSongs(
        songs: songs,
        songVibeIds: songVibeIds,
        includeVibeIds: const {'chill', 'focus'},
        matchAll: false,
      );
      expect(result.map((s) => s.id).toList(), ['1', '2', '3']);
    });

    test('matches ALL included vibes when matchAll is true', () {
      final result = blendVibeSongs(
        songs: songs,
        songVibeIds: songVibeIds,
        includeVibeIds: const {'chill', 'focus'},
        matchAll: true,
      );
      expect(result.map((s) => s.id).toList(), ['1']);
    });

    test('filters out excluded vibes and honors likedOnly', () {
      final withoutParty = blendVibeSongs(
        songs: songs,
        songVibeIds: songVibeIds,
        includeVibeIds: const {'chill'},
        excludeVibeIds: const {'party'},
      );
      expect(withoutParty.map((s) => s.id).toList(), ['1']);

      final likedFocus = blendVibeSongs(
        songs: songs,
        songVibeIds: songVibeIds,
        includeVibeIds: const {'chill'},
        likedOnly: true,
      );
      expect(likedFocus.map((s) => s.id).toList(), ['1']);
    });
  });
}
