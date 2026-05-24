import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/xp_models.dart';
import '../services/api_client.dart';
import '../services/xp_service.dart';
import '../theme/app_theme.dart';
import '../widgets/app_style.dart';

class CustomizationScreen extends StatefulWidget {
  const CustomizationScreen({super.key});

  @override
  State<CustomizationScreen> createState() => _CustomizationScreenState();
}

class _CustomizationScreenState extends State<CustomizationScreen> {
  static const List<_AvatarOption> _avatars = [
    _AvatarOption(
      key: 'scholar',
      label: 'Scholar',
      assetPath: 'assets/images/app_logo.png',
      unlockLevel: 1,
    ),
    _AvatarOption(
      key: 'adventurer_avatar',
      label: 'Adventurer',
      assetPath: 'assets/images/adventurer_avatar.png',
      unlockLevel: 1,
    ),
    _AvatarOption(
      key: 'astronaut_avatar',
      label: 'Astronaut',
      assetPath: 'assets/images/astronaut_avatar.png',
      unlockLevel: 10,
    ),
    _AvatarOption(
      key: 'wizard_avatar',
      label: 'Wizard',
      assetPath: 'assets/images/wizard_avatar.png',
      unlockLevel: 15,
    ),
    _AvatarOption(
      key: 'legend_avatar',
      label: 'Legend',
      assetPath: 'assets/images/legend_avatar.png',
      unlockLevel: 18,
    ),
  ];

  static const List<_AchievementCatalogItem> _achievementCatalog = [
    _AchievementCatalogItem(
      key: 'first_step',
      name: 'First Step',
      description: 'Complete your first quiz',
      accentHex: '#4FC3F7',
    ),
    _AchievementCatalogItem(
      key: 'on_a_roll',
      name: 'On a Roll',
      description: 'Reach a 3-day login streak',
      accentHex: '#80DEEA',
    ),
    _AchievementCatalogItem(
      key: 'perfectionist',
      name: 'Perfectionist',
      description: 'Get a perfect score on any quiz',
      accentHex: '#FF6D00',
    ),
    _AchievementCatalogItem(
      key: 'bookworm',
      name: 'Bookworm',
      description: 'Read 10 courses',
      accentHex: '#8BA3C5',
    ),
    _AchievementCatalogItem(
      key: 'cinephile',
      name: 'Cinephile',
      description: 'Watch 20 videos',
      accentHex: '#4FC3F7',
    ),
    _AchievementCatalogItem(
      key: 'notekeeper',
      name: 'Notekeeper',
      description: 'Save notes 15 times',
      accentHex: '#7C4DFF',
    ),
    _AchievementCatalogItem(
      key: 'dedicated',
      name: 'Dedicated',
      description: 'Reach a 7-day login streak',
      accentHex: '#FF6D00',
    ),
    _AchievementCatalogItem(
      key: 'scholar',
      name: 'Scholar',
      description: 'Reach level 5',
      accentHex: '#8BA3C5',
    ),
    _AchievementCatalogItem(
      key: 'expert',
      name: 'Expert',
      description: 'Reach level 10',
      accentHex: '#7C4DFF',
    ),
    _AchievementCatalogItem(
      key: 'legend',
      name: 'Legend',
      description: 'Reach level 18',
      accentHex: '#80DEEA',
    ),
  ];

  bool _isLoading = true;
  bool _isSavingTheme = false;
  bool _isSavingAvatar = false;
  String? _errorMessage;
  XpProfileStatus? _profile;

  @override
  void initState() {
    super.initState();
    _loadProfile();
  }

  Future<void> _loadProfile() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final apiClient = context.read<ApiClient>();
      final profile = await XpService.fetchProfile(apiClient: apiClient);
      if (!mounted) return;

      context.read<AppThemeController>().syncFromXpProfile(
            themeKey: profile.activeThemeKey,
            accentHex: profile.activeAccentHex,
            hasEarnedAchievements: profile.earnedAchievements.isNotEmpty,
          );

