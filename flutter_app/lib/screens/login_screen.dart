import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import '../main.dart';
import '../theme/app_theme.dart';

// ─────────────────────────────────────────────
// Colors
// ─────────────────────────────────────────────
class AppColors {
  static const moonlight  = Color(0xFFF0ECDD);
  static const frostBlue  = Color(0xFF8BA3C5);
  static const steel      = Color(0xFF495B7D);
  static const storm      = Color(0xFF23354D);
  static const oxfordBlue = Color(0xFF02122F);
  static const accent     = Color(0xFF4FC3F7); // teal highlight matching chameleon eye
}

// ─────────────────────────────────────────────
// Shared private widgets
// ─────────────────────────────────────────────

/// Starfield-style radial background — dark navy with
/// a soft teal glow in the centre (matches logo atmosphere).
class _DeepBackground extends StatelessWidget {
  const _DeepBackground({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final palette = context.appPalette;
    final glow = Color.lerp(
      palette.background,
      Theme.of(context).colorScheme.primary,
      0.24,
    ) ?? palette.background;

    return Container(
      decoration: BoxDecoration(
        gradient: RadialGradient(
          center: Alignment(0, -0.3),
          radius: 1.2,
          colors: [glow, palette.background],
          stops: [0.0, 1.0],
        ),
      ),
      child: child,
    );
  }
}

/// Text input styled to the dark palette.
class _Field extends StatelessWidget {
  const _Field({
    required this.controller,
    required this.label,
    required this.icon,
    this.obscureText = false,
    this.keyboardType,
    this.enabled = true,
    this.suffixIcon,
    this.textInputAction,
    this.onSubmitted,
  });

  final TextEditingController controller;
  final String label;
  final IconData icon;
  final bool obscureText;
  final TextInputType? keyboardType;
  final bool enabled;
  final Widget? suffixIcon;
  final TextInputAction? textInputAction;
  final ValueChanged<String>? onSubmitted;

  @override
  Widget build(BuildContext context) {
    final palette = context.appPalette;
    final scheme = Theme.of(context).colorScheme;

    return TextField(
      controller: controller,
      obscureText: obscureText,
      keyboardType: keyboardType,
      enabled: enabled,
      textInputAction: textInputAction,
      onSubmitted: onSubmitted,
      style: TextStyle(color: palette.textPrimary, fontSize: 15),
      cursorColor: scheme.primary,
      decoration: InputDecoration(
        labelText: label,
        labelStyle: TextStyle(color: palette.textSecondary, fontSize: 14),
        prefixIcon: Icon(icon, color: palette.textSecondary, size: 20),
        suffixIcon: suffixIcon,
        filled: true,
        fillColor: palette.surface,
        contentPadding: const EdgeInsets.symmetric(vertical: 18, horizontal: 16),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: palette.cardBorder, width: 1),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: scheme.primary, width: 1.5),
        ),
        disabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: palette.cardBorder.withValues(alpha: 0.55), width: 1),
        ),
      ),
    );
  }
}

/// Full-width primary button.
class _PrimaryButton extends StatelessWidget {
  const _PrimaryButton({
    required this.label,
    required this.onPressed,
    required this.isLoading,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool isLoading;

  @override
  Widget build(BuildContext context) {
    final palette = context.appPalette;
    final scheme = Theme.of(context).colorScheme;

    return SizedBox(
      width: double.infinity,
      height: 54,
      child: ElevatedButton(
        onPressed: isLoading ? null : onPressed,
        style: ElevatedButton.styleFrom(
          backgroundColor: scheme.primary,
          foregroundColor: scheme.onPrimary,
          disabledBackgroundColor: palette.cardBorder.withValues(alpha: 0.75),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          elevation: 0,
        ),
        child: isLoading
            ? const SizedBox(
                height: 22,
                width: 22,
                child: CircularProgressIndicator(strokeWidth: 2.5),
              )
            : Text(
                label,
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, letterSpacing: 0.6),
              ),
      ),
    );
  }
}

/// Inline error banner.
class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner(this.message);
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
      child: Row(children: [
        const Icon(Icons.error_outline_rounded, color: Color(0xFFE57373), size: 18),
        const SizedBox(width: 10),
        Expanded(
          child: Text(message, style: const TextStyle(color: Color(0xFFEF9A9A), fontSize: 13)),
        ),
      ]),
    );
  }
}

/// Animated fade+slide wrapper — wraps any widget and slides it
/// upward from [offsetY] pixels on first build.
class _FadeSlide extends StatefulWidget {
  const _FadeSlide({required this.child, this.delay = Duration.zero, this.offsetY = 24.0});
  final Widget child;
  final Duration delay;
  final double offsetY;

