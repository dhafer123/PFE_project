import 'package:flutter/material.dart';

import '../models/badge_catalog.dart';
import '../models/xp_models.dart';

Future<void> showAchievementBadgeDialogs(
  BuildContext context,
  List<XpAchievement> achievements,
) async {
  for (final achievement in achievements) {
    final badgeAsset = kAchievementBadgeAssets[achievement.key];
    if (badgeAsset == null) continue;
    await showAchievementBadgeDialog(
      context,
      achievement: achievement,
      badgeAsset: badgeAsset,
    );
  }
}

Future<void> showAchievementBadgeDialog(
  BuildContext context, {
  required XpAchievement achievement,
  required String badgeAsset,
}) async {
  final scheme = Theme.of(context).colorScheme;

  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (context) {
      return Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.fromLTRB(24, 80, 24, 24),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(24),
          child: Container(
            color: const Color(0xFF1A1F2E),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  height: 5,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [
                        scheme.primary,
                        scheme.primary.withValues(alpha: 0.35),
                      ],
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 20, 24, 16),
                  child: Column(
                    children: [
                      Text(
                        'ACHIEVEMENT UNLOCKED',
                        style: TextStyle(
                          color: scheme.primary.withValues(alpha: 0.85),
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.4,
                        ),
                      ),
                      const SizedBox(height: 14),
                      Image.asset(
                        badgeAsset,
                        height: 110,
                        fit: BoxFit.contain,
                      ),
                      const SizedBox(height: 14),
                      Text(
                        achievement.name,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        achievement.description,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.75),
                          fontSize: 13,
                        ),
                      ),
                      const SizedBox(height: 18),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                          onPressed: () => Navigator.of(context).pop(),
                          style: FilledButton.styleFrom(
                            backgroundColor: scheme.primary,
                            foregroundColor: scheme.onPrimary,
                          ),
                          child: const Text('Nice!'),
                        ),
                      ),
                    ],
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