      setState(() => _profile = profile);
    } catch (e) {
      if (!mounted) return;
      setState(() => _errorMessage = 'Failed to load customization data: $e');
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  Future<void> _selectTheme(String themeKey, int unlockLevel) async {
    final profile = _profile;
    if (profile == null) return;

    if (profile.level < unlockLevel) {
      _showSnack('Theme unlocks at level $unlockLevel.');
      return;
    }

    if (profile.activeThemeKey == themeKey) {
      return;
    }

    setState(() => _isSavingTheme = true);
    try {
      final apiClient = context.read<ApiClient>();
      await XpService.setTheme(themeKey, apiClient: apiClient);
      if (!mounted) return;

      context.read<AppThemeController>().setTheme(themeKey);
      setState(() {
        _profile = XpProfileStatus(
          totalXp: profile.totalXp,
          level: profile.level,
          loginStreak: profile.loginStreak,
          activeThemeKey: themeKey,
          activeAvatarKey: profile.activeAvatarKey,
          activeAccentHex: profile.activeAccentHex,
          earnedAchievements: profile.earnedAchievements,
          nextLevelXp: profile.nextLevelXp,
        );
      });
      _showSnack('Theme updated.');
    } catch (e) {
      _showSnack('Failed to apply theme: $e');
    } finally {
      if (mounted) {
        setState(() => _isSavingTheme = false);
      }
    }
  }

  Future<void> _selectAvatar(String avatarKey, int unlockLevel) async {
    final profile = _profile;
    if (profile == null) return;

    if (profile.level < unlockLevel) {
      _showSnack('Avatar unlocks at level $unlockLevel.');
      return;
    }

    if (profile.activeAvatarKey == avatarKey) {
      return;
    }

    setState(() => _isSavingAvatar = true);
    try {
      final apiClient = context.read<ApiClient>();
      await XpService.setAvatar(avatarKey, apiClient: apiClient);
      if (!mounted) return;

      setState(() {
        _profile = XpProfileStatus(
          totalXp: profile.totalXp,
          level: profile.level,
          loginStreak: profile.loginStreak,
          activeThemeKey: profile.activeThemeKey,
          activeAvatarKey: avatarKey,
          activeAccentHex: profile.activeAccentHex,
          earnedAchievements: profile.earnedAchievements,
          nextLevelXp: profile.nextLevelXp,
        );
      });
      _showSnack('Avatar updated.');
    } catch (e) {
      _showSnack('Failed to apply avatar: $e');
    } finally {
      if (mounted) {
        setState(() => _isSavingAvatar = false);
      }
    }
  }

  void _showSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final profile = _profile;

    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      appBar: const AppTopBar(title: 'Customization', showBack: true),
      body: AppGradientBackground(
        child: _isLoading
            ? Center(child: CircularProgressIndicator(color: scheme.primary))
            : _errorMessage != null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: AppErrorBanner(_errorMessage!),
                    ),
                  )
                : profile == null
                    ? const Center(child: Text('Profile unavailable'))
                    : SingleChildScrollView(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            AppCard(
                              child: Text(
                                'Unlocked items become selectable as your level rises. Earn achievements to change your global accent color.',
                                style: TextStyle(
                                  color: scheme.onSurface.withValues(alpha: 0.88),
                                  fontSize: 13,
                                ),
                              ),
                            ),
                            const SizedBox(height: 18),
                            Text(
                              'Themes',
                              style: TextStyle(
                                color: scheme.onSurface,
                                fontSize: 22,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 12),
                            _buildThemeGrid(profile),
                            const SizedBox(height: 22),
                            Text(
                              'Avatars',
                              style: TextStyle(
                                color: scheme.onSurface,
                                fontSize: 22,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 12),
                            _buildAvatarRow(profile),
                            const SizedBox(height: 22),
                            Text(
                              'Achievements',
                              style: TextStyle(
                                color: scheme.onSurface,
                                fontSize: 22,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 12),
                            _buildAchievementsList(profile),
                          ],
                        ),
                      ),
      ),
    );
  }

  Widget _buildThemeGrid(XpProfileStatus profile) {
    final themes = AppThemeCatalog.themes.values.toList()
      ..sort((a, b) => a.unlockLevel.compareTo(b.unlockLevel));

    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: themes.length,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        crossAxisSpacing: 12,
        mainAxisSpacing: 12,
        childAspectRatio: 1.16,
      ),
      itemBuilder: (context, index) {
        final theme = themes[index];
        final unlocked = profile.level >= theme.unlockLevel;
        final isActive = profile.activeThemeKey == theme.key;
        final scheme = Theme.of(context).colorScheme;

        return GestureDetector(
          onTap: (_isSavingTheme || !unlocked)
              ? () {
                  if (!unlocked) {
                    _showSnack('Theme unlocks at level ${theme.unlockLevel}.');
                  }
                }
              : () => _selectTheme(theme.key, theme.unlockLevel),
          child: Opacity(
            opacity: unlocked ? 1 : 0.48,
            child: AppCard(
              padding: const EdgeInsets.all(12),
              child: Stack(
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 26,
                        height: 26,
                        decoration: BoxDecoration(
                          color: theme.defaultAccent,
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white.withValues(alpha: 0.65)),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        theme.name,
                        style: TextStyle(
                          color: scheme.onSurface,
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        unlocked ? 'Unlocked' : 'Unlocks at level ${theme.unlockLevel}',
                        style: TextStyle(
                          color: scheme.onSurface.withValues(alpha: 0.75),
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                  if (isActive)
                    Positioned(
                      right: 0,
                      top: 0,
                      child: Icon(Icons.check_circle, color: scheme.primary),
                    ),
                  if (!unlocked)
                    const Positioned(
                      right: 0,
                      top: 0,
                      child: Icon(Icons.lock, color: Colors.white70),
                    ),
                  Positioned.fill(
                    child: IgnorePointer(
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 220),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: isActive ? scheme.primary : Colors.transparent,
                            width: 2,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildAvatarRow(XpProfileStatus profile) {
    final scheme = Theme.of(context).colorScheme;

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: _avatars.map((avatar) {
          final unlocked = profile.level >= avatar.unlockLevel;
          final isActive = profile.activeAvatarKey == avatar.key;

          return GestureDetector(
            onTap: (_isSavingAvatar || !unlocked)
                ? () {
                    if (!unlocked) {
                      _showSnack('Avatar unlocks at level ${avatar.unlockLevel}.');
                    }
                  }
                : () => _selectAvatar(avatar.key, avatar.unlockLevel),
            child: Container(
              width: 100,
              margin: const EdgeInsets.only(right: 12),
              child: Column(
                children: [
                  Opacity(
                    opacity: unlocked ? 1 : 0.4,
                    child: Stack(
                      children: [
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 220),
                          padding: const EdgeInsets.all(3),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: isActive ? scheme.primary : Colors.transparent,
                              width: 3,
                            ),
                          ),
                          child: CircleAvatar(
                            radius: 36,
                            backgroundImage: AssetImage(avatar.assetPath),
                            backgroundColor: Colors.black26,
                          ),
                        ),
                        if (!unlocked)
                          const Positioned.fill(
                            child: Align(
                              alignment: Alignment.center,
                              child: CircleAvatar(
                                radius: 14,
                                backgroundColor: Colors.black54,
                                child: Icon(Icons.lock, size: 16, color: Colors.white),
                              ),
                            ),
                          ),
                        if (isActive)
                          Positioned(
                            right: 0,
                            bottom: 0,
                            child: CircleAvatar(
                              radius: 11,
                              backgroundColor: scheme.primary,
                              child: const Icon(Icons.check, size: 14, color: Colors.white),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    avatar.label,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: scheme.onSurface,
                      fontWeight: FontWeight.w600,
                      fontSize: 12,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    unlocked ? 'Unlocked' : 'L${avatar.unlockLevel}',
                    style: TextStyle(
                      color: scheme.onSurface.withValues(alpha: 0.7),
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _buildAchievementsList(XpProfileStatus profile) {
    final earnedByKey = {
      for (final earned in profile.earnedAchievements) earned.key: earned,
    };

    return Column(
      children: _achievementCatalog.map((achievement) {
        final earned = earnedByKey[achievement.key];
        final isEarned = earned != null;
        final accent = _parseHexColor(achievement.accentHex) ?? Theme.of(context).colorScheme.primary;

        return Opacity(
          opacity: isEarned ? 1 : 0.44,
          child: Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: AppCard(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
              child: Row(
                children: [
                  Container(
                    width: 14,
                    height: 14,
                    decoration: BoxDecoration(color: accent, shape: BoxShape.circle),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          achievement.name,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.onSurface,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          achievement.description,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.8),
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Icon(
                        isEarned ? Icons.check_circle : Icons.radio_button_unchecked,
                        color: isEarned
                            ? Theme.of(context).colorScheme.primary
                            : Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.55),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        isEarned ? _formatEarnedAt(earned.earnedAt) : 'Locked',
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.72),
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      }).toList(),
    );
  }

  String _formatEarnedAt(DateTime? dt) {
    if (dt == null) return 'Earned';
    final yyyy = dt.year.toString().padLeft(4, '0');
    final mm = dt.month.toString().padLeft(2, '0');
    final dd = dt.day.toString().padLeft(2, '0');
    return '$yyyy-$mm-$dd';
  }
}

class _AvatarOption {
  final String key;
  final String label;
  final String assetPath;
  final int unlockLevel;

  const _AvatarOption({
    required this.key,
    required this.label,
    required this.assetPath,
    required this.unlockLevel,
  });
}

class _AchievementCatalogItem {
  final String key;
  final String name;
  final String description;
  final String accentHex;

  const _AchievementCatalogItem({
    required this.key,
    required this.name,
    required this.description,
    required this.accentHex,
  });
}

Color? _parseHexColor(String value) {
  var hex = value.trim().toUpperCase();
  if (hex.isEmpty) return null;
  if (hex.startsWith('#')) {
    hex = hex.substring(1);
  }
  if (hex.length == 8) {
    hex = hex.substring(2);
  }
  if (!RegExp(r'^[0-9A-F]{6}$').hasMatch(hex)) {
    return null;
  }
  final parsed = int.tryParse('FF$hex', radix: 16);
  if (parsed == null) return null;
  return Color(parsed);
}