  @override
  State<_FadeSlide> createState() => _FadeSlideState();
}

class _FadeSlideState extends State<_FadeSlide> with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _opacity;
  late final Animation<Offset> _slide;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 520));
    _opacity = CurvedAnimation(parent: _ctrl, curve: Curves.easeOut);
    _slide = Tween<Offset>(
      begin: Offset(0, widget.offsetY / 100),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: _ctrl, curve: Curves.easeOutCubic));

    Future.delayed(widget.delay, () {
      if (mounted) _ctrl.forward();
    });
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _opacity,
      child: SlideTransition(position: _slide, child: widget.child),
    );
  }
}

// ─────────────────────────────────────────────
// LOGIN SCREEN
// ─────────────────────────────────────────────
class LoginScreen extends StatefulWidget {
  const LoginScreen({Key? key}) : super(key: key);

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _usernameController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _isLoading = false;
  String? _errorMessage;
  bool _showPassword = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.appPalette;
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      resizeToAvoidBottomInset: true,
      body: _DeepBackground(
        child: SafeArea(
          child: SingleChildScrollView(
            physics: const ClampingScrollPhysics(),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: MediaQuery.of(context).size.height),
              child: Column(
                children: [
                  // ── Hero illustration ───────────────────────
                  _FadeSlide(
                    delay: const Duration(milliseconds: 60),
                    offsetY: -20,
                    child: SizedBox(
                      height: MediaQuery.of(context).size.height * 0.38,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          // soft glow ring behind chameleon
                          Container(
                            width: 220,
                            height: 220,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: scheme.primary.withValues(alpha: 0.06),
                            ),
                          ),
                          Container(
                            width: 170,
                            height: 170,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: scheme.primary.withValues(alpha: 0.05),
                            ),
                          ),
                          // chameleon — no card box, floats freely
                          Image.asset(
                            'assets/images/app_logo.png',
                            height: 200,
                            fit: BoxFit.contain,
                          ),
                        ],
                      ),
                    ),
                  ),

                  // ── Wordmark ────────────────────────────────
                  _FadeSlide(
                    delay: const Duration(milliseconds: 140),
                    child: Column(children: [
                      RichText(
                        text: TextSpan(children: [
                          TextSpan(
                            text: 'adapt',
                            style: TextStyle(
                              color: palette.textPrimary,
                              fontSize: 40,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -1,
                            ),
                          ),
                          TextSpan(
                            text: 'Ed',
                            style: TextStyle(
                              color: scheme.primary,
                              fontSize: 40,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -1,
                            ),
                          ),
                        ]),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Your Learning, Your Pace',
                        style: TextStyle(
                          color: palette.textSecondary.withValues(alpha: 0.82),
                          fontSize: 20,
                          letterSpacing: 1.8,
                        ),
                      ),
                    ]),
                  ),

                  const SizedBox(height: 32),

