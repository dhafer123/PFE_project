// Data models for API communication

class UserModel {
  final int id;
  final String username;
  final String email;
  final String? firstName;
  final String? lastName;
  final int skillLevel; // 0=beginner, 1=intermediate, 2=advanced
  final String? preferredLevel;
  final List<String> preferredTopics;
  final bool onboardingCompleted;
  final int totalInteractions;
  final double avgQuizScore;
  final List<int> completedContentIds;

  UserModel({
    required this.id,
    required this.username,
    required this.email,
    this.firstName,
    this.lastName,
    required this.skillLevel,
    this.preferredLevel,
    required this.preferredTopics,
    required this.onboardingCompleted,
    required this.totalInteractions,
    required this.avgQuizScore,
    required this.completedContentIds,
  });

  factory UserModel.fromJson(Map<String, dynamic> json) {
    final levelRaw = (json['level'] ?? json['user_level'] ?? '').toString().toLowerCase();
    final mappedSkillLevel = levelRaw == 'advanced'
        ? 2
        : levelRaw == 'intermediate'
            ? 1
            : 0;

    final rawId = json['id'];
    final parsedId = rawId is int
      ? rawId
      : rawId is num
        ? rawId.toInt()
        : 0;

    final rawTotalInteractions = json['total_interactions'];
    final parsedTotalInteractions = rawTotalInteractions is int
      ? rawTotalInteractions
      : rawTotalInteractions is num
        ? rawTotalInteractions.toInt()
        : 0;

    return UserModel(
      id: parsedId,
      username: (json['username'] ?? '').toString(),
      email: (json['email'] ?? '').toString(),
      firstName: json['first_name'] as String?,
      lastName: json['last_name'] as String?,
      skillLevel: json['skill_level'] as int? ?? mappedSkillLevel,
      preferredLevel: (json['preferred_level'] ?? '').toString().trim().isEmpty
          ? null
          : (json['preferred_level'] ?? '').toString(),
      preferredTopics: _parsePreferredTopics(json),
      onboardingCompleted: json['onboarding_completed'] as bool? ?? false,
      totalInteractions: parsedTotalInteractions,
      avgQuizScore: (json['avg_quiz_score'] as num?)?.toDouble() ??
          (json['skill_score'] as num?)?.toDouble() ??
          0.0,
      completedContentIds: List<int>.from(
        (json['completed_content_ids'] as List?)?.map((e) => e as int) ?? [],
      ),
    );
  }

  static List<String> _parsePreferredTopics(Map<String, dynamic> json) {
    final dynamic listValue = json['preferred_topics_list'];
    if (listValue is List) {
      return listValue
          .map((e) => e.toString())
          .where((e) => e.trim().isNotEmpty)
          .toList();
    }

    final dynamic rawValue = json['preferred_topics'];
    if (rawValue is List) {
      return rawValue
          .map((e) => e.toString())
          .where((e) => e.trim().isNotEmpty)
          .toList();
    }

    if (rawValue is String && rawValue.trim().isNotEmpty) {
      return rawValue
          .split(',')
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
    }

    return const [];
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'username': username,
    'email': email,
    'first_name': firstName,
    'last_name': lastName,
    'skill_level': skillLevel,
    'preferred_level': preferredLevel,
    'preferred_topics': preferredTopics,
    'onboarding_completed': onboardingCompleted,
    'total_interactions': totalInteractions,
    'avg_quiz_score': avgQuizScore,
    'completed_content_ids': completedContentIds,
  };
}

class ContentModel {
  final int id;
  final String title;
  final String description;
  final String topic;
  final String difficulty; // 'beginner', 'intermediate', 'advanced'
  final int durationMins;
  final List<String> tags;
  final List<int>? prerequisites;
  final String? thumbnailUrl;
  final dynamic courseBody; // Structured JSON course content from backend

  ContentModel({
    required this.id,
    required this.title,
    required this.description,
    required this.topic,
    required this.difficulty,
    required this.durationMins,
    required this.tags,
    this.prerequisites,
    this.thumbnailUrl,
    this.courseBody,
  });

