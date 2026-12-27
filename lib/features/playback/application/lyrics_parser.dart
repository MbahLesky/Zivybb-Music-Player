import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../../../data/models/song.dart';

/// A single line of lyrics, optionally anchored to a playback [timestamp] when
/// parsed from `.lrc` format.
@immutable
class LyricLine {
  const LyricLine({required this.text, this.timestamp});

  final String text;
  final Duration? timestamp;
}

/// Parsed lyrics for a track, either synchronized (`.lrc`) or plain text.
@immutable
class ParsedLyrics {
  const ParsedLyrics({required this.lines, required this.isSynced});

  static const empty = ParsedLyrics(lines: [], isSynced: false);

  final List<LyricLine> lines;
  final bool isSynced;

  bool get isEmpty => lines.isEmpty;

  /// Returns the index of the active [LyricLine] at playback [position], or
  /// `-1` when lyrics are unsynced or [position] precedes the first timed line.
  int activeIndexAt(Duration position) {
    if (!isSynced || lines.isEmpty) return -1;
    var active = -1;
    for (var i = 0; i < lines.length; i++) {
      final ts = lines[i].timestamp;
      if (ts != null && ts <= position) {
        active = i;
      } else if (ts != null && ts > position) {
        break;
      }
    }
    return active;
  }
}

final _lrcTagRegex = RegExp(r'\[(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?\]');
final _offsetTagRegex = RegExp(
  r'^\s*\[offset:\s*([+-]?\d+)\s*\]\s*$',
  caseSensitive: false,
);
final _metadataTagRegex = RegExp(
  r'^\s*\[(ar|ti|al|au|by|length|offset|re|ve):.*\]\s*$',
  caseSensitive: false,
);

/// Parses raw lyrics text (either `.lrc` with `[mm:ss.xx]` timestamps or plain
/// unsynced multiline text) into [ParsedLyrics].
ParsedLyrics parseLyrics(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return ParsedLyrics.empty;

  final timedLines = <LyricLine>[];
  final plainLines = <LyricLine>[];
  var offsetMs = 0;

  for (final rawLine in trimmed.split(RegExp(r'\r?\n'))) {
    final offsetMatch = _offsetTagRegex.firstMatch(rawLine);
    if (offsetMatch != null) {
      offsetMs = int.tryParse(offsetMatch.group(1)!) ?? 0;
      continue;
    }
    if (_metadataTagRegex.hasMatch(rawLine)) continue;
    final matches = _lrcTagRegex.allMatches(rawLine).toList();
    if (matches.isNotEmpty) {
      final textPart = rawLine.replaceAll(_lrcTagRegex, '').trim();
      for (final match in matches) {
        final minutes = int.parse(match.group(1)!);
        final seconds = int.parse(match.group(2)!);
        final fractionStr = match.group(3);
        var millis = 0;
        if (fractionStr != null) {
          millis = switch (fractionStr.length) {
            1 => int.parse(fractionStr) * 100,
            2 => int.parse(fractionStr) * 10,
            _ => int.parse(fractionStr.substring(0, 3)),
          };
        }
        timedLines.add(
          LyricLine(
            text: textPart,
            timestamp: Duration(
              minutes: minutes,
              seconds: seconds,
              milliseconds: millis,
            ),
          ),
        );
      }
    } else {
      final lineText = rawLine.trim();
      if (lineText.isNotEmpty) {
        plainLines.add(LyricLine(text: lineText));
      }
    }
  }

  if (timedLines.isNotEmpty) {
    final adjusted = offsetMs == 0
        ? timedLines
        : [
            for (final line in timedLines)
              LyricLine(
                text: line.text,
                // Per the LRC specification, a positive `[offset:+ms]` shifts
                // lyrics earlier (subtracts from line timestamps); negative
                // delays them. Clamped at zero so timestamps stay non-negative.
                timestamp: Duration(
                  milliseconds: (line.timestamp!.inMilliseconds - offsetMs)
                      .clamp(0, 1 << 50),
                ),
              ),
          ];
    adjusted.sort((a, b) => a.timestamp!.compareTo(b.timestamp!));
    return ParsedLyrics(lines: List.unmodifiable(adjusted), isSynced: true);
  }

  return ParsedLyrics(lines: List.unmodifiable(plainLines), isSynced: false);
}

/// Loads lyrics for [song]: checks `song.lyrics` stored in Zivybb's SQLite
/// cache first, then falls back to a sidecar `.lrc` or `.txt` file beside
/// `song.filePath`.
Future<ParsedLyrics> loadLyricsForSong(Song song) async {
  final embedded = song.lyrics?.trim();
  if (embedded != null && embedded.isNotEmpty) {
    return parseLyrics(embedded);
  }

  if (song.filePath.isEmpty) return ParsedLyrics.empty;
  for (final ext in const ['.lrc', '.LRC', '.txt']) {
    final candidatePath = p.setExtension(song.filePath, ext);
    if (candidatePath == song.filePath) continue;
    try {
      final file = File(candidatePath);
      if (await file.exists()) {
        final content = await file.readAsString();
        final parsed = parseLyrics(content);
        if (!parsed.isEmpty) return parsed;
      }
    } catch (_) {
      // Ignore unreadable sidecar files and try the next candidate.
    }
  }

  return ParsedLyrics.empty;
}
