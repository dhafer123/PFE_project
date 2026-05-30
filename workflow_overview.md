# Project workflow overview (for class diagram)

This is a high-level overview of what the app does overall, followed by the core classes you can use in a general class diagram. The class list covers all major features implemented in the codebase.

## 1) High-level workflow (no deep details)

1. Launch app -> authentication gate (login or register).
2. After login, load user profile and check onboarding status.
3. If new user: pick level and topics; save preferences.
4. Show home feed with recommendations and fallback content.
5. User consumes content, gives feedback, and may take quizzes.
6. Engagement updates XP, achievements, and UI customization options.
7. User can review profile/customize theme/avatar and log out.

## 2) Core features your class diagram should cover

- Authentication + user profile state
- Onboarding preferences (level, topics)
- Content catalog + prerequisites
- Recommendations + feedback loop
- Engagement tracking + progress tracking
- Quizzes and scoring
- XP, achievements, and theme/avatar customization
- YouTube suggestion integration for content

## 3) Core domain classes (Django models) with attributes + methods

The attributes below list the key fields used in the app. Methods include explicit methods or important computed properties in the model.

### User

Attributes (key):
- Inherits AbstractUser (username, email, password, etc.)
- preferred_level
- preferred_topics
- onboarding_completed

Methods:
- get_skill_score()
- get_level()
- get_completed_content_ids()
- get_preferred_topics_list()

Relationships:
- 1..1 UserProfile
- 1..* XPEvent
- 1..* UserAchievement
- 1..* UserInteraction
- 1..* ContentProgress
- 1..* RecommendationFeedback
- 1..* QuizAttempt

### UserProfile

Attributes:
- user
- total_xp
- current_level
- active_theme
- active_avatar
- active_achievement_accent_color

Methods:
- __str__()

### XPEvent

Attributes:
- user
- action_name
- xp_amount
- metadata
- created_at

Methods:
- __str__()

### UserAchievement

Attributes:
- user
- achievement_key
- earned_at

Methods:
- __str__()

### Content

Attributes:
- title
- description
- topic
- difficulty
- tags
- course_body
- duration_mins
- prerequisites (self-referential many-to-many)
- is_active
- created_at
- updated_at

Methods:
- get_tags_list()
- __str__()

### UserInteraction

Attributes:
- user
- content
- time_spent_seconds
- quiz_score
- liked
- video_watched
- notes_taken
- interactions_count
- completed
- completed_at
- first_accessed_at
- last_accessed_at

Methods:
- save()
- days_since_last (property)
- __str__()

### ContentProgress

Attributes:
- user
- content
- status
- progress_percent
- section_index
- notes_text
- started_at
- completed_at
- last_updated

Methods:
- save()
- __str__()

### RecommendationFeedback

Attributes:
- user
- content
- request_id
- rank_position
- event_type
- dwell_seconds
- source
- metadata
- created_at

Methods:
- __str__()

### Question

Attributes:
- content
- question_text
- question_type
- option_a
- option_b
- option_c
- option_d
- correct_answer
- explanation
- difficulty
- order
- is_required
- points
- created_at
- updated_at

Methods:
- get_correct_answers()
- check_answer()
- __str__()

### QuizAttempt

Attributes:
- user
- content
- question
- user_answer
- is_correct
- points_earned
- attempt_number
- time_spent_seconds
- attempted_at

Methods:
- __str__()

## 4) Core client/service classes (Flutter) with attributes + methods

These classes represent the client-side functionality that maps to the backend features.

### ApiClient

Attributes (key):
- baseUrl
- _dio
- _accessToken
- _refreshToken
- _recentContentIds

Methods (grouped by feature):
- Auth: register(), login(), refreshAccessToken(), getUserProfile(), updateUserPreferences()
- Content: getContentFeed(), getContentDetail(), getContentLessons(), getContentQuizzes()
- Recommendations: getRecommendations(), getColdStartRecommendations()
- YouTube: searchYouTubeVideos(), getYouTubeVideoDetail(), getYouTubeSuggestionForContent()
- Interactions: trackContentView(), trackInteraction(), getInteractionForContent()
- Quick actions: likeContent(), completeContent(), recordQuizScore(), recordVideoWatched(), recordNotesTaken()
- Progress: getContentProgressForContent(), getContentProgressForContents(), updateContentProgress()
- Quizzes: submitQuizAnswer(), getQuizAttemptsForContent()
- XP: postXpLogAction(), getXpStatus(), postXpTheme(), postXpAvatar()
- Session: getTopics(), clearSessionHistory(), dispose()

### AuthProvider

Attributes (key):
- _apiClient
- _themeController
- _isAuthenticated
- _username
- _currentUser
- _lastError

Methods:
- login()
- register()
- updateCurrentUser()
- logout()
- clearError()
- isAuthenticated (getter)
- username (getter)
- currentUser (getter)
- needsOnboarding (getter)
- lastError (getter)

### EventTracker

Attributes (key):
- apiClient
- _eventQueue
- _batchTimer
- _isProcessing
- batchSize
- batchInterval

Methods:
- trackLike()
- trackCompletion()
- trackQuizSubmission()
- trackVideoWatched()
- trackNotesTaken()
- flush()
- getEventStats()
- dispose()

### XpService

Attributes:
- (stateless static service)

Methods:
- logAction()
- fetchProfile()
- setTheme()
- setAvatar()
