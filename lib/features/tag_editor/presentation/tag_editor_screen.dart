import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/models/song.dart';
import '../../../data/repositories/song_repository.dart';
import '../../../shared/widgets/gradient_app_bar.dart';

/// Edit a song's metadata (Screens.md #9, SRS F-6.1).
///
/// Edits Zivybb's cache, not the audio file's own tags — see
/// [SongRepository.updateMetadata] for why the edit still sticks across
/// future library scans.
class TagEditorScreen extends ConsumerStatefulWidget {
  const TagEditorScreen({super.key, required this.song});

  final Song song;

  @override
  ConsumerState<TagEditorScreen> createState() => _TagEditorScreenState();
}

class _TagEditorScreenState extends ConsumerState<TagEditorScreen> {
  late final _titleController = TextEditingController(text: widget.song.title);
  late final _artistController = TextEditingController(
    text: widget.song.artist,
  );
  late final _albumController = TextEditingController(text: widget.song.album);
  late final _lyricsController = TextEditingController(
    text: widget.song.lyrics ?? '',
  );
  bool _saving = false;
  String? _titleError;

  @override
  void dispose() {
    _titleController.dispose();
    _artistController.dispose();
    _albumController.dispose();
    _lyricsController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final title = _titleController.text.trim();
    if (title.isEmpty) {
      setState(() => _titleError = 'Title cannot be empty');
      return;
    }
    setState(() {
      _titleError = null;
      _saving = true;
    });
    final rawLyrics = _lyricsController.text.trim();
    try {
      await ref
          .read(songRepositoryProvider)
          .updateMetadata(
            widget.song.id,
            title: title,
            artist: _artistController.text.trim(),
            album: _albumController.text.trim(),
            lyrics: rawLyrics.isEmpty ? null : rawLyrics,
            updateLyrics: true,
          );
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Could not save tags: $e')));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: GradientAppBar(
        title: const Text('Edit Tags'),
        actions: [
          TextButton(
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(context).colorScheme.onPrimary,
            ),
            onPressed: _saving ? null : _save,
            child: const Text('Save'),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: _titleController,
            onChanged: (_) {
              if (_titleError != null) setState(() => _titleError = null);
            },
            decoration: InputDecoration(
              labelText: 'Title',
              errorText: _titleError,
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _artistController,
            decoration: const InputDecoration(labelText: 'Artist'),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _albumController,
            decoration: const InputDecoration(labelText: 'Album'),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _lyricsController,
            minLines: 4,
            maxLines: 12,
            decoration: const InputDecoration(
              labelText: 'Lyrics (plain text or [mm:ss.xx] LRC)',
              alignLabelWithHint: true,
            ),
          ),
        ],
      ),
    );
  }
}
