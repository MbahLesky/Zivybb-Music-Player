import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/utils/duration_format.dart';
import '../../../data/models/song.dart';
import '../../../data/repositories/song_repository.dart';
import '../application/lyrics_parser.dart';
import '../application/playback_controller.dart';

/// Synchronized `.lrc` and plain-text lyrics viewer & editor sheet.
///
/// Highlights and auto-scrolls to the active line as playback progresses,
/// follows track changes automatically while open from Now Playing, and seeks
/// to any timed line when tapped. Also lets the user add or edit lyrics inline.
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
  String? _loadedSongId;
  int _loadToken = 0;
  bool _loading = true;
  bool _editing = false;
  late final TextEditingController _editController;
  final ScrollController _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    _editController = TextEditingController(text: widget.song.lyrics ?? '');
    _reloadLyrics(widget.song);
  }

  @override
  void dispose() {
    _editController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _reloadLyrics(Song song) async {
    _loadedSongId = song.id;
    final token = ++_loadToken;
    if (mounted) setState(() => _loading = true);
    final parsed = await loadLyricsForSong(song);
    if (!mounted || token != _loadToken) return;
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
    if (!mounted) return;
    final updatedSong = song.copyWith(lyrics: text.isEmpty ? null : text);
    setState(() => _editing = false);
    await _reloadLyrics(updatedSong);
  }

  @override
  Widget build(BuildContext context) {
    // Follow the currently playing track when playback advances while the
    // lyrics sheet is open (unless the user is mid-edit on the current song).
    final playingSong = ref.watch(
      playbackControllerProvider.select((s) => s.currentSong),
    );
    final activeBaseSong = (!_editing && playingSong != null)
        ? playingSong
        : widget.song;
    final liveSong =
        ref.watch(songStreamProvider(activeBaseSong.id)).value ??
        activeBaseSong;

    if (!_editing && liveSong.id != _loadedSongId) {
      _loadedSongId = liveSong.id;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _editing) return;
        _editController.text = liveSong.lyrics ?? '';
        unawaited(_reloadLyrics(liveSong));
      });
    }

    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final parsed = _lyrics ?? ParsedLyrics.empty;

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
                          '${liveSong.title} • ${liveSong.displayArtist}',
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
                  child: _LyricsList(
                    parsed: parsed,
                    scrollController: _scrollController,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Renders lyric lines and watches playback position only when [parsed.isSynced]
/// is true, keeping unsynced lyrics and the edit view free of 10 Hz rebuilds.
class _LyricsList extends ConsumerStatefulWidget {
  const _LyricsList({required this.parsed, required this.scrollController});

  final ParsedLyrics parsed;
  final ScrollController scrollController;

  @override
  ConsumerState<_LyricsList> createState() => _LyricsListState();
}

class _LyricsListState extends ConsumerState<_LyricsList> {
  static const _estimatedLineExtent = 48.0;
  int _lastScrolledIndex = -1;

  @override
  void didUpdateWidget(covariant _LyricsList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.parsed != widget.parsed) {
      _lastScrolledIndex = -1;
    }
  }

  void _maybeAutoScroll(int activeIndex) {
    if (activeIndex < 0 || activeIndex == _lastScrolledIndex) return;
    _lastScrolledIndex = activeIndex;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !widget.scrollController.hasClients) return;
      final position = widget.scrollController.position;
      final viewport = position.viewportDimension;
      final target = (activeIndex * _estimatedLineExtent - viewport * 0.35)
          .clamp(0.0, position.maxScrollExtent);
      widget.scrollController.animateTo(
        target,
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final activeIndex = widget.parsed.isSynced
        ? widget.parsed.activeIndexAt(
            ref.watch(playbackControllerProvider.select((s) => s.position)),
          )
        : -1;

    if (widget.parsed.isSynced) {
      _maybeAutoScroll(activeIndex);
    }

    return ListView.builder(
      controller: widget.scrollController,
      shrinkWrap: true,
      itemCount: widget.parsed.lines.length,
      itemBuilder: (context, index) {
        final line = widget.parsed.lines[index];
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
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: isActive
                  ? scheme.primaryContainer.withValues(alpha: 0.45)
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
                                  : widget.parsed.isSynced && activeIndex >= 0
                                  ? scheme.onSurfaceVariant
                                  : scheme.onSurface,
                            ),
                  ),
                ),
                if (line.timestamp != null)
                  Text(
                    formatTrackDuration(line.timestamp!),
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
    );
  }
}
