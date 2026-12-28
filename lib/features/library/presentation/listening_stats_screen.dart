import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/utils/color_hex.dart';
import '../../../data/models/song.dart';
import '../../../data/models/vibe_tag.dart';
import '../../../data/repositories/game_score_repository.dart';
import '../../../shared/widgets/glass_card.dart';
import '../../../shared/widgets/gradient_app_bar.dart';
import '../../../shared/widgets/mini_player.dart';
import '../../../shared/widgets/song_artwork.dart';
import '../../playback/application/playback_controller.dart';
import '../../vibe_tagging/application/vibe_tagging_controller.dart';
import '../application/library_controller.dart';

/// Aggregated listening & vibe statistics computed from the cached library.
class ListeningStatsSummary {
  const ListeningStatsSummary({
    required this.totalTracks,
    required this.totalPlays,
    required this.estimatedListeningTime,
    required this.likedCount,
    required this.vibeTaggedCount,
    required this.topSongs,
    required this.topArtists,
    required this.vibeBreakdown,
  });

  final int totalTracks;
  final int totalPlays;
  final Duration estimatedListeningTime;
  final int likedCount;
  final int vibeTaggedCount;
  final List<Song> topSongs;
  final List<({String artist, int playCount, int trackCount})> topArtists;
  final List<({VibeTag tag, int trackCount, int playCount})> vibeBreakdown;
}

/// Pure computation of [ListeningStatsSummary] from library state.
ListeningStatsSummary computeListeningStats({
  required List<Song> songs,
  required Map<String, List<String>> songVibeIds,
  required List<VibeTag> vibeTags,
  int topLimit = 5,
}) {
  final available = songs.where((s) => !s.isMissing).toList(growable: false);
  var totalPlays = 0;
  var totalListeningMs = 0;
  var likedCount = 0;
  var vibeTaggedCount = 0;

  final artistPlays = <String, int>{};
  final artistTracks = <String, int>{};
  final artistLabelCounts = <String, Map<String, int>>{};
  final vibeTrackCounts = <String, int>{};
  final vibePlayCounts = <String, int>{};

  const unknownArtistTokens = {'', '<unknown>', 'unknown', 'unknown artist'};

  for (final song in available) {
    totalPlays += song.playCount;
    totalListeningMs += song.duration.inMilliseconds * song.playCount;
    if (song.isLiked) likedCount++;

    final rawArtist = song.artist.trim();
    final lower = rawArtist.toLowerCase();
    final displayArtist = unknownArtistTokens.contains(lower)
        ? 'Unknown Artist'
        : rawArtist;
    final key = displayArtist.toLowerCase();
    artistPlays[key] = (artistPlays[key] ?? 0) + song.playCount;
    artistTracks[key] = (artistTracks[key] ?? 0) + 1;
    final counts = artistLabelCounts.putIfAbsent(key, () => {});
    counts[displayArtist] = (counts[displayArtist] ?? 0) + 1;

    final vibes = songVibeIds[song.id] ?? const <String>[];
    if (vibes.isNotEmpty) {
      vibeTaggedCount++;
      for (final vibeId in vibes) {
        vibeTrackCounts[vibeId] = (vibeTrackCounts[vibeId] ?? 0) + 1;
        vibePlayCounts[vibeId] = (vibePlayCounts[vibeId] ?? 0) + song.playCount;
      }
    }
  }

  String canonicalArtistLabel(String key) {
    final counts = artistLabelCounts[key]!;
    var bestLabel = counts.keys.first;
    var bestCount = -1;
    for (final entry in counts.entries) {
      if (entry.value > bestCount) {
        bestCount = entry.value;
        bestLabel = entry.key;
      }
    }
    return bestLabel;
  }

  final playedSongs = [
    for (final s in available)
      if (s.playCount > 0) s,
  ]..sort((a, b) => b.playCount.compareTo(a.playCount));

  final topArtists =
      [
        for (final entry in artistPlays.entries)
          if (entry.value > 0 || artistTracks[entry.key]! > 0)
            (
              artist: canonicalArtistLabel(entry.key),
              playCount: entry.value,
              trackCount: artistTracks[entry.key] ?? 0,
            ),
      ]..sort((a, b) {
        final byPlays = b.playCount.compareTo(a.playCount);
        if (byPlays != 0) return byPlays;
        return b.trackCount.compareTo(a.trackCount);
      });

  final vibeBreakdown =
      [
        for (final tag in vibeTags)
          if ((vibeTrackCounts[tag.id] ?? 0) > 0)
            (
              tag: tag,
              trackCount: vibeTrackCounts[tag.id] ?? 0,
              playCount: vibePlayCounts[tag.id] ?? 0,
            ),
      ]..sort((a, b) {
        final byPlays = b.playCount.compareTo(a.playCount);
        if (byPlays != 0) return byPlays;
        return b.trackCount.compareTo(a.trackCount);
      });

  return ListeningStatsSummary(
    totalTracks: available.length,
    totalPlays: totalPlays,
    estimatedListeningTime: Duration(milliseconds: totalListeningMs),
    likedCount: likedCount,
    vibeTaggedCount: vibeTaggedCount,
    topSongs: playedSongs.take(topLimit).toList(growable: false),
    topArtists: topArtists.take(topLimit).toList(growable: false),
    vibeBreakdown: vibeBreakdown,
  );
}

