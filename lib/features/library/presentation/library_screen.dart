import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../../data/models/song.dart';
import '../../../data/repositories/equalizer_preset_repository.dart';
import '../../../data/repositories/vibe_tag_repository.dart';
import '../../../data/repositories/song_repository.dart';
import '../../../routes/app_routes.dart';
import '../../../shared/widgets/app_bar_icon_action.dart';
import '../../../shared/widgets/gradient_app_bar.dart';
import '../../../shared/widgets/gradient_button.dart';
import '../../../shared/widgets/mini_player.dart';
import '../../../shared/widgets/song_list_tile.dart';
import '../../../shared/widgets/zivybb_logo.dart';
import '../../discovery/presentation/song_discovery_screen.dart';
import '../../playback/application/playback_controller.dart';
import '../../playlists/application/vibe_playlist_generator.dart';
import '../../playlists/presentation/playlist_list_screen.dart';
import '../../playlists/presentation/save_to_playlist_sheet.dart';
import '../../settings/presentation/settings_screen.dart';
import '../../vibe_tagging/presentation/vibe_tagging_screen.dart';
import '../application/library_controller.dart';
import '../application/library_selection_controller.dart';
import '../application/library_view_controller.dart';
import 'folder_browser_tab.dart';
import 'library_view_sheet.dart';
import 'listening_stats_screen.dart';
import 'missing_files_screen.dart';

/// Primary landing screen: entry point to the user's local music
/// (Screens.md #2). Tabs cover All Songs, Playlists, Folders, and Liked.
class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({super.key});

  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _runStartupTasks());
  }

  Future<void> _runStartupTasks() async {
    Future<void> runSafe(Future<void> Function() step) async {
      if (!mounted) return;
      try {
        await step();
      } catch (e, st) {
        debugPrint('Startup task failed: $e\n$st');
      }
    }

    // Seed built-in vibes and EQ presets early (fast local DB checks) so
    // sheets opened before the media scan completes are never empty.
    await runSafe(() => ref.read(vibeTagRepositoryProvider).ensureSeeded());
    await runSafe(
      () => ref.read(equalizerPresetRepositoryProvider).ensureSeeded(),
    );

    // Restored before the device scan so the mini player is back within a
    // frame or two instead of after a full rescan.
    await runSafe(
      () => ref.read(playbackControllerProvider.notifier).restoreSession(),
    );
    await runSafe(() => ref.read(libraryControllerProvider.notifier).refresh());

    // Strictly after the library scan's own permission prompt, and never
    // from main(): permission_handler rejects a request made while another
    // is still in flight, so firing this at startup raced the media prompt
    // and was the request that tended to lose — leaving Android 13+ with no
    // permission to post the playback notification and no second ask.
    await runSafe(_requestNotificationPermission);
    await runSafe(() => ref.read(songRepositoryProvider).detectMissingFiles());
    await runSafe(
      () => ref.read(vibePlaylistGeneratorProvider).regenerateAll(),
    );
  }

  /// Asks for POST_NOTIFICATIONS (Android 13+), which the playback
  /// notification and its lock-screen controls cannot appear without.
  ///
  /// Best-effort by design: playback itself works either way, so a refusal
  /// is not worth blocking the library on. Only ever prompts when the
  /// permission is still undecided — `request()` on a permanently denied
  /// permission returns immediately without a dialog, and re-asking every
  /// launch would be noise.
  Future<void> _requestNotificationPermission() async {
    try {
      if (await Permission.notification.isDenied) {
        await Permission.notification.request();
      }
    } on MissingPluginException {
      // No permission plugin on this platform (or in tests).
    } on PlatformException {
      // Nothing actionable — the notification simply won't appear.
    }
  }

  @override
  Widget build(BuildContext context) {
    final missingCount = ref.watch(
      missingSongsStreamProvider.select((v) => v.value?.length ?? 0),
    );
    // The shuffle button honours whatever the user has filtered down to, so
    // "shuffle all" never silently reaches past a search they can see.
    final hasShuffleable = ref.watch(
      filteredLibraryProvider.select((songs) => songs.isNotEmpty),
    );

    return DefaultTabController(
      length: 4,
      child: Scaffold(
        appBar: GradientAppBar(
          title: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const ZivybbLogo(size: 28),
              const SizedBox(width: 10),
              const Text('Zivybb'),
            ],
          ),
          actions: [
            AppBarIconAction(
              icon: const Icon(Icons.insights_outlined),
              tooltip: 'Listening insights',
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(
                  settings: const RouteSettings(name: AppRoutes.listeningStats),
                  builder: (_) => const ListeningStatsScreen(),
                ),
              ),
            ),
            AppBarIconAction(
              icon: const Icon(Icons.auto_awesome),
              tooltip: 'Discover',
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(
                  settings: const RouteSettings(name: AppRoutes.discovery),
                  builder: (_) => const SongDiscoveryScreen(),
                ),
              ),
            ),
            AppBarIconAction(
              icon: Badge(
                label: Text('$missingCount'),
                isLabelVisible: missingCount > 0,
                child: const Icon(Icons.error_outline),
              ),
              tooltip: 'Missing files',
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const MissingFilesScreen()),
              ),
            ),
            AppBarIconAction(
              icon: const Icon(Icons.settings),
              tooltip: 'Settings',
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(
                  settings: const RouteSettings(name: AppRoutes.settings),
                  builder: (_) => const SettingsScreen(),
                ),
              ),
            ),
            const SizedBox(width: 4),
          ],
        ),
        body: Builder(
          builder: (context) {
            final theme = Theme.of(context);
            return Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    theme.colorScheme.surfaceContainerLow,
                    theme.colorScheme.surface,
                  ],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
              ),
              child: SafeArea(
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                      child: TabBar(
                        dividerHeight: 0,
                        labelPadding: const EdgeInsets.symmetric(horizontal: 6),
                        indicatorSize: TabBarIndicatorSize.tab,
                        splashFactory: NoSplash.splashFactory,
                        overlayColor: const WidgetStatePropertyAll(
                          Colors.transparent,
                        ),
                        indicator: BoxDecoration(
                          color: theme.colorScheme.primaryContainer,
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: theme.colorScheme.primary.withValues(
                              alpha: 0.22,
                            ),
                          ),
                        ),
                        labelColor: theme.colorScheme.onPrimaryContainer,
                        unselectedLabelColor:
                            theme.colorScheme.onSurfaceVariant,
                        labelStyle: theme.textTheme.labelLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                        unselectedLabelStyle: theme.textTheme.labelLarge
                            ?.copyWith(fontWeight: FontWeight.w600),
                        tabs: const [
                          Tab(text: 'Songs'),
                          Tab(text: 'Playlists'),
                          Tab(text: 'Folders'),
                          Tab(text: 'Liked'),
                        ],
                      ),
                    ),
                    const Expanded(
                      child: TabBarView(
                        children: [
                          _AllSongsTab(),
                          PlaylistListScreen(),
                          FolderBrowserTab(),
                          _LikedSongsTab(),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
        floatingActionButton: !hasShuffleable
            ? null
            : GradientFab(
                icon: Icons.shuffle,
                tooltip: 'Shuffle play all',
                onPressed: () => ref
                    .read(playbackControllerProvider.notifier)
                    .shuffleAndPlay(ref.read(filteredLibraryProvider)),
              ),
        bottomNavigationBar: const MiniPlayer(),
      ),
    );
  }
}

