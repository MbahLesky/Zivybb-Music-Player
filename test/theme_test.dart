import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zivybb/core/theme/app_theme.dart';
import 'package:zivybb/data/datasources/app_database.dart';
import 'package:zivybb/data/repositories/settings_repository.dart';
import 'package:zivybb/features/settings/application/settings_controller.dart';

void main() {
  test('buildAppTheme returns a glassy theme for each supported style', () {
    for (final style in AppThemeStyle.values) {
      final theme = buildAppTheme(
        brightness: Brightness.dark,
        style: style,
        seedColor: const Color(0xFF673AB7),
      );

      expect(theme.colorScheme.primary, isNot(Colors.transparent));
      expect(theme.cardTheme.shape, isNotNull);
      expect(theme.listTileTheme.shape, isNotNull);
      expect(theme.appBarTheme.backgroundColor, isNotNull);
    }
  });

  test('supports richer theme styles and compact list spacing', () {
    final theme = buildAppTheme(
      brightness: Brightness.dark,
      style: AppThemeStyle.glass,
      seedColor: const Color(0xFF673AB7),
    );
    final palette = theme.extension<AppThemePalette>();

    expect(
      AppThemeStyle.values.map((style) => style.label).toSet(),
      containsAll(<String>{
        'Aurora',
        'Midnight',
        'Sunset',
        'Mist',
        'Vivid',
        'Bloom',
        'Glass',
        'Minimal',
      }),
    );
    expect(
      theme.listTileTheme.contentPadding,
      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    );
    expect(theme.cardTheme.margin, const EdgeInsets.symmetric(vertical: 4));
    expect(palette, isNotNull);
    expect(palette!.surfaceOpacity, greaterThan(0));
    expect(palette.blurSigma, greaterThan(0));
  });

  test(
    'selected AppThemeStyle persists in SQLite settings across reads',
    () async {
      final database = AppDatabase.connect(NativeDatabase.memory());
      addTearDown(database.close);
      final repo = SettingsRepository(database: database);

      expect((await repo.currentSettings()).themeStyleName, 'aurora');

      await repo.setThemeStyleName(AppThemeStyle.midnight.name);
      expect((await repo.currentSettings()).themeStyleName, 'midnight');

      final container = ProviderContainer(
        overrides: [appDatabaseProvider.overrideWithValue(database)],
      );
      addTearDown(container.dispose);

      await container.read(settingsStreamProvider.future);
      expect(container.read(appThemeStyleProvider), AppThemeStyle.midnight);
    },
  );

  test(
    'selected AppThemeStyle persists in SQLite settings across reads',
    () async {
      final database = AppDatabase.connect(NativeDatabase.memory());
      addTearDown(database.close);
      final repo = SettingsRepository(database: database);

      expect((await repo.currentSettings()).themeStyleName, 'aurora');

      await repo.setThemeStyleName(AppThemeStyle.midnight.name);
      expect((await repo.currentSettings()).themeStyleName, 'midnight');

      final container = ProviderContainer(
        overrides: [appDatabaseProvider.overrideWithValue(database)],
      );
      addTearDown(container.dispose);

      await container.read(settingsStreamProvider.future);
      expect(container.read(appThemeStyleProvider), AppThemeStyle.midnight);
    },
  );
}