/// "Your Vibe Wrapped" & Listening Insights dashboard screen.
class ListeningStatsScreen extends ConsumerWidget {
  const ListeningStatsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final songs = ref.watch(libraryStreamProvider).value ?? const <Song>[];
    final songVibeIds =
        ref.watch(songVibeIdsStreamProvider).value ??
        const <String, List<String>>{};
    final vibeTags =
        ref.watch(vibeTagsStreamProvider).value ?? const <VibeTag>[];
    final topScores =
        ref.watch(topGameScoresStreamProvider).value ??
        const <GameScoreEntry>[];

    final stats = computeListeningStats(
      songs: songs,
      songVibeIds: songVibeIds,
      vibeTags: vibeTags,
    );
    final songsById = {for (final s in songs) s.id: s};
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Scaffold(
      appBar: const GradientAppBar(title: Text('Listening Insights')),
      bottomNavigationBar: const MiniPlayer(),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Row(
            children: [
              Expanded(
                child: _StatMetricCard(
                  icon: Icons.play_circle_outline,
                  label: 'Total Plays',
                  value: '${stats.totalPlays}',
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _StatMetricCard(
                  icon: Icons.schedule,
                  label: 'Listening Time',
                  value: _formatDuration(stats.estimatedListeningTime),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _StatMetricCard(
                  icon: Icons.favorite_outline,
                  label: 'Liked Tracks',
                  value: '${stats.likedCount} / ${stats.totalTracks}',
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _StatMetricCard(
                  icon: Icons.mood,
                  label: 'Vibe Tagged',
                  value: '${stats.vibeTaggedCount} / ${stats.totalTracks}',
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          GlassCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Your Vibe Profile', style: theme.textTheme.titleMedium),
                const SizedBox(height: 12),
                if (stats.vibeBreakdown.isEmpty)
                  Text(
                    'Tag songs with vibes to see your mood breakdown here.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  )
                else
                  ..._buildVibeBars(context, stats.vibeBreakdown),
              ],
            ),
          ),
          const SizedBox(height: 16),
          GlassCard(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Text(
                    'Most Played Songs',
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                const SizedBox(height: 8),
                if (stats.topSongs.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Text(
                      'Play tracks in your library to build your top chart.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  )
                else
                  for (final (idx, song) in stats.topSongs.indexed)
                    ListTile(
                      leading: SongArtwork(song: song, size: 44),
                      title: Text(
                        '${idx + 1}. ${song.title}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        song.displayArtist,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: Chip(
                        label: Text(
                          '${song.playCount} ${song.playCount == 1 ? 'play' : 'plays'}',
                        ),
                        visualDensity: VisualDensity.compact,
                      ),
                      onTap: () => ref
                          .read(playbackControllerProvider.notifier)
                          .playQueue(stats.topSongs, startIndex: idx),
                    ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          GlassCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Top Artists', style: theme.textTheme.titleMedium),
                const SizedBox(height: 8),
                if (stats.topArtists.isEmpty)
                  Text(
                    'No artists in library yet.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  )
                else
                  for (final (idx, item) in stats.topArtists.indexed)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(
                        children: [
                          CircleAvatar(
                            radius: 14,
                            backgroundColor: scheme.primaryContainer,
                            child: Text(
                              '${idx + 1}',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: scheme.onPrimaryContainer,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              item.artist,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyMedium,
                            ),
                          ),
                          Text(
                            '${item.playCount} ${item.playCount == 1 ? 'play' : 'plays'} • '
                            '${item.trackCount} ${item.trackCount == 1 ? 'track' : 'tracks'}',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          GlassCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.videogame_asset_outlined,
                      size: 20,
                      color: scheme.primary,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'Rhythm Mode Leaderboard',
                      style: theme.textTheme.titleMedium,
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if (topScores.isEmpty)
                  Text(
                    'Play Rhythm Mode from Now Playing to set high scores.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  )
                else
                  for (final (idx, entry) in topScores.indexed)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(
                        children: [
                          Text(
                            '#${idx + 1}',
                            style: theme.textTheme.labelLarge?.copyWith(
                              color: scheme.primary,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              songsById[entry.songId]?.title ?? 'Track',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyMedium,
                            ),
                          ),
                          Text(
                            '${entry.highScore} pts (${entry.maxCombo}x combo)',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _buildVibeBars(
    BuildContext context,
    List<({VibeTag tag, int trackCount, int playCount})> breakdown,
  ) {
    final theme = Theme.of(context);
    final maxTracks = breakdown.fold<int>(
      1,
      (prev, e) => math.max(prev, e.trackCount),
    );

    return [
      for (final item in breakdown)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(item.tag.label, style: theme.textTheme.bodyMedium),
                  Text(
                    '${item.trackCount} ${item.trackCount == 1 ? 'track' : 'tracks'} • '
                    '${item.playCount} ${item.playCount == 1 ? 'play' : 'plays'}',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
              const SizedBox(height: 4),
              ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: LinearProgressIndicator(
                  minHeight: 8,
                  value: (item.trackCount / maxTracks).clamp(0.05, 1.0),
                  color: colorFromHex(item.tag.colorHex),
                  backgroundColor: colorFromHex(
                    item.tag.colorHex,
                  ).withValues(alpha: 0.16),
                ),
              ),
            ],
          ),
        ),
    ];
  }

  String _formatDuration(Duration d) {
    if (d.inHours > 0) {
      final mins = d.inMinutes.remainder(60);
      return '${d.inHours}h ${mins}m';
    }
    return '${d.inMinutes}m';
  }
}

class _StatMetricCard extends StatelessWidget {
  const _StatMetricCard({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return GlassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: scheme.primary, size: 22),
          const SizedBox(height: 8),
          Text(
            value,
            style: theme.textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}
