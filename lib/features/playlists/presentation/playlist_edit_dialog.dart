import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

/// Result of [showPlaylistEditDialog]. [coverImagePath] is only set when the
/// user picked a *new* image this time — `null` means "leave it unchanged."
class PlaylistEditResult {
  const PlaylistEditResult({required this.name, this.coverImagePath});

  final String name;
  final String? coverImagePath;
}

/// Prompts for a playlist name, optionally with a cover-photo picker.
/// Returns `null` if the user cancels.
Future<PlaylistEditResult?> showPlaylistEditDialog(
  BuildContext context, {
  required String title,
  String initialValue = '',
  bool showCoverPicker = false,
  String? currentCoverPath,
}) {
  return showDialog<PlaylistEditResult>(
    context: context,
    builder: (_) => _PlaylistEditDialog(
      title: title,
      initialValue: initialValue,
      showCoverPicker: showCoverPicker,
      currentCoverPath: currentCoverPath,
    ),
  );
}

class _PlaylistEditDialog extends StatefulWidget {
  const _PlaylistEditDialog({
    required this.title,
    required this.initialValue,
    required this.showCoverPicker,
    required this.currentCoverPath,
  });

  final String title;
  final String initialValue;
  final bool showCoverPicker;
  final String? currentCoverPath;

  @override
  State<_PlaylistEditDialog> createState() => _PlaylistEditDialogState();
}

class _PlaylistEditDialogState extends State<_PlaylistEditDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialValue,
  );
  late String? _pickedCoverPath = widget.currentCoverPath;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _pickCover() async {
    try {
      final picked = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 800,
      );
      if (!mounted || picked == null) return;
      setState(() => _pickedCoverPath = picked.path);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not open image picker.')),
      );
    }
  }

  void _submit() {
    Navigator.of(context).pop(
      PlaylistEditResult(
        name: _controller.text.trim(),
        coverImagePath: _pickedCoverPath == widget.currentCoverPath
            ? null
            : _pickedCoverPath,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final coverPath = _pickedCoverPath;

    return AlertDialog(
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.showCoverPicker)
            Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: GestureDetector(
                onTap: _pickCover,
                child: SizedBox(
                  width: 72,
                  height: 72,
                  child: ClipOval(
                    child: coverPath != null
                        ? Image.file(
                            File(coverPath),
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) =>
                                _coverPlaceholder(scheme),
                          )
                        : _coverPlaceholder(scheme),
                  ),
                ),
              ),
            ),
          TextField(
            controller: _controller,
            autofocus: true,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _submit(),
            decoration: const InputDecoration(hintText: 'Playlist name'),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        TextButton(onPressed: _submit, child: const Text('Save')),
      ],
    );
  }

  Widget _coverPlaceholder(ColorScheme scheme) {
    return ColoredBox(
      color: scheme.surfaceContainerHighest,
      child: Icon(
        Icons.add_photo_alternate_outlined,
        color: scheme.onSurfaceVariant,
      ),
    );
  }
}
