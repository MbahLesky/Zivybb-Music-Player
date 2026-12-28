import 'dart:io';
import 'dart:math' as math;

import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../core/services/media_delete_service.dart';
import '../../core/services/media_scanner_service.dart';
import '../datasources/app_database.dart';
import '../models/library_source_filter.dart';
import '../models/song.dart';

/// Single access point for the local song library.
///
/// Reads come from the cached [AppDatabase] so the UI never blocks on a
/// device scan; [refreshFromDevice] re-scans and upserts the cache in the
/// background (SRS N-3).
class SongRepository {
  SongRepository({
    required this._database,
    required this._scanner,
    MediaDeleteService? mediaDelete,
  }) : _mediaDelete = mediaDelete ?? MediaDeleteService();

  final AppDatabase _database;
  final MediaScannerService _scanner;
  final MediaDeleteService _mediaDelete;

  /// Emits the cached library, updating whenever it changes.
  Stream<List<Song>> watchLibrary() {
    return _database
        .select(_database.songs)
        .watch()
        .map((rows) => rows.map(Song.fromRow).toList(growable: false));
  }

  /// Emits songs the user has marked as liked/favorite.
  Stream<List<Song>> watchLikedSongs() {
    final query = _database.select(_database.songs)
      ..where((t) => t.isLiked.equals(true));
    return query.watch().map(
      (rows) => rows.map(Song.fromRow).toList(growable: false),
    );
  }

  /// Emits songs currently flagged as missing (SRS F-5.3), for the Missing
  /// Files screen.
  Stream<List<Song>> watchMissingSongs() {
    final query = _database.select(_database.songs)
      ..where((t) => t.isMissing.equals(true));
    return query.watch().map(
      (rows) => rows.map(Song.fromRow).toList(growable: false),
    );
  }

  /// Emits a single song's live state, e.g. so a screen holding a snapshot
  /// (like the playback queue) can reflect like changes made elsewhere.
  /// Emits `null` if the song is removed from the cache.
  Stream<Song?> watchSong(String songId) {
    final query = _database.select(_database.songs)
      ..where((t) => t.id.equals(songId));
    return query.watchSingleOrNull().map(
      (row) => row == null ? null : Song.fromRow(row),
    );
  }

  /// Re-scans the device library and upserts the results into the cache.
  ///
  /// Preserves user-assigned state (liked, vibes, and any Tag Editor
  /// edits to title/artist/album) for songs that already existed in the
  /// cache; only file path, duration, and missing status are refreshed from
  /// the device.
  ///
  /// With [includeVideos] off, any video previously scanned in is dropped
  /// from the library — otherwise turning the setting back off would leave
  /// the videos behind with no way to clear them.
  ///
  /// [filter] decides which scanned files count as music. It is applied to
  /// the cache as well as to the scan: narrowing it (excluding a folder,
  /// raising the minimum length) has to clear out what a previous, wider
  /// scan already let in, or the voice notes the user just switched off
  /// would sit in the library until they wiped it by hand.
  Future<List<Song>> refreshFromDevice({
    bool includeVideos = false,
    LibrarySourceFilter filter = const LibrarySourceFilter(),
  }) async {
    final scanned = await _scanner.scanLibrary(includeVideos: includeVideos);
    final songs = scanned
        .where((song) => filter.allows(song.filePath, song.duration))
        .toList(growable: false);
    await _database.batch((batch) {
      batch.insertAll(
        _database.songs,
        songs.map((song) => song.toCompanion()),
        onConflict: DoUpdate<Songs, SongRow>.withExcluded(
          (old, excluded) => SongsCompanion.custom(
            filePath: excluded.filePath,
            durationMs: excluded.durationMs,
            isMissing: const Constant(false),
            // Whichever of the two is actually known wins, so a scan that
            // comes back without a date-added — the media store leaves it
            // empty on some devices — can't wipe a value an earlier scan
            // already recorded.
            dateAdded: coalesce([excluded.dateAdded, old.dateAdded]),
          ),
        ),
      );
    });
    await _mergeRenumbered(songs);
    if (!includeVideos) await _removeVideos();
    await _pruneFiltered(filter);
    return songs;
  }

