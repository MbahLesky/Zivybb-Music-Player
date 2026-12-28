import 'dart:async';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/models/song.dart';
import '../../../data/repositories/song_repository.dart';
import '../../library/application/library_controller.dart';

/// Maximum number of tracks surfaced in a single discovery feed.
const _feedSize = 20;

/// Surfaces a feed of random, lesser-played tracks from artists already in
/// the library (SRS F-4.3, Screens.md #8), refreshed on demand rather than
/// reactively — so liking or queueing a card doesn't reshuffle the feed
/// out from under the user.
class DiscoveryController extends AsyncNotifier<List<Song>> {
  @override
  Future<List<Song>> build() {
    ref.listen<AsyncValue<List<Song>>>(libraryStreamProvider, (previous, next) {
      final current = state.valueOrNull;
      final library = next.valueOrNull;
      if (current != null &&
          current.isEmpty &&
          library != null &&
          library.any((song) => !song.isMissing)) {
        unawaited(refresh());
      }
    });
    return _pickFeed();
  }

  Future<void> refresh() async {
    state = const AsyncValue.loading();
    state = await AsyncValue.guard(_pickFeed);
  }

  Future<List<Song>> _pickFeed() async {
    final songs = await ref.read(songRepositoryProvider).allSongs();
    final candidates = songs.where((song) => !song.isMissing).toList();
    if (candidates.isEmpty) return const [];

    final familiarArtists = {
      for (final song in candidates)
        if (song.playCount > 0 || song.isLiked)
          song.artist.trim().toLowerCase(),
    }..removeAll(const {'', 'unknown artist', '<unknown>'});

    final random = Random();
    if (familiarArtists.isNotEmpty) {
      final familiarTracks =
          candidates
              .where(
                (song) =>
                    familiarArtists.contains(song.artist.trim().toLowerCase()),
              )
              .toList()
            ..sort((a, b) => a.playCount.compareTo(b.playCount));
      final familiarPoolSize = max(1, (familiarTracks.length / 2).ceil());
      final familiarPicks = familiarTracks.take(familiarPoolSize).toList()
        ..shuffle(random);

      if (familiarPicks.length >= _feedSize) {
        return familiarPicks.take(_feedSize).toList(growable: false);
      }

      final pickedIds = {for (final song in familiarPicks) song.id};
      final remaining =
          candidates.where((song) => !pickedIds.contains(song.id)).toList()
            ..sort((a, b) => a.playCount.compareTo(b.playCount));
      final remainingPoolSize = max(1, (remaining.length / 2).ceil());
      final remainingPicks = remaining.take(remainingPoolSize).toList()
        ..shuffle(random);

      return [
        ...familiarPicks,
        ...remainingPicks.take(_feedSize - familiarPicks.length),
      ];
    }

    candidates.sort((a, b) => a.playCount.compareTo(b.playCount));
    // Favor the half of the library that's played least often.
    final poolSize = max(1, (candidates.length / 2).ceil());
    final pool = candidates.take(poolSize).toList()..shuffle(random);
    return pool.take(_feedSize).toList(growable: false);
  }
}

final discoveryControllerProvider =
    AsyncNotifierProvider<DiscoveryController, List<Song>>(
      DiscoveryController.new,
    );
