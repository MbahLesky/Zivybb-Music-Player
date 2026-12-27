import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/utils/color_hex.dart';
import '../../../data/models/song.dart';
import '../../../data/models/vibe_tag.dart';
import '../../../data/repositories/vibe_tag_repository.dart';
import '../../playlists/application/vibe_playlist_generator.dart';
import '../application/vibe_tagging_controller.dart';

/// Assigns or clears a song's vibes (Screens.md #7).
///
/// A song can carry any number of vibes: each chip toggles independently,
/// and its auto-generated playlist follows immediately. Chips are grouped
/// under their folder, so a long vibe list stays readable.
///
/// The chip area scrolls and the sheet is height-capped. It used to be a
/// bare [Column] in a default-height sheet, which overflowed the moment the
/// vibe list outgrew the sheet — and with folders adding headings, and users
/// free to add as many vibes as they like, it always eventually does.
class VibeTaggingSheet extends ConsumerWidget {
  const VibeTaggingSheet({super.key, required this.song});

  final Song song;

  /// How much of the screen the sheet may take before its contents scroll.
  static const _maxHeightFraction = 0.85;

  static Future<void> show(BuildContext context, Song song) {
    return showModalBottomSheet<void>(
      context: context,
      // Without this the sheet is capped at half the screen and cannot grow
      // to the height asked for below.
      isScrollControlled: true,
      builder: (_) => VibeTaggingSheet(song: song),
    );
  }