  /// Folds together rows the device has given a new id.
  ///
  /// Moving a file, or the media store rebuilding its index, can hand the
  /// same track a different id. The upsert above then adds it as a new song
  /// beside the cached one, leaving a duplicate with the likes, vibes and
  /// playlists stuck on the copy the device no longer knows about.
  Future<void> _mergeRenumbered(List<Song> scanned) async {
    final scannedIds = {for (final song in scanned) song.id};
    final scannedByPath = {for (final song in scanned) song.filePath: song};
    for (final row in await _database.select(_database.songs).get()) {
      if (scannedIds.contains(row.id)) continue;
      final current = scannedByPath[row.filePath];
      if (current == null) continue;
      // The same path with a different length is a different recording saved
      // over the old one, which has no claim on the old one's history.
      if (!isSameLength(
        Duration(milliseconds: row.durationMs),
        current.duration,
      )) {
        continue;
      }
      await _mergeInto(from: row.id, into: current.id);
    }
  }

  /// Whether two durations are close enough to be the same recording. Not
  /// exact, because a rescan can round a track's length differently.
  static bool isSameLength(Duration a, Duration b) =>
      (a - b).abs() <= const Duration(seconds: 2);

  /// Moves everything the user attached to [from] onto [into], then drops
  /// [from]. Where both rows carry something, nothing is lost: either like
  /// counts, plays add up, and the better rhythm score stands.
  Future<void> _mergeInto({required String from, required String into}) {
    return _database.transaction(() async {
      Future<SongRow?> row(String id) => (_database.select(
        _database.songs,
      )..where((t) => t.id.equals(id))).getSingleOrNull();
      final old = await row(from);
      final kept = await row(into);
      if (old == null || kept == null) return;

      DateTime? pick(DateTime? a, DateTime? b, {required bool later}) {
        if (a == null || b == null) return a ?? b;
        return a.isAfter(b) == later ? a : b;
      }

      await (_database.update(
        _database.songs,
      )..where((t) => t.id.equals(into))).write(
        SongsCompanion(
          // The old row's text wins: it may hold Tag Editor changes, while
          // the new row only has what the file itself says.
          title: Value(old.title),
          artist: Value(old.artist),
          album: Value(old.album),
          lyrics: Value(
            (old.lyrics?.trim().isNotEmpty ?? false) ? old.lyrics : kept.lyrics,
          ),
          isLiked: Value(old.isLiked || kept.isLiked),
          playCount: Value(old.playCount + kept.playCount),
          lastPlayedAt: Value(
            pick(old.lastPlayedAt, kept.lastPlayedAt, later: true),
          ),
          dateAdded: Value(pick(old.dateAdded, kept.dateAdded, later: false)),
          isMissing: const Value(false),
        ),
      );

      // `OR IGNORE` skips a playlist or vibe the kept row is already in; the
      // delete at the end clears whatever that leaves behind.
      for (final table in <TableInfo>[
        _database.playlistSongs,
        _database.songVibes,
      ]) {
        await _database.customUpdate(
          'UPDATE OR IGNORE ${table.actualTableName} '
          'SET song_id = ? WHERE song_id = ?',
          variables: [Variable(into), Variable(from)],
          updates: {table},
        );
      }

      Future<GameScoreRow?> score(String id) => (_database.select(
        _database.gameScores,
      )..where((t) => t.songId.equals(id))).getSingleOrNull();
      final oldScore = await score(from);
      if (oldScore != null) {
        final keptScore = await score(into);
        await _database
            .into(_database.gameScores)
            .insertOnConflictUpdate(
              GameScoresCompanion.insert(
                songId: into,
                highScore: Value(
                  math.max(oldScore.highScore, keptScore?.highScore ?? 0),
                ),
                maxCombo: Value(
                  math.max(oldScore.maxCombo, keptScore?.maxCombo ?? 0),
                ),
                playCount: Value(
                  oldScore.playCount + (keptScore?.playCount ?? 0),
                ),
                updatedAt: oldScore.updatedAt,
              ),
            );
      }

      await _removeSongs([from]);
    });
  }

