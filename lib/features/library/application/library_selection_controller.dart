import 'package:flutter_riverpod/flutter_riverpod.dart';

/// State for multi-select batch actions in song lists.
class LibrarySelectionState {
  const LibrarySelectionState({
    this.isSelectionMode = false,
    this.selectedSongIds = const {},
  });

  final bool isSelectionMode;
  final Set<String> selectedSongIds;

  bool get hasSelection => selectedSongIds.isNotEmpty;

  LibrarySelectionState copyWith({
    bool? isSelectionMode,
    Set<String>? selectedSongIds,
  }) {
    return LibrarySelectionState(
      isSelectionMode: isSelectionMode ?? this.isSelectionMode,
      selectedSongIds: selectedSongIds ?? this.selectedSongIds,
    );
  }
}

/// Manages multi-select mode and selected song IDs across library lists.
class LibrarySelectionController extends Notifier<LibrarySelectionState> {
  @override
  LibrarySelectionState build() => const LibrarySelectionState();

  /// Enters selection mode and optionally selects [initialSongId].
  void enterSelectionMode({String? initialSongId}) {
    final nextIds = initialSongId == null
        ? state.selectedSongIds
        : {...state.selectedSongIds, initialSongId};
    state = LibrarySelectionState(
      isSelectionMode: true,
      selectedSongIds: nextIds,
    );
  }

  /// Toggles whether [songId] is selected. Automatically exits selection mode
  /// when the last selected item is deselected.
  void toggleSong(String songId) {
    final nextIds = {...state.selectedSongIds};
    if (!nextIds.remove(songId)) {
      nextIds.add(songId);
    }
    state = LibrarySelectionState(
      isSelectionMode: nextIds.isNotEmpty,
      selectedSongIds: nextIds,
    );
  }

  /// Selects every song ID in [songIds].
  void selectAll(Iterable<String> songIds) {
    final nextIds = {...state.selectedSongIds, ...songIds};
    state = LibrarySelectionState(
      isSelectionMode: nextIds.isNotEmpty,
      selectedSongIds: nextIds,
    );
  }

  /// Clears the selection and exits selection mode.
  void clear() {
    state = const LibrarySelectionState();
  }
}

final librarySelectionProvider =
    NotifierProvider<LibrarySelectionController, LibrarySelectionState>(
      LibrarySelectionController.new,
    );