                  // ── Form card ───────────────────────────────
                  _FadeSlide(
                    delay: const Duration(milliseconds: 220),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      child: Container(
                        padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
                        decoration: BoxDecoration(
                          color: palette.surface,
                          borderRadius: BorderRadius.circular(24),
                          border: Border.all(
                            color: palette.cardBorder,
                            width: 1,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Welcome back',
                              style: TextStyle(
                                color: AppColors.moonlight,
                                fontSize: 20,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Sign in to continue learning',
                              style: TextStyle(
                                color: palette.textSecondary.withValues(alpha: 0.78),
                                fontSize: 13,
                              ),
                            ),
                            const SizedBox(height: 22),
                            if (_errorMessage != null) ...[
                              _ErrorBanner(_errorMessage!),
                              const SizedBox(height: 16),
                            ],
                            _Field(
                              controller: _usernameController,
                              label: 'Username',
                              icon: Icons.person_outline_rounded,
                              enabled: !_isLoading,
                              textInputAction: TextInputAction.next,
                            ),
                            const SizedBox(height: 14),
                            _Field(
                              controller: _passwordController,
                              label: 'Password',
                              icon: Icons.lock_outline_rounded,
                              obscureText: !_showPassword,
                              enabled: !_isLoading,
                              textInputAction: TextInputAction.done,
                              onSubmitted: (_) => _handleLogin(),
                              suffixIcon: IconButton(
                                icon: Icon(
                                  _showPassword
                                      ? Icons.visibility_rounded
                                      : Icons.visibility_off_rounded,
                                  color: palette.textSecondary,
                                  size: 20,
                                ),
                                onPressed: () => setState(() => _showPassword = !_showPassword),
                              ),
                            ),
                            const SizedBox(height: 22),
                            _PrimaryButton(
                              label: 'Sign In',
                              onPressed: _handleLogin,
                              isLoading: _isLoading,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),

                  const SizedBox(height: 24),

                  // ── Register link ────────────────────────────
                  _FadeSlide(
                    delay: const Duration(milliseconds: 300),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          "Don't have an account?  ",
                          style: TextStyle(
                            color: palette.textSecondary.withValues(alpha: 0.78),
                            fontSize: 14,
                          ),
                        ),
                        GestureDetector(
                          onTap: _isLoading ? null : () => context.push('/register'),
                          child: Text(
                            'Register',
                            style: TextStyle(
                              color: scheme.primary,
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              decoration: TextDecoration.underline,
                              decorationColor: scheme.primary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 32),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _handleLogin() async {
    if (_usernameController.text.isEmpty || _passwordController.text.isEmpty) {
      setState(() => _errorMessage = 'Please enter username and password');
      return;
    }
    setState(() { _isLoading = true; _errorMessage = null; });
    try {
      final authProvider = context.read<AuthProvider>();
      final success = await authProvider.login(
        _usernameController.text,
        _passwordController.text,
      );
      if (success) {
        if (mounted) context.go('/home');
      } else {
        setState(() => _errorMessage = authProvider.lastError ?? 'Login failed');
      }
    } catch (e) {
      setState(() => _errorMessage = 'Unexpected error: ${e.toString()}');
    } finally {
      setState(() => _isLoading = false);
    }
  }

  @override
  void dispose() {
    _usernameController.dispose();
    _passwordController.dispose();
    super.dispose();
  }
}

// ─────────────────────────────────────────────
// REGISTER SCREEN
// ─────────────────────────────────────────────
class RegisterScreen extends StatefulWidget {
  const RegisterScreen({Key? key}) : super(key: key);

  @override
  State<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends State<RegisterScreen> {
  final _usernameController        = TextEditingController();
  final _emailController           = TextEditingController();
  final _passwordController        = TextEditingController();
  final _confirmPasswordController = TextEditingController();
  bool _isLoading    = false;
  String? _errorMessage;
  bool _showPassword = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.appPalette;
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      resizeToAvoidBottomInset: true,
      // transparent back arrow, no title — the screen has its own header
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        iconTheme: IconThemeData(color: Theme.of(context).colorScheme.primary),
      ),
      body: _DeepBackground(
        child: SafeArea(
          top: false, // appBar already consumes safe area top
          child: SingleChildScrollView(
            physics: const ClampingScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 40),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // ── Small logo + header ──────────────────────
                _FadeSlide(
                  delay: const Duration(milliseconds: 60),
                  child: Row(
                    children: [
                      Image.asset(
                        'assets/images/app_logo.png',
                        height: 56,
                        fit: BoxFit.contain,
                      ),
                      const SizedBox(width: 14),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          RichText(
                            text: TextSpan(children: [
                              TextSpan(
                                text: 'adapt',
                                style: TextStyle(
                                  color: palette.textPrimary,
                                  fontSize: 22,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -0.5,
                                ),
                              ),
                              TextSpan(
                                text: 'Ed',
                                style: TextStyle(
                                  color: scheme.primary,
                                  fontSize: 22,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -0.5,
                                ),
                              ),
                            ]),
                          ),
                          Text(
                            'Create your account',
                            style: TextStyle(
                              color: palette.textSecondary.withValues(alpha: 0.78),
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 28),

                // ── Progress dots (step indicator) ───────────
                _FadeSlide(
                  delay: const Duration(milliseconds: 120),
                  child: Row(children: [
                    _StepDot(active: true,  label: 'Account'),
                    _StepLine(),
                    _StepDot(active: false, label: 'Level'),
                    _StepLine(),
                    _StepDot(active: false, label: 'Ready'),
                  ]),
                ),

                const SizedBox(height: 28),

                // ── Form card ────────────────────────────────
                _FadeSlide(
                  delay: const Duration(milliseconds: 180),
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
                    decoration: BoxDecoration(
                      color: palette.surface,
                      borderRadius: BorderRadius.circular(24),
                      border: Border.all(
                        color: palette.cardBorder,
                        width: 1,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (_errorMessage != null) ...[
                          _ErrorBanner(_errorMessage!),
                          const SizedBox(height: 16),
                        ],
                        _Field(
                          controller: _usernameController,
                          label: 'Username',
                          icon: Icons.person_outline_rounded,
                          enabled: !_isLoading,
                          textInputAction: TextInputAction.next,
                        ),
                        const SizedBox(height: 14),
                        _Field(
                          controller: _emailController,
                          label: 'Email',
                          icon: Icons.mail_outline_rounded,
                          keyboardType: TextInputType.emailAddress,
                          enabled: !_isLoading,
                          textInputAction: TextInputAction.next,
                        ),
                        const SizedBox(height: 14),
                        _Field(
                          controller: _passwordController,
                          label: 'Password',
                          icon: Icons.lock_outline_rounded,
                          obscureText: !_showPassword,
                          enabled: !_isLoading,
                          textInputAction: TextInputAction.next,
                          suffixIcon: IconButton(
                            icon: Icon(
                              _showPassword
                                  ? Icons.visibility_rounded
                                  : Icons.visibility_off_rounded,
                              color: palette.textSecondary,
                              size: 20,
                            ),
                            onPressed: () => setState(() => _showPassword = !_showPassword),
                          ),
                        ),
                        const SizedBox(height: 14),
                        _Field(
                          controller: _confirmPasswordController,
                          label: 'Confirm password',
                          icon: Icons.lock_outline_rounded,
                          obscureText: !_showPassword,
                          enabled: !_isLoading,
                          textInputAction: TextInputAction.done,
                          onSubmitted: (_) => _handleRegister(),
                        ),
                        const SizedBox(height: 24),
                        _PrimaryButton(
                          label: 'Create Account',
                          onPressed: _handleRegister,
                          isLoading: _isLoading,
                        ),
                      ],
                    ),
                  ),
                ),

                const SizedBox(height: 24),

                // ── Sign-in link ─────────────────────────────
                _FadeSlide(
                  delay: const Duration(milliseconds: 260),
                  child: Center(
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          'Already have an account?  ',
                          style: TextStyle(
                            color: palette.textSecondary.withValues(alpha: 0.78),
                            fontSize: 14,
                          ),
                        ),
                        GestureDetector(
                          onTap: _isLoading ? null : () => context.pop(),
                          child: Text(
                            'Sign In',
                            style: TextStyle(
                              color: scheme.primary,
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              decoration: TextDecoration.underline,
                              decorationColor: scheme.primary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _handleRegister() async {
    if (_usernameController.text.isEmpty ||
        _emailController.text.isEmpty ||
        _passwordController.text.isEmpty) {
      setState(() => _errorMessage = 'Please fill in all fields');
      return;
    }
    if (_passwordController.text != _confirmPasswordController.text) {
      setState(() => _errorMessage = 'Passwords do not match');
      return;
    }
    setState(() { _isLoading = true; _errorMessage = null; });
    try {
      final authProvider = context.read<AuthProvider>();
      final success = await authProvider.register(
        username: _usernameController.text,
        email: _emailController.text,
        password: _passwordController.text,
      );
      if (success) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: const Text('Account created! Please sign in.'),
              backgroundColor: Theme.of(context).colorScheme.primary,
              behavior: SnackBarBehavior.floating,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
          );
          context.pop();
        }
      } else {
        setState(() => _errorMessage = 'Registration failed. Please try again.');
      }
    } catch (e) {
      setState(() => _errorMessage = 'Error: ${e.toString()}');
    } finally {
      setState(() => _isLoading = false);
    }
  }

  @override
  void dispose() {
    _usernameController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    _confirmPasswordController.dispose();
    super.dispose();
  }
}

// ─────────────────────────────────────────────
// Register step-indicator helpers
// ─────────────────────────────────────────────

class _StepDot extends StatelessWidget {
  const _StepDot({required this.active, required this.label});
  final bool active;
  final String label;

  @override
  Widget build(BuildContext context) {
    final palette = context.appPalette;
    final scheme = Theme.of(context).colorScheme;

    return Column(children: [
      AnimatedContainer(
        duration: const Duration(milliseconds: 300),
        width: 10,
        height: 10,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: active ? scheme.primary : palette.cardBorder.withValues(alpha: 0.75),
          border: active
              ? Border.all(color: scheme.primary.withValues(alpha: 0.4), width: 3)
              : null,
        ),
      ),
      const SizedBox(height: 4),
      Text(
        label,
        style: TextStyle(
          color: active ? scheme.primary : palette.textSecondary,
          fontSize: 10,
          fontWeight: active ? FontWeight.w600 : FontWeight.w400,
        ),
      ),
    ]);
  }
}

class _StepLine extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final palette = context.appPalette;

    return Expanded(
      child: Container(
        height: 1,
        margin: const EdgeInsets.only(bottom: 18),
        color: palette.cardBorder,
      ),
    );
  }
}