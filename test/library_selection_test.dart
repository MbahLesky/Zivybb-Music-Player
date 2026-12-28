import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zivybb/features/library/application/library_selection_controller.dart';

void main() {
  group('LibrarySelectionController', () {
    test('starts inactive with empty selection', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final state = container.read(librarySelectionProvider);
      expect(state.isSelectionMode, isFalse);
      expect(state.selectedSongIds, isEmpty);
      expect(state.hasSelection, isFalse);
    });

    test('enterSelectionMode activates selection and adds initial song', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      container
          .read(librarySelectionProvider.notifier)
          .enterSelectionMode(initialSongId: 'song-1');

      final state = container.read(librarySelectionProvider);
      expect(state.isSelectionMode, isTrue);
      expect(state.selectedSongIds, {'song-1'});
      expect(state.hasSelection, isTrue);
    });

    test(
      'toggleSong adds and removes songs and exits when last is removed',
      () {
        final container = ProviderContainer();
        addTearDown(container.dispose);

        final notifier = container.read(librarySelectionProvider.notifier);
        notifier.enterSelectionMode(initialSongId: 'song-1');
        notifier.toggleSong('song-2');
        expect(
          container.read(librarySelectionProvider).selectedSongIds.length,
          2,
        );

        notifier.toggleSong('song-1');
        expect(
          container.read(librarySelectionProvider).isSelectionMode,
          isTrue,
        );
        expect(container.read(librarySelectionProvider).selectedSongIds, {
          'song-2',
        });

        notifier.toggleSong('song-2');
        expect(
          container.read(librarySelectionProvider).isSelectionMode,
          isFalse,
        );
        expect(
          container.read(librarySelectionProvider).selectedSongIds,
          isEmpty,
        );
      },
    );

    test('selectAll and clear update selection state', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final notifier = container.read(librarySelectionProvider.notifier);
      notifier.selectAll(['a', 'b', 'c']);
      expect(container.read(librarySelectionProvider).isSelectionMode, isTrue);
      expect(
        container.read(librarySelectionProvider).selectedSongIds.length,
        3,
      );

      notifier.clear();
      expect(container.read(librarySelectionProvider).isSelectionMode, isFalse);
      expect(container.read(librarySelectionProvider).selectedSongIds, isEmpty);
    });
  });
}