  factory ContentModel.fromJson(Map<String, dynamic> json) {
    final dynamic tagsRaw = json['tags_list'] ?? json['tags'];
    final List<String> parsedTags;
    if (tagsRaw is List) {
      parsedTags = tagsRaw.map((e) => e.toString()).toList();
    } else if (tagsRaw is String) {
      parsedTags = tagsRaw
          .split(',')
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
    } else {
      parsedTags = const [];
    }

    final dynamic prereqRaw = json['prerequisites_ids'] ?? json['prerequisites'];
    final List<int> parsedPrerequisites = prereqRaw is List
        ? prereqRaw
            .map((e) => e is int ? e : int.tryParse(e.toString()) ?? 0)
            .where((e) => e > 0)
            .toList()
        : const [];

    final rawId = json['content_id'] ?? json['id'];
    final parsedId = rawId is int
        ? rawId
        : rawId is num
            ? rawId.toInt()
            : int.tryParse(rawId?.toString() ?? '') ?? 0;

    return ContentModel(
      id: parsedId,
      title: (json['title'] ?? 'Untitled content').toString(),
      description: (json['description'] ?? '').toString(),
      topic: (json['topic'] ?? 'general').toString(),
      difficulty: (json['difficulty'] ?? 'beginner').toString(),
      durationMins: (json['duration_mins'] as num?)?.toInt() ?? 0,
      tags: parsedTags,
      prerequisites: parsedPrerequisites,
      thumbnailUrl: json['thumbnail_url'] as String?,
      courseBody: json['course_body'],
    );
  }

  Map<String, dynamic> toJson() => {
    'content_id': id,
    'title': title,
    'description': description,
    'topic': topic,
    'difficulty': difficulty,
    'duration_mins': durationMins,
    'tags': tags,
    'prerequisites': prerequisites,
    'thumbnail_url': thumbnailUrl,
    'course_body': courseBody,
  };
}

class RecommendationModel {
  final ContentModel content;
  final double score;
  final double similarityScore;
  final double engagementProbability;
  final double difficultyMatch;
  final int rank;

  RecommendationModel({
    required this.content,
    required this.score,
    required this.similarityScore,
    required this.engagementProbability,
    required this.difficultyMatch,
    required this.rank,
  });

  factory RecommendationModel.fromJson(
    Map<String, dynamic> json,
    int index,
  ) {
    final contentPayload = json['content'] is Map<String, dynamic>
        ? Map<String, dynamic>.from(json['content'] as Map<String, dynamic>)
        : json;

    return RecommendationModel(
      content: ContentModel.fromJson(contentPayload),
      score: (json['recommendation_score'] as num?)?.toDouble() ??
          (json['score'] as num?)?.toDouble() ??
          0.0,
      similarityScore: (json['similarity_score'] as num?)?.toDouble() ?? 0.0,
      engagementProbability: (json['engagement_probability'] as num?)?.toDouble() ?? 0.0,
      difficultyMatch: (json['difficulty_match'] as num?)?.toDouble() ?? 0.0,
      rank: (json['rank'] as int?) ?? (index + 1),
    );
  }
}

class UserInteractionRequest {
  final int contentId;
  final bool? liked;
  final bool? completed;
  final double? quizScore;
  final bool? videoWatched;
  final bool? notesTaken;
  final int? timeSpentSeconds;

  UserInteractionRequest({
    required this.contentId,
    this.liked,
    this.completed,
    this.quizScore,
    this.videoWatched,
    this.notesTaken,
    this.timeSpentSeconds,
  });

  Map<String, dynamic> toJson() => {
    'content_id': contentId,
    'content': contentId,
    'liked': liked,
    'completed': completed,
    'quiz_score': quizScore,
    'video_watched': videoWatched,
    'notes_taken': notesTaken,
    'time_spent_seconds': timeSpentSeconds,
  };
}

class UserInteractionModel {
  final int id;
  final int contentId;
  final bool liked;
  final bool videoWatched;
  final bool notesTaken;
  final bool completed;
  final double? quizScore;
  final int interactionsCount;

  UserInteractionModel({
    required this.id,
    required this.contentId,
    required this.liked,
    required this.videoWatched,
    required this.notesTaken,
    required this.completed,
    required this.quizScore,
    required this.interactionsCount,
  });

  factory UserInteractionModel.fromJson(Map<String, dynamic> json) {
    final rawId = json['id'];
    final parsedId = rawId is int
        ? rawId
        : rawId is num
            ? rawId.toInt()
            : 0;

    final rawContentId = json['content'];
    final parsedContentId = rawContentId is int
        ? rawContentId
        : rawContentId is num
            ? rawContentId.toInt()
            : 0;

    final rawInteractions = json['interactions_count'];
    final parsedInteractions = rawInteractions is int
        ? rawInteractions
        : rawInteractions is num
            ? rawInteractions.toInt()
            : 0;

    return UserInteractionModel(
      id: parsedId,
      contentId: parsedContentId,
      liked: json['liked'] as bool? ?? false,
      videoWatched: json['video_watched'] as bool? ?? false,
      notesTaken: json['notes_taken'] as bool? ?? false,
      completed: json['completed'] as bool? ?? false,
      quizScore: (json['quiz_score'] as num?)?.toDouble(),
      interactionsCount: parsedInteractions,
    );
  }
}

class ContentProgressModel {
  final int id;
  final int contentId;
  final String status;
  final int progressPercent;
  final int sectionIndex;
  final String notesText;

