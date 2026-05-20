import 'package:flutter/material.dart';

import '../models/xp_models.dart';

Future<void> showLevelUpDialog(
  BuildContext context, {
  required int level,
  required List<XpUnlock> unlocks,
  required List<XpAchievement> achievements,
}) async {
  final scheme = Theme.of(context).colorScheme;

  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (context) {
      return Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.fromLTRB(24, 60, 24, 24),
        child: _LevelUpCard(
          level: level,
          unlocks: unlocks,
          achievements: achievements,
          scheme: scheme,
        ),
      );
    },
  );
}

class _LevelUpCard extends StatefulWidget {
  const _LevelUpCard({
    required this.level,
    required this.unlocks,
    required this.achievements,
    required this.scheme,
  });

  final int level;
  final List<XpUnlock> unlocks;
  final List<XpAchievement> achievements;
  final ColorScheme scheme;

  @override
  State<_LevelUpCard> createState() => _LevelUpCardState();
}

class _LevelUpCardState extends State<_LevelUpCard>
    with TickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _fadeScale;
  late final Animation<double> _progressAnim;

  late final AnimationController _floatCtrl;
  late final Animation<double> _floatAnim;

  // Progress within the current level: 72% visually (cosmetic, adjust to real value)
  static const double _progressFraction = 0.72;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 480),
    );
    _fadeScale = CurvedAnimation(parent: _ctrl, curve: Curves.easeOutBack);
    _progressAnim = CurvedAnimation(parent: _ctrl, curve: Curves.easeOut);
    _ctrl.forward();

    _floatCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    )..repeat(reverse: true);
    _floatAnim = Tween<double>(begin: 0, end: -10).animate(
      CurvedAnimation(parent: _floatCtrl, curve: Curves.easeInOut),
    );
  }

  @override
  void dispose() {
    _ctrl.dispose();
    _floatCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const cardBg = Color(0xFF1A1F2E);
    const divider = Color(0x14FFFFFF);
    const mutedLabel = Color(0xFF4A5568);

    final purpleStart = const Color(0xFF6C63FF);
    final tealEnd = const Color(0xFF00C9A7);

    // Liz image is 1344×768 → aspect ratio 1.75
    // We render her at 200 px tall → width ≈ 350 px (wider than card, intentional)
    const lizHeight = 200.0;
    // She overlaps the card by this many pixels so she looks "planted" on it
    const lizOverlap = 28.0;

    return ScaleTransition(
      scale: _fadeScale,
      child: FadeTransition(
        opacity: _fadeScale,
        child: Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.topCenter,
          children: [
            // ── Card body (pushed down to make room for Liz) ─────────────
            Padding(
              padding: const EdgeInsets.only(top: lizHeight - lizOverlap),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(24),
                child: Container(
                  color: cardBg,
                  child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // ── Top gradient bar ──────────────────────────────────────
                Container(
                  height: 5,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [purpleStart, tealEnd],
                    ),
                  ),
                ),

                // ── Header ───────────────────────────────────────────────
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 20, 24, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Text('✨', style: TextStyle(fontSize: 16)),
                          const SizedBox(width: 6),
                          Text(
                            'LEVEL UP',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              letterSpacing: 0.1,
                              color: mutedLabel,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        children: [
                          Text(
                            '${widget.level}',
                            style: const TextStyle(
                              fontSize: 42,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                              height: 1,
                            ),
                          ),
                          const SizedBox(width: 8),
                          const Text(
                            'reached',
                            style: TextStyle(
                              fontSize: 15,
                              color: Color(0xFF718096),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      // XP progress bar
                      ClipRRect(
                        borderRadius: BorderRadius.circular(99),
                        child: Container(
                          height: 6,
                          color: const Color(0x14FFFFFF),
                          child: AnimatedBuilder(
                            animation: _progressAnim,
                            builder: (_, __) => FractionallySizedBox(
                              alignment: Alignment.centerLeft,
                              widthFactor:
                                  _progressFraction * _progressAnim.value,
                              child: Container(
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    colors: [purpleStart, tealEnd],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 20),
                    ],
                  ),
                ),

                const Divider(color: divider, height: 0.5, thickness: 0.5),

                // ── Unlocks ───────────────────────────────────────────────
                if (widget.unlocks.isNotEmpty) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 18, 24, 18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _SectionLabel('NEW UNLOCKS'),
                        const SizedBox(height: 10),
                        ...widget.unlocks.map(
                          (unlock) => _UnlockRow(unlock: unlock),
                        ),
                      ],
                    ),
                  ),
                  const Divider(color: divider, height: 0.5, thickness: 0.5),
                ],

                // ── Achievements ──────────────────────────────────────────
                if (widget.achievements.isNotEmpty) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 18, 24, 18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _SectionLabel('ACHIEVEMENTS'),
                        const SizedBox(height: 10),
                        ...widget.achievements.map(
                          (a) => _AchievementRow(achievement: a),
                        ),
                      ],
                    ),
                  ),
                ],

                // ── CTA button ────────────────────────────────────────────
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                  child: _GradientButton(
                    label: 'Awesome 🎉',
                    onTap: () => Navigator.of(context).pop(),
                  ),
                ),
              ],
            ),         // Column
          ),           // Container
        ),             // ClipRRect
      ),               // Padding (card body)

            // ── Liz peeking above the card ────────────────────────────────
            AnimatedBuilder(
              animation: _floatAnim,
              builder: (_, child) => Positioned(
                top: _floatAnim.value,
                child: child!,
              ),
              child: IgnorePointer(
                child: Image.asset(
                  'assets/images/liz_happy.png',
                  height: lizHeight,
                  fit: BoxFit.contain,
                  filterQuality: FilterQuality.high,
                ),
              ),
            ),
          ],           // Stack children
        ),             // Stack
      ),               // FadeTransition
    );                 // ScaleTransition
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Sub-widgets
// ─────────────────────────────────────────────────────────────────────────────

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Text(
        text,
        style: const TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.1,
          color: Color(0xFF4A5568),
        ),
      );
}

