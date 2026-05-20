import 'package:ai_core/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Ember theme values match Task 7 spec', () {
    final spec = AppThemeCatalog.byKey(AppThemeKeys.ember);
    final theme = buildAppThemeData(spec);

    expect(theme.scaffoldBackgroundColor, const Color(0xFF150800));
    expect(theme.colorScheme.primary, const Color(0xFFFF6D00));
    expect(theme.colorScheme.surface, const Color(0x992A1200));
    expect(theme.colorScheme.onSurface, const Color(0xFFFFF3E0));
    expect(theme.appBarTheme.backgroundColor, const Color(0xFF150800));
  });

  test('Midnight theme values match Task 7 spec', () {
    final spec = AppThemeCatalog.byKey(AppThemeKeys.midnight);
    final theme = buildAppThemeData(spec);

    expect(theme.scaffoldBackgroundColor, const Color(0xFF090912));
    expect(theme.colorScheme.primary, const Color(0xFF7C4DFF));
    expect(theme.colorScheme.surface, const Color(0x9914142A));
    expect(theme.colorScheme.onSurface, const Color(0xFFEDE7F6));
    expect(theme.appBarTheme.backgroundColor, const Color(0xFF090912));
  });

  test('Theme controller switches between Ember and Midnight', () {
    final controller = AppThemeController(initialThemeKey: AppThemeKeys.ember);

    expect(controller.activeThemeKey, AppThemeKeys.ember);
    expect(controller.themeData.colorScheme.primary, const Color(0xFFFF6D00));

    controller.setTheme(AppThemeKeys.midnight);

    expect(controller.activeThemeKey, AppThemeKeys.midnight);
    expect(controller.themeData.colorScheme.primary, const Color(0xFF7C4DFF));
    expect(controller.themeData.scaffoldBackgroundColor, const Color(0xFF090912));
  });

  test('Theme transition uses 600ms easeInOut', () {
    expect(kThemeTransitionDuration, const Duration(milliseconds: 600));
    expect(kThemeTransitionCurve, Curves.easeInOut);
  });

  test('Theme controller applies and clears achievement accent override', () {
    final controller = AppThemeController(initialThemeKey: AppThemeKeys.aurora);

    expect(controller.themeData.colorScheme.primary, const Color(0xFF4FC3F7));

    controller.setAchievementAccentHex('#FFD700');
    expect(controller.themeData.colorScheme.primary, const Color(0xFFFFD700));

    controller.clearAchievementAccent();
    expect(controller.themeData.colorScheme.primary, const Color(0xFF4FC3F7));
  });
}