  /// Every folder the device holds audio in, with how many tracks are in
  /// each, ignoring the current filter — the Library Sources screen has to
  /// list the folders that are switched *off* as well, or there would be no
  /// way to switch one back on.
  ///
  /// Reads the device rather than the cache for the same reason. Videos are
  /// left out: they are governed by their own setting.
  Future<List<({String path, int trackCount})>> deviceFolders() async {
    final songs = await _scanner.scanLibrary();
    final counts = <String, int>{};
    for (final song in songs) {
      final folder = p.dirname(song.filePath);
      counts[folder] = (counts[folder] ?? 0) + 1;
    }
    final folders = counts.entries
        .map((entry) => (path: entry.key, trackCount: entry.value))
        .toList();
    folders.sort(
      (a, b) => p
          .basename(a.path)
          .toLowerCase()
          .compareTo(p.basename(b.path).toLowerCase()),
    );
    return List.unmodifiable(folders);
  }

  /// Clears out video entries and everything referencing them, so a library
  /// that no longer includes videos doesn't keep them in playlists, vibes,
  /// or the Liked list.
  Future<void> _removeVideos() async {
    final videoIds = await (_database.select(
      _database.songs,
    )..where((t) => t.isVideo.equals(true))).map((row) => row.id).get();
    await _removeSongs(videoIds);
  }

  /// Drops cached songs the current [filter] no longer admits.
  ///
  /// Decided from the cached row's own path and duration rather than from
  /// what the scan returned: a song absent from a scan may simply be on
  /// storage that isn't mounted, and that case belongs to missing-file
  /// detection, not here.
  Future<void> _pruneFiltered(LibrarySourceFilter filter) async {
    final rows = await _database.select(_database.songs).get();
    final doomed = [
      for (final row in rows)
        if (!row.isVideo &&
            !filter.allows(
              row.filePath,
              Duration(milliseconds: row.durationMs),
            ))
          row.id,
    ];
    await _removeSongs(doomed);
  }

  /// Splits [items] into chunks of at most [chunkSize] so SQLite's bind
  /// parameter limit (999 on older Android builds) is never exceeded by `.isIn`.
  static Iterable<List<T>> _chunked<T>(
    Iterable<T> items, {
    int chunkSize = 500,
  }) sync* {
    final list = items is List<T> ? items : items.toList(growable: false);
    for (var i = 0; i < list.length; i += chunkSize) {
      final end = (i + chunkSize < list.length) ? i + chunkSize : list.length;
      yield list.sublist(i, end);
    }
  }

  /// Deletes [songIds] and everything pointing at them, in one transaction.
  Future<void> _removeSongs(List<String> songIds) async {
    if (songIds.isEmpty) return;
    await _database.transaction(() async {
      for (final chunk in _chunked(songIds)) {
        await (_database.delete(
          _database.songVibes,
        )..where((t) => t.songId.isIn(chunk))).go();
        await (_database.delete(
          _database.playlistSongs,
        )..where((t) => t.songId.isIn(chunk))).go();
        await (_database.delete(
          _database.gameScores,
        )..where((t) => t.songId.isIn(chunk))).go();
        await (_database.delete(
          _database.songs,
        )..where((t) => t.id.isIn(chunk))).go();
      }
    });
  }

  /// Removes multiple songs from the library in a single transaction.
  Future<void> deleteManyFromLibrary(List<String> songIds) =>
      _removeSongs(songIds);