class _UnlockRow extends StatelessWidget {
  const _UnlockRow({required this.unlock});
  final XpUnlock unlock;

  @override
  Widget build(BuildContext context) {
    const purpleBg = Color(0x1F6C63FF);
    const purpleBorder = Color(0x406C63FF);
    const purpleText = Color(0xFF6C63FF);

    final isTheme = unlock.type == 'theme';

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: purpleBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: purpleBorder, width: 0.5),
      ),
      child: Row(
        children: [
          Text(
            isTheme ? '🎨' : '🐸',
            style: const TextStyle(fontSize: 22),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  unlock.key,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFFE2E8F0),
                  ),
                ),
                Text(
                  isTheme ? 'Theme unlocked' : 'Avatar unlocked',
                  style: const TextStyle(
                    fontSize: 12,
                    color: purpleText,
                  ),
                ),
              ],
            ),
          ),
          const Icon(Icons.add_circle_outline,
              color: purpleText, size: 20),
        ],
      ),
    );
  }
}

class _AchievementRow extends StatelessWidget {
  const _AchievementRow({required this.achievement});
  final XpAchievement achievement;

  @override
  Widget build(BuildContext context) {
    final swatch =
        _parseHexColor(achievement.accentHex) ?? const Color(0xFF00C9A7);
    final swatchBg = swatch.withValues(alpha: 0.15);
    final swatchBorder = swatch.withValues(alpha: 0.30);
    const newBadgeBg = Color(0x2600C9A7);
    const newBadgeBorder = Color(0x4D00C9A7);
    const newBadgeText = Color(0xFF00C9A7);

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: swatchBg,
              shape: BoxShape.circle,
              border: Border.all(color: swatchBorder, width: 0.5),
            ),
            child: const Center(
              child: Text('🎓', style: TextStyle(fontSize: 16)),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  achievement.name,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFFE2E8F0),
                  ),
                ),
                Text(
                  achievement.description,
                  style: TextStyle(
                    fontSize: 12,
                    color: swatch.withValues(alpha: 0.85),
                  ),
                ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: newBadgeBg,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: newBadgeBorder, width: 0.5),
            ),
            child: const Text(
              'New',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: newBadgeText,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _GradientButton extends StatefulWidget {
  const _GradientButton({required this.label, required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  State<_GradientButton> createState() => _GradientButtonState();
}

class _GradientButtonState extends State<_GradientButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTapDown: (_) => setState(() => _pressed = true),
      onTapUp: (_) {
        setState(() => _pressed = false);
        widget.onTap();
      },
      onTapCancel: () => setState(() => _pressed = false),
      child: AnimatedScale(
        scale: _pressed ? 0.97 : 1.0,
        duration: const Duration(milliseconds: 80),
        child: Container(
          height: 50,
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [Color(0xFF6C63FF), Color(0xFF00C9A7)],
            ),
            borderRadius: BorderRadius.circular(14),
          ),
          alignment: Alignment.center,
          child: Text(
            widget.label,
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: Colors.white,
              letterSpacing: 0.02,
            ),
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Hex color helper (unchanged logic)
// ─────────────────────────────────────────────────────────────────────────────

Color? _parseHexColor(String value) {
  var hex = value.trim().toUpperCase();
  if (hex.isEmpty) return null;
  if (hex.startsWith('#')) hex = hex.substring(1);
  if (hex.length == 8) hex = hex.substring(2);
  if (!RegExp(r'^[0-9A-F]{6}$').hasMatch(hex)) return null;
  final parsed = int.tryParse('FF$hex', radix: 16);
  if (parsed == null) return null;
  return Color(parsed);
}