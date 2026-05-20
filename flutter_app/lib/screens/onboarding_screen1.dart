import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../main.dart';
import '../services/api_client.dart';
import '../theme/app_theme.dart';
import '../widgets/app_style.dart';

// ─── Data ─────────────────────────────────────────────────────────────────────

class _TopicOption {
  final String key;
  final String label;
  const _TopicOption(this.key, this.label);
}

const List<_TopicOption> _kTopics = [
  _TopicOption('architecture', 'Architecture'),
  _TopicOption('blockchain', 'Blockchain'),
  _TopicOption('cloud', 'Cloud'),
  _TopicOption('computer-science', 'Computer Science'),
  _TopicOption('data-engineering', 'Data Engineering'),
  _TopicOption('data-science', 'Data Science'),
  _TopicOption('database', 'Database'),
  _TopicOption('design', 'Design'),
  _TopicOption('devops', 'DevOps'),
  _TopicOption('game-development', 'Game Development'),
  _TopicOption('machine-learning', 'Machine Learning'),
  _TopicOption('math', 'Math'),
  _TopicOption('mobile-development', 'Mobile Development'),
  _TopicOption('programming', 'Programming'),
  _TopicOption('python', 'Python'),
  _TopicOption('security', 'Security'),
  _TopicOption('statistics', 'Statistics'),
  _TopicOption('web-development', 'Web Development'),
];

const List<String> _kLevels = ['beginner', 'intermediate', 'advanced'];

// ─── Shared: Step indicator ───────────────────────────────────────────────────

class _StepIndicator extends StatelessWidget {
  const _StepIndicator({required this.currentStep, required this.totalSteps});

  final int currentStep;   // 1-based
  final int totalSteps;

  @override
  Widget build(BuildContext context) {
    final palette = context.appPalette;
    final scheme = Theme.of(context).colorScheme;

    return Row(
      children: List.generate(totalSteps, (i) {
        final active = i + 1 == currentStep;
        final done   = i + 1 < currentStep;
        return Expanded(
          child: Container(
            margin: EdgeInsets.only(right: i < totalSteps - 1 ? 6 : 0),
            height: 4,
            decoration: BoxDecoration(
              color: (active || done)
                  ? scheme.primary
                  : palette.cardBorder.withValues(alpha: 0.7),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        );
      }),
    );
  }
}

// ─── Shared: level card tile ──────────────────────────────────────────────────

class _LevelCard extends StatelessWidget {
  const _LevelCard({
    required this.level,
    required this.label,
    required this.description,
    required this.icon,
    required this.isSelected,
    required this.onTap,
  });

  final String level;
  final String label;
  final String description;
  final IconData icon;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.appPalette;
    final scheme = Theme.of(context).colorScheme;

    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          color: isSelected
              ? scheme.primary.withValues(alpha: 0.12)
              : palette.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: isSelected ? scheme.primary : palette.cardBorder,
            width: isSelected ? 1.5 : 1,
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: isSelected
                    ? scheme.primary.withValues(alpha: 0.2)
                    : palette.surface,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                icon,
                color: isSelected ? scheme.primary : palette.textSecondary,
                size: 22,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: TextStyle(
                      color: isSelected ? scheme.primary : palette.textPrimary,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    description,
                    style: TextStyle(
                      color: palette.textSecondary.withValues(alpha: 0.78),
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
            if (isSelected)
              Icon(Icons.check_circle_rounded, color: scheme.primary, size: 20),
          ],
        ),
      ),
    );
  }
}

// ─── Screen 1: Level Selection ────────────────────────────────────────────────

class OnboardingLevelScreen extends StatefulWidget {
  const OnboardingLevelScreen({Key? key}) : super(key: key);

  @override
  State<OnboardingLevelScreen> createState() => _OnboardingLevelScreenState();
}

class _OnboardingLevelScreenState extends State<OnboardingLevelScreen> {
  String _selectedLevel = 'beginner';