  /// Checks every cached song's file for existence in parallel chunks and
  /// batches any [isMissing] updates into a single database write (SRS F-5.3).
  Future<void> detectMissingFiles() async {
    final rows = await _database.select(_database.songs).get();
    if (rows.isEmpty) return;

    final nowMissingIds = <String>[];
    final nowPresentIds = <String>[];
    const chunkSize = 32;

    for (var i = 0; i < rows.length; i += chunkSize) {
      final end = (i + chunkSize < rows.length) ? i + chunkSize : rows.length;
      final chunk = rows.sublist(i, end);
      final existsList = await Future.wait(
        chunk.map((row) {
          // Android MediaStore `content://` URIs (used for videos on Android Q+)
          // are not filesystem paths, so `File(...).exists()` would always fail
          // and falsely flag every video as missing.
          if (row.filePath.startsWith('content://')) {
            return Future<bool>.value(true);
          }
          return File(row.filePath).exists();
        }),
      );
      for (var j = 0; j < chunk.length; j++) {
        final row = chunk[j];
        final isMissingNow = !existsList[j];
        if (isMissingNow != row.isMissing) {
          if (isMissingNow) {
            nowMissingIds.add(row.id);
          } else {
            nowPresentIds.add(row.id);
          }
        }
      }
    }

    if (nowMissingIds.isEmpty && nowPresentIds.isEmpty) return;

    await _database.batch((batch) {
      for (final chunk in _chunked(nowMissingIds)) {
        batch.update(
          _database.songs,
          const SongsCompanion(isMissing: Value(true)),
          where: (t) => t.id.isIn(chunk),
        );
      }
      for (final chunk in _chunked(nowPresentIds)) {
        batch.update(
          _database.songs,
          const SongsCompanion(isMissing: Value(false)),
          where: (t) => t.id.isIn(chunk),
        );
      }
    });
  }

  Future<void> setMissing(String songId, bool isMissing) {
    return (_database.update(_database.songs)
          ..where((t) => t.id.equals(songId)))
        .write(SongsCompanion(isMissing: Value(isMissing)));
  }

