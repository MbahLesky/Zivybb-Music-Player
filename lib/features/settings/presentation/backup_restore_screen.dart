import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

import '../../../data/repositories/backup_repository.dart';
import '../../../shared/widgets/gradient_app_bar.dart';
import '../../../shared/widgets/mini_player.dart';
import '../../../shared/widgets/gradient_button.dart';
import '../../playlists/application/vibe_playlist_generator.dart';

/// Back up or restore playlists, liked songs, vibes, and settings
/// (Screens.md #13, SRS F-5.1/F-5.2).
class BackupRestoreScreen extends ConsumerStatefulWidget {
  const BackupRestoreScreen({super.key});

  @override
  ConsumerState<BackupRestoreScreen> createState() =>
      _BackupRestoreScreenState();
}

class _BackupRestoreScreenState extends ConsumerState<BackupRestoreScreen> {
  bool _busy = false;

  Future<void> _backUpNow() async {
    setState(() => _busy = true);
    try {
      await ref.read(backupRepositoryProvider).createBackup();
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Backup created.')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Failed to create backup: $e')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restore(String backupId) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Restore backup?'),
        content: const Text(
          'This adds back the playlists, liked songs, vibes, and vibe folders from '
          'this backup, and applies its settings. It won\'t remove anything '
          'you\'ve added since.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Restore'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    setState(() => _busy = true);
    try {
      await ref.read(backupRepositoryProvider).restoreBackup(backupId);
      await ref.read(vibePlaylistGeneratorProvider).regenerateAll();
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Backup restored.')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Failed to restore backup: $e')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deleteBackup(BackupEntry entry) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete backup?'),
        content: Text(
          'Delete the backup from ${_formatTimestamp(entry.createdAt)}? '
          'This cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    try {
      await ref.read(backupRepositoryProvider).deleteBackup(entry.id);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Failed to delete backup: $e')));
      }
    }
  }

  Future<void> _restoreFromFile() async {
    final List<PlatformFile> files;
    try {
      files = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['json'],
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not open file picker: $e')),
        );
      }
      return;
    }
    if (files.isEmpty) return;

    final selected = files.first;
    final path = selected.path;
    if (path == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not access the selected file.')),
        );
      }
      return;
    }

    if (!mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Restore from file?'),
        content: Text(
          'This adds back the playlists, liked songs, vibes, and vibe folders from '
          '"${selected.name}", and applies its settings. '
          'It won\'t remove anything you\'ve added since.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Restore'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    setState(() => _busy = true);
    try {
      await ref.read(backupRepositoryProvider).restoreFromFile(File(path));
      await ref.read(vibePlaylistGeneratorProvider).regenerateAll();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Backup restored from file.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Failed to restore backup: $e')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final backups = ref.watch(backupsStreamProvider);

    return Scaffold(
      bottomNavigationBar: const MiniPlayer(),
      appBar: const GradientAppBar(title: Text('Backup & Restore')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Expanded(
                  child: GradientButton(
                    onPressed: _busy ? null : _backUpNow,
                    icon: Icons.backup,
                    child: const Text('Back Up Now'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _busy ? null : _restoreFromFile,
                    icon: const Icon(Icons.file_open_outlined),
                    label: const Text('Restore File'),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (_busy) const LinearProgressIndicator(),
          Expanded(
            child: backups.when(
              data: (entries) {
                if (entries.isEmpty) {
                  return const Center(child: Text('No backups yet.'));
                }
                return ListView.builder(
                  itemCount: entries.length,
                  itemBuilder: (context, index) {
                    final entry = entries[index];
                    return ListTile(
                      leading: const Icon(Icons.history),
                      title: Text(_formatTimestamp(entry.createdAt)),
                      subtitle: const Text('Tap Export to keep a copy'),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          TextButton(
                            onPressed: _busy ? null : () => _restore(entry.id),
                            child: const Text('Restore'),
                          ),
                          IconButton(
                            icon: const Icon(Icons.ios_share),
                            tooltip: 'Export backup',
                            onPressed: _busy ? null : () => _export(entry),
                          ),
                          IconButton(
                            icon: const Icon(Icons.delete_outline),
                            tooltip: 'Delete backup',
                            onPressed: _busy
                                ? null
                                : () => _deleteBackup(entry),
                          ),
                        ],
                      ),
                    );
                  },
                );
              },
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (error, _) =>
                  Center(child: Text('Failed to load backups: $error')),
            ),
          ),
        ],
      ),
    );
  }

  /// Hands the backup file to Android's share sheet.
  ///
  /// Backups otherwise live in app-private storage, which Android wipes on
  /// uninstall — exporting is what makes them survive reinstalling the app
  /// or moving to a new phone (SRS F-5.1).
  Future<void> _export(BackupEntry entry) async {
    final messenger = ScaffoldMessenger.of(context);
    final file = File(entry.filePath);
    if (!await file.exists()) {
      messenger.showSnackBar(
        const SnackBar(content: Text('That backup file is missing.')),
      );
      return;
    }
    try {
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(entry.filePath, mimeType: 'application/json')],
          subject: 'Zivybb backup ${_formatTimestamp(entry.createdAt)}',
        ),
      );
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(content: Text('Failed to export backup: $e')),
      );
    }
  }

  String _formatTimestamp(DateTime dateTime) {
    String twoDigits(int value) => value.toString().padLeft(2, '0');
    return '${dateTime.year}-${twoDigits(dateTime.month)}-${twoDigits(dateTime.day)} '
        '${twoDigits(dateTime.hour)}:${twoDigits(dateTime.minute)}';
  }
}