class _AllSongsTab extends ConsumerWidget {
  const _AllSongsTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(
      libraryStreamProvider.select(
        (v) => (
          isLoading: v.isLoading && !v.hasValue,
          error: v.hasValue ? null : v.error,
          hasAnySongs: v.value?.isNotEmpty ?? false,
        ),
      ),
    );
    final visible = ref.watch(filteredLibraryProvider);
    final scanStatus = ref.watch(libraryControllerProvider);

    return RefreshIndicator(
      onRefresh: () => ref.read(libraryControllerProvider.notifier).refresh(),
      child: status.isLoading
          ? const Center(child: CircularProgressIndicator())
          : status.error != null
          ? Center(child: Text('Failed to load library: ${status.error}'))
          : _SongList(
              visible: visible,
              hasAnySongs: status.hasAnySongs,
              emptyMessage: scanStatus.isLoading
                  ? 'Scanning your device for music…'
                  : scanStatus.hasError
                  ? 'Could not scan your music library. Pull down to try again.'
                  : 'No songs found yet. Pull down to scan.',
            ),
    );
  }
}

class _LikedSongsTab extends ConsumerWidget {
  const _LikedSongsTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(
      likedSongsStreamProvider.select(
        (v) => (
          isLoading: v.isLoading && !v.hasValue,
          error: v.hasValue ? null : v.error,
          hasAnySongs: v.value?.isNotEmpty ?? false,
        ),
      ),
    );
    final visible = ref.watch(filteredLikedSongsProvider);

    if (status.isLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (status.error != null) {
      return Center(child: Text('Failed to load liked songs: ${status.error}'));
    }
    return _SongList(
      visible: visible,
      hasAnySongs: status.hasAnySongs,
      emptyMessage: 'No liked songs yet.',
    );
  }
}

/// A searchable, sortable song list — the shared body of the Songs and Liked
/// tabs. Both share one search query and sort order, so switching tabs keeps
/// whatever view the user set up.
class _SongList extends ConsumerWidget {
  const _SongList({
    required this.visible,
    required this.hasAnySongs,
    required this.emptyMessage,
  });

  /// The already-filtered and sorted list from the memoized provider.
  final List<Song> visible;

  /// Whether the underlying unfiltered source has any songs at all.
  final bool hasAnySongs;

