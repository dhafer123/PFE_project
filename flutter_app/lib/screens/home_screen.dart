import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:go_router/go_router.dart';
import '../models/API_models.dart';
import '../services/api_client.dart';
import '../services/xp_service.dart';
import '../main.dart';
import '../theme/app_theme.dart';
import '../widgets/achievement_badge_dialog.dart';
import '../widgets/app_style.dart';
import '../widgets/level_up_dialog.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({Key? key}) : super(key: key);
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  static const Map<String, String> _avatarAssets = {
    'scholar': 'assets/images/app_logo.png',
    'adventurer_avatar': 'assets/images/adventurer_avatar.png',
    'astronaut_avatar': 'assets/images/astronaut_avatar.png',
    'wizard_avatar': 'assets/images/wizard_avatar.png',
    'legend_avatar': 'assets/images/legend_avatar.png',
  };

  UserModel? _currentUser;
  List<RecommendationModel> _recommendations = [];
  bool _isLoading = true;
  bool _isColdStart = false;
  String? _errorMessage;
  String? _selectedTopic;
  String? _selectedDifficulty;
  bool _didRunDailyLoginXp = false;
  bool _isLoadingTopics = false;
  String? _topicsError;
  List<String> _topicSuggestions = [];
  List<String> _allTopics = [];
  String? _activeAvatarKey;
  int _loginStreak = 0;
  final Map<int, int> _progressByContentId = {};

  @override
  void initState() {
    super.initState();
    _loadUserAndRecommendations();
  }

  Future<void> _loadUserAndRecommendations() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _isColdStart = false;
    });
    
    try {
      final apiClient = context.read<ApiClient>();
      final user = await apiClient.getUserProfile();
      
      setState(() => _currentUser = user);

      final preferredTopic = _selectedTopic ??
          (user.preferredTopics.isNotEmpty ? user.preferredTopics.first : null);
      final preferredTopics = user.preferredTopics;
      final preferredDifficulty = _selectedDifficulty ?? user.preferredLevel;

      await _runDailyLoginXp(apiClient);
      await _syncThemeFromXpStatus(apiClient);
      await _loadTopicSuggestions(apiClient, preferredTopic: preferredTopic);

      // Existing users or onboarded new users: personalized recommendations.
      if (user.totalInteractions > 0 || preferredTopics.isNotEmpty || preferredDifficulty != null) {
        final recs = await apiClient.getRecommendations(
          completedContentIds: user.completedContentIds,
          preferredTopic: preferredTopic,
          preferredTopics: preferredTopics,
          preferredDifficulty: preferredDifficulty,
          topN: 5,
        );

        if (recs.isNotEmpty) {
          await _applyRecommendations(apiClient, recs, isColdStart: false);
          return;
        }

        // If personalized is empty, first fallback within the same topic/level
        // before broadening to global catalog.
        final fallbackTopic = preferredTopic ??
            (preferredTopics.isNotEmpty ? preferredTopics.first : null);

        List<ContentModel> contentFeed = await apiClient.getContentFeed(
          topic: fallbackTopic,
          difficulty: preferredDifficulty,
          pageSize: 5,
        );

        if (contentFeed.isEmpty && fallbackTopic != null) {
          contentFeed = await apiClient.getContentFeed(
            topic: fallbackTopic,
            pageSize: 5,
          );
        }

        if (contentFeed.isEmpty && preferredDifficulty != null) {
          contentFeed = await apiClient.getContentFeed(
            difficulty: preferredDifficulty,
            pageSize: 5,
          );
        }

        if (contentFeed.isEmpty) {
          contentFeed = await apiClient.getContentFeed(pageSize: 5);
        }

        await _applyRecommendations(
          apiClient,
          contentFeed
              .asMap()
              .entries
              .map((entry) => _toRecommendation(entry.value, entry.key + 1, 0.4))
              .toList(),
          isColdStart: false,
        );
        return;
      }

      // New users only: cold-start recommendations
      final coldStartItems = await apiClient.getColdStartRecommendations(topN: 5);
      if (coldStartItems.isNotEmpty) {
        await _applyRecommendations(
          apiClient,
          coldStartItems
              .asMap()
              .entries
              .map((entry) => _toRecommendation(entry.value, entry.key + 1, 0.5))
              .toList(),
          isColdStart: true,
        );
        return;
      }

      // Final fallback: beginner feed so brand-new users do not get advanced items.
      final contentFeed = await apiClient.getContentFeed(
        difficulty: 'beginner',
        pageSize: 5,
      );
      await _applyRecommendations(
        apiClient,
        contentFeed
            .asMap()
            .entries
            .map((entry) => _toRecommendation(entry.value, entry.key + 1, 0.4))
            .toList(),
        isColdStart: true,
      );
    } catch (e) {
      setState(() => _errorMessage = 'Failed to load recommendations: $e');
    } finally {
      setState(() => _isLoading = false);
    }
  }

  RecommendationModel _toRecommendation(ContentModel content, int rank, double score) {
    return RecommendationModel(
      content: content,
      score: score,
      similarityScore: 0.0,
      engagementProbability: 0.0,
      difficultyMatch: 1.0,
      rank: rank,
    );
  }

  Future<void> _applyRecommendations(
    ApiClient apiClient,
    List<RecommendationModel> items, {
    required bool isColdStart,
  }) async {
    setState(() {
      _isColdStart = isColdStart;
      _recommendations = items;
    });

    await _loadProgressForRecommendations(apiClient, items);
  }

  Future<void> _loadProgressForRecommendations(
    ApiClient apiClient,
    List<RecommendationModel> items,
  ) async {
    final contentIds = items.map((item) => item.content.id).toList();
    if (contentIds.isEmpty) {
      setState(() => _progressByContentId.clear());
      return;
    }

    final progressMap = await apiClient.getContentProgressForContents(contentIds);
    if (!mounted) return;

    setState(() {
      _progressByContentId
        ..clear()
        ..addEntries(
          progressMap.entries.map(
            (entry) => MapEntry(entry.key, entry.value.progressPercent),
          ),
        );
    });
  }

  Future<void> _loadTopicSuggestions(
    ApiClient apiClient, {
    String? preferredTopic,
  }) async {
    setState(() {
      _isLoadingTopics = true;
      _topicsError = null;
    });

    try {
      final topics = await apiClient.getTopics(
        limit: 30,
        exclude: preferredTopic,
      );
      final cleaned = topics
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
      if (!mounted) return;

      final suggestions = cleaned.take(4).toList();
      setState(() {
        _allTopics = cleaned;
        _topicSuggestions = suggestions;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _topicsError = 'Failed to load topics.');
    } finally {
      if (mounted) {
        setState(() => _isLoadingTopics = false);
      }
    }
  }

  Future<void> _selectTopic(String topic) async {
    setState(() {
      _selectedTopic = topic;
      _selectedDifficulty = 'beginner';
    });
    await _loadUserAndRecommendations();
  }

  Future<void> _openTopicSearch() async {
    if (!mounted) return;
    if (_isLoadingTopics) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Topics are still loading...')),
      );
      return;
    }
    if (_allTopics.isEmpty) {
      final message = _topicsError ?? 'No topics available yet.';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message)),
      );
      return;
    }

    final topics = List<String>.from(_allTopics);
    final controller = TextEditingController();
    final focusNode = FocusNode();

    await showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.55),
      builder: (context) {
        String query = '';
        List<String> filtered = topics;
        final palette = context.appPalette;

        return StatefulBuilder(
          builder: (context, setState) {
            filtered = query.isEmpty
                ? topics
                : topics
                    .where((t) => t.toLowerCase().contains(query.toLowerCase()))
                    .toList();

            return AlertDialog(
              backgroundColor: palette.surface.withValues(alpha: 0.96),
              surfaceTintColor: Colors.transparent,
              title: const Row(
                children: [
                  Icon(Icons.explore_rounded, size: 20),
                  SizedBox(width: 8),
                  Text('Explore Topics'),
                ],
              ),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              content: SizedBox(
                width: 360,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: controller,
                      focusNode: focusNode,
                      onChanged: (value) => setState(() => query = value),
                      decoration: InputDecoration(
                        hintText: 'Search topics…',
                        prefixIcon: const Icon(Icons.search_rounded),
                        filled: true,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide.none,
                        ),
                        contentPadding: const EdgeInsets.symmetric(vertical: 0),
                      ),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      height: 240,
                      child: filtered.isEmpty
                          ? Center(
                              child: Text(
                                'No topics match your search.',
                                style: TextStyle(
                                  color: AppColors.frostBlue.withValues(alpha: 0.8),
                                  fontSize: 13,
                                ),
                              ),
                            )
                          : ListView.builder(
                              itemCount: filtered.length,
                              itemBuilder: (context, index) {
                                final topic = filtered[index];
                                return ListTile(
                                  leading: const Icon(Icons.tag_rounded, size: 18),
                                  title: Text(
                                    topic,
                                    style: const TextStyle(fontSize: 14),
                                  ),
                                  dense: true,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  onTap: () {
                                    Navigator.of(context).pop();
                                    _selectTopic(topic);
                                  },
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Close'),
                ),
              ],
            );
          },
        );
      },
    );

    controller.dispose();
    focusNode.dispose();
  }

  Future<void> _syncThemeFromXpStatus(ApiClient apiClient) async {
    try {
      final profile = await XpService.fetchProfile(apiClient: apiClient);
      if (!mounted) return;

      context.read<AppThemeController>().syncFromXpProfile(
            themeKey: profile.activeThemeKey,
            accentHex: profile.activeAccentHex,
            hasEarnedAchievements: profile.earnedAchievements.isNotEmpty,
          );

      setState(() {
        _activeAvatarKey = profile.activeAvatarKey;
        _loginStreak = profile.loginStreak;
      });
    } catch (_) {
      // Keep recommendation flow resilient if XP status is unavailable.
    }
  }

  Future<void> _runDailyLoginXp(ApiClient apiClient) async {
    if (_didRunDailyLoginXp) {
      return;
    }
    _didRunDailyLoginXp = true;

    try {
      final result = await XpService.logAction(
        'daily_login',
        metadata: const {'source': 'home_launch'},
        apiClient: apiClient,
      );
      if (!mounted) return;

      if (result.newAchievements.isNotEmpty) {
        final latestAccent = result.newAchievements.last.accentHex;
        context.read<AppThemeController>().setAchievementAccentHex(latestAccent);
        await showAchievementBadgeDialogs(context, result.newAchievements);
      }

      if (result.leveledUp) {
        await showLevelUpDialog(
          context,
          level: result.level,
          unlocks: result.unlocks,
          achievements: result.newAchievements,
        );
      }
    } catch (_) {
      // Silent by design so daily XP logging never blocks home rendering.
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final palette = context.appPalette;
    final loginStreak = _loginStreak;
    final streakLabel = loginStreak == 1 ? 'day streak' : 'days streak';

    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      appBar: AppTopBar(
        title: 'AdaptED Recommendations',
        titleWidget: Row(
          children: [
            Image.asset(
              'assets/images/app_logo.png',
              height: 55,
            ),
            const SizedBox(width: 10),
            Text(
              'AdaptED Recommendations',
              style: TextStyle(
                color: palette.textPrimary,
                fontSize: 17,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: Icon(Icons.person, color: scheme.primary),
            onPressed: () async {
              await context.push('/profile');
              if (!mounted) return;
              await _syncThemeFromXpStatus(context.read<ApiClient>());
            },
          ),
          IconButton(
            icon: Icon(Icons.logout, color: scheme.primary),
            onPressed: _handleLogout,
          ),
        ],
      ),
      body: AppGradientBackground(
        child: _isLoading
          ? Center(
              child: CircularProgressIndicator(color: scheme.primary),
            )
          : SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // User header
                AppCard(
                  padding: const EdgeInsets.all(20),
                  child: Row(
                    children: [
                      _buildUserAvatar(),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Welcome back,',
                              style: TextStyle(
                                color: AppColors.frostBlue.withValues(alpha: 0.8),
                                fontSize: 13,
                              ),
                            ),
                            Text(
                              _currentUser?.username ?? 'User',
                              style: const TextStyle(
                                color: AppColors.moonlight,
                                fontSize: 20,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                _buildLevelBadge(_currentUser?.skillLevel ?? 0),
                              ],
                            ),
                          ],
                        ),
                      ),
                      // Stats column
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          _buildStatPill(
                            Icons.bolt_rounded,
                            '${_currentUser?.totalInteractions ?? 0}',
                            'interactions',
                          ),
                          const SizedBox(height: 6),
                          _buildStatPill(
                            Icons.local_fire_department_rounded,
                            '$loginStreak',
                            streakLabel,
                            highlightColor: const Color(0xFFFF5252),
                          ),
                          const SizedBox(height: 6),
                          _buildStatPill(
                            Icons.quiz_rounded,
                            '${(_currentUser?.avgQuizScore ?? 0).toStringAsFixed(1)}%',
                            'quiz avg',
                          ),
                        ],
                      ),
                    ],
                  ),
                ),

                if (_errorMessage != null) ...[
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: AppErrorBanner(_errorMessage!),
                  ),
                ],
                const SizedBox(height: 10),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: AppCard(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text(
                              'Explore New Topics',
                              style: TextStyle(
                                color: AppColors.moonlight,
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            IconButton(
                              onPressed: _openTopicSearch,
                              icon: const Icon(Icons.search, color: AppColors.frostBlue),
                              tooltip: 'Search topics',
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          _selectedTopic == null
                              ? 'Pick a topic to refresh recommendations.'
                              : 'Current focus: $_selectedTopic',
                          style: const TextStyle(color: AppColors.frostBlue, fontSize: 13),
                        ),
                        const SizedBox(height: 12),
                        if (_isLoadingTopics)
                          LinearProgressIndicator(
                            color: scheme.primary,
                            backgroundColor: AppColors.steel.withValues(alpha: 0.4),
                          )
                        else if (_topicsError != null)
                          Text(
                            _topicsError!,
                            style: const TextStyle(color: AppColors.frostBlue),
                          )
                        else if (_topicSuggestions.isEmpty)
                          const Text(
                            'No topics found yet.',
                            style: TextStyle(color: AppColors.frostBlue),
                          )
                        else
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: _topicSuggestions
                                .map(
                                  (topic) {
                                    final isSelected = topic == _selectedTopic;
                                    return ActionChip(
                                      avatar: isSelected
                                          ? const Icon(Icons.check_circle_rounded, size: 16)
                                          : const Icon(Icons.tag_rounded, size: 16),
                                      label: Text(topic),
                                      onPressed: () => _selectTopic(topic),
                                      backgroundColor: isSelected
                                          ? AppColors.frostBlue.withValues(alpha: 0.25)
                                          : AppColors.storm,
                                      labelStyle: TextStyle(
                                        color: isSelected
                                            ? AppColors.frostBlue
                                            : AppColors.moonlight,
                                        fontWeight: FontWeight.w600,
                                      ),
                                      iconTheme: IconThemeData(
                                        color: isSelected
                                            ? AppColors.frostBlue
                                            : AppColors.frostBlue.withValues(alpha: 0.5),
                                      ),
                                      side: BorderSide(
                                        color: isSelected
                                            ? AppColors.frostBlue.withValues(alpha: 0.8)
                                            : AppColors.steel.withValues(alpha: 0.6),
                                        width: isSelected ? 1.5 : 1,
                                      ),
                                      elevation: isSelected ? 2 : 0,
                                    );
                                  },
                                )
                                .toList(),
                          ),
                      ],
                    ),
                  ),
                ),

                // Recommendations section
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _isColdStart ? 'Starter Content' : 'Recommended for You',
                                style: const TextStyle(
                                  color: AppColors.moonlight,
                                  fontSize: 20,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              if (_selectedTopic != null)
                                Text(
                                  'Filtered by: $_selectedTopic',
                                  style: TextStyle(
                                    color: AppColors.frostBlue.withValues(alpha: 0.8),
                                    fontSize: 12,
                                  ),
                                ),
                            ],
                          ),
                          Tooltip(
                            message: 'Refresh',
                            child: InkWell(
                              onTap: _loadUserAndRecommendations,
                              borderRadius: BorderRadius.circular(20),
                              child: Container(
                                padding: const EdgeInsets.all(8),
                                decoration: BoxDecoration(
                                  color: scheme.primary.withValues(alpha: 0.15),
                                  borderRadius: BorderRadius.circular(20),
                                  border: Border.all(
                                    color: scheme.primary.withValues(alpha: 0.4),
                                  ),
                                ),
                                child: Icon(Icons.refresh_rounded, color: scheme.primary, size: 20),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      if (_recommendations.isEmpty)
                         Center(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 40),
                            child: Column(
                              children: [
                                Container(
                                  padding: const EdgeInsets.all(20),
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: AppColors.steel.withValues(alpha: 0.2),
                                  ),
                                  child: Icon(
                                    Icons.auto_awesome_rounded,
                                    size: 48,
                                    color: AppColors.frostBlue.withValues(alpha: 0.6),
                                  ),
                                ),
                                const SizedBox(height: 20),
                                const Text(
                                  'Nothing here yet',
                                  style: TextStyle(
                                    color: AppColors.moonlight,
                                    fontSize: 16,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  _isColdStart
                                      ? 'No starter content available right now'
                                      : 'Complete some content to get personalized picks',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    color: AppColors.frostBlue.withValues(alpha: 0.7),
                                    fontSize: 13,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        )
                      else
                        ListView.builder(
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          itemCount: _recommendations.length,
                          itemBuilder: (context, index) {
                            final rec = _recommendations[index];
                            return _buildRecommendationCard(rec);
                          },
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ),
    );
  }

  Widget _buildLevelBadge(int level) {
    const levels = ['Beginner', 'Intermediate', 'Advanced'];
    const colors = [Color(0xFF66BB6A), Color(0xFFFFB74D), Color(0xFFE57373)];
    
    final levelIndex = level.clamp(0, 2);
    
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: colors[levelIndex].withValues(alpha: 0.2),
        border: Border.all(color: colors[levelIndex]),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        levels[levelIndex],
        style: TextStyle(
          color: colors[levelIndex],
          fontWeight: FontWeight.bold,
          fontSize: 12,
        ),
      ),
    );
  }

  Widget _buildStatPill(
    IconData icon,
    String value,
    String label, {
    Color? highlightColor,
  }) {
    final accent = highlightColor ?? AppColors.frostBlue.withValues(alpha: 0.7);
    final valueColor = highlightColor ?? AppColors.moonlight;
    final labelColor = highlightColor != null
        ? highlightColor.withValues(alpha: 0.85)
        : AppColors.frostBlue.withValues(alpha: 0.7);

    final decoration = highlightColor != null
        ? BoxDecoration(
            color: highlightColor.withValues(alpha: 0.15),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: highlightColor.withValues(alpha: 0.55)),
          )
        : null;

    return Container(
      padding: highlightColor != null
          ? const EdgeInsets.symmetric(horizontal: 10, vertical: 4)
          : EdgeInsets.zero,
      decoration: decoration,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: accent),
          const SizedBox(width: 4),
          RichText(
            text: TextSpan(
              children: [
                TextSpan(
                  text: value,
                  style: TextStyle(
                    color: valueColor,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                TextSpan(
                  text: ' $label',
                  style: TextStyle(
                    color: labelColor,
                    fontSize: 11,
                    fontWeight: highlightColor != null ? FontWeight.w600 : null,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildUserAvatar() {
    final avatarKey = _activeAvatarKey ?? 'scholar';
    final avatarPath = _avatarAssets[avatarKey];
    final fallbackLetter = (_currentUser?.username ?? 'U')[0].toUpperCase();

    return Container(
      width: 52,
      height: 52,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: AppColors.frostBlue.withValues(alpha: 0.7),
          width: 2,
        ),
      ),
      child: ClipOval(
        child: avatarPath == null
            ? Center(
                child: Text(
                  fallbackLetter,
                  style: const TextStyle(
                    color: AppColors.moonlight,
                    fontSize: 22,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              )
            : Image.asset(
                avatarPath,
                fit: BoxFit.cover,
              ),
      ),
    );
  }

  Widget _buildRecommendationCard(RecommendationModel rec) {
    final scheme = Theme.of(context).colorScheme;
    final progressPercent = _progressByContentId[rec.content.id] ?? 0;
    return GestureDetector(
      onTap: () async {
        // Track this content view for session-level diversity
        context.read<ApiClient>().trackContentView(rec.content.id);
        await context.push('/content/${rec.content.id}');
        if (!mounted) return;
        final apiClient = context.read<ApiClient>();
        await _loadProgressForRecommendations(apiClient, _recommendations);
      },
      child: Card(
        color: AppColors.storm.withValues(alpha: 0.7),
        margin: const EdgeInsets.only(bottom: 12),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: AppColors.steel.withValues(alpha: 0.4)),
        ),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Top row: rank badge + title + chevron
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Rank badge
                  Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: AppColors.frostBlue.withValues(alpha: 0.15),
                      border: Border.all(
                        color: AppColors.frostBlue.withValues(alpha: 0.4),
                      ),
                    ),
                    child: Center(
                      child: Text(
                        '${rec.rank}',
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          color: AppColors.frostBlue,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          rec.content.title,
                          style: const TextStyle(
                            color: AppColors.moonlight,
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            height: 1.3,
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            Icon(
                              Icons.label_outline_rounded,
                              size: 13,
                              color: AppColors.frostBlue.withValues(alpha: 0.7),
                            ),
                            const SizedBox(width: 4),
                            Text(
                              rec.content.topic,
                              style: TextStyle(
                                color: AppColors.frostBlue.withValues(alpha: 0.85),
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Icon(
                    Icons.chevron_right_rounded,
                    color: AppColors.frostBlue.withValues(alpha: 0.5),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              // Bottom row: difficulty pill + duration + match score
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: _getDifficultyColor(rec.content.difficulty),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: _getDifficultyBorderColor(rec.content.difficulty),
                        width: 1,
                      ),
                    ),
                    child: Text(
                      rec.content.difficulty.capitalize(),
                      style: const TextStyle(
                        color: AppColors.moonlight,
                        fontWeight: FontWeight.w700,
                        fontSize: 11,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Icon(
                    Icons.schedule_rounded,
                    size: 14,
                    color: AppColors.frostBlue.withValues(alpha: 0.7),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    '${rec.content.durationMins} min',
                    style: TextStyle(
                      color: AppColors.frostBlue.withValues(alpha: 0.85),
                      fontSize: 12,
                    ),
                  ),
                  const Spacer(),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Progress',
                    style: TextStyle(
                      color: AppColors.frostBlue.withValues(alpha: 0.8),
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: (progressPercent.clamp(0, 100)) / 100,
                  minHeight: 4,
                  backgroundColor: AppColors.steel.withValues(alpha: 0.3),
                  valueColor: AlwaysStoppedAnimation<Color>(scheme.primary),
                ),
              ),
              const SizedBox(height: 6),
              // Score sub-metrics in a compact row
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  _scoreMetric('TF-IDF', rec.similarityScore),
                  _scoreMetric('Engagement', rec.engagementProbability),
                  _scoreMetric('Match', rec.difficultyMatch),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _scoreMetric(String label, double value) {
    return Column(
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 11,
            color: AppColors.frostBlue.withValues(alpha: 0.7),
          ),
        ),
        const SizedBox(height: 2),
        Text(
          '${(value * 100).toStringAsFixed(0)}%',
          style: const TextStyle(
            fontWeight: FontWeight.w600,
            fontSize: 13,
            color: AppColors.moonlight,
          ),
        ),
      ],
    );
  }

  Color _getDifficultyColor(String difficulty) {
    switch (difficulty.toLowerCase()) {
      case 'beginner':
        return const Color(0xFF1F5D3A);
      case 'intermediate':
        return const Color(0xFF7A4B14);
      case 'advanced':
        return const Color(0xFF6E2330);
      default:
        return AppColors.storm;
    }
  }

  Color _getDifficultyBorderColor(String difficulty) {
    switch (difficulty.toLowerCase()) {
      case 'beginner':
        return const Color(0xFF66BB6A).withValues(alpha: 0.6);
      case 'intermediate':
        return const Color(0xFFFFB74D).withValues(alpha: 0.6);
      case 'advanced':
        return const Color(0xFFE57373).withValues(alpha: 0.6);
      default:
        return AppColors.frostBlue.withValues(alpha: 0.5);
    }
  }

  void _handleLogout() {
    // Clear session history when logging out
    context.read<ApiClient>().clearSessionHistory();
    context.read<AuthProvider>().logout();
    context.go('/login');
  }
}

extension on String {
  String capitalize() {
    return '${this[0].toUpperCase()}${substring(1)}';
  }
}