  /// Points a song at a newly found file location and clears [isMissing]
  /// (SRS F-5.4).
  ///
  /// If a device rescan already inserted a fresh row at [newFilePath] under a
  /// new media-store ID before relink ran, merges any user state from that
  /// duplicate row into [songId] and removes the duplicate so the library does
  /// not end up with two entries for the same file.
  Future<void> relink(String songId, String newFilePath) {
    return _database.transaction(() async {
      final target = await (_database.select(
        _database.songs,
      )..where((t) => t.id.equals(songId))).getSingleOrNull();
      if (target == null) return;

      final duplicates =
          await (_database.select(_database.songs)..where(
                (t) => t.filePath.equals(newFilePath) & t.id.isNotValue(songId),
              ))
              .get();

      var mergedLiked = target.isLiked;
      var mergedPlayCount = target.playCount;
      var mergedLastPlayedAt = target.lastPlayedAt;
      var mergedLyrics = target.lyrics;

      if (duplicates.isNotEmpty) {
        final duplicateIds = [for (final dup in duplicates) dup.id];
        for (final dup in duplicates) {
          if (dup.isLiked) mergedLiked = true;
          mergedPlayCount += dup.playCount;
          if (dup.lastPlayedAt != null &&
              (mergedLastPlayedAt == null ||
                  dup.lastPlayedAt!.isAfter(mergedLastPlayedAt))) {
            mergedLastPlayedAt = dup.lastPlayedAt;
          }
          if ((mergedLyrics == null || mergedLyrics.trim().isEmpty) &&
              dup.lyrics != null &&
              dup.lyrics!.trim().isNotEmpty) {
            mergedLyrics = dup.lyrics;
          }
        }

        final dupVibes = <SongVibeRow>[];
        final dupPlaylistRows = <PlaylistSongRow>[];
        final dupGameScores = <GameScoreRow>[];
        for (final chunk in _chunked(duplicateIds)) {
          dupVibes.addAll(
            await (_database.select(
              _database.songVibes,
            )..where((t) => t.songId.isIn(chunk))).get(),
          );
          dupPlaylistRows.addAll(
            await (_database.select(
              _database.playlistSongs,
            )..where((t) => t.songId.isIn(chunk))).get(),
          );
          dupGameScores.addAll(
            await (_database.select(
              _database.gameScores,
            )..where((t) => t.songId.isIn(chunk))).get(),
          );
        }
        for (final vibe in dupVibes) {
          await _database
              .into(_database.songVibes)
              .insert(
                SongVibesCompanion.insert(
                  songId: songId,
                  vibeTagId: vibe.vibeTagId,
                ),
                mode: InsertMode.insertOrIgnore,
              );
        }

        for (final row in dupPlaylistRows) {
          await _database
              .into(_database.playlistSongs)
              .insert(
                PlaylistSongsCompanion.insert(
                  playlistId: row.playlistId,
                  songId: songId,
                  position: row.position,
                ),
                mode: InsertMode.insertOrIgnore,
              );
        }

        if (dupGameScores.isNotEmpty) {
          final existingScore = await (_database.select(
            _database.gameScores,
          )..where((t) => t.songId.equals(songId))).getSingleOrNull();
          var bestHighScore = existingScore?.highScore ?? 0;
          var bestMaxCombo = existingScore?.maxCombo ?? 0;
          var totalPlays = existingScore?.playCount ?? 0;
          var latestUpdatedAt =
              existingScore?.updatedAt ?? dupGameScores.first.updatedAt;
          for (final score in dupGameScores) {
            if (score.highScore > bestHighScore) {
              bestHighScore = score.highScore;
            }
            if (score.maxCombo > bestMaxCombo) {
              bestMaxCombo = score.maxCombo;
            }
            totalPlays += score.playCount;
            if (score.updatedAt.isAfter(latestUpdatedAt)) {
              latestUpdatedAt = score.updatedAt;
            }
          }
          await _database
              .into(_database.gameScores)
              .insertOnConflictUpdate(
                GameScoresCompanion.insert(
                  songId: songId,
                  highScore: Value(bestHighScore),
                  maxCombo: Value(bestMaxCombo),
                  playCount: Value(totalPlays),
                  updatedAt: latestUpdatedAt,
                ),
              );
        }

        await _removeSongs(duplicateIds);
      }

      await (_database.update(
        _database.songs,
      )..where((t) => t.id.equals(songId))).write(
        SongsCompanion(
          filePath: Value(newFilePath),
          isMissing: const Value(false),
          isLiked: Value(mergedLiked),
          playCount: Value(mergedPlayCount),
          lastPlayedAt: Value(mergedLastPlayedAt),
          lyrics: Value(mergedLyrics),
        ),
      );
    });
  }

  /// Removes a song from the library entirely (Screens.md #14: "remove from
  /// library"), along with its vibe assignments and any playlist entries
  /// pointing at it.
  ///
  /// Those deletes are explicit rather than left to `ON DELETE CASCADE`,
  /// because databases created before foreign keys were declared have no
  /// cascade — and a leftover entry would reappear inside a playlist the
  /// moment a device rescan reused that media-store ID.
  Future<void> deleteFromLibrary(String songId) {
    return _database.transaction(() async {
      await (_database.delete(
        _database.songVibes,
      )..where((t) => t.songId.equals(songId))).go();
      await (_database.delete(
        _database.playlistSongs,
      )..where((t) => t.songId.equals(songId))).go();
      await (_database.delete(
        _database.gameScores,
      )..where((t) => t.songId.equals(songId))).go();
      await (_database.delete(
        _database.songs,
      )..where((t) => t.id.equals(songId))).go();
    });
  }

  /// Deletes a song's file from the device, and drops it from the library
  /// only if that actually succeeded.
  ///
  /// The order matters: from Android 11 on the system shows its own delete
  /// confirmation, so the file may well survive a request the user then
  /// declines. Removing the library row first would leave the song playable
  /// on the device but invisible in Zivybb until the next scan re-added it —
  /// stripped of its likes and vibes.
  Future<MediaDeleteOutcome> deleteFromDevice(Song song) async {
    final outcome = await _mediaDelete.deleteSong(song);
    if (outcome == MediaDeleteOutcome.deleted) {
      await deleteFromLibrary(song.id);
    }
    return outcome;
  }

