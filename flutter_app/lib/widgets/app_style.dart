import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

class AppColors {
  static const moonlight = Color(0xFFF0ECDD);
  static const frostBlue = Color(0xFF8BA3C5);
  static const steel = Color(0xFF495B7D);
  static const storm = Color(0xFF23354D);
  static const oxfordBlue = Color(0xFF02122F);
}

class AppGradientBackground extends StatelessWidget {
  const AppGradientBackground({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final palette = context.appPalette;
    final glow = Color.lerp(
      palette.background,
      Theme.of(context).colorScheme.primary,
      0.22,
    ) ?? palette.background;

    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [glow, palette.background, palette.background],
          stops: [0.0, 0.5, 1.0],
        ),
      ),
      child: child,
    );
  }
}

class AppCard extends StatelessWidget {
  const AppCard({super.key, required this.child, this.padding = const EdgeInsets.all(16)});

  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final palette = context.appPalette;

    return Container(
      width: double.infinity,
      padding: padding,
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: palette.cardBorder, width: 1),
      ),
      child: child,
    );
  }
}

class AppErrorBanner extends StatelessWidget {
  const AppErrorBanner(this.message, {super.key});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: const Color(0xFF7B2020).withValues(alpha: 0.25),
        border: Border.all(color: const Color(0xFFE57373).withValues(alpha: 0.6)),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          const Icon(Icons.error_outline, color: Color(0xFFE57373), size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: const TextStyle(color: Color(0xFFEF9A9A), fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }
}

class AppTopBar extends StatelessWidget implements PreferredSizeWidget {
  const AppTopBar({
    super.key,
    required this.title,
    this.titleWidget,
    this.actions,
    this.showBack = false,
  });

  final String title;
  final Widget? titleWidget;
  final List<Widget>? actions;
  final bool showBack;

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  @override
  Widget build(BuildContext context) {
    final palette = context.appPalette;
    final theme = Theme.of(context);

    return AppBar(
      backgroundColor: theme.appBarTheme.backgroundColor ?? palette.background,
      elevation: 0,
      centerTitle: false,
      iconTheme: IconThemeData(color: theme.colorScheme.primary),
      title: titleWidget ??
          Text(
            title,
            style: TextStyle(
              color: palette.textPrimary,
              fontSize: 17,
              fontWeight: FontWeight.w600,
            ),
          ),
      actions: actions,
      automaticallyImplyLeading: showBack,
    );
  }
}
