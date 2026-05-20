import 'package:flutter/material.dart';

const Duration kThemeTransitionDuration = Duration(milliseconds: 600);
const Curve kThemeTransitionCurve = Curves.easeInOut;

class AppThemeKeys {
  static const String oxfordBlue = 'default';
  static const String aurora = 'aurora';
  static const String ember = 'ember';
  static const String midnight = 'midnight';
  static const String frost = 'frost';

  static const List<String> all = [
    oxfordBlue,
    aurora,
    ember,
    midnight,
    frost,
  ];
}

class AppThemeSpec {
  final String key;
  final String name;
  final int unlockLevel;
  final Color background;
  final Color surface;
  final Color cardBorder;
  final Color defaultAccent;
  final Color textPrimary;
  final Color textSecondary;
  final Color onPrimary;

  const AppThemeSpec({
    required this.key,
    required this.name,
    required this.unlockLevel,
    required this.background,
    required this.surface,
    required this.cardBorder,
    required this.defaultAccent,
    required this.textPrimary,
    required this.textSecondary,
    required this.onPrimary,
  });
}

class AppThemeCatalog {
  static const Map<String, AppThemeSpec> themes = {
    AppThemeKeys.oxfordBlue: AppThemeSpec(
      key: AppThemeKeys.oxfordBlue,
      name: 'Oxford Blue',
      unlockLevel: 1,
      background: Color(0xFF02122F),
      surface: Color(0x8023354D),
      cardBorder: Color(0x66495B7D),
      defaultAccent: Color(0xFF8BA3C5),
      textPrimary: Color(0xFFF0ECDD),
      textSecondary: Color(0xFF8BA3C5),
      onPrimary: Color(0xFF02122F),
    ),
    AppThemeKeys.aurora: AppThemeSpec(
      key: AppThemeKeys.aurora,
      name: 'Aurora',
      unlockLevel: 5,
      background: Color(0xFF011A2E),
      surface: Color(0x8C0D2A42),
      cardBorder: Color(0x731A4A6A),
      defaultAccent: Color(0xFF4FC3F7),
      textPrimary: Color(0xFFE8F4FD),
      textSecondary: Color(0xFF7EC8E3),
      onPrimary: Color(0xFF011A2E),
    ),
    AppThemeKeys.ember: AppThemeSpec(
      key: AppThemeKeys.ember,
      name: 'Ember',
      unlockLevel: 10,
      background: Color(0xFF150800),
      surface: Color(0x992A1200),
      cardBorder: Color(0x805C2D00),
      defaultAccent: Color(0xFFFF6D00),
      textPrimary: Color(0xFFFFF3E0),
      textSecondary: Color(0xFFFFAB76),
      onPrimary: Color(0xFF150800),
    ),
    AppThemeKeys.midnight: AppThemeSpec(
      key: AppThemeKeys.midnight,
      name: 'Midnight',
      unlockLevel: 15,
      background: Color(0xFF090912),
      surface: Color(0x9914142A),
      cardBorder: Color(0x802D2D5E),
      defaultAccent: Color(0xFF7C4DFF),
      textPrimary: Color(0xFFEDE7F6),
      textSecondary: Color(0xFF9E8FD4),
      onPrimary: Color(0xFF090912),
    ),
    AppThemeKeys.frost: AppThemeSpec(
      key: AppThemeKeys.frost,
      name: 'Frost',
      unlockLevel: 20,
      background: Color(0xFF070D14),
      surface: Color(0x990D1F33),
      cardBorder: Color(0x801A3A5C),
      defaultAccent: Color(0xFF80DEEA),
      textPrimary: Color(0xFFE8F5F9),
      textSecondary: Color(0xFF80DEEA),
      onPrimary: Color(0xFF070D14),
    ),
  };

  static AppThemeSpec byKey(String key) {
    return themes[key] ?? themes[AppThemeKeys.oxfordBlue]!;
  }
}

