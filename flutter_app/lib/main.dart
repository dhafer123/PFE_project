import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:go_router/go_router.dart';
import 'package:dio/dio.dart';
import 'models/API_models.dart';
import 'services/api_client.dart';
import 'services/event_tracker.dart';
import 'theme/app_theme.dart';
import 'services/xp_service.dart';
import 'screens/login_screen.dart' as auth_screens;
import 'screens/home_screen.dart';
import 'screens/profile_screen.dart';
import 'screens/customization_screen.dart';
import 'screens/content_detail_screen.dart';
import 'screens/onboarding_screen1.dart' as onboarding_v2;

void main() {
  runApp(const MyApp());
}

class MyApp extends StatefulWidget {
  const MyApp({Key? key}) : super(key: key);

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  late ApiClient _apiClient;
  late EventTracker _eventTracker;
  late GoRouter _router;

  @override
  void initState() {
    super.initState();
    _apiClient = ApiClient();
    _eventTracker = EventTracker(apiClient: _apiClient);
    _router = _buildRouter();
  }

  @override
  void dispose() {
    _eventTracker.dispose();
    super.dispose();
  }

  GoRouter _buildRouter() {
    return GoRouter(
      initialLocation: '/login',
      routes: [
        GoRoute(
          path: '/login',
          builder: (context, state) => const auth_screens.LoginScreen(),
        ),
        GoRoute(
          path: '/register',
          builder: (context, state) => const auth_screens.RegisterScreen(),
        ),
        GoRoute(
          path: '/home',
          builder: (context, state) => const HomeScreen(),
        ),
        GoRoute(
          path: '/onboarding',
          builder: (context, state) => const onboarding_v2.OnboardingLevelScreen(),
        ),
        GoRoute(
          path: '/onboarding/topics',
          builder: (context, state) {
            final selectedLevel = state.extra is String ? state.extra as String : 'beginner';
            return onboarding_v2.OnboardingTopicsScreen(selectedLevel: selectedLevel);
          },
        ),
        GoRoute(
          path: '/profile',
          builder: (context, state) => const ProfileScreen(),
        ),
        GoRoute(
          path: '/customization',
          builder: (context, state) => const CustomizationScreen(),
        ),
        GoRoute(
          path: '/content/:id',
          builder: (context, state) {
            final contentId = int.parse(state.pathParameters['id'] ?? '1');
            return ContentDetailScreen(contentId: contentId);
          },
        ),
      ],
      redirect: (context, state) {
        final authProvider = context.read<AuthProvider>();
        final isLoggedIn = authProvider.isAuthenticated;
        final needsOnboarding = authProvider.needsOnboarding;
        final currentLocation = state.matchedLocation;

        if (!isLoggedIn && currentLocation != '/login' && currentLocation != '/register') {
          return '/login';
        }

        if (isLoggedIn &&
            needsOnboarding &&
            currentLocation != '/onboarding' &&
            currentLocation != '/onboarding/topics') {
          return '/onboarding';
        }

        if (isLoggedIn &&
            !needsOnboarding &&
            (currentLocation == '/login' ||
                currentLocation == '/register' ||
                currentLocation == '/onboarding' ||
                currentLocation == '/onboarding/topics')) {
          return '/home';
        }

        return null;
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        Provider<ApiClient>.value(value: _apiClient),
        Provider<EventTracker>.value(value: _eventTracker),
        ChangeNotifierProvider(
          create: (_) => AppThemeController(
            initialThemeKey: AppThemeKeys.oxfordBlue,
          ),
        ),
        ChangeNotifierProvider(
          create: (context) => AuthProvider(
            _apiClient,
            context.read<AppThemeController>(),
          ),
        ),
      ],
      child: Consumer<AppThemeController>(
        builder: (context, themeController, _) {
          final activeTheme = themeController.themeData;

          return MaterialApp.router(
            title: 'AdaptED - Content Recommendations',
            debugShowCheckedModeBanner: false,
            theme: activeTheme,
            builder: (context, child) {
              return AnimatedTheme(
                data: activeTheme,
                duration: kThemeTransitionDuration,
                curve: kThemeTransitionCurve,
                child: child ?? const SizedBox.shrink(),
              );
            },
            routerConfig: _router,
          );
        },
      ),
    );
  }
}

class AuthProvider extends ChangeNotifier {
  final ApiClient _apiClient;
  final AppThemeController _themeController;
  bool _isAuthenticated = false;
  String? _username;
  UserModel? _currentUser;
  String? _lastError;

  AuthProvider(this._apiClient, this._themeController);

  bool get isAuthenticated => _isAuthenticated;
  String? get username => _username;
  UserModel? get currentUser => _currentUser;
  bool get needsOnboarding => _isAuthenticated && (_currentUser?.onboardingCompleted != true);
  String? get lastError => _lastError;

  /// Attempt login with username and password
  /// Returns true on success, false on failure
  /// Error message is available via lastError property
  Future<bool> login(String username, String password) async {
    try {
      _lastError = null;
      final response = await _apiClient.login(
        username: username,
        password: password,
      );
      _isAuthenticated = true;
      _username = response.user.username;
      _currentUser = response.user;
      await _syncXpThemeState();
      notifyListeners();
      return true;
    } on DioException catch (e) {
      _isAuthenticated = false;
      
      // Handle different error cases
      if (e.response?.statusCode == 401) {
        _lastError = 'Invalid username or password';
      } else if (e.response?.statusCode == 400) {
        _lastError = 'Invalid request. Please check your input.';
      } else if (e.type == DioExceptionType.connectionTimeout ||
                 e.type == DioExceptionType.receiveTimeout) {
        _lastError = 'Connection timeout. Check if the server is running.';
      } else {
        _lastError = 'Login failed: ${e.message}';
      }
      
      notifyListeners();
      return false;
    } catch (e) {
      _isAuthenticated = false;
      _lastError = 'An unexpected error occurred: ${e.toString()}';
      notifyListeners();
      return false;
    }
  }

