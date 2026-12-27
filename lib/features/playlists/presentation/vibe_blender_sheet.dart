import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/utils/color_hex.dart';
import '../../../data/models/song.dart';
import '../../../data/models/vibe_tag.dart';
import '../../../data/repositories/playlist_repository.dart';
import '../../library/application/library_controller.dart';
import '../../playback/application/playback_controller.dart';
import '../../vibe_tagging/application/vibe_tagging_controller.dart';
import 'playlist_edit_dialog.dart';

/// Pure filtering helper for the Vibe Blender smart-mix builder.
///
/// Returns non-missing tracks from [songs] that satisfy:
///  * [includeVibeIds]: at least one (when [matchAll] is `false`) or all (when
///    [matchAll] is `true`) of the selected vibe IDs;
///  * [excludeVibeIds]: none of the excluded vibe IDs;
///  * [likedOnly]: `song.isLiked == true` when enabled.
///
/// Returns an empty list until at least one criterion is chosen.
List<Song> blendVibeSongs({
  required List<Song> songs,
  required Map<String, List<String>> songVibeIds,
  required Set<String> includeVibeIds,
  Set<String> excludeVibeIds = const {},
  bool matchAll = false,
  bool likedOnly = false,
}) {
  if (includeVibeIds.isEmpty && excludeVibeIds.isEmpty && !likedOnly) {
    return const [];
  }

  return [
    for (final song in songs)
      if (!song.isMissing &&
          (!likedOnly || song.isLiked) &&
          _matchesVibes(
            songVibeIds[song.id] ?? const [],
            includeVibeIds: includeVibeIds,
            excludeVibeIds: excludeVibeIds,
            matchAll: matchAll,
          ))
        song,
  ];
}

bool _matchesVibes(
  List<String> songVibes, {
  required Set<String> includeVibeIds,
  required Set<String> excludeVibeIds,
  required bool matchAll,
}) {
  if (excludeVibeIds.isNotEmpty && excludeVibeIds.any(songVibes.contains)) {
    return false;
  }
  if (includeVibeIds.isEmpty) return true;
  return matchAll
      ? includeVibeIds.every(songVibes.contains)
      : includeVibeIds.any(songVibes.contains);
}

/// Interactive "Vibe Blender" sheet that combines multiple vibes (`ANY` / `ALL`,
/// excluded vibes, and liked-only filtering) to play, shuffle, or save as a
/// playlist.
class VibeBlenderSheet extends ConsumerStatefulWidget {
  const VibeBlenderSheet({super.key});

  static Future<void> show(BuildContext context) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => const VibeBlenderSheet(),
    );
  }

  @override
  ConsumerState<VibeBlenderSheet> createState() => _VibeBlenderSheetState();
}

class _VibeBlenderSheetState extends ConsumerState<VibeBlenderSheet> {
  final _includeIds = <String>{};
  final _excludeIds = <String>{};
  bool _matchAll = false;
  bool _likedOnly = false;

  void _toggleInclude(String id) {
    setState(() {
      if (!_includeIds.remove(id)) {
        _includeIds.add(id);
        _excludeIds.remove(id);
      }
    });
  }

  void _toggleExclude(String id) {
    setState(() {
      if (!_excludeIds.remove(id)) {
        _excludeIds.add(id);
        _includeIds.remove(id);
      }
    });
  }

  String _defaultPlaylistName(List<VibeTag> allTags) {
    final byId = {for (final t in allTags) t.id: t.label};
    final includedLabels = [
      for (final id in _includeIds)
        if (byId[id] != null) byId[id]!,
    ];
    if (includedLabels.isNotEmpty) {
      final joiner = _matchAll ? ' & ' : ' + ';
      return '${includedLabels.take(3).join(joiner)} Mix';
    }
    if (_likedOnly) return 'Liked Vibe Mix';
    return 'Custom Vibe Mix';
  }