class AppThemePalette extends ThemeExtension<AppThemePalette> {
  final String key;
  final Color background;
  final Color surface;
  final Color cardBorder;
  final Color textPrimary;
  final Color textSecondary;
  final Color defaultAccent;

  const AppThemePalette({
    required this.key,
    required this.background,
    required this.surface,
    required this.cardBorder,
    required this.textPrimary,
    required this.textSecondary,
    required this.defaultAccent,
  });

  factory AppThemePalette.fromSpec(AppThemeSpec spec, {Color? accent}) {
    return AppThemePalette(
      key: spec.key,
      background: spec.background,
      surface: spec.surface,
      cardBorder: spec.cardBorder,
      textPrimary: spec.textPrimary,
      textSecondary: spec.textSecondary,
      defaultAccent: accent ?? spec.defaultAccent,
    );
  }

  static const fallback = AppThemePalette(
    key: AppThemeKeys.oxfordBlue,
    background: Color(0xFF02122F),
    surface: Color(0x8023354D),
    cardBorder: Color(0x66495B7D),
    textPrimary: Color(0xFFF0ECDD),
    textSecondary: Color(0xFF8BA3C5),
    defaultAccent: Color(0xFF8BA3C5),
  );

  @override
  AppThemePalette copyWith({
    String? key,
    Color? background,
    Color? surface,
    Color? cardBorder,
    Color? textPrimary,
    Color? textSecondary,
    Color? defaultAccent,
  }) {
    return AppThemePalette(
      key: key ?? this.key,
      background: background ?? this.background,
      surface: surface ?? this.surface,
      cardBorder: cardBorder ?? this.cardBorder,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      defaultAccent: defaultAccent ?? this.defaultAccent,
    );
  }

  @override
  AppThemePalette lerp(ThemeExtension<AppThemePalette>? other, double t) {
    if (other is! AppThemePalette) {
      return this;
    }
    return AppThemePalette(
      key: t < 0.5 ? key : other.key,
      background: Color.lerp(background, other.background, t) ?? background,
      surface: Color.lerp(surface, other.surface, t) ?? surface,
      cardBorder: Color.lerp(cardBorder, other.cardBorder, t) ?? cardBorder,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t) ?? textPrimary,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t) ?? textSecondary,
      defaultAccent: Color.lerp(defaultAccent, other.defaultAccent, t) ?? defaultAccent,
    );
  }
}

ThemeData buildAppThemeData(AppThemeSpec spec, {Color? accentOverride}) {
  final accent = accentOverride ?? spec.defaultAccent;

  final colorScheme = ColorScheme(
    brightness: Brightness.dark,
    primary: accent,
    onPrimary: spec.onPrimary,
    secondary: accent,
    onSecondary: spec.onPrimary,
    error: const Color(0xFFE57373),
    onError: const Color(0xFF120404),
    surface: spec.surface,
    onSurface: spec.textPrimary,
  );

  return ThemeData(
    useMaterial3: true,
    scaffoldBackgroundColor: spec.background,
    colorScheme: colorScheme,
    appBarTheme: AppBarTheme(
      backgroundColor: spec.background,
      foregroundColor: spec.textPrimary,
      elevation: 0,
      iconTheme: IconThemeData(color: accent),
      titleTextStyle: TextStyle(
        color: spec.textPrimary,
        fontSize: 18,
        fontWeight: FontWeight.w600,
      ),
    ),
    textTheme: Typography.whiteMountainView.apply(
      bodyColor: spec.textPrimary,
      displayColor: spec.textPrimary,
    ),
    extensions: <ThemeExtension<dynamic>>[
      AppThemePalette.fromSpec(spec, accent: accent),
    ],
  );
}

class AppThemeController extends ChangeNotifier {
  AppThemeController({String initialThemeKey = AppThemeKeys.oxfordBlue})
      : _activeThemeKey = AppThemeCatalog.themes.containsKey(initialThemeKey)
            ? initialThemeKey
            : AppThemeKeys.oxfordBlue;