  static const _levelMeta = {
    'beginner': (
      label: 'Beginner',
      description: 'New to the field, learning the basics',
      icon: Icons.spa_rounded,
    ),
    'intermediate': (
      label: 'Intermediate',
      description: 'Comfortable with concepts, building projects',
      icon: Icons.trending_up_rounded,
    ),
    'advanced': (
      label: 'Advanced',
      description: 'Deep expertise, tackling complex problems',
      icon: Icons.rocket_launch_rounded,
    ),
  };

  @override
  void initState() {
    super.initState();
    final preferredLevel = context.read<AuthProvider>().currentUser?.preferredLevel;
    if (preferredLevel != null && preferredLevel.isNotEmpty) {
      _selectedLevel = preferredLevel;
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.appPalette;
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        automaticallyImplyLeading: false,
      ),
      body: AppGradientBackground(
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Step indicator
                _StepIndicator(currentStep: 1, totalSteps: 2),
                const SizedBox(height: 6),
                Text(
                  'Step 1 of 2',
                  style: TextStyle(
                    color: palette.textSecondary.withValues(alpha: 0.7),
                    fontSize: 12,
                  ),
                ),

                const SizedBox(height: 32),

                // Heading
                const Text(
                  'What\'s your\ncurrent level?',
                  style: TextStyle(
                    color: AppColors.moonlight,
                    fontSize: 28,
                    fontWeight: FontWeight.w800,
                    height: 1.2,
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  'We\'ll tailor content to match your experience.',
                  style: TextStyle(
                    color: palette.textSecondary.withValues(alpha: 0.82),
                    fontSize: 14,
                  ),
                ),

                const SizedBox(height: 36),

                // Level cards
                ..._kLevels.map((level) {
                  final meta = _levelMeta[level]!;
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: _LevelCard(
                      level: level,
                      label: meta.label,
                      description: meta.description,
                      icon: meta.icon,
                      isSelected: _selectedLevel == level,
                      onTap: () => setState(() => _selectedLevel = level),
                    ),
                  );
                }),

                const Spacer(),

                // Next button
                SizedBox(
                  width: double.infinity,
                  height: 52,
                  child: ElevatedButton(
                    onPressed: () => context.push(
                      '/onboarding/topics',
                      extra: _selectedLevel,
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: scheme.primary,
                      foregroundColor: scheme.onPrimary,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                      elevation: 0,
                    ),
                    child: const Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          'Next',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.3,
                          ),
                        ),
                        SizedBox(width: 8),
                        Icon(Icons.arrow_forward_rounded, size: 18),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ─── Screen 2: Topic Selection ────────────────────────────────────────────────

class OnboardingTopicsScreen extends StatefulWidget {
  /// The level chosen in the previous screen, passed via router extra.
  const OnboardingTopicsScreen({Key? key, required this.selectedLevel})
      : super(key: key);

  final String selectedLevel;

  @override
  State<OnboardingTopicsScreen> createState() => _OnboardingTopicsScreenState();
}

class _OnboardingTopicsScreenState extends State<OnboardingTopicsScreen> {
  final List<String> _selectedTopics = [];
  bool _isSaving = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _selectedTopics.addAll(
      context.read<AuthProvider>().currentUser?.preferredTopics ?? const [],
    );
  }

  Future<void> _savePreferences() async {
    if (_selectedTopics.isEmpty) {
      setState(() => _errorMessage = 'Select at least one topic to continue.');
      return;
    }

    setState(() {
      _isSaving = true;
      _errorMessage = null;
    });

    try {
      final apiClient   = context.read<ApiClient>();
      final authProvider = context.read<AuthProvider>();

      final updatedUser = await apiClient.updateUserPreferences(
        preferredLevel: widget.selectedLevel,
        preferredTopics: _selectedTopics,
        onboardingCompleted: true,
      );

      await authProvider.updateCurrentUser(updatedUser);
      if (!mounted) return;
      context.go('/home');
    } catch (e) {
      setState(() => _errorMessage = 'Could not save your preferences: $e');
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.appPalette;
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        iconTheme: IconThemeData(color: scheme.primary),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 18),
          onPressed: () => context.pop(),
        ),
      ),
      body: AppGradientBackground(
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Step indicator
                _StepIndicator(currentStep: 2, totalSteps: 2),
                const SizedBox(height: 6),
                Text(
                  'Step 2 of 2',
                  style: TextStyle(
                    color: palette.textSecondary.withValues(alpha: 0.7),
                    fontSize: 12,
                  ),
                ),

                const SizedBox(height: 32),

                // Heading
                const Text(
                  'Pick your\nfavorite topics',
                  style: TextStyle(
                    color: AppColors.moonlight,
                    fontSize: 28,
                    fontWeight: FontWeight.w800,
                    height: 1.2,
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Text(
                      'Select everything that interests you.',
                      style: TextStyle(
                        color: palette.textSecondary.withValues(alpha: 0.82),
                        fontSize: 14,
                      ),
                    ),
                    const Spacer(),
                    // Live selection count badge
                    AnimatedSwitcher(
                      duration: const Duration(milliseconds: 200),
                      child: _selectedTopics.isEmpty
                          ? const SizedBox.shrink()
                          : Container(
                              key: ValueKey(_selectedTopics.length),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: scheme.primary.withValues(alpha: 0.15),
                                borderRadius: BorderRadius.circular(20),
                                border: Border.all(
                                  color: scheme.primary.withValues(alpha: 0.45),
                                ),
                              ),
                              child: Text(
                                '${_selectedTopics.length} selected',
                                style: TextStyle(
                                  color: scheme.primary,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                    ),
                  ],
                ),

                const SizedBox(height: 20),

                // Topics grid — scrollable
                Expanded(
                  child: SingleChildScrollView(
                    child: Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: _kTopics.map((topic) {
                        final selected = _selectedTopics.contains(topic.key);
                        return GestureDetector(
                          onTap: () {
                            setState(() {
                              if (selected) {
                                _selectedTopics.remove(topic.key);
                              } else {
                                _selectedTopics.add(topic.key);
                              }
                              _errorMessage = null;
                            });
                          },
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 180),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              color: selected
                                  ? scheme.primary.withValues(alpha: 0.15)
                                  : palette.surface,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: selected
                                    ? scheme.primary
                                    : palette.cardBorder,
                                width: selected ? 1.5 : 1,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (selected) ...[
                                  Icon(
                                    Icons.check_rounded,
                                    color: scheme.primary,
                                    size: 14,
                                  ),
                                  const SizedBox(width: 5),
                                ],
                                Text(
                                  topic.label,
                                  style: TextStyle(
                                    color: selected
                                        ? scheme.primary
                                        : palette.textPrimary,
                                    fontSize: 13,
                                    fontWeight: selected
                                        ? FontWeight.w600
                                        : FontWeight.w500,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                ),

                // Error
                if (_errorMessage != null) ...[
                  const SizedBox(height: 12),
                  AppErrorBanner(_errorMessage!),
                ],

                const SizedBox(height: 16),

                // Done button
                SizedBox(
                  width: double.infinity,
                  height: 52,
                  child: ElevatedButton(
                    onPressed: _isSaving ? null : _savePreferences,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: scheme.primary,
                      foregroundColor: scheme.onPrimary,
                      disabledBackgroundColor:
                          palette.cardBorder.withValues(alpha: 0.75),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                      elevation: 0,
                    ),
                    child: _isSaving
                        ? SizedBox(
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.5,
                              color: scheme.onPrimary,
                            ),
                          )
                        : const Text(
                            'Get Started',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.3,
                            ),
                          ),
                  ),
                ),
                const SizedBox(height: 16),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
