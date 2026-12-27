import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../data/models/song.dart';
import '../../data/repositories/song_repository.dart';
import 'media_scanner_service.dart';

/// Finds relocated files for songs flagged as missing and re-links them
/// (SRS F-5.4), matching the `MissingFileService` in Entity-Diagrams-UML.md.
class MissingFileService {
  MissingFileService({required this._songRepository, required this._scanner});

  final SongRepository _songRepository;
  final MediaScannerService _scanner;

  /// Searches [deviceSongs] (a fresh device scan) for a candidate
  /// replacement for [song], matching by filename or by title+artist.
  ///
  /// Either way the lengths have to agree. Re-linking merges the two songs,
  /// and names like `01.mp3` or a live version under the same title would
  /// otherwise fold together tracks that have nothing to do with each other.
  /// Returns the candidate's file path, or `null` if nothing matches.
  String? scanForMatch(Song song, List<Song> deviceSongs) {
    for (final candidate in deviceSongs) {
      if (candidate.filePath == song.filePath) continue;
      if (!SongRepository.isSameLength(candidate.duration, song.duration)) {
        continue;
      }
      final sameFilename =
          p.basename(candidate.filePath) == p.basename(song.filePath);
      final sameMetadata =
          candidate.title == song.title && candidate.artist == song.artist;
      if (sameFilename || sameMetadata) {
        return candidate.filePath;
      }
    }
    return null;
  }

  /// Re-links every missing song it can find a match for, returning the number
  /// of songs that were successfully re-linked.
  ///
  /// Scans video files as well when [includeVideos] is true or when any of the
  /// missing tracks is itself a video.
  Future<int> autoRelinkAll({bool includeVideos = false}) async {
    final missing = await _songRepository.missingSongs();
    if (missing.isEmpty) return 0;

    final shouldScanVideos =
        includeVideos || missing.any((song) => song.isVideo);
    final deviceSongs = await _scanner.scanLibrary(
      includeVideos: shouldScanVideos,
    );
    var relinked = 0;
    for (final song in missing) {
      final match = scanForMatch(song, deviceSongs);
      if (match != null) {
        await _songRepository.relink(song.id, match);
        relinked++;
      }
    }
    return relinked;
  }
}

final missingFileServiceProvider = Provider<MissingFileService>((ref) {
  return MissingFileService(
    songRepository: ref.watch(songRepositoryProvider),
    scanner: ref.watch(mediaScannerServiceProvider),
  );
});
