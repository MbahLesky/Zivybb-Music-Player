import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/widgets/gradient_app_bar.dart';
import '../../../shared/widgets/gradient_card.dart';
import '../../../shared/widgets/mini_player.dart';
import '../../library/application/library_controller.dart';
import '../../playback/application/playback_controller.dart';
import '../../playlists/presentation/save_to_playlist_sheet.dart';
import '../application/discovery_controller.dart';

/// Surfaces lesser-played tracks from artists already in the library
/// (SRS F-4.3, Screens.md #8).
class SongDiscoveryScreen extends ConsumerWidget {
  const SongDiscoveryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final feed = ref.watch(discoveryControllerProvider);

    return Scaffold(
      bottomNavigationBar: const MiniPlayer(),
      appBar: GradientAppBar(
        title: const Text('Discover'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'New picks',
            onPressed: () =>
                ref.read(discoveryControllerProvider.notifier).refresh(),
          ),
        ],
      ),
      body: feed.when(
        data: (songs) {
          if (songs.isEmpty) {
            final librarySongs =
                ref.watch(libraryStreamProvider).value ?? const [];
            final message = librarySongs.isEmpty
                ? 'No songs in your library yet. Scan your device for music to start discovering tracks.'
                : 'No playable songs available for discovery.';
            return Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Text(message, textAlign: TextAlign.center),
              ),
            );
          }
          return RefreshIndicator(
            onRefresh: () =>
                ref.read(discoveryControllerProvider.notifier).refresh(),
            child: ListView.builder(
              padding: const EdgeInsets.symmetric(vertical: 8),
              itemCount: songs.length,
              itemBuilder: (context, index) {
                final song = songs[index];
                return GradientCard(
                  onTap: () => ref
                      .read(playbackControllerProvider.notifier)
                      .playQueue(songs, startIndex: index),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              song.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '${song.artist} — ${song.album}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.play_arrow),
                        tooltip: 'Play',
                        onPressed: () => ref
                            .read(playbackControllerProvider.notifier)
                            .playQueue(songs, startIndex: index),
                      ),
                      IconButton(
                        icon: const Icon(Icons.playlist_play),
                        tooltip: 'Play next',
                        onPressed: () async {
                          await ref
                              .read(playbackControllerProvider.notifier)
                              .playNextSong(song);
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text('Playing "${song.title}" next.'),
                              ),
                            );
                          }
                        },
                      ),
                      IconButton(
                        icon: const Icon(Icons.add_to_queue_outlined),
                        tooltip: 'Add to queue',
                        onPressed: () async {
                          await ref
                              .read(playbackControllerProvider.notifier)
                              .addSongToQueue(song);
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  'Added "${song.title}" to queue.',
                                ),
                              ),
                            );
                          }
                        },
                      ),
                      IconButton(
                        icon: const Icon(Icons.playlist_add),
                        tooltip: 'Add to playlist',
                        onPressed: () =>
                            SaveToPlaylistSheet.show(context, song),
                      ),
                    ],
                  ),
                );
              },
            ),
          );
        },
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) =>
            Center(child: Text('Failed to load discovery feed: $error')),
      ),
    );
  }
}
