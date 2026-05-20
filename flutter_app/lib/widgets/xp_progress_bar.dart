import 'package:flutter/material.dart';

import 'app_style.dart';

class XpProgressBar extends StatelessWidget {
  final int currentXp;
  final int currentLevel;
  final int? nextLevelXp;

  const XpProgressBar({
    super.key,
    required this.currentXp,
    required this.currentLevel,
    required this.nextLevelXp,
  });

  @override
  Widget build(BuildContext context) {
    final palette = Theme.of(context);
    final target = nextLevelXp;
    final progress = _computeProgress(currentXp: currentXp, nextLevelXp: target);

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Level $currentLevel',
                style: TextStyle(
                  color: palette.colorScheme.onSurface,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                target == null ? '$currentXp XP / MAX' : '$currentXp XP / $target XP',
                style: TextStyle(
                  color: palette.colorScheme.onSurface.withValues(alpha: 0.8),
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              minHeight: 12,
              value: progress,
              backgroundColor: palette.colorScheme.surface.withValues(alpha: 0.65),
              valueColor: AlwaysStoppedAnimation<Color>(palette.colorScheme.primary),
            ),
          ),
        ],
      ),
    );
  }

  static double _computeProgress({required int currentXp, required int? nextLevelXp}) {
    if (nextLevelXp == null || nextLevelXp <= 0) {
      return 1.0;
    }
    final value = currentXp / nextLevelXp;
    return value.clamp(0.0, 1.0);
  }
}
