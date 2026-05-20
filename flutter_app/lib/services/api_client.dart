import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:logger/logger.dart';
import '../models/API_models.dart';

/// API Client for Django backend + FastAPI recommendations microservice
class ApiClient {
  static String get _host {
    // Android emulator cannot access host loopback via localhost.
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      return '10.0.2.2';
    }
    return 'localhost';
  }
  static String get baseUrl => 'http://$_host:8000';
  
  late Dio _dio;
  final Logger _logger = Logger();
  
  String? _accessToken;
  String? _refreshToken;
  
  // Session history: track recently viewed content for diversity
  final List<int> _recentContentIds = [];
  static const int _maxRecentHistory = 10;

  ApiClient() {
    _initializeDio();
  }

  String _extractServerError(dynamic body) {
    if (body == null) return 'Unknown server error';
    if (body is String) return body;
    if (body is Map) {
      final messages = <String>[];
      body.forEach((key, value) {
        if (value is List && value.isNotEmpty) {
          messages.add('$key: ${value.join(', ')}');
        } else {
          messages.add('$key: $value');
        }
      });
      return messages.join(' | ');
    }
    return body.toString();
  }

  void _initializeDio() {
    _dio = Dio(BaseOptions(
      baseUrl: baseUrl,
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 15),
      contentType: 'application/json',
    ));

    // Add interceptor for authorization
    _dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          if (_accessToken != null) {
            options.headers['Authorization'] = 'Bearer $_accessToken';
          }
          return handler.next(options);
        },
        onError: (error, handler) async {
          // Handle token refresh on 401
          if (error.response?.statusCode == 401 && _refreshToken != null) {
            try {
              await refreshAccessToken();
              final opts = error.requestOptions;
              opts.headers['Authorization'] = 'Bearer $_accessToken';
              final response = await _dio.request(
                opts.path,
                options: Options(
                  method: opts.method,
                  headers: opts.headers,
                ),
                data: opts.data,
                queryParameters: opts.queryParameters,
              );
              return handler.resolve(response);
            } catch (e) {
              _logger.e('Token refresh failed: $e');
              return handler.next(error);
            }
          }
          return handler.next(error);
        },
      ),
    );
  }

  // ==================== AUTH ====================

  /// Register a new user account
  Future<void> register({
    required String username,
    required String email,
    required String password,
  }) async {
    try {
      await _dio.post(
        '/api/auth/register/',
        data: {
          'username': username,
          'email': email,
          'password': password,
          'password2': password,
        },
      );
      _logger.i('✓ Registration successful: $username');
    } on DioException catch (e) {
      final errorMsg = _extractServerError(e.response?.data);
      _logger.e('Registration failed: $errorMsg');
      throw Exception(errorMsg);
    } catch (e) {
      _logger.e('Registration error: $e');
      throw Exception('Registration failed. Please try again.');
    }
  }

  /// Login user and get JWT tokens
  Future<AuthResponse> login({
    required String username,
    required String password,
  }) async {
    try {
      final response = await _dio.post(
        '/api/auth/login/',
        data: {
          'username': username,
          'password': password,
        },
      );

      _accessToken = response.data['access'] as String;
      _refreshToken = response.data['refresh'] as String;
      final user = await getUserProfile();

      final authResponse = AuthResponse(
        accessToken: _accessToken!,
        refreshToken: _refreshToken!,
        user: user,
      );

      _logger.i('✓ Login successful: ${user.username}');
      return authResponse;
    } on DioException catch (e) {
      final errorMsg = _extractServerError(e.response?.data);
      _logger.e('Login failed: ${e.response?.statusCode} - $errorMsg');
      throw Exception(errorMsg);
    } catch (e) {
      _logger.e('Login error: $e');
      throw Exception('Login failed. Please try again.');
    }
  }

  /// Refresh JWT access token
  Future<String> refreshAccessToken() async {
    if (_refreshToken == null) {
      throw Exception('No refresh token available');
    }
    
    try {
      final response = await _dio.post(
        '/api/auth/refresh/',
        data: {'refresh': _refreshToken},
      );
      
      _accessToken = response.data['access'];
      _logger.i('✓ Token refreshed');
      return _accessToken!;
    } catch (e) {
      _logger.e('Token refresh failed: $e');
      rethrow;
    }
  }

  // ==================== USER PROFILE ====================

  /// Get current user profile
  Future<UserModel> getUserProfile() async {
    try {
      final response = await _dio.get('/api/me/');
      return UserModel.fromJson(response.data);
    } catch (e) {
      _logger.e('Failed to fetch profile: $e');
      rethrow;
    }
  }

  /// Update onboarding/preferences fields on the authenticated profile.
  Future<UserModel> updateUserPreferences({
    String? preferredLevel,
    List<String>? preferredTopics,
    bool? onboardingCompleted,
  }) async {
    try {
      final payload = <String, dynamic>{};
      if (preferredLevel != null) {
        payload['preferred_level'] = preferredLevel;
      }
      if (preferredTopics != null) {
        payload['preferred_topics'] = preferredTopics.join(',');
      }
      if (onboardingCompleted != null) {
        payload['onboarding_completed'] = onboardingCompleted;
      }

      final response = await _dio.patch('/api/me/', data: payload);
      return UserModel.fromJson(response.data);
    } catch (e) {
      _logger.e('Failed to update profile preferences: $e');
      rethrow;
    }
  }

  // ==================== CONTENT ====================

  /// Get full content catalogue (optionally filtered)
  Future<List<ContentModel>> getContentFeed({
    String? topic,
    String? difficulty,
    int? page,
    int? pageSize,
  }) async {
    try {
      final params = <String, dynamic>{};
      if (topic != null) params['topic'] = topic;
      if (difficulty != null) params['difficulty'] = difficulty;
      if (page != null) params['page'] = page;

      final response = await _dio.get(
        '/api/content/',
        queryParameters: params.isNotEmpty ? params : null,
      );

      final dynamic data = response.data;
      final List<dynamic> rawItems;
      if (data is List) {
        rawItems = data;
      } else if (data is Map<String, dynamic>) {
        final nested = data['results'];
        rawItems = nested is List ? nested : const [];
      } else {
        rawItems = const [];
      }

      final items = rawItems
          .whereType<Map>()
          .map((item) => ContentModel.fromJson(Map<String, dynamic>.from(item)))
          .toList();

      final limited = (pageSize != null && pageSize > 0 && items.length > pageSize)
          ? items.take(pageSize).toList()
          : items;

      _logger.i('✓ Fetched ${limited.length} content items');
      return limited;
    } catch (e) {
      _logger.e('Content feed fetch failed: $e');
      return [];
    }
  }

  Future<List<String>> getTopics({
    int limit = 30,
    String? exclude,
  }) async {
    try {
      final params = <String, dynamic>{'limit': limit};
      if (exclude != null && exclude.trim().isNotEmpty) {
        params['exclude'] = exclude.trim();
      }

      final response = await _dio.get(
        '/api/topics/',
        queryParameters: params,
      );

      final data = response.data;
      if (data is Map<String, dynamic>) {
        final topics = data['topics'];
        if (topics is List) {
          return topics.map((e) => e.toString()).toList();
        }
      }
      return [];
    } catch (e) {
      _logger.e('Topic fetch failed: $e');
      return [];
    }
  }

  /// Get personalized recommendations
  Future<List<RecommendationModel>> getRecommendations({
    int? contentId,
    List<int>? completedContentIds,
    String? preferredTopic,
    List<String>? preferredTopics,
    String? preferredDifficulty,
    int topN = 5,
    String? experimentGroup,
  }) async {
    try {
      final params = <String, dynamic>{'top_n': topN};
      if (contentId != null) params['content_id'] = contentId;
      if (completedContentIds != null && completedContentIds.isNotEmpty) {
        params['completed_content_ids'] = completedContentIds.join(',');
      }
      if (preferredTopic != null && preferredTopic.isNotEmpty) {
        params['preferred_topic'] = preferredTopic;
      }
      if (preferredTopics != null && preferredTopics.isNotEmpty) {
        params['preferred_topics'] = preferredTopics.join(',');
      }
      if (preferredDifficulty != null && preferredDifficulty.isNotEmpty) {
        params['preferred_difficulty'] = preferredDifficulty;
      }
      if (experimentGroup != null) params['experiment_group'] = experimentGroup;
      if (_recentContentIds.isNotEmpty) {
        params['recent_content_ids'] = _recentContentIds.join(',');
      }

      final response = await _dio.get(
        '/api/recommendations/',
        queryParameters: params,
      );

      final dynamic data = response.data;
      final List<dynamic> rawItems;
      if (data is List) {
        rawItems = data;
      } else if (data is Map<String, dynamic>) {
        final nested = data['recommendations'];
        rawItems = nested is List ? nested : const [];
      } else {
        rawItems = const [];
      }

        final items = rawItems
          .whereType<Map>()
          .toList()
          .asMap()
          .entries
          .map((entry) => RecommendationModel.fromJson(
                Map<String, dynamic>.from(entry.value),
                entry.key,
              ))
          .toList();

      _logger.i('✓ Fetched ${items.length} recommendations');
      return items;
    } catch (e) {
      _logger.e('Recommendations fetch failed: $e');
      return [];
    }
  }

  /// Get cold-start recommendations for new users
  Future<List<ContentModel>> getColdStartRecommendations({
    int topN = 5,
  }) async {
    try {
      final response = await _dio.get(
        '/api/recommendations/cold-start/',
        queryParameters: {'top_n': topN},
        options: Options(validateStatus: (status) => (status ?? 500) < 500),
      );

      if (response.statusCode! >= 400) {
        _logger.i('Cold-start not applicable (user has interactions)');
        return [];
      }

      final dynamic data = response.data;
      final List<dynamic> rawItems;
      if (data is List) {
        rawItems = data;
      } else if (data is Map<String, dynamic>) {
        final nested = data['recommendations'];
        rawItems = nested is List ? nested : const [];
      } else {
        rawItems = const [];
      }

      final items = rawItems
          .whereType<Map>()
          .map((item) => ContentModel.fromJson(Map<String, dynamic>.from(item)))
          .toList();
      _logger.i('✓ Fetched ${items.length} cold-start items');
      return items;
    } catch (e) {
      _logger.e('Cold-start fetch failed: $e');
      return [];
    }
  }

  /// Get specific content detail
  Future<ContentModel> getContentDetail(int contentId) async {
    try {
      final response = await _dio.get('/api/content/$contentId/');
      return ContentModel.fromJson(response.data);
    } catch (e) {
      _logger.e('Content detail fetch failed: $e');
      rethrow;
    }
  }

  /// Search YouTube videos through Django's SerpApi-backed endpoint.
  Future<List<Map<String, dynamic>>> searchYouTubeVideos({
    required String query,
    int limit = 5,
    bool includeDetails = false,
    bool embeddableOnly = false,
  }) async {
    try {
      final response = await _dio.get(
        '/api/youtube/search/',
        queryParameters: {
          'query': query,
          'limit': limit,
          'include_details': includeDetails,
          'embeddable_only': embeddableOnly,
        },
      );

      final dynamic data = response.data;
      final List<dynamic> rawItems;
      if (data is Map<String, dynamic>) {
        final nested = data['results'];
        rawItems = nested is List ? nested : const [];
      } else if (data is List) {
        rawItems = data;
      } else {
        rawItems = const [];
      }

      final results = rawItems
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .toList();

      _logger.i('✓ YouTube search returned ${results.length} items');
      return results;
    } catch (e) {
      _logger.e('YouTube search failed: $e');
      return [];
    }
  }

  /// Get detailed metadata for one YouTube video via Django backend.
  Future<Map<String, dynamic>> getYouTubeVideoDetail(String videoId) async {
    try {
      final response = await _dio.get(
        '/api/youtube/video/',
        queryParameters: {'video_id': videoId},
      );

      final data = response.data;
      if (data is Map) {
        return Map<String, dynamic>.from(data);
      }
      return {};
    } catch (e) {
      _logger.e('YouTube detail fetch failed: $e');
      return {};
    }
  }

  /// Get one best-fit YouTube video suggestion for a content item.
  Future<Map<String, dynamic>> getYouTubeSuggestionForContent(
    int contentId, {
    String? query,
    bool includeDetails = false,
  }) async {
    try {
      final response = await _dio.get(
        '/api/content/$contentId/youtube-suggestion/',
        queryParameters: {
          if (query != null && query.trim().isNotEmpty) 'query': query.trim(),
          'include_details': includeDetails,
        },
      );

      final data = response.data;
      if (data is Map) {
        return Map<String, dynamic>.from(data);
      }
      return {};
    } catch (e) {
      _logger.e('YouTube suggestion fetch failed: $e');
      return {};
    }
  }

  /// Track that user viewed content (updates session history)
  Future<void> trackContentView(int contentId) async {
    _recentContentIds.remove(contentId);
    _recentContentIds.insert(0, contentId);
    if (_recentContentIds.length > _maxRecentHistory) {
      _recentContentIds.removeLast();
    }
  }

  /// Clear in-memory session recommendation history.
  void clearSessionHistory() {
    _recentContentIds.clear();
  }

  // ==================== QUIZZES ====================

  /// Get quiz questions for content
  Future<List<QuestionModel>> getContentQuizzes(int contentId) async {
    try {
      final response = await _dio.get('/api/content/$contentId/quizzes/');
      final dynamic data = response.data;
      final List<dynamic> rawItems;
      if (data is List) {
        rawItems = data;
      } else if (data is Map<String, dynamic>) {
        final nested = data['results'];
        rawItems = nested is List ? nested : const [];
      } else {
        rawItems = const [];
      }

      final items = rawItems
          .whereType<Map>()
          .map((item) => QuestionModel.fromJson(Map<String, dynamic>.from(item)))
          .toList();
      _logger.i('✓ Fetched ${items.length} questions');
      return items;
    } catch (e) {
      _logger.e('Quiz fetch failed: $e');
      return [];
    }
  }

  /// Get child lessons for a course-style content item.
  Future<List<ContentModel>> getContentLessons(int contentId) async {
    try {
      final response = await _dio.get('/api/content/$contentId/lessons/');
      final dynamic data = response.data;
      final List<dynamic> rawItems;
      if (data is List) {
        rawItems = data;
      } else if (data is Map<String, dynamic>) {
        final nested = data['results'];
        rawItems = nested is List ? nested : const [];
      } else {
        rawItems = const [];
      }

      final items = rawItems
          .whereType<Map>()
          .map((item) => ContentModel.fromJson(Map<String, dynamic>.from(item)))
          .toList();
      _logger.i('✓ Fetched ${items.length} lessons for content $contentId');
      return items;
    } catch (e) {
      _logger.e('Lesson fetch failed: $e');
      return [];
    }
  }

  /// Submit quiz answer
  Future<QuizAttemptModel> submitQuizAnswer({
    required int contentId,
    required int questionId,
    required String userAnswer,
    required int timeSpentSeconds,
  }) async {
    try {
      final response = await _dio.post(
        '/api/quiz-attempts/',
        data: {
          'content': contentId,
          'question': questionId,
          'user_answer': userAnswer,
          'time_spent_seconds': timeSpentSeconds,
        },
      );
      _logger.i('✓ Quiz answer submitted');
      return QuizAttemptModel.fromJson(response.data);
    } catch (e) {
      _logger.e('Quiz submit failed: $e');
      rethrow;
    }
  }

  // ==================== INTERACTIONS ====================

  /// Track user interaction (view, like, complete, etc.)
  Future<void> trackInteraction({
    required int contentId,
    required String interactionType,
    int? points,
    bool? liked,
    bool? completed,
    bool? videoWatched,
    bool? notesTaken,
  }) async {
    try {
      await _dio.post(
        '/api/interactions/',
        data: {
          'content_id': contentId,
          'content': contentId,
          'interaction_type': interactionType,
          if (points != null) 'quiz_score': points,
          if (liked != null) 'liked': liked,
          if (completed != null) 'completed': completed,
          if (videoWatched != null) 'video_watched': videoWatched,
          if (notesTaken != null) 'notes_taken': notesTaken,
        },
      );
      _logger.i('✓ Interaction tracked: $interactionType');
    } catch (e) {
      _logger.e('Interaction tracking failed: $e');
      rethrow;
    }
  }

  Future<UserInteractionModel?> getInteractionForContent(int contentId) async {
    try {
      final response = await _dio.get(
        '/api/interactions/',
        queryParameters: {'content_id': contentId},
      );

      final data = response.data;
      if (data is List && data.isNotEmpty) {
        final raw = data.first;
        if (raw is Map<String, dynamic>) {
          return UserInteractionModel.fromJson(raw);
        }
        if (raw is Map) {
          return UserInteractionModel.fromJson(
            Map<String, dynamic>.from(raw),
          );
        }
      }
      return null;
    } catch (e) {
      _logger.e('Interaction fetch failed: $e');
      return null;
    }
  }

  Future<void> likeContent(int contentId) {
    return trackInteraction(
      contentId: contentId,
      interactionType: 'like',
      liked: true,
    );
  }

  Future<void> completeContent(int contentId) {
    return trackInteraction(
      contentId: contentId,
      interactionType: 'complete',
      completed: true,
    );
  }

  Future<void> recordQuizScore(int contentId) {
    return trackInteraction(
      contentId: contentId,
      interactionType: 'quiz',
    );
  }

  Future<void> recordVideoWatched(int contentId) {
    return trackInteraction(
      contentId: contentId,
      interactionType: 'video',
      videoWatched: true,
    );
  }

  Future<void> recordNotesTaken(int contentId) {
    return trackInteraction(
      contentId: contentId,
      interactionType: 'notes',
      notesTaken: true,
    );
  }

  Future<ContentProgressModel?> getContentProgressForContent(int contentId) async {
    try {
      final response = await _dio.get(
        '/api/progress/',
        queryParameters: {'content_id': contentId},
      );

      final data = response.data;
      if (data == null) return null;
      if (data is Map<String, dynamic>) {
        return ContentProgressModel.fromJson(data);
      }
      if (data is Map) {
        return ContentProgressModel.fromJson(Map<String, dynamic>.from(data));
      }
      return null;
    } catch (e) {
      _logger.e('Progress fetch failed: $e');
      return null;
    }
  }

  Future<Map<int, ContentProgressModel>> getContentProgressForContents(
    List<int> contentIds,
  ) async {
    if (contentIds.isEmpty) return {};

    try {
      final response = await _dio.get(
        '/api/progress/',
        queryParameters: {'content_ids': contentIds.join(',')},
      );

      final data = response.data;
      if (data is! List) return {};

      final Map<int, ContentProgressModel> result = {};
      for (final item in data) {
        if (item is Map<String, dynamic>) {
          final model = ContentProgressModel.fromJson(item);
          result[model.contentId] = model;
        } else if (item is Map) {
          final model = ContentProgressModel.fromJson(Map<String, dynamic>.from(item));
          result[model.contentId] = model;
        }
      }
      return result;
    } catch (e) {
      _logger.e('Progress bulk fetch failed: $e');
      return {};
    }
  }

  Future<ContentProgressModel?> updateContentProgress({
    required int contentId,
    String? status,
    int? progressPercent,
    int? sectionIndex,
    String? notesText,
  }) async {
    try {
      final payload = <String, dynamic>{'content_id': contentId};
      if (status != null) payload['status'] = status;
      if (progressPercent != null) payload['progress_percent'] = progressPercent;
      if (sectionIndex != null) payload['section_index'] = sectionIndex;
      if (notesText != null) payload['notes_text'] = notesText;

      final response = await _dio.post('/api/progress/', data: payload);
      final data = response.data;
      if (data is Map<String, dynamic>) {
        return ContentProgressModel.fromJson(data);
      }
      if (data is Map) {
        return ContentProgressModel.fromJson(Map<String, dynamic>.from(data));
      }
      return null;
    } catch (e) {
      _logger.e('Progress update failed: $e');
      return null;
    }
  }

  Future<List<QuizAttemptModel>> getQuizAttemptsForContent(int contentId) async {
    try {
      final response = await _dio.get(
        '/api/quiz-attempts/',
        queryParameters: {'content_id': contentId},
      );

      final data = response.data;
      if (data is! List) return [];
      return data
          .whereType<Map>()
          .map((item) => QuizAttemptModel.fromJson(Map<String, dynamic>.from(item)))
          .toList();
    } catch (e) {
      _logger.e('Quiz attempts fetch failed: $e');
      return [];
    }
  }

  Map<String, dynamic> _asStringDynamicMap(dynamic value) {
    if (value is Map<String, dynamic>) {
      return value;
    }
    if (value is Map) {
      return Map<String, dynamic>.from(value);
    }
    return <String, dynamic>{};
  }

  /// Raw XP action logging endpoint response.
  Future<Map<String, dynamic>> postXpLogAction({
    required String actionName,
    Map<String, dynamic>? metadata,
  }) async {
    final response = await _dio.post(
      '/api/xp/log-action/',
      data: {
        'action_name': actionName,
        if (metadata != null) 'metadata': metadata,
      },
    );
    return _asStringDynamicMap(response.data);
  }

  /// Raw XP profile status endpoint response.
  Future<Map<String, dynamic>> getXpStatus() async {
    final response = await _dio.get('/api/xp/status/');
    return _asStringDynamicMap(response.data);
  }

  /// Raw set-theme endpoint response.
  Future<Map<String, dynamic>> postXpTheme(String themeKey) async {
    final response = await _dio.post(
      '/api/xp/theme/',
      data: {'theme_key': themeKey},
    );
    return _asStringDynamicMap(response.data);
  }

  /// Raw set-avatar endpoint response.
  Future<Map<String, dynamic>> postXpAvatar(String avatarKey) async {
    final response = await _dio.post(
      '/api/xp/avatar/',
      data: {'avatar_key': avatarKey},
    );
    return _asStringDynamicMap(response.data);
  }

  // Cleanup
  void dispose() {
    _dio.close();
  }
}

/// Authentication response model
class AuthResponse {
  final String accessToken;
  final String refreshToken;
  final UserModel user;

  AuthResponse({
    required this.accessToken,
    required this.refreshToken,
    required this.user,
  });
}