  ContentProgressModel({
    required this.id,
    required this.contentId,
    required this.status,
    required this.progressPercent,
    required this.sectionIndex,
    required this.notesText,
  });

  factory ContentProgressModel.fromJson(Map<String, dynamic> json) {
    final rawId = json['id'];
    final parsedId = rawId is int
        ? rawId
        : rawId is num
            ? rawId.toInt()
            : 0;

    final rawContentId = json['content'];
    final parsedContentId = rawContentId is int
        ? rawContentId
        : rawContentId is num
            ? rawContentId.toInt()
            : 0;

    final rawPercent = json['progress_percent'];
    final parsedPercent = rawPercent is int
        ? rawPercent
        : rawPercent is num
            ? rawPercent.toInt()
            : 0;

    final rawIndex = json['section_index'];
    final parsedIndex = rawIndex is int
        ? rawIndex
        : rawIndex is num
            ? rawIndex.toInt()
            : 0;

    return ContentProgressModel(
      id: parsedId,
      contentId: parsedContentId,
      status: (json['status'] ?? 'not_started').toString(),
      progressPercent: parsedPercent,
      sectionIndex: parsedIndex,
      notesText: (json['notes_text'] ?? '').toString(),
    );
  }
}

class AuthResponse {
  final String accessToken;
  final String refreshToken;
  final UserModel? user;

  AuthResponse({
    required this.accessToken,
    required this.refreshToken,
    this.user,
  });

  factory AuthResponse.fromJson(Map<String, dynamic> json) {
    return AuthResponse(
      accessToken: json['access'] as String,
      refreshToken: json['refresh'] as String,
      user: json['user'] is Map<String, dynamic>
          ? UserModel.fromJson(json['user'] as Map<String, dynamic>)
          : null,
    );
  }
}

// ---------------------------------------------------------------------------
// Quiz-related models
// ---------------------------------------------------------------------------

class QuestionModel {
  final int id;
  final int contentId;
  final String questionText;
  final String questionType; // multiple_choice, true_false, short_answer
  final String? optionA;
  final String? optionB;
  final String? optionC;
  final String? optionD;
  final String correctAnswer;
  final String? explanation;
  final String difficulty;
  final int order;
  final bool isRequired;
  final int points;

  QuestionModel({
    required this.id,
    required this.contentId,
    required this.questionText,
    required this.questionType,
    this.optionA,
    this.optionB,
    this.optionC,
    this.optionD,
    required this.correctAnswer,
    this.explanation,
    required this.difficulty,
    required this.order,
    required this.isRequired,
    required this.points,
  });

  factory QuestionModel.fromJson(Map<String, dynamic> json) {
    return QuestionModel(
      id: (json['id'] as int?) ?? 0,
      contentId: (json['content'] as int?) ?? 0,
      questionText: (json['question_text'] as String?) ?? '',
      questionType: (json['question_type'] as String?) ?? 'multiple_choice',
      optionA: json['option_a'],
      optionB: json['option_b'],
      optionC: json['option_c'],
      optionD: json['option_d'],
      correctAnswer: (json['correct_answer'] as String?) ?? '',
      explanation: json['explanation'],
      difficulty: (json['difficulty'] as String?) ?? 'beginner',
      order: (json['order'] as int?) ?? 0,
      isRequired: (json['is_required'] as bool?) ?? true,
      points: (json['points'] as int?) ?? 1,
    );
  }

  // Get options as a map
  Map<String, String> getOptions() {
    return {
      if (optionA != null) 'A': optionA!,
      if (optionB != null) 'B': optionB!,
      if (optionC != null) 'C': optionC!,
      if (optionD != null) 'D': optionD!,
    };
  }
}

class QuizAttemptModel {
  final int id;
  final int contentId;
  final int questionId;
  final String userAnswer;
  final bool isCorrect;
  final int pointsEarned;
  final int attemptNumber;
  final int timeSpentSeconds;
  final String? explanation;

  QuizAttemptModel({
    required this.id,
    required this.contentId,
    required this.questionId,
    required this.userAnswer,
    required this.isCorrect,
    required this.pointsEarned,
    required this.attemptNumber,
    required this.timeSpentSeconds,
    this.explanation,
  });

  factory QuizAttemptModel.fromJson(Map<String, dynamic> json) {
    return QuizAttemptModel(
      id: (json['id'] as int?) ?? 0,
      contentId: (json['content'] as int?) ?? 0,
      questionId: (json['question'] as int?) ?? 0,
      userAnswer: (json['user_answer'] as String?) ?? '',
      isCorrect: (json['is_correct'] as bool?) ?? false,
      pointsEarned: (json['points_earned'] as int?) ?? 0,
      attemptNumber: (json['attempt_number'] as int?) ?? 1,
      timeSpentSeconds: (json['time_spent_seconds'] as int?) ?? 0,
      explanation: json['explanation'],
    );
  }
}
