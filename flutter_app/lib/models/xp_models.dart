class XpUnlock {
  final String type;
  final String key;

  const XpUnlock({required this.type, required this.key});

  factory XpUnlock.fromJson(Map<String, dynamic> json) {
    return XpUnlock(
      type: (json['type'] ?? '').toString(),
      key: (json['key'] ?? '').toString(),
    );
  }

  Map<String, dynamic> toJson() => {
    'type': type,
    'key': key,
  };
}

class XpAchievement {
  final String key;
  final String name;
  final String description;
  final String accentHex;

  const XpAchievement({
    required this.key,
    required this.name,
    required this.description,
    required this.accentHex,
  });

  factory XpAchievement.fromJson(Map<String, dynamic> json) {
    return XpAchievement(
      key: (json['key'] ?? '').toString(),
      name: (json['name'] ?? '').toString(),
      description: (json['description'] ?? '').toString(),
      accentHex: (json['hex'] ?? json['accent_hex'] ?? '').toString(),
    );
  }

  Map<String, dynamic> toJson() => {
    'key': key,
    'name': name,
    'description': description,
    'hex': accentHex,
  };
}

class XpActionResult {
  final int xpGained;
  final int totalXp;
  final int level;
  final bool leveledUp;
  final List<XpUnlock> unlocks;
  final List<XpAchievement> newAchievements;
  final int? nextLevelXp;

  const XpActionResult({
    required this.xpGained,
    required this.totalXp,
    required this.level,
    required this.leveledUp,
    required this.unlocks,
    required this.newAchievements,
    required this.nextLevelXp,
  });

  factory XpActionResult.fromJson(Map<String, dynamic> json) {
    final unlockRows = (json['new_unlocks'] as List?) ?? const [];
    final achievementRows = (json['new_achievements'] as List?) ?? const [];

    return XpActionResult(
      xpGained: _asInt(json['xp_gained']),
      totalXp: _asInt(json['total_xp']),
      level: _asInt(json['level']),
      leveledUp: _asBool(json['leveled_up']),
      unlocks: unlockRows
          .whereType<Map>()
          .map((row) => XpUnlock.fromJson(Map<String, dynamic>.from(row)))
          .toList(),
      newAchievements: achievementRows
          .whereType<Map>()
          .map((row) => XpAchievement.fromJson(Map<String, dynamic>.from(row)))
          .toList(),
      nextLevelXp: _asNullableInt(json['next_level_threshold']),
    );
  }

  Map<String, dynamic> toJson() => {
    'xp_gained': xpGained,
    'total_xp': totalXp,
    'level': level,
    'leveled_up': leveledUp,
    'new_unlocks': unlocks.map((u) => u.toJson()).toList(),
    'new_achievements': newAchievements.map((a) => a.toJson()).toList(),
    'next_level_threshold': nextLevelXp,
  };
}

class XpEarnedAchievement {
  final String key;
  final DateTime? earnedAt;

  const XpEarnedAchievement({required this.key, required this.earnedAt});

  factory XpEarnedAchievement.fromJson(Map<String, dynamic> json) {
    return XpEarnedAchievement(
      key: (json['key'] ?? '').toString(),
      earnedAt: DateTime.tryParse((json['earned_at'] ?? '').toString()),
    );
  }

  Map<String, dynamic> toJson() => {
    'key': key,
    'earned_at': earnedAt?.toIso8601String(),
  };
}

class XpProfileStatus {
  final int totalXp;
  final int level;
  final int loginStreak;
  final String activeThemeKey;
  final String activeAvatarKey;
  final String activeAccentHex;
  final List<XpEarnedAchievement> earnedAchievements;
  final int? nextLevelXp;

  const XpProfileStatus({
    required this.totalXp,
    required this.level,
    required this.loginStreak,
    required this.activeThemeKey,
    required this.activeAvatarKey,
    required this.activeAccentHex,
    required this.earnedAchievements,
    required this.nextLevelXp,
  });

  factory XpProfileStatus.fromJson(Map<String, dynamic> json) {
    final earnedRows = (json['earned_achievements'] as List?) ?? const [];

    return XpProfileStatus(
      totalXp: _asInt(json['total_xp']),
      level: _asInt(json['level']),
      loginStreak: _asInt(json['login_streak']),
      activeThemeKey: (json['active_theme'] ?? '').toString(),
      activeAvatarKey: (json['active_avatar'] ?? '').toString(),
      activeAccentHex: (json['active_accent_color'] ?? '').toString(),
      earnedAchievements: earnedRows
          .whereType<Map>()
          .map((row) =>
              XpEarnedAchievement.fromJson(Map<String, dynamic>.from(row)))
          .toList(),
      nextLevelXp: _asNullableInt(json['next_level_threshold']),
    );
  }

  Map<String, dynamic> toJson() => {
    'total_xp': totalXp,
    'level': level,
    'login_streak': loginStreak,
    'active_theme': activeThemeKey,
    'active_avatar': activeAvatarKey,
    'active_accent_color': activeAccentHex,
    'earned_achievements': earnedAchievements.map((a) => a.toJson()).toList(),
    'next_level_threshold': nextLevelXp,
  };
}

int _asInt(dynamic value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '') ?? 0;
}

int? _asNullableInt(dynamic value) {
  if (value == null) return null;
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse(value.toString());
}

bool _asBool(dynamic value) {
  if (value is bool) return value;
  final raw = (value ?? '').toString().trim().toLowerCase();
  return raw == '1' || raw == 'true' || raw == 'yes' || raw == 'on';
}
