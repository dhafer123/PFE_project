const Map<String, String> kAchievementBadgeAssets = {
  'bookworm': 'assets/images/bookworm_badge.png',
  'dedicated': 'assets/images/dedicated_badge.png',
  'legend': 'assets/images/legend_badge.png',
  'perfectionist': 'assets/images/perfectionalist_badge.png',
};

String formatAchievementKey(String key) {
  final cleaned = key.trim();
  if (cleaned.isEmpty) return 'Unknown';
  final parts = cleaned
      .split('_')
      .where((part) => part.isNotEmpty)
      .toList();
  if (parts.isEmpty) return cleaned;
  return parts
      .map((part) => '${part[0].toUpperCase()}${part.substring(1)}')
      .join(' ');
}