  Future<void> _saveAsPlaylist(
    BuildContext context,
    List<Song> matched,
    List<VibeTag> tags,
  ) async {
    final result = await showPlaylistEditDialog(
      context,
      title: 'Save Vibe Mix',
      initialValue: _defaultPlaylistName(tags),
    );
    if (result == null || result.name.trim().isEmpty || !context.mounted) {
      return;
    }
    final repo = ref.read(playlistRepositoryProvider);
    final playlist = await repo.createPlaylist(result.name.trim());
    await repo.addSongs(playlist.id, [for (final s in matched) s.id]);
    if (context.mounted) {
      Navigator.of(context).pop();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Saved "${result.name.trim()}" (${matched.length} songs)',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tags = ref.watch(vibeTagsStreamProvider).value ?? const <VibeTag>[];
    final songs = ref.watch(libraryStreamProvider).value ?? const <Song>[];
    final songVibeIds =
        ref.watch(songVibeIdsStreamProvider).value ??
        const <String, List<String>>{};

    final matched = blendVibeSongs(
      songs: songs,
      songVibeIds: songVibeIds,
      includeVibeIds: _includeIds,
      excludeVibeIds: _excludeIds,
      matchAll: _matchAll,
      likedOnly: _likedOnly,
    );

    final hasCriteria =
        _includeIds.isNotEmpty || _excludeIds.isNotEmpty || _likedOnly;

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.86,
        ),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          children: [
            Row(
              children: [
                Icon(Icons.auto_awesome, color: scheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Vibe Blender',
                    style: theme.textTheme.titleLarge,
                  ),
                ),
                if (hasCriteria)
                  TextButton(
                    onPressed: () => setState(() {
                      _includeIds.clear();
                      _excludeIds.clear();
                      _matchAll = false;
                      _likedOnly = false;
                    }),
                    child: const Text('Reset'),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'Blend multiple vibes and filters into an instant mix or saved playlist.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('Include vibes', style: theme.textTheme.titleSmall),
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: false, label: Text('Match ANY')),
                    ButtonSegment(value: true, label: Text('Match ALL')),
                  ],
                  selected: {_matchAll},
                  onSelectionChanged: (s) =>
                      setState(() => _matchAll = s.first),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (tags.isEmpty)
              Text(
                'No vibe tags available yet.',
                style: theme.textTheme.bodySmall,
              )
            else
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final tag in tags)
                    FilterChip(
                      label: Text(tag.label),
                      selected: _includeIds.contains(tag.id),
                      selectedColor: colorFromHex(
                        tag.colorHex,
                      ).withValues(alpha: 0.28),
                      checkmarkColor: colorFromHex(tag.colorHex),
                      side: BorderSide(
                        color: _includeIds.contains(tag.id)
                            ? colorFromHex(tag.colorHex)
                            : scheme.outlineVariant,
                      ),
                      onSelected: (_) => _toggleInclude(tag.id),
                    ),
                ],
              ),
            const SizedBox(height: 16),
            Text('Exclude vibes (optional)', style: theme.textTheme.titleSmall),
            const SizedBox(height: 8),
            if (tags.isNotEmpty)
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final tag in tags)
                    FilterChip(
                      label: Text('No ${tag.label}'),
                      selected: _excludeIds.contains(tag.id),
                      selectedColor: scheme.errorContainer,
                      checkmarkColor: scheme.onErrorContainer,
                      onSelected: (_) => _toggleExclude(tag.id),
                    ),
                ],
              ),
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              secondary: const Icon(Icons.favorite_outline),
              title: const Text('Liked songs only'),
              value: _likedOnly,
              onChanged: (v) => setState(() => _likedOnly = v),
            ),
            const Divider(height: 20),
            Row(
              children: [
                Icon(
                  Icons.library_music_outlined,
                  size: 18,
                  color: scheme.primary,
                ),
                const SizedBox(width: 8),
                Text(
                  !hasCriteria
                      ? 'Pick at least one vibe or filter above'
                      : '${matched.length} matching ${matched.length == 1 ? 'song' : 'songs'}',
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: matched.isEmpty
                        ? scheme.onSurfaceVariant
                        : scheme.primary,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    icon: const Icon(Icons.play_arrow),
                    label: const Text('Play'),
                    onPressed: matched.isEmpty
                        ? null
                        : () {
                            ref
                                .read(playbackControllerProvider.notifier)
                                .playQueue(matched, startIndex: 0);
                            Navigator.of(context).pop();
                          },
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton.tonalIcon(
                    icon: const Icon(Icons.shuffle),
                    label: const Text('Shuffle'),
                    onPressed: matched.isEmpty
                        ? null
                        : () {
                            ref
                                .read(playbackControllerProvider.notifier)
                                .shuffleAndPlay(matched);
                            Navigator.of(context).pop();
                          },
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.outlined(
                  icon: const Icon(Icons.playlist_add_check),
                  tooltip: 'Save as playlist',
                  onPressed: matched.isEmpty
                      ? null
                      : () => _saveAsPlaylist(context, matched, tags),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