  Future<bool> register({
    required String username,
    required String email,
    required String password,
  }) async {
    try {
      _lastError = null;
      await _apiClient.register(
        username: username,
        email: email,
        password: password,
      );
      // After successful registration, log them in
      return await login(username, password);
    } catch (e) {
      _isAuthenticated = false;
      _lastError = 'Registration failed: ${e.toString()}';
      notifyListeners();
      return false;
    }
  }

  Future<void> updateCurrentUser(UserModel user) async {
    _currentUser = user;
    _username = user.username;
    _isAuthenticated = true;
    await _syncXpThemeState();
    notifyListeners();
  }

  void logout() {
    _isAuthenticated = false;
    _username = null;
    _currentUser = null;
    _lastError = null;
    _themeController.syncFromXpProfile(
      themeKey: AppThemeKeys.oxfordBlue,
      accentHex: null,
      hasEarnedAchievements: false,
    );
    notifyListeners();
  }

  void clearError() {
    _lastError = null;
    notifyListeners();
  }

  Future<void> _syncXpThemeState() async {
    try {
      final profile = await XpService.fetchProfile(apiClient: _apiClient);
      _themeController.syncFromXpProfile(
        themeKey: profile.activeThemeKey,
        accentHex: profile.activeAccentHex,
        hasEarnedAchievements: profile.earnedAchievements.isNotEmpty,
      );
    } catch (_) {
      // Keep login flow resilient even if XP status is temporarily unavailable.
    }
  }
}

class RegisterScreen extends StatefulWidget {
  const RegisterScreen({Key? key}) : super(key: key);

  @override
  State<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends State<RegisterScreen> {
  final _usernameController = TextEditingController();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _confirmPasswordController = TextEditingController();
  bool _isLoading = false;
  String? _errorMessage;
  bool _showPassword = false;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24.0),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const SizedBox(height: 20),
                const Icon(Icons.school, size: 80, color: Colors.blue),
                const SizedBox(height: 20),
                Text(
                  'Create Account',
                  style: Theme.of(context).textTheme.headlineLarge?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: Colors.blue,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Join AI Core',
                  style: Theme.of(context).textTheme.bodyLarge,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 40),
                if (_errorMessage != null)
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.red.withValues(alpha: 0.1),
                      border: Border.all(color: Colors.red),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      _errorMessage!,
                      style: const TextStyle(color: Colors.red),
                    ),
                  ),
                if (_errorMessage != null) const SizedBox(height: 16),
                TextField(
                  controller: _usernameController,
                  decoration: InputDecoration(
                    labelText: 'Username',
                    prefixIcon: const Icon(Icons.person),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  enabled: !_isLoading,
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: _emailController,
                  decoration: InputDecoration(
                    labelText: 'Email',
                    prefixIcon: const Icon(Icons.email),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  enabled: !_isLoading,
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: _passwordController,
                  obscureText: !_showPassword,
                  decoration: InputDecoration(
                    labelText: 'Password',
                    prefixIcon: const Icon(Icons.lock),
                    suffixIcon: IconButton(
                      icon: Icon(
                        _showPassword ? Icons.visibility : Icons.visibility_off,
                      ),
                      onPressed: () {
                        setState(() => _showPassword = !_showPassword);
                      },
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  enabled: !_isLoading,
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: _confirmPasswordController,
                  obscureText: !_showPassword,
                  decoration: InputDecoration(
                    labelText: 'Confirm Password',
                    prefixIcon: const Icon(Icons.lock),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  enabled: !_isLoading,
                ),
                const SizedBox(height: 24),
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: ElevatedButton(
                    onPressed: _isLoading ? null : _handleRegister,
                    child: _isLoading
                        ? const SizedBox(
                      height: 24,
                      width: 24,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                        : const Text(
                      'Register',
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Text('Already have an account? '),
                    GestureDetector(
                      onTap: _isLoading ? null : () => context.pop(),
                      child: const Text(
                        'Login',
                        style: TextStyle(
                          color: Colors.blue,
                          fontWeight: FontWeight.bold,
                          decoration: TextDecoration.underline,
                        ),
                      ),
                    ),
                  ],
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
      setState(() => _errorMessage = 'All fields are required');
      return;
    }

    if (_passwordController.text != _confirmPasswordController.text) {
      setState(() => _errorMessage = 'Passwords do not match');
      return;
    }

    if (_passwordController.text.length < 6) {
      setState(() => _errorMessage = 'Password must be at least 6 characters');
      return;
    }

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final authProvider = context.read<AuthProvider>();
      final success = await authProvider.register(
        username: _usernameController.text,
        email: _emailController.text,
        password: _passwordController.text,
      );

      if (success) {
        if (mounted) {
          context.go('/home');
        }
      } else {
        setState(() => _errorMessage = authProvider.lastError ?? 'Registration failed');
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