  /// Shown when [hasAnySongs] is false (as opposed to being filtered empty,
  /// which gets a "no matches" message instead).
  final String emptyMessage;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selection = ref.watch(librarySelectionProvider);
    final selectionController = ref.read(librarySelectionProvider.notifier);
    final selectedSongs = [
      for (final song in visible)
        if (selection.selectedSongIds.contains(song.id)) song,
    ];

    return Column(
      children: [
        const LibraryViewControls(),
        if (selection.isSelectionMode)
          _BatchSelectionBar(
            selectedSongs: selectedSongs,
            totalVisibleCount: visible.length,
            onSelectAll: () =>
                selectionController.selectAll(visible.map((song) => song.id)),
            onClear: selectionController.clear,
          ),
        Expanded(
          child: visible.isEmpty
              ? ListView(
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(32),
                      child: Center(
                        child: Text(
                          !hasAnySongs
                              ? emptyMessage
                              : noMatchMessage(
                                  query: ref.watch(librarySearchQueryProvider),
                                  view: ref.watch(libraryViewProvider),
                                  vibeFolderName: ref.watch(
                                    libraryVibeCategoryNameProvider,
                                  ),
                                ),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                  ],
                )
              : ListView.builder(
                  itemCount: visible.length,
                  itemBuilder: (context, index) {
                    final song = visible[index];
                    return SongListTile(
                      song: song,
                      selectionMode: selection.isSelectionMode,
                      selected: selection.selectedSongIds.contains(song.id),
                      onSelectToggle: () =>
                          selectionController.toggleSong(song.id),
                      onEnterSelectionMode: () => selectionController
                          .enterSelectionMode(initialSongId: song.id),
                      onTap: () => ref
                          .read(playbackControllerProvider.notifier)
                          .playQueue(visible, startIndex: index),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class _BatchSelectionBar extends ConsumerWidget {
  const _BatchSelectionBar({
    required this.selectedSongs,
    required this.totalVisibleCount,
    required this.onSelectAll,
    required this.onClear,
  });

  final List<Song> selectedSongs;
  final int totalVisibleCount;
  final VoidCallback onSelectAll;
  final VoidCallback onClear;

  Future<void> _confirmBatchRemove(BuildContext context, WidgetRef ref) async {
    if (selectedSongs.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Remove ${selectedSongs.length} songs from library?'),
        content: const Text(
          'This removes the selected songs from Zivybb, their playlists, and their vibes. The files stay on your device.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    final songIds = [for (final song in selectedSongs) song.id];
    await ref.read(songRepositoryProvider).deleteManyFromLibrary(songIds);
    await ref.read(vibePlaylistGeneratorProvider).regenerateAll();
    final playback = ref.read(playbackControllerProvider.notifier);
    for (final id in songIds) {
      await playback.removeSongById(id);
    }
    onClear();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final count = selectedSongs.length;

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      child: Material(
        color: scheme.secondaryContainer.withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Row(
            children: [
              IconButton(
                icon: const Icon(Icons.close, size: 20),
                tooltip: 'Exit selection',
                onPressed: onClear,
              ),
              Expanded(
                child: Text(
                  '$count selected',
                  style: Theme.of(
                    context,
                  ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
              if (count < totalVisibleCount)
                TextButton(onPressed: onSelectAll, child: const Text('All')),
              IconButton(
                icon: const Icon(Icons.playlist_play, size: 22),
                tooltip: 'Play next',
                onPressed: count == 0
                    ? null
                    : () async {
                        await ref
                            .read(playbackControllerProvider.notifier)
                            .playNext(selectedSongs);
                        onClear();
                      },
              ),
              IconButton(
                icon: const Icon(Icons.add_to_queue_outlined, size: 20),
                tooltip: 'Add to queue',
                onPressed: count == 0
                    ? null
                    : () async {
                        await ref
                            .read(playbackControllerProvider.notifier)
                            .addToQueue(selectedSongs);
                        onClear();
                      },
              ),
              IconButton(
                icon: const Icon(Icons.playlist_add, size: 22),
                tooltip: 'Save to playlist',
                onPressed: count == 0
                    ? null
                    : () async {
                        await SaveToPlaylistSheet.showMultiple(
                          context,
                          selectedSongs,
                        );
                        onClear();
                      },
              ),
              IconButton(
                icon: const Icon(Icons.sell_outlined, size: 20),
                tooltip: 'Batch vibe tags',
                onPressed: count == 0
                    ? null
                    : () async {
                        await VibeTaggingSheet.showBatch(
                          context,
                          selectedSongs,
                        );
                        onClear();
                      },
              ),
              IconButton(
                icon: Icon(Icons.delete_outline, size: 20, color: scheme.error),
                tooltip: 'Remove from library',
                onPressed: count == 0
                    ? null
                    : () => _confirmBatchRemove(context, ref),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