  String _activeThemeKey;
  Color? _achievementAccentColor;
  String? _achievementAccentHex;

  String get activeThemeKey => _activeThemeKey;
  AppThemeSpec get activeSpec => AppThemeCatalog.byKey(_activeThemeKey);
  Color get effectiveAccent => _achievementAccentColor ?? activeSpec.defaultAccent;
  String? get achievementAccentHex => _achievementAccentHex;
  ThemeData get themeData => buildAppThemeData(
        activeSpec,
        accentOverride: effectiveAccent,
      );

  void setTheme(String themeKey) {
    final normalized = themeKey.trim().toLowerCase();
    if (!AppThemeCatalog.themes.containsKey(normalized)) {
      return;
    }
    if (_activeThemeKey == normalized) {
      return;
    }
    _activeThemeKey = normalized;
    notifyListeners();
  }

  void setAchievementAccentHex(String? accentHex) {
    final normalized = _normalizeHex(accentHex);
    if (normalized == null) {
      if (accentHex == null || accentHex.trim().isEmpty) {
        clearAchievementAccent();
      }
      return;
    }

    final parsedColor = _parseHexColor(normalized);
    if (parsedColor == null) {
      return;
    }
    if (_achievementAccentHex == normalized) {
      return;
    }

    _achievementAccentHex = normalized;
    _achievementAccentColor = parsedColor;
    notifyListeners();
  }

  void clearAchievementAccent() {
    if (_achievementAccentHex == null && _achievementAccentColor == null) {
      return;
    }
    _achievementAccentHex = null;
    _achievementAccentColor = null;
    notifyListeners();
  }

  void syncFromXpProfile({
    required String themeKey,
    required String? accentHex,
    required bool hasEarnedAchievements,
  }) {
    bool changed = false;

    final normalizedTheme = themeKey.trim().toLowerCase();
    if (AppThemeCatalog.themes.containsKey(normalizedTheme) &&
        normalizedTheme != _activeThemeKey) {
      _activeThemeKey = normalizedTheme;
      changed = true;
    }

    final effectiveAccentHex = hasEarnedAchievements ? accentHex : null;
    final normalizedAccent = _normalizeHex(effectiveAccentHex);
    final parsedAccent =
        normalizedAccent == null ? null : _parseHexColor(normalizedAccent);

    final shouldClearAccent = normalizedAccent == null || parsedAccent == null;
    if (shouldClearAccent) {
      if (_achievementAccentHex != null || _achievementAccentColor != null) {
        _achievementAccentHex = null;
        _achievementAccentColor = null;
        changed = true;
      }
    } else if (_achievementAccentHex != normalizedAccent) {
      _achievementAccentHex = normalizedAccent;
      _achievementAccentColor = parsedAccent;
      changed = true;
    }

    if (changed) {
      notifyListeners();
    }
  }

  static String? _normalizeHex(String? value) {
    if (value == null) return null;
    var hex = value.trim().toUpperCase();
    if (hex.isEmpty) return null;
    if (hex.startsWith('#')) {
      hex = hex.substring(1);
    }
    if (hex.length == 8) {
      hex = hex.substring(2);
    }
    if (hex.length != 6) {
      return null;
    }
    if (!RegExp(r'^[0-9A-F]{6}$').hasMatch(hex)) {
      return null;
    }
    return '#$hex';
  }

  static Color? _parseHexColor(String value) {
    final normalized = _normalizeHex(value);
    if (normalized == null) return null;
    final hex = normalized.substring(1);
    final parsed = int.tryParse('FF$hex', radix: 16);
    if (parsed == null) {
      return null;
    }
    return Color(parsed);
  }
}

extension AppThemePaletteContextX on BuildContext {
  AppThemePalette get appPalette {
    return Theme.of(this).extension<AppThemePalette>() ?? AppThemePalette.fallback;
  }
}