  /// Bumps a song's play count and last-played timestamp (SRS F-4.3), so
  /// Song Discovery can favor tracks that are played less often.
  Future<void> recordPlayed(String songId) {
    return (_database.update(
      _database.songs,
    )..where((t) => t.id.equals(songId))).write(
      SongsCompanion.custom(
        playCount: _database.songs.playCount + const Constant(1),
        lastPlayedAt: Constant(DateTime.now()),
      ),
    );
  }

  Future<void> setLiked(String songId, bool isLiked) {
    return (_database.update(_database.songs)
          ..where((t) => t.id.equals(songId)))
        .write(SongsCompanion(isLiked: Value(isLiked)));
  }

  /// Edits a song's metadata (SRS F-6.1). This updates Zivybb's cache only,
  /// not the audio file's own tags; [refreshFromDevice] never overwrites
  /// these fields once cached, so the edit sticks.
  Future<void> updateMetadata(
    String songId, {
    required String title,
    required String artist,
    required String album,
    String? lyrics,
    bool updateLyrics = false,
  }) {
    return (_database.update(
      _database.songs,
    )..where((t) => t.id.equals(songId))).write(
      SongsCompanion(
        title: Value(title),
        artist: Value(artist),
        album: Value(album),
        lyrics: updateLyrics ? Value(lyrics) : const Value.absent(),
      ),
    );
  }

  /// Saves or clears custom / `.lrc` lyrics for [songId] in Zivybb's cache.
  Future<void> updateLyrics(String songId, String? lyrics) {
    final trimmed = lyrics?.trim();
    return (_database.update(
      _database.songs,
    )..where((t) => t.id.equals(songId))).write(
      SongsCompanion(
        lyrics: Value(trimmed == null || trimmed.isEmpty ? null : trimmed),
      ),
    );
  }

  /// One-off (non-reactive) lookup used by [MissingFileService].
  Future<List<Song>> missingSongs() async {
    final query = _database.select(_database.songs)
      ..where((t) => t.isMissing.equals(true));
    final rows = await query.get();
    return rows.map(Song.fromRow).toList(growable: false);
  }

  /// One-off (non-reactive) fetch of the entire cached library, used by
  /// `BackupRepository` to match backup entries against the current
  /// library.
  Future<List<Song>> allSongs() async {
    final rows = await _database.select(_database.songs).get();
    return rows.map(Song.fromRow).toList(growable: false);
  }

  /// One-off (non-reactive) fetch of songs with backup-worthy state (liked,
  /// vibe-tagged, or carrying custom lyrics), used by `BackupRepository`.
  Future<List<Song>> taggedOrLikedSongs(Set<String> vibeTaggedSongIds) async {
    final byId = <String, Song>{};
    final likedOrWithLyrics = await (_database.select(
      _database.songs,
    )..where((t) => t.isLiked.equals(true) | t.lyrics.isNotNull())).get();
    for (final row in likedOrWithLyrics) {
      byId[row.id] = Song.fromRow(row);
    }
    for (final chunk in _chunked(vibeTaggedSongIds)) {
      final rows = await (_database.select(
        _database.songs,
      )..where((t) => t.id.isIn(chunk))).get();
      for (final row in rows) {
        byId[row.id] = Song.fromRow(row);
      }
    }
    return byId.values.toList(growable: false);
  }
}

final songRepositoryProvider = Provider<SongRepository>((ref) {
  return SongRepository(
    database: ref.watch(appDatabaseProvider),
    scanner: ref.watch(mediaScannerServiceProvider),
    mediaDelete: ref.watch(mediaDeleteServiceProvider),
  );
});

final songStreamProvider = StreamProvider.family<Song?, String>((ref, songId) {
  return ref.watch(songRepositoryProvider).watchSong(songId);
});

final missingSongsStreamProvider = StreamProvider<List<Song>>((ref) {
  return ref.watch(songRepositoryProvider).watchMissingSongs();
});
