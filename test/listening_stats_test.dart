import 'package:flutter_test/flutter_test.dart';
import 'package:zivybb/data/models/song.dart';
import 'package:zivybb/data/models/vibe_tag.dart';
import 'package:zivybb/features/library/presentation/listening_stats_screen.dart';

Song _song(
  String id, {
  required String artist,
  required int playCount,
  bool isLiked = false,
  bool isMissing = false,
}) => Song(
  id: id,
  filePath: '/music/$id.mp3',
  title: 'Song $id',
  artist: artist,
  album: 'Album',
  duration: const Duration(minutes: 3),
  playCount: playCount,
  isLiked: isLiked,
  isMissing: isMissing,
);

void main() {
  group('computeListeningStats', () {
    test('aggregates plays, listening time, top songs, artists, and vibes', () {
      final songs = [
        _song('1', artist: 'Artist A', playCount: 10, isLiked: true),
        _song('2', artist: 'Artist B', playCount: 4, isLiked: false),
        _song('3', artist: 'Artist A', playCount: 6, isLiked: true),
        _song('4', artist: 'Artist C', playCount: 20, isMissing: true),
      ];
      final vibeTags = const [
        VibeTag(id: 'chill', label: 'Chill', colorHex: '#4FC3F7'),
        VibeTag(id: 'workout', label: 'Workout', colorHex: '#FF7043'),
      ];
      final songVibeIds = <String, List<String>>{
        '1': ['chill'],
        '2': ['chill', 'workout'],
      };

      final summary = computeListeningStats(
        songs: songs,
        songVibeIds: songVibeIds,
        vibeTags: vibeTags,
      );

      expect(summary.totalTracks, 3);
      expect(summary.totalPlays, 20);
      expect(summary.estimatedListeningTime, const Duration(minutes: 60));
      expect(summary.likedCount, 2);
      expect(summary.vibeTaggedCount, 2);

      expect(summary.topSongs.map((s) => s.id).toList(), ['1', '3', '2']);
      expect(summary.topArtists.first.artist, 'Artist A');
      expect(summary.topArtists.first.playCount, 16);
      expect(summary.topArtists.first.trackCount, 2);

      expect(summary.vibeBreakdown.first.tag.id, 'chill');
      expect(summary.vibeBreakdown.first.trackCount, 2);
      expect(summary.vibeBreakdown.first.playCount, 14);
    });
  });
}