  /// Opens a batch vibe-tagging sheet for [songs] so the user can assign or
  /// remove vibes across multiple selected songs at once.
  static Future<void> showBatch(BuildContext context, List<Song> songs) {
    if (songs.isEmpty) return Future.value();
    if (songs.length == 1) return show(context, songs.first);
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _BatchVibeTaggingSheet(songs: songs),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final vibeTags = ref.watch(vibeTagsStreamProvider);
    final groups = ref.watch(vibeGroupsProvider);
    final selectedIds =
        ref.watch(vibeIdsForSongProvider(song.id)).value ?? const <String>{};
    final theme = Theme.of(context);

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * _maxHeightFraction,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // The heading stays put while the chips scroll under it, so it is
            // always clear which song is being tagged.
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Vibes for "${song.title}"',
                    style: theme.textTheme.titleMedium,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Pick as many as fit.',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            Flexible(
              child: vibeTags.when(
                data: (tags) => tags.isEmpty
                    ? const Padding(
                        padding: EdgeInsets.fromLTRB(16, 8, 16, 24),
                        child: Text('No vibes yet — add some in Settings.'),
                      )
                    : ListView(
                        shrinkWrap: true,
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                        children: [
                          for (final group in groups)
                            if (group.vibes.isNotEmpty)
                              _VibeGroupSection(
                                group: group,
                                songId: song.id,
                                selectedIds: selectedIds,
                              ),
                        ],
                      ),
                loading: () => const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: CircularProgressIndicator()),
                ),
                error: (error, _) => Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                  child: Text('Failed to load vibes: $error'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One folder's heading and its chips.
class _VibeGroupSection extends ConsumerWidget {
  const _VibeGroupSection({
    required this.group,
    required this.songId,
    required this.selectedIds,
  });

  final VibeGroup group;
  final String songId;
  final Set<String> selectedIds;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final headingColor = group.category == null
        ? theme.colorScheme.onSurfaceVariant
        : colorFromHex(group.category!.colorHex);

    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: headingColor,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                group.name.toUpperCase(),
                style: theme.textTheme.labelSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.8,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final tag in group.vibes)
                FilterChip(
                  label: Text(tag.label),
                  avatar: CircleAvatar(
                    backgroundColor: colorFromHex(tag.colorHex),
                    radius: 8,
                  ),
                  selected: selectedIds.contains(tag.id),
                  selectedColor: colorFromHex(
                    tag.colorHex,
                  ).withValues(alpha: 0.28),
                  onSelected: (selected) async {
                    final repository = ref.read(vibeTagRepositoryProvider);
                    if (selected) {
                      await repository.addVibeToSong(songId, tag.id);
                    } else {
                      await repository.removeVibeFromSong(songId, tag.id);
                    }
                    await ref
                        .read(vibePlaylistGeneratorProvider)
                        .regenerateAll();
                  },
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _BatchVibeTaggingSheet extends ConsumerStatefulWidget {
  const _BatchVibeTaggingSheet({required this.songs});

  final List<Song> songs;

  @override
  ConsumerState<_BatchVibeTaggingSheet> createState() =>
      _BatchVibeTaggingSheetState();
}

class _BatchVibeTaggingSheetState
    extends ConsumerState<_BatchVibeTaggingSheet> {
  Future<void> _toggleBatchVibe(
    VibeTag tag, {
    required bool allHaveVibe,
  }) async {
    final repo = ref.read(vibeTagRepositoryProvider);
    await repo.batchUpdateSongVibe(
      widget.songs.map((song) => song.id),
      tag.id,
      add: !allHaveVibe,
    );
    await ref.read(vibePlaylistGeneratorProvider).regenerateAll();
  }

  @override
  Widget build(BuildContext context) {
    final vibeTags = ref.watch(vibeTagsStreamProvider);
    final groups = ref.watch(vibeGroupsProvider);
    final allSongVibes =
        ref.watch(songVibeIdsStreamProvider).value ??
        const <String, List<String>>{};
    final theme = Theme.of(context);

    // Count how many selected songs already carry each vibe so chips reflect
    // live shared state (checked when every selected song has the vibe).
    final countsByVibe = <String, int>{};
    for (final song in widget.songs) {
      for (final vibeId in allSongVibes[song.id] ?? const <String>[]) {
        countsByVibe[vibeId] = (countsByVibe[vibeId] ?? 0) + 1;
      }
    }

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.85,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Batch tag ${widget.songs.length} songs',
                    style: theme.textTheme.titleMedium,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Tap a vibe to apply it to all selected songs; tap again to remove.',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            Flexible(
              child: vibeTags.when(
                data: (tags) => tags.isEmpty
                    ? const Padding(
                        padding: EdgeInsets.fromLTRB(16, 8, 16, 24),
                        child: Text('No vibes yet — add some in Settings.'),
                      )
                    : ListView(
                        shrinkWrap: true,
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                        children: [
                          for (final group in groups)
                            if (group.vibes.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 16),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      group.name.toUpperCase(),
                                      style: theme.textTheme.labelSmall
                                          ?.copyWith(
                                            fontWeight: FontWeight.w700,
                                            letterSpacing: 0.8,
                                            color: theme
                                                .colorScheme
                                                .onSurfaceVariant,
                                          ),
                                    ),
                                    const SizedBox(height: 8),
                                    Wrap(
                                      spacing: 8,
                                      runSpacing: 8,
                                      children: [
                                        for (final tag in group.vibes)
                                          Builder(
                                            builder: (context) {
                                              final count =
                                                  countsByVibe[tag.id] ?? 0;
                                              final allSelected =
                                                  count == widget.songs.length;
                                              final partial =
                                                  count > 0 && !allSelected;
                                              return FilterChip(
                                                label: Text(
                                                  partial
                                                      ? '${tag.label} ($count/${widget.songs.length})'
                                                      : tag.label,
                                                ),
                                                avatar: CircleAvatar(
                                                  backgroundColor: colorFromHex(
                                                    tag.colorHex,
                                                  ),
                                                  radius: 8,
                                                ),
                                                selected: allSelected,
                                                selectedColor: colorFromHex(
                                                  tag.colorHex,
                                                ).withValues(alpha: 0.28),
                                                onSelected: (_) =>
                                                    _toggleBatchVibe(
                                                      tag,
                                                      allHaveVibe: allSelected,
                                                    ),
                                              );
                                            },
                                          ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                        ],
                      ),
                loading: () => const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: CircularProgressIndicator()),
                ),
                error: (error, _) => Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                  child: Text('Failed to load vibes: $error'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
