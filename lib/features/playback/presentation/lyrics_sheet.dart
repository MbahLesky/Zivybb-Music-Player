import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/models/song.dart';
import '../../../data/repositories/song_repository.dart';
import '../application/lyrics_parser.dart';
import '../application/playback_controller.dart';

/// Synchronized `.lrc` and plain-text lyrics viewer & editor sheet.
///
/// Highlights the active line as playback progresses and seeks to any timed
/// line when tapped. Also lets the user add or edit lyrics inline.
class LyricsSheet extends ConsumerStatefulWidget {
  const LyricsSheet({super.key, required this.song});

  final Song song;

  static Future<void> show(BuildContext context, Song song) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => LyricsSheet(song: song),
    );
  }

  @override
  ConsumerState<LyricsSheet> createState() => _LyricsSheetState();
}

class _LyricsSheetState extends ConsumerState<LyricsSheet> {
  ParsedLyrics? _lyrics;
  bool _loading = true;
  bool _editing = false;
  late final TextEditingController _editController;

  @override
  void initState() {
    super.initState();
    _editController = TextEditingController(text: widget.song.lyrics ?? '');
    _reloadLyrics(widget.song);
  }

  @override
  void dispose() {
    _editController.dispose();
    super.dispose();
  }

  Future<void> _reloadLyrics(Song song) async {
    setState(() => _loading = true);
    final parsed = await loadLyricsForSong(song);
    if (!mounted) return;
    setState(() {
      _lyrics = parsed;
      _loading = false;
    });
  }

  Future<void> _saveLyrics(Song song) async {
    final text = _editController.text.trim();
    await ref
        .read(songRepositoryProvider)
        .updateLyrics(song.id, text.isEmpty ? null : text);
    final updatedSong = song.copyWith(lyrics: text.isEmpty ? null : text);
    setState(() => _editing = false);
    await _reloadLyrics(updatedSong);
  }

  @override
  Widget build(BuildContext context) {
    final liveSong =
        ref.watch(songStreamProvider(widget.song.id)).value ?? widget.song;
    final position = ref.watch(
      playbackControllerProvider.select((s) => s.position),
    );
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final parsed = _lyrics ?? ParsedLyrics.empty;
    final activeIndex = parsed.activeIndexAt(position);

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.82,
        ),
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            20,
            0,
            20,
            MediaQuery.viewInsetsOf(context).bottom + 16,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Lyrics', style: theme.textTheme.titleLarge),
                        Text(
                          '${liveSong.title} • ${liveSong.artist}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (_editing) ...[
                    TextButton(
                      onPressed: () => setState(() => _editing = false),
                      child: const Text('Cancel'),
                    ),
                    FilledButton(
                      onPressed: () => _saveLyrics(liveSong),
                      child: const Text('Save'),
                    ),
                  ] else
                    IconButton(
                      icon: const Icon(Icons.edit_note),
                      tooltip: 'Edit lyrics',
                      onPressed: () {
                        _editController.text = liveSong.lyrics ?? '';
                        setState(() => _editing = true);
                      },
                    ),
                ],
              ),
              const SizedBox(height: 12),
              if (_editing)
                Flexible(
                  child: TextField(
                    controller: _editController,
                    autofocus: true,
                    minLines: 8,
                    maxLines: 16,
                    decoration: const InputDecoration(
                      hintText:
                          'Paste plain lyrics or synchronized [mm:ss.xx] .lrc lines…',
                      border: OutlineInputBorder(),
                    ),
                  ),
                )
              else if (_loading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 48),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (parsed.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 40),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.lyrics_outlined,
                        size: 48,
                        color: scheme.onSurfaceVariant,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'No lyrics found for this track.',
                        style: theme.textTheme.titleMedium,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Place a matching .lrc file next to the audio file or add lyrics here.',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 16),
                      OutlinedButton.icon(
                        icon: const Icon(Icons.add),
                        label: const Text('Add lyrics'),
                        onPressed: () {
                          _editController.text = liveSong.lyrics ?? '';
                          setState(() => _editing = true);
                        },
                      ),
                    ],
                  ),
                )
              else
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: parsed.lines.length,
                    itemBuilder: (context, index) {
                      final line = parsed.lines[index];
                      final isActive = index == activeIndex;
                      final canSeek = line.timestamp != null;
                      return InkWell(
                        borderRadius: BorderRadius.circular(10),
                        onTap: canSeek
                            ? () => ref
                                  .read(playbackControllerProvider.notifier)
                                  .seek(line.timestamp!)
                            : null,
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 200),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: isActive
                                ? scheme.primaryContainer.withValues(
                                    alpha: 0.45,
                                  )
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  line.text.isEmpty ? '♪' : line.text,
                                  style:
                                      (isActive
                                              ? theme.textTheme.titleMedium
                                              : theme.textTheme.bodyLarge)
                                          ?.copyWith(
                                            fontWeight: isActive
                                                ? FontWeight.w700
                                                : FontWeight.w400,
                                            color: isActive
                                                ? scheme.primary
                                                : parsed.isSynced &&
                                                      activeIndex >= 0
                                                ? scheme.onSurfaceVariant
                                                : scheme.onSurface,
                                          ),
                                ),
                              ),
                              if (line.timestamp != null)
                                Text(
                                  _formatTimestamp(line.timestamp!),
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: isActive
                                        ? scheme.primary
                                        : scheme.onSurfaceVariant,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  String _formatTimestamp(Duration d) {
    final mins = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final secs = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$mins:$secs';
  }
}

