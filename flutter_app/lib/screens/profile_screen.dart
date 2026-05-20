import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../models/API_models.dart';
import '../models/badge_catalog.dart';
import '../models/xp_models.dart';
import '../services/api_client.dart';
import '../services/xp_service.dart';
import '../theme/app_theme.dart';
import '../widgets/app_style.dart';
import '../widgets/xp_progress_bar.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({Key? key}) : super(key: key);

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  static const Map<String, String> _avatarAssets = {
    'scholar': 'assets/images/app_logo.png',
    'adventurer_avatar': 'assets/images/adventurer_avatar.png',
    'astronaut_avatar': 'assets/images/astronaut_avatar.png',
    'wizard_avatar': 'assets/images/wizard_avatar.png',
    'legend_avatar': 'assets/images/legend_avatar.png',
  };

  static const Map<String, String> _avatarLabels = {
    'scholar': 'Scholar',
    'adventurer_avatar': 'Adventurer',
    'astronaut_avatar': 'Astronaut',
    'wizard_avatar': 'Wizard',
    'legend_avatar': 'Legend',
  };

  UserModel? _user;
  XpProfileStatus? _xpProfile;
  bool _isLoading = true;
  String? _errorMessage;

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
      final user = await apiClient.getUserProfile();
      final xpProfile = await XpService.fetchProfile(apiClient: apiClient);
      if (!mounted) return;

      context.read<AppThemeController>().syncFromXpProfile(
            themeKey: xpProfile.activeThemeKey,
            accentHex: xpProfile.activeAccentHex,
            hasEarnedAchievements: xpProfile.earnedAchievements.isNotEmpty,
          );

      setState(() {
        _user = user;
        _xpProfile = xpProfile;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _errorMessage = 'Failed to load profile: $e');
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    if (_isLoading) {
      return Scaffold(
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        appBar: const AppTopBar(title: 'Profile', showBack: true),
        body: AppGradientBackground(
          child: Center(child: CircularProgressIndicator(color: scheme.primary)),
        ),
      );
    }

    if (_errorMessage != null || _user == null || _xpProfile == null) {
      return Scaffold(
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        appBar: const AppTopBar(title: 'Profile', showBack: true),
        body: AppGradientBackground(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AppErrorBanner(_errorMessage ?? 'Failed to load profile'),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: _loadProfile,
                    icon: const Icon(Icons.refresh),
                    label: const Text('Retry'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    final user = _user!;
    final xp = _xpProfile!;
    final avatarPath = _avatarAssets[xp.activeAvatarKey] ?? 'assets/images/app_logo.png';
    final avatarLabel = _avatarLabels[xp.activeAvatarKey] ?? _formatAvatarKey(xp.activeAvatarKey);
    final earnedBadgeKeys = xp.earnedAchievements
      .map((achievement) => achievement.key)
      .where(kAchievementBadgeAssets.containsKey)
      .toList();

    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      appBar: const AppTopBar(title: 'Profile', showBack: true),
      body: AppGradientBackground(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AppCard(
                padding: const EdgeInsets.all(20),
                child: Column(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: scheme.primary, width: 3),
                      ),
                      child: CircleAvatar(
                        radius: 46,
                        backgroundImage: AssetImage(avatarPath),
                        backgroundColor: Colors.black26,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      user.username,
                      style: TextStyle(
                        color: scheme.onSurface,
                        fontSize: 24,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      user.email,
                      style: TextStyle(
                        color: scheme.onSurface.withValues(alpha: 0.78),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      children: [
                        _MetaChip(label: 'Level ${xp.level}'),
                        _MetaChip(label: '${xp.totalXp} XP'),
                        _MetaChip(label: 'Theme: ${xp.activeThemeKey}'),
                        _MetaChip(label: 'Avatar: $avatarLabel'),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              XpProgressBar(
                currentXp: xp.totalXp,
                currentLevel: xp.level,
                nextLevelXp: xp.nextLevelXp,
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: () async {
                    await context.push('/customization');
                    if (!mounted) return;
                    await _loadProfile();
                  },
                  icon: const Icon(Icons.tune),
                  label: const Text('Open Customization'),
                ),
              ),
              const SizedBox(height: 20),
              Text(
                'Badges',
                style: TextStyle(
                  color: scheme.onSurface,
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 12),
              _buildBadgeSection(earnedBadgeKeys, scheme),
              const SizedBox(height: 20),
              Text(
                'Statistics',
                style: TextStyle(
                  color: scheme.onSurface,
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 12),
              _StatCard(
                label: 'Skill Level',
                value: _getLevelName(user.skillLevel),
                icon: Icons.trending_up,
              ),
              const SizedBox(height: 10),
              _StatCard(
                label: 'Total Interactions',
                value: user.totalInteractions.toString(),
                icon: Icons.touch_app,
              ),
              const SizedBox(height: 10),
              _StatCard(
                label: 'Average Quiz Score',
                value: '${user.avgQuizScore.toStringAsFixed(1)}%',
                icon: Icons.assessment,
              ),
              const SizedBox(height: 10),
              _StatCard(
                label: 'Content Completed',
                value: user.completedContentIds.length.toString(),
                icon: Icons.check_circle,
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _getLevelName(int level) {
    const levels = ['Beginner', 'Intermediate', 'Advanced'];
    return levels[level.clamp(0, 2)];
  }

  String _formatAvatarKey(String key) {
    if (key.trim().isEmpty) return 'Unknown';
    final parts = key
        .split('_')
        .where((part) => part.isNotEmpty && part.toLowerCase() != 'avatar')
        .toList();
    if (parts.isEmpty) return key;
    return parts
        .map((part) => '${part[0].toUpperCase()}${part.substring(1)}')
        .join(' ');
  }

  Widget _buildBadgeSection(List<String> badgeKeys, ColorScheme scheme) {
    if (badgeKeys.isEmpty) {
      return Text(
        'No badges yet.',
        style: TextStyle(
          color: scheme.onSurface.withValues(alpha: 0.75),
          fontSize: 13,
        ),
      );
    }

    return Wrap(
      spacing: 12,
      runSpacing: 12,
      children: badgeKeys.map((key) {
        final asset = kAchievementBadgeAssets[key];
        if (asset == null) {
          return const SizedBox.shrink();
        }
        return SizedBox(
          width: 110,
          child: AppCard(
            padding: const EdgeInsets.all(10),
            child: Column(
              children: [
                Image.asset(asset, height: 64, fit: BoxFit.contain),
                const SizedBox(height: 8),
                Text(
                  formatAchievementKey(key),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: scheme.onSurface,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        );
      }).toList(),
    );
  }
}

class _StatCard extends StatelessWidget {
  final String label;
  final String value;
  final IconData icon;

  const _StatCard({
    required this.label,
    required this.value,
    required this.icon,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return AppCard(
      padding: const EdgeInsets.all(16),
      child: Row(
        children: [
          Icon(icon, size: 32, color: scheme.primary),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    color: scheme.onSurface.withValues(alpha: 0.72),
                    fontSize: 12,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  value,
                  style: TextStyle(
                    color: scheme.onSurface,
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _MetaChip extends StatelessWidget {
  final String label;

  const _MetaChip({required this.label});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: scheme.primary.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: scheme.primary.withValues(alpha: 0.45)),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: scheme.onSurface,
          fontWeight: FontWeight.w600,
          fontSize: 12,
        ),
      ),
    );
  }
}
