import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';

import '../datasources/app_database.dart';

/// Prefix distinguishing a video's library id from an audio track's.
///
/// MediaStore numbers its audio and video collections independently, so the
/// same numeric id can name both a song and a video; without this prefix the
/// two would collide in the `songs` table.
const videoSongIdPrefix = 'video:';

const _unset = Object();

/// A single local audio track in the user's library.
@immutable
class Song {
  const Song({
    required this.id,
    required this.filePath,
    required this.title,
    required this.artist,
    required this.album,
    required this.duration,
    this.isVideo = false,
    this.isLiked = false,
    this.isMissing = false,
    this.playCount = 0,
    this.lastPlayedAt,
    this.dateAdded,
    this.lyrics,
  });

  factory Song.fromRow(SongRow row) {
    return Song(
      id: row.id,
      filePath: row.filePath,
      title: row.title,
      artist: row.artist,
      album: row.album,
      duration: Duration(milliseconds: row.durationMs),
      isVideo: row.isVideo,
      isLiked: row.isLiked,
      isMissing: row.isMissing,
      playCount: row.playCount,
      lastPlayedAt: row.lastPlayedAt,
      dateAdded: row.dateAdded,
      lyrics: row.lyrics,
    );
  }

  final String id;
  final String filePath;
  final String title;
  final String artist;
  final String album;
  final Duration duration;

  /// A video file played as audio. Its [id] is namespaced with
  /// [videoSongIdPrefix], and it has no queryable album artwork.
  final bool isVideo;
  final bool isLiked;
  final bool isMissing;
  final int playCount;
  final DateTime? lastPlayedAt;

  /// When the device first saw this file. Null means "unknown" — either the
  /// row predates the column or the media store had no value — and every
  /// reader sorts those last rather than treating them as ancient.
  final DateTime? dateAdded;

  /// Custom or synchronized `.lrc` lyrics stored in Zivybb's cache.
  final String? lyrics;

  static bool _isPlaceholder(String value, String kind) {
    final lower = value.trim().toLowerCase();
    return lower.isEmpty ||
        lower == '<unknown>' ||
        lower == 'unknown' ||
        lower == 'unknown $kind';
  }

  /// Human-readable artist name, normalizing Android MediaStore's literal
  /// `<unknown>` placeholder and blanks to `'Unknown Artist'`.
  String get displayArtist =>
      _isPlaceholder(artist, 'artist') ? 'Unknown Artist' : artist.trim();

  /// Human-readable album name, normalizing `<unknown>` and blanks to
  /// `'Unknown Album'`.
  String get displayAlbum =>
      _isPlaceholder(album, 'album') ? 'Unknown Album' : album.trim();

  /// Concise secondary line (`Artist — Album`), omitting `<unknown>`
  /// placeholders when the other field carries real metadata.
  String get displaySubtitle {
    final hasArtist = !_isPlaceholder(artist, 'artist');
    final hasAlbum = !_isPlaceholder(album, 'album');
    if (hasArtist && hasAlbum) return '${artist.trim()} — ${album.trim()}';
    if (hasArtist) return artist.trim();
    if (hasAlbum) return album.trim();
    return 'Unknown Artist';
  }

  /// Pass nullable fields (`lastPlayedAt`, `dateAdded`, `lyrics`) to update or
  /// clear them (including to `null`). Omit them to leave them unchanged.
  Song copyWith({
    String? title,
    String? artist,
    String? album,
    bool? isLiked,
    bool? isMissing,
    int? playCount,
    Object? lastPlayedAt = _unset,
    Object? dateAdded = _unset,
    Object? lyrics = _unset,
  }) {
    return Song(
      id: id,
      filePath: filePath,
      title: title ?? this.title,
      artist: artist ?? this.artist,
      album: album ?? this.album,
      duration: duration,
      isVideo: isVideo,
      isLiked: isLiked ?? this.isLiked,
      isMissing: isMissing ?? this.isMissing,
      playCount: playCount ?? this.playCount,
      lastPlayedAt: identical(lastPlayedAt, _unset)
          ? this.lastPlayedAt
          : lastPlayedAt as DateTime?,
      dateAdded: identical(dateAdded, _unset)
          ? this.dateAdded
          : dateAdded as DateTime?,
      lyrics: identical(lyrics, _unset) ? this.lyrics : lyrics as String?,
    );
  }

  SongsCompanion toCompanion() {
    return SongsCompanion.insert(
      id: id,
      filePath: filePath,
      title: title,
      artist: artist,
      album: album,
      durationMs: duration.inMilliseconds,
      isVideo: Value(isVideo),
      isLiked: Value(isLiked),
      isMissing: Value(isMissing),
      playCount: Value(playCount),
      lastPlayedAt: Value(lastPlayedAt),
      dateAdded: Value(dateAdded),
      lyrics: Value(lyrics),
    );
  }

  /// Whether [other] renders identically in song lists (ignoring play-history
  /// counters that are not shown on rows).
  bool hasSameDisplayFields(Song other) =>
      id == other.id &&
      filePath == other.filePath &&
      title == other.title &&
      artist == other.artist &&
      album == other.album &&
      duration == other.duration &&
      isVideo == other.isVideo &&
      isLiked == other.isLiked &&
      isMissing == other.isMissing &&
      dateAdded == other.dateAdded;

  @override
  bool operator ==(Object other) => other is Song && other.id == id;

  @override
  int get hashCode => id.hashCode;
}
