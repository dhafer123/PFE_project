import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:youtube_player_flutter/youtube_player_flutter.dart';
import '../models/API_models.dart';
import '../models/xp_models.dart';
import '../services/api_client.dart';
import '../services/event_tracker.dart';
import '../services/xp_service.dart';
import '../theme/app_theme.dart';
import '../widgets/app_style.dart';
import '../widgets/achievement_badge_dialog.dart';
import '../widgets/level_up_dialog.dart';

class ContentDetailScreen extends StatefulWidget {
  final int contentId;

  const ContentDetailScreen({
    Key? key,
    required this.contentId,
  }) : super(key: key);

  @override
  State<ContentDetailScreen> createState() => _ContentDetailScreenState();
}

class _ContentDetailScreenState extends State<ContentDetailScreen> {
  ApiClient? _apiClient;
  ContentModel? _content;
  List<QuestionModel> _questions = [];
  List<ContentModel> _lessons = [];

  int _currentProgress = 0;
  bool _videoWatched = false;
  bool _notesTaken = false;
  String _notesText = '';
  bool _isLiked = false;
  bool _isCompleted = false;
  bool _isLoadingSuggestedVideo = false;
  bool _isLoading = true;
  bool _isSubmittingAnswer = false;
  String? _errorMessage;
  String? _videoLookupError;
  Map<String, dynamic>? _suggestedVideo;
  List<Map<String, dynamic>> _videoCandidates = [];
  final Set<String> _failedVideoIds = {};
  bool _isResolvingVideoError = false;
  YoutubePlayerController? _youtubeController;
  String? _embeddedVideoId;
  Timer? _progressSaveTimer;

  int _currentQuestionIndex = 0;
  String? _selectedAnswer;
  QuizAttemptModel? _lastAttempt;
  DateTime? _questionStartedAt;
  int _quizAnswersSubmitted = 0;
  int _quizCorrectAnswers = 0;
  bool _quizCompleted = false;

  // Parsed course body sections — populated from content.courseBody JSON
  Map<String, dynamic>? _courseBody;
  int _activeSectionIndex = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _initialize();
    });
  }

  @override
  void dispose() {
    _progressSaveTimer?.cancel();
    if (_apiClient != null) {
      _persistProgressWithClient(_apiClient!);
    }
    _youtubeController?.removeListener(_onYoutubeControllerChanged);
    _youtubeController?.dispose();
    super.dispose();
  }

  Future<void> _initialize() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final apiClient = context.read<ApiClient>();
      _apiClient = apiClient;

      apiClient.trackContentView(widget.contentId);
      try {
        await apiClient.trackInteraction(
          contentId: widget.contentId,
          interactionType: 'view',
        );
      } catch (_) {}

      final content = await apiClient.getContentDetail(widget.contentId);
      final lessons = await apiClient.getContentLessons(widget.contentId);
      final questions = await apiClient.getContentQuizzes(widget.contentId);
      final progress = await apiClient.getContentProgressForContent(widget.contentId);
      final attempts = await apiClient.getQuizAttemptsForContent(widget.contentId);
      final interaction = await apiClient.getInteractionForContent(widget.contentId);

      // Parse courseBody — it may arrive as a JSON string or already as a Map.
      // Falls back to null gracefully so the page never breaks.
      Map<String, dynamic>? parsedBody;
      final rawBody = content.courseBody;
      if (rawBody != null) {
        if (rawBody is Map<String, dynamic>) {
          parsedBody = rawBody;
        } else if (rawBody is String && rawBody.trim().isNotEmpty) {
          try {
            parsedBody = json.decode(rawBody) as Map<String, dynamic>?;
          } catch (_) {}
        }
      }

      if (!mounted) return;

      final hasQuizAttempts = attempts.isNotEmpty;
      final isQuizComplete = hasQuizAttempts && attempts.length >= questions.length;
      final lastAttempt = hasQuizAttempts ? attempts.first : null;

      setState(() {
        _content = content;
        _lessons = lessons;
        _questions = questions;
        _courseBody = parsedBody;
        _activeSectionIndex = progress?.sectionIndex ?? 0;
        _questionStartedAt = DateTime.now();
        _quizAnswersSubmitted = 0;
        _quizCorrectAnswers = 0;
        _quizCompleted = isQuizComplete;
        _lastAttempt = lastAttempt;
        _videoWatched = interaction?.videoWatched ?? false;
        _notesTaken = interaction?.notesTaken ?? false;
        _notesText = progress?.notesText ?? '';
        _isLiked = interaction?.liked ?? false;
        _isCompleted = interaction?.completed ?? false;
        _currentProgress = progress?.progressPercent ?? _currentProgress;
      });
      _updateAutoProgress();
      _loadSuggestedVideoForTopic(content);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = 'Failed to load content details: $e';
      });
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  // ─── Event handlers (unchanged) ────────────────────────────────────────────

  Future<void> _handleLike() async {
    try {
      final eventTracker = context.read<EventTracker>();
      await eventTracker.trackLike(widget.contentId);
      await eventTracker.flush();
      setState(() => _isLiked = true);
      _updateAutoProgress();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Added to favorites!')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: $e')));
    }
  }

  Future<void> _handleWatchVideo() async {
    try {
      final eventTracker = context.read<EventTracker>();
      await eventTracker.trackVideoWatched(widget.contentId);
      await eventTracker.flush();
      await _logXpActionSafely(
        'video_watched',
        metadata: {'content_id': widget.contentId},
      );
      setState(() => _videoWatched = true);
      _updateAutoProgress();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Video marked as watched!')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: $e')));
    }
  }

  Future<void> _handleTakeNotes() async {
    final controller = TextEditingController(text: _notesText);
    final saved = await showDialog<String>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Your Notes'),
          content: TextField(
            controller: controller,
            maxLines: 6,
            decoration: const InputDecoration(
              hintText: 'Write your notes here...'
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(null),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.of(context).pop(controller.text),
              child: const Text('Save'),
            ),
          ],
        );
      },
    );

    final trimmed = (saved ?? '').trim();
    if (!mounted || trimmed.isEmpty) {
      return;
    }

    try {
      final apiClient = context.read<ApiClient>();
      final eventTracker = context.read<EventTracker>();
      await eventTracker.trackNotesTaken(widget.contentId);
      await eventTracker.flush();
      await _logXpActionSafely(
        'notes_saved',
        metadata: {'content_id': widget.contentId},
      );
      await apiClient.updateContentProgress(
        contentId: widget.contentId,
        status: _isCompleted ? 'completed' : 'in_progress',
        progressPercent: _currentProgress,
        sectionIndex: _activeSectionIndex,
        notesText: trimmed,
      );
      setState(() {
        _notesTaken = true;
        _notesText = trimmed;
      });
      _updateAutoProgress();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Notes saved!')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: $e')));
    }
  }

  Future<void> _handleComplete() async {
    try {
      final eventTracker = context.read<EventTracker>();
      await eventTracker.trackCompletion(widget.contentId);
      await eventTracker.flush();
      await _logXpActionSafely(
        'course_read',
        metadata: {'content_id': widget.contentId},
      );
      setState(() => _isCompleted = true);
      _handleProgressUpdate(100);
      _scheduleProgressSave();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Content marked as completed!')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error: $e')));
    }
  }

  void _handleProgressUpdate(int percent) {
    setState(() => _currentProgress = percent);
    _scheduleProgressSave();
  }

  void _updateAutoProgress() {
    final nextPercent = _calculateAutoProgress();
    if (!mounted || nextPercent == _currentProgress) return;

    setState(() => _currentProgress = nextPercent);
    _scheduleProgressSave();
  }

  void _scheduleProgressSave() {
    _progressSaveTimer?.cancel();
    _progressSaveTimer = Timer(const Duration(milliseconds: 450), _persistProgress);
  }

  Future<void> _persistProgress() async {
    final apiClient = _apiClient ?? context.read<ApiClient>();
    return _persistProgressWithClient(apiClient);
  }

  Future<void> _persistProgressWithClient(ApiClient apiClient) async {
    final content = _content;
    if (content == null) return;
    final sections = _courseBody == null ? <_CourseSectionItem>[] : _buildCourseSections(_courseBody!);
    final sectionCount = sections.length;

    int percent = _currentProgress;
    if (sectionCount > 0) {
      final computed = (((_activeSectionIndex + 1) / sectionCount) * 100).round();
      percent = computed > percent ? computed : percent;
    }
    if (_isCompleted) {
      percent = 100;
    } else if (percent > 99) {
      percent = 99;
    }

    await apiClient.updateContentProgress(
      contentId: content.id,
      status: _isCompleted ? 'completed' : 'in_progress',
      progressPercent: percent,
      sectionIndex: _activeSectionIndex,
    );
  }

  int _calculateAutoProgress() {
    if (_isCompleted) return 100;

    int completed = 0;
    int total = 0;

    final sectionCount = _courseBody == null ? 0 : _buildCourseSections(_courseBody!).length;
    if (sectionCount > 0) {
      total += sectionCount;
      final sectionProgress = (_activeSectionIndex + 1).clamp(0, sectionCount);
      completed += sectionProgress;
    }

    total += 4;
    if (_videoWatched) completed += 1;
    if (_notesTaken) completed += 1;
    if (_lastAttempt != null) completed += 1;
    if (_isLiked) completed += 1;

    if (total == 0) return 0;
    final pct = ((completed / total) * 100).round();
    return pct.clamp(0, 99);
  }

  Future<void> _submitCurrentAnswer() async {
    if (_questions.isEmpty) return;
    if (_selectedAnswer == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please select an answer first.')),
      );
      return;
    }

    final question = _questions[_currentQuestionIndex];
    final elapsed =
        DateTime.now().difference(_questionStartedAt ?? DateTime.now()).inSeconds;

    setState(() => _isSubmittingAnswer = true);

    try {
      final apiClient = context.read<ApiClient>();
      final eventTracker = context.read<EventTracker>();

      final attempt = await apiClient.submitQuizAnswer(
        contentId: widget.contentId,
        questionId: question.id,
        userAnswer: _selectedAnswer!,
        timeSpentSeconds: elapsed < 0 ? 0 : elapsed,
      );

      await eventTracker.trackQuizSubmission(widget.contentId);
      await eventTracker.flush();

      _quizAnswersSubmitted += 1;
      if (attempt.isCorrect) {
        _quizCorrectAnswers += 1;
      }

      final bool isFinalQuestion = _currentQuestionIndex >= _questions.length - 1;
      final bool isPerfectQuiz =
          isFinalQuestion &&
          _quizAnswersSubmitted >= _questions.length &&
          _quizCorrectAnswers == _questions.length;
      final int score = _quizAnswersSubmitted == 0
          ? 0
          : ((_quizCorrectAnswers / _quizAnswersSubmitted) * 100).round();

      await _logXpActionSafely(
        isPerfectQuiz ? 'quiz_perfect' : 'quiz_completed',
        metadata: {
          'content_id': widget.contentId,
          'question_id': question.id,
          'score': score,
        },
      );

      setState(() {
        _lastAttempt = attempt;
        _quizCompleted = isFinalQuestion;
      });
      _updateAutoProgress();

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(attempt.isCorrect ? 'Correct answer!' : 'Incorrect answer.'),
        ),
      );

      if (isFinalQuestion) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Quiz complete for this content!')),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to submit answer: $e')),
      );
    } finally {
      if (mounted) {
        setState(() => _isSubmittingAnswer = false);
      }
    }
  }

  Future<void> _logXpActionSafely(
    String actionName, {
    Map<String, dynamic>? metadata,
  }) async {
    try {
      final apiClient = context.read<ApiClient>();
      final result = await XpService.logAction(
        actionName,
        metadata: metadata,
        apiClient: apiClient,
      );

      if (!mounted) return;
      await _handleXpResult(result);
    } catch (_) {
      // XP calls must never block the main user flow.
    }
  }

  Future<void> _handleXpResult(XpActionResult result) async {
    if (result.newAchievements.isNotEmpty) {
      context
          .read<AppThemeController>()
          .setAchievementAccentHex(result.newAchievements.last.accentHex);
      await showAchievementBadgeDialogs(context, result.newAchievements);
    }

    if (result.leveledUp && mounted) {
      await showLevelUpDialog(
        context,
        level: result.level,
        unlocks: result.unlocks,
        achievements: result.newAchievements,
      );
    }
  }

  Future<void> _loadSuggestedVideoForTopic(ContentModel content) async {
    if (!mounted) return;

    setState(() {
      _isLoadingSuggestedVideo = true;
      _videoLookupError = null;
      _suggestedVideo = null;
    });

    try {
      final apiClient = context.read<ApiClient>();
      final effectiveQuery = _buildEffectiveTutorialQuery(content);

      final suggestion = await apiClient.getYouTubeSuggestionForContent(
        content.id,
        query: effectiveQuery,
      );

      Map<String, dynamic>? bestVideo;
      final candidateList = <Map<String, dynamic>>[];
      final rawResult = suggestion['result'];
      if (rawResult is Map) {
        bestVideo = Map<String, dynamic>.from(rawResult);
        candidateList.add(bestVideo);
      }

      final alternates = await apiClient.searchYouTubeVideos(
        query: effectiveQuery,
        limit: 8,
        embeddableOnly: true,
      );
      if (alternates.isNotEmpty) {
        candidateList.addAll(
          alternates.map((row) => Map<String, dynamic>.from(row)),
        );
      }

      final dedupedCandidates = <Map<String, dynamic>>[];
      final seenVideoIds = <String>{};
      for (final item in candidateList) {
        final normalized = Map<String, dynamic>.from(item);
        final vid = _extractYouTubeVideoId(item);
        if (!_isValidYouTubeVideoId(vid) || seenVideoIds.contains(vid)) {
          continue;
        }
        seenVideoIds.add(vid);
        dedupedCandidates.add(normalized);
      }

      if (dedupedCandidates.isEmpty) {
        _failedVideoIds.clear();
        _videoCandidates = [];
        _syncEmbeddedVideo(null);
        if (!mounted) return;
        setState(() {
          _suggestedVideo = null;
          _videoLookupError =
              'No embeddable video was found for this topic. Try another video.';
        });
        return;
      }

      bestVideo = dedupedCandidates.first;

      _failedVideoIds.clear();
      _videoCandidates = dedupedCandidates;
      _syncEmbeddedVideo(bestVideo);
      if (!mounted) return;
      setState(() {
        _suggestedVideo = bestVideo;
        _videoLookupError = null;
      });
    } catch (_) {
      if (!mounted) return;
      _failedVideoIds.clear();
      _videoCandidates = [];
      _syncEmbeddedVideo(null);
      setState(() {
        _suggestedVideo = null;
        _videoLookupError =
            'Live suggestion is unavailable right now. Please try again.';
      });
    } finally {
      if (mounted) {
        setState(() {
          _isLoadingSuggestedVideo = false;
        });
      }
    }
  }

  String _buildThumbnailUrl(Map<String, dynamic> video) {
    final direct = _str(video['thumbnail']);
    if (direct.isNotEmpty) return direct;

    final videoId = _extractYouTubeVideoId(video);
    if (videoId.isNotEmpty) {
      return 'https://i.ytimg.com/vi/$videoId/hqdefault.jpg';
    }
    return '';
  }

  String _extractYouTubeVideoId(Map<String, dynamic>? video) {
    if (video == null) return '';

    final id = _str(video['video_id']);
    if (_isValidYouTubeVideoId(id)) return id;

    final link = _str(video['link']);
    if (link.isEmpty) return '';

    final uri = Uri.tryParse(link);
    if (uri == null) return '';

    final host = uri.host.toLowerCase();
    if (host.contains('youtu.be') && uri.pathSegments.isNotEmpty) {
      final fromShort = uri.pathSegments.first;
      if (_isValidYouTubeVideoId(fromShort)) return fromShort;
    }

    final fromQuery = uri.queryParameters['v'] ?? '';
    if (_isValidYouTubeVideoId(fromQuery)) return fromQuery;

    if (uri.pathSegments.length >= 2) {
      final first = uri.pathSegments.first.toLowerCase();
      final second = uri.pathSegments[1];
      if ((first == 'embed' || first == 'shorts') && _isValidYouTubeVideoId(second)) {
        return second;
      }
    }

    return '';
  }

  bool _isValidYouTubeVideoId(String value) {
    return RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch(value);
  }

  void _bindYoutubeControllerListener() {
    if (_youtubeController == null) return;
    _youtubeController!.removeListener(_onYoutubeControllerChanged);
    _youtubeController!.addListener(_onYoutubeControllerChanged);
  }

  void _onYoutubeControllerChanged() {
    final controller = _youtubeController;
    if (controller == null) return;

    final value = controller.value;
    if (!value.hasError) return;

    final errorCode = value.errorCode;
    debugPrint('YouTube player error code: $errorCode for video $_embeddedVideoId');
    if (_isResolvingVideoError) return;
    unawaited(_handleUnavailableEmbeddedVideo());
  }

  Future<void> _handleUnavailableEmbeddedVideo() async {
    if (_isResolvingVideoError) return;
    _isResolvingVideoError = true;

    try {
    final current = _suggestedVideo;
    final currentId = _extractYouTubeVideoId(current);
    if (currentId.isNotEmpty) {
      _failedVideoIds.add(currentId);
    }

    final next = _videoCandidates.firstWhere(
      (item) {
        final id = _extractYouTubeVideoId(item);
        return id.isNotEmpty && !_failedVideoIds.contains(id);
      },
      orElse: () => const <String, dynamic>{},
    );

    if (next.isNotEmpty) {
      _syncEmbeddedVideo(next);
      if (!mounted) return;
      setState(() {
        _suggestedVideo = next;
        _videoLookupError =
            'This video was unavailable. Switched to another topic match.';
      });
      return;
    }

    final content = _content;
    if (content != null) {
      final apiClient = context.read<ApiClient>();
      final alternates = await apiClient.searchYouTubeVideos(
        query: _buildEffectiveTutorialQuery(content),
        limit: 10,
        embeddableOnly: true,
      );

      if (alternates.isNotEmpty) {
        final merged = <Map<String, dynamic>>[
          ..._videoCandidates,
          ...alternates.map((row) => Map<String, dynamic>.from(row)),
        ];

        final dedupedCandidates = <Map<String, dynamic>>[];
        final seenVideoIds = <String>{};
        for (final item in merged) {
          final vid = _extractYouTubeVideoId(item);
          if (!_isValidYouTubeVideoId(vid) || seenVideoIds.contains(vid)) {
            continue;
          }
          seenVideoIds.add(vid);
          dedupedCandidates.add(item);
        }

        _videoCandidates = dedupedCandidates;
        final recovery = dedupedCandidates.firstWhere(
          (item) {
            final id = _extractYouTubeVideoId(item);
            return id.isNotEmpty && !_failedVideoIds.contains(id);
          },
          orElse: () => const <String, dynamic>{},
        );

        if (recovery.isNotEmpty) {
          _syncEmbeddedVideo(recovery);
          if (!mounted) return;
          setState(() {
            _suggestedVideo = recovery;
            _videoLookupError =
                'This video was unavailable. Switched to another topic match.';
          });
          return;
        }
      }
    }

    if (!mounted) return;
    setState(() {
      _videoLookupError =
          'This video is unavailable in embedded mode. Try another video.';
    });
    } finally {
      _isResolvingVideoError = false;
    }
  }

  String _buildEffectiveTutorialQuery(ContentModel content) {
    final topic = _str(content.topic);
    final difficulty = _str(content.difficulty);
    final topicQuery = '$topic $difficulty tutorial'.trim();
    return topicQuery.isNotEmpty
        ? topicQuery
        : '${_str(content.title)} tutorial'.trim();
  }

  void _syncEmbeddedVideo(Map<String, dynamic>? video) {
    final nextVideoId = _extractYouTubeVideoId(video);
    if (!_isValidYouTubeVideoId(nextVideoId)) {
      _embeddedVideoId = null;
      _youtubeController?.removeListener(_onYoutubeControllerChanged);
      _youtubeController?.dispose();
      _youtubeController = null;
      return;
    }

    if (_embeddedVideoId == nextVideoId && _youtubeController != null) {
      return;
    }

    _embeddedVideoId = nextVideoId;
    if (_youtubeController == null) {
      _youtubeController = YoutubePlayerController(
        initialVideoId: nextVideoId,
        flags: const YoutubePlayerFlags(
          autoPlay: false,
          enableCaption: true,
          forceHD: false,
          loop: false,
          controlsVisibleAtStart: true,
          hideControls: false,
        ),
      );
      _bindYoutubeControllerListener();
    } else {
      _youtubeController!.cue(nextVideoId);
    }
  }

  void _nextQuestion() {
    if (_currentQuestionIndex >= _questions.length - 1) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Quiz complete for this content!')),
      );
      return;
    }
    setState(() {
      _currentQuestionIndex += 1;
      _selectedAnswer = null;
      _lastAttempt = null;
      _questionStartedAt = DateTime.now();
      _quizCompleted = false;
    });
  }

  // ─── Build ──────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final content = _content;

    return WillPopScope(
      onWillPop: () async {
        if (_apiClient != null) {
          await _persistProgressWithClient(_apiClient!);
        } else {
          await _persistProgress();
        }
        return true;
      },
      child: Scaffold(
        backgroundColor: AppColors.oxfordBlue,
        appBar: const AppTopBar(title: 'Content Details', showBack: true),
        body: AppGradientBackground(
          child: _isLoading
              ? const Center(child: CircularProgressIndicator(color: AppColors.frostBlue))
              : _errorMessage != null
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: AppErrorBanner(_errorMessage!),
                      ),
                    )
                  : SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                        // ── 1. Header ──────────────────────────────────────
                        _buildHeader(content),

                        // ── 2. Lessons (unchanged) ─────────────────────────
                        if (_lessons.isNotEmpty) _buildLessonsCard(),

                        // ── 3. Progress (unchanged) ────────────────────────
                        _buildProgressCard(),

                        const SizedBox(height: 4),

                        // ── 4. Course body ─────────────────────────────────
                        // Renders the structured JSON sections from Groq.
                        // Falls back to the raw description string if courseBody
                        // hasn't been generated yet.
                        if (_courseBody != null)
                          _buildCourseBody(_courseBody!)
                        else
                          _buildDescriptionFallback(content),

                        // ── 5. Related video ───────────────────────────────
                        _buildVideoSection(),

                        // ── 6. Take notes ──────────────────────────────────
                        _buildNotesPrompt(),

                        const Divider(
                          color: Color(0x33FFFFFF),
                          height: 1,
                          indent: 16,
                          endIndent: 16,
                        ),
                        const SizedBox(height: 8),

                        // ── 7. Quiz (unchanged logic) ──────────────────────
                        if (_lessons.isEmpty) _buildQuizSection(),

                        // ── 8. Did you like it? ────────────────────────────
                        _buildLikePrompt(),

                        // ── 9. Mark as completed ───────────────────────────
                        _buildCompleteButton(),
                        ],
                      ),
                    ),
        ),
      ),
    );
  }

  // ─── Section widgets ────────────────────────────────────────────────────────

  Widget _buildHeader(ContentModel? content) {
    return AppCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            content?.title ?? 'Content #${widget.contentId}',
            style: const TextStyle(
              color: AppColors.moonlight,
              fontSize: 26,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              _chip('${content?.durationMins ?? 0} min'),
              const SizedBox(width: 8),
              _chip((content?.difficulty ?? 'beginner').capitalize()),
            ],
          ),
        ],
      ),
    );
  }

  Widget _chip(String label) => Chip(
        backgroundColor: AppColors.storm,
        side: BorderSide(color: AppColors.steel.withValues(alpha: 0.6)),
        label: Text(label, style: const TextStyle(color: AppColors.moonlight, fontSize: 12)),
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        padding: const EdgeInsets.symmetric(horizontal: 4),
      );

  Widget _buildDescriptionFallback(ContentModel? content) {
    return AppCard(
      padding: const EdgeInsets.all(16),
      child: Text(
        content?.description ?? '',
        style: const TextStyle(color: AppColors.frostBlue, height: 1.6),
      ),
    );
  }

  // ── Structured course body ───────────────────────────────────────────────

  Widget _buildCourseBody(Map<String, dynamic> body) {
    final sections = _buildCourseSections(body);
    if (sections.isEmpty) {
      return _buildDescriptionFallback(_content);
    }

    final safeIndex = _activeSectionIndex.clamp(0, sections.length - 1);
    final activeSection = sections[safeIndex];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AppCard(
          padding: const EdgeInsets.all(12),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: List.generate(sections.length, (index) {
                final item = sections[index];
                final isActive = index == safeIndex;
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    selected: isActive,
                    showCheckmark: false,
                    label: Text(item.title),
                    avatar: Icon(
                      item.icon,
                      size: 16,
                      color: isActive ? AppColors.oxfordBlue : AppColors.frostBlue,
                    ),
                    selectedColor: AppColors.frostBlue,
                    backgroundColor: AppColors.storm,
                    side: BorderSide(
                      color: isActive
                          ? AppColors.frostBlue
                          : AppColors.steel.withValues(alpha: 0.6),
                    ),
                    labelStyle: TextStyle(
                      color: isActive ? AppColors.oxfordBlue : AppColors.frostBlue,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                    onSelected: (_) => _selectSection(index, sections.length),
                  ),
                );
              }),
            ),
          ),
        ),
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 220),
          switchInCurve: Curves.easeOut,
          switchOutCurve: Curves.easeIn,
          child: KeyedSubtree(
            key: ValueKey<int>(safeIndex),
            child: activeSection.view,
          ),
        ),
        AppCard(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              OutlinedButton.icon(
                onPressed: safeIndex > 0
                    ? () => _goToPreviousSection(sections.length)
                    : null,
                icon: const Icon(Icons.chevron_left, size: 18),
                label: const Text('Previous'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.frostBlue,
                  side: const BorderSide(color: AppColors.frostBlue),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Section ${safeIndex + 1} of ${sections.length}',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: AppColors.frostBlue,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              ElevatedButton.icon(
                onPressed: safeIndex < sections.length - 1
                    ? () => _goToNextSection(sections.length)
                    : null,
                icon: const Icon(Icons.chevron_right, size: 18),
                label: const Text('Next'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.frostBlue,
                  foregroundColor: AppColors.oxfordBlue,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  void _selectSection(int index, int sectionCount) {
    final nextIndex = index.clamp(0, sectionCount - 1);
    if (nextIndex == _activeSectionIndex) return;
    setState(() => _activeSectionIndex = nextIndex);
    _updateAutoProgress();
    _scheduleProgressSave();
  }

  void _goToPreviousSection(int sectionCount) {
    _selectSection(_activeSectionIndex - 1, sectionCount);
  }

  void _goToNextSection(int sectionCount) {
    _selectSection(_activeSectionIndex + 1, sectionCount);
  }

  List<_CourseSectionItem> _buildCourseSections(Map<String, dynamic> body) {
    final sections = <_CourseSectionItem>[];
    if (_str(body['overview']).isNotEmpty) {
      sections.add(
        _CourseSectionItem(
          title: 'Overview',
          icon: Icons.info_outline,
          view: _courseSection(
            icon: Icons.info_outline,
            title: 'Overview',
            child: Text(
              _str(body['overview']),
              style: const TextStyle(color: AppColors.frostBlue, height: 1.7),
            ),
          ),
        ),
      );
    }

    if (_list(body['learning_objectives']).isNotEmpty) {
      sections.add(
        _CourseSectionItem(
          title: 'Learning Objectives',
          icon: Icons.flag_outlined,
          view: _courseSection(
            icon: Icons.flag_outlined,
            title: 'Learning Objectives',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: _list(body['learning_objectives'])
                  .map((obj) => _bulletRow(obj))
                  .toList(),
            ),
          ),
        ),
      );
    }

    if (_list(body['core_concepts']).isNotEmpty) {
      sections.add(
        _CourseSectionItem(
          title: 'Core Concepts',
          icon: Icons.lightbulb_outline,
          view: _courseSection(
            icon: Icons.lightbulb_outline,
            title: 'Core Concepts',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: _list(body['core_concepts']).map((item) {
                final concept = item is Map ? item : <String, dynamic>{};
                final name = _str(concept['concept']);
                final explanation = _str(concept['explanation']);
                final code = _str(concept['code_example']);
                return Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (name.isNotEmpty)
                        Text(
                          name,
                          style: const TextStyle(
                            color: AppColors.moonlight,
                            fontWeight: FontWeight.w600,
                            fontSize: 15,
                          ),
                        ),
                      if (explanation.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          explanation,
                          style: const TextStyle(
                            color: AppColors.frostBlue,
                            height: 1.6,
                          ),
                        ),
                      ],
                      if (code.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        _codeBlock(code),
                      ],
                    ],
                  ),
                );
              }).toList(),
            ),
          ),
        ),
      );
    }

    if (body['worked_example'] is Map) {
      sections.add(
        _CourseSectionItem(
          title: 'Worked Example',
          icon: Icons.science_outlined,
          view: _buildWorkedExample(body['worked_example'] as Map),
        ),
      );
    }

    if (_list(body['common_mistakes']).isNotEmpty) {
      sections.add(
        _CourseSectionItem(
          title: 'Common Mistakes',
          icon: Icons.warning_amber_outlined,
          view: _courseSection(
            icon: Icons.warning_amber_outlined,
            title: 'Common Mistakes',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: _list(body['common_mistakes']).map((item) {
                final entry = item is Map ? item : <String, dynamic>{};
                final mistake = _str(entry['mistake']);
                final fix = _str(entry['fix']);
                return Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Container(
                    decoration: BoxDecoration(
                      color: const Color(0xFFE57373).withValues(alpha: 0.08),
                      border: Border.all(
                        color: const Color(0xFFE57373).withValues(alpha: 0.3),
                      ),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (mistake.isNotEmpty)
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Icon(Icons.close, color: Color(0xFFE57373), size: 16),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  mistake,
                                  style: const TextStyle(
                                    color: AppColors.moonlight,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        if (fix.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Icon(Icons.check, color: Color(0xFF66BB6A), size: 16),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  fix,
                                  style: const TextStyle(color: AppColors.frostBlue),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
        ),
      );
    }

    if (_str(body['summary']).isNotEmpty) {
      sections.add(
        _CourseSectionItem(
          title: 'Summary',
          icon: Icons.summarize_outlined,
          view: _courseSection(
            icon: Icons.summarize_outlined,
            title: 'Summary',
            child: Container(
              decoration: BoxDecoration(
                color: AppColors.frostBlue.withValues(alpha: 0.08),
                border: Border.all(
                  color: AppColors.frostBlue.withValues(alpha: 0.3),
                ),
                borderRadius: BorderRadius.circular(10),
              ),
              padding: const EdgeInsets.all(14),
              child: Text(
                _str(body['summary']),
                style: const TextStyle(
                  color: AppColors.moonlight,
                  height: 1.7,
                  fontStyle: FontStyle.italic,
                ),
              ),
            ),
          ),
        ),
      );
    }

    if (_list(body['practice_tasks']).isNotEmpty) {
      sections.add(
        _CourseSectionItem(
          title: 'Practice Tasks',
          icon: Icons.task_alt,
          view: _courseSection(
            icon: Icons.task_alt,
            title: 'Practice Tasks',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: _list(body['practice_tasks'])
                  .asMap()
                  .entries
                  .map((e) => _numberedRow(e.key + 1, e.value))
                  .toList(),
            ),
          ),
        ),
      );
    }

    return sections;
  }

  Widget _buildWorkedExample(Map example) {
    final scenario = _str(example['scenario']);
    final steps = _list(example['steps']);
    final code = _str(example['code']);

    return _courseSection(
      icon: Icons.science_outlined,
      title: 'Worked Example',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (scenario.isNotEmpty) ...[
            Text(
              scenario,
              style: const TextStyle(color: AppColors.frostBlue, height: 1.6),
            ),
            const SizedBox(height: 12),
          ],
          if (steps.isNotEmpty) ...[
            ...steps.asMap().entries.map(
                  (e) => _numberedRow(e.key + 1, e.value),
                ),
            const SizedBox(height: 8),
          ],
          if (code.isNotEmpty) _codeBlock(code),
        ],
      ),
    );
  }

  // ── Reusable section wrapper ─────────────────────────────────────────────

  Widget _courseSection({
    required IconData icon,
    required String title,
    required Widget child,
  }) {
    return AppCard(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: AppColors.frostBlue, size: 20),
              const SizedBox(width: 8),
              Text(
                title,
                style: const TextStyle(
                  color: AppColors.moonlight,
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Divider(color: AppColors.steel.withValues(alpha: 0.4)),
          const SizedBox(height: 8),
          child,
        ],
      ),
    );
  }

  Widget _bulletRow(dynamic text) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              margin: const EdgeInsets.only(top: 7, right: 10),
              width: 6,
              height: 6,
              decoration: const BoxDecoration(
                color: AppColors.frostBlue,
                shape: BoxShape.circle,
              ),
            ),
            Expanded(
              child: Text(
                text.toString(),
                style: const TextStyle(color: AppColors.frostBlue, height: 1.6),
              ),
            ),
          ],
        ),
      );

  Widget _numberedRow(int n, dynamic text) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 24,
              height: 24,
              margin: const EdgeInsets.only(right: 10, top: 1),
              decoration: BoxDecoration(
                color: AppColors.frostBlue.withValues(alpha: 0.15),
                shape: BoxShape.circle,
                border: Border.all(color: AppColors.frostBlue.withValues(alpha: 0.5)),
              ),
              alignment: Alignment.center,
              child: Text(
                '$n',
                style: const TextStyle(
                  color: AppColors.frostBlue,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Expanded(
              child: Text(
                text.toString(),
                style: const TextStyle(color: AppColors.frostBlue, height: 1.6),
              ),
            ),
          ],
        ),
      );

  Widget _codeBlock(String code) => Container(
        width: double.infinity,
        decoration: BoxDecoration(
          color: const Color(0xFF0D1117),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: AppColors.steel.withValues(alpha: 0.4)),
        ),
        padding: const EdgeInsets.all(12),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Text(
            code,
            style: const TextStyle(
              fontFamily: 'monospace',
              color: Color(0xFF89DDFF),
              fontSize: 13,
              height: 1.6,
            ),
          ),
        ),
      );

  // ── Like prompt ───────────────────────────────────────────────────────────

  Widget _buildLikePrompt() {
    return AppCard(
      padding: const EdgeInsets.all(16),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: const [
                Text(
                  'Did you find this helpful?',
                  style: TextStyle(
                    color: AppColors.moonlight,
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                SizedBox(height: 4),
                Text(
                  'Let us know so we can recommend better content.',
                  style: TextStyle(color: AppColors.frostBlue, fontSize: 13),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          GestureDetector(
            onTap: _isLiked ? null : _handleLike,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: _isLiked
                    ? const Color(0xFFE57373).withValues(alpha: 0.15)
                    : AppColors.storm,
                shape: BoxShape.circle,
                border: Border.all(
                  color: _isLiked
                      ? const Color(0xFFE57373)
                      : AppColors.steel.withValues(alpha: 0.6),
                ),
              ),
              child: Icon(
                _isLiked ? Icons.favorite : Icons.favorite_border,
                color: _isLiked ? const Color(0xFFE57373) : AppColors.frostBlue,
                size: 22,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ── Video section (YouTube placeholder) ──────────────────────────────────

  Widget _buildVideoSection() {
    final topic = _str(_content?.topic);
    final topicLabel = topic.isEmpty ? 'this topic' : topic.capitalize();

    return AppCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: const [
              Icon(Icons.play_circle_outline, color: AppColors.frostBlue, size: 20),
              SizedBox(width: 8),
              Text(
                'Related Video',
                style: TextStyle(
                  color: AppColors.moonlight,
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Divider(color: AppColors.steel.withValues(alpha: 0.4)),
          const SizedBox(height: 12),
          Text(
            'Recommended for $topicLabel',
            style: const TextStyle(color: AppColors.frostBlue, fontSize: 13),
          ),
          const SizedBox(height: 10),

          if (_isLoadingSuggestedVideo)
            Container(
              width: double.infinity,
              height: 200,
              decoration: BoxDecoration(
                color: AppColors.storm,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppColors.steel.withValues(alpha: 0.5)),
              ),
              child: const Center(
                child: CircularProgressIndicator(color: AppColors.frostBlue),
              ),
            )
          else if (_suggestedVideo != null)
            _buildSuggestedVideoCard(_suggestedVideo!)
          else
            Container(
              width: double.infinity,
              height: 200,
              decoration: BoxDecoration(
                color: AppColors.storm,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppColors.steel.withValues(alpha: 0.5)),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    Icons.smart_display_outlined,
                    color: AppColors.frostBlue.withValues(alpha: 0.5),
                    size: 48,
                  ),
                  const SizedBox(height: 10),
                  Text(
                    _videoLookupError ?? 'No video found yet for this topic.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: AppColors.frostBlue.withValues(alpha: 0.7),
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
            ),

          const SizedBox(height: 12),

          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: _content == null
                  ? null
                  : () => _loadSuggestedVideoForTopic(_content!),
              icon: const Icon(Icons.refresh, size: 16, color: AppColors.frostBlue),
              label: const Text(
                'Try another video',
                style: TextStyle(color: AppColors.frostBlue),
              ),
            ),
          ),

          const SizedBox(height: 16),

          // "Did you watch it?" row
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _videoWatched ? 'Great! Video watched.' : 'Did you watch the video?',
                      style: const TextStyle(
                        color: AppColors.moonlight,
                        fontWeight: FontWeight.w500,
                        fontSize: 15,
                      ),
                    ),
                    if (!_videoWatched)
                      const Text(
                        'Mark it once you are done.',
                        style: TextStyle(color: AppColors.frostBlue, fontSize: 12),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              _actionToggleButton(
                done: _videoWatched,
                label: _videoWatched ? 'Watched' : 'Mark watched',
                icon: _videoWatched ? Icons.check_circle : Icons.play_circle_outline,
                onTap: _videoWatched ? null : _handleWatchVideo,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSuggestedVideoCard(Map<String, dynamic> video) {
    final title = _str(video['title']);
    final channel = _str(video['channel_name']);
    final views = _str(video['views']);
    final published = _str(video['published']);
    final thumbnail = _buildThumbnailUrl(video);
    final videoId = _extractYouTubeVideoId(video);
    final canEmbed =
        _isValidYouTubeVideoId(videoId) && _youtubeController != null && _embeddedVideoId == videoId;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: double.infinity,
          decoration: BoxDecoration(
            color: AppColors.storm,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppColors.steel.withValues(alpha: 0.5)),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: canEmbed
                ? AspectRatio(
                    aspectRatio: 16 / 9,
                    child: YoutubePlayer(
                      controller: _youtubeController!,
                      showVideoProgressIndicator: true,
                      progressIndicatorColor: AppColors.frostBlue,
                    ),
                  )
                : SizedBox(
                    height: 200,
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: thumbnail.isEmpty
                              ? Container(color: AppColors.storm)
                              : Image.network(
                                  thumbnail,
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, __, ___) => Container(color: AppColors.storm),
                                ),
                        ),
                        Positioned.fill(
                          child: Container(
                            decoration: const BoxDecoration(
                              gradient: LinearGradient(
                                colors: [Color(0x00000000), Color(0xAA000000)],
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                              ),
                            ),
                          ),
                        ),
                        const Center(
                          child: Icon(
                            Icons.smart_display_outlined,
                            color: Colors.white,
                            size: 56,
                          ),
                        ),
                      ],
                    ),
                  ),
          ),
        ),
        const SizedBox(height: 10),
        Text(
          title.isEmpty ? 'Suggested video' : title,
          style: const TextStyle(
            color: AppColors.moonlight,
            fontSize: 15,
            fontWeight: FontWeight.w600,
          ),
        ),
        if (channel.isNotEmpty || views.isNotEmpty || published.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(
            [channel, views, published].where((e) => e.isNotEmpty).join(' • '),
            style: const TextStyle(color: AppColors.frostBlue, fontSize: 12),
          ),
        ],
        if (!canEmbed) ...[
          const SizedBox(height: 10),
          Text(
            'This video cannot be played in-app. Tap "Try another video".',
            style: const TextStyle(color: AppColors.frostBlue, fontSize: 12),
          ),
        ],
      ],
    );
  }

  // ── Notes prompt ─────────────────────────────────────────────────────────

  Widget _buildNotesPrompt() {
    final hasNotes = _notesText.trim().isNotEmpty;
    return AppCard(
      padding: const EdgeInsets.all(16),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  hasNotes ? 'Notes saved!' : 'Take notes while it is fresh',
                  style: const TextStyle(
                    color: AppColors.moonlight,
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  hasNotes
                      ? 'Tap to edit your notes.'
                      : 'Write down key concepts to help you remember.',
                  style: const TextStyle(color: AppColors.frostBlue, fontSize: 13),
                ),
                if (hasNotes) ...[
                  const SizedBox(height: 8),
                  Text(
                    _notesText.trim(),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: AppColors.frostBlue.withValues(alpha: 0.85),
                      fontSize: 12,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 12),
          _actionToggleButton(
            done: hasNotes,
            label: hasNotes ? 'Edit Notes' : 'Take Notes',
            icon: hasNotes ? Icons.edit_note : Icons.note_add_outlined,
            onTap: _handleTakeNotes,
          ),
        ],
      ),
    );
  }

  Widget _actionToggleButton({
    required bool done,
    required String label,
    required IconData icon,
    required VoidCallback? onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: done
              ? const Color(0xFF66BB6A).withValues(alpha: 0.12)
              : AppColors.frostBlue.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(
            color: done
                ? const Color(0xFF66BB6A).withValues(alpha: 0.6)
                : AppColors.frostBlue.withValues(alpha: 0.6),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon,
                size: 16,
                color: done ? const Color(0xFF66BB6A) : AppColors.frostBlue),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                color: done ? const Color(0xFF66BB6A) : AppColors.frostBlue,
                fontSize: 13,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ── Progress (unchanged logic, same visual) ───────────────────────────────

  Widget _buildProgressCard() {
    return AppCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'Progress',
                style: TextStyle(
                  color: AppColors.moonlight,
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          LinearProgressIndicator(
            value: _currentProgress / 100,
            minHeight: 8,
            backgroundColor: AppColors.steel.withValues(alpha: 0.4),
            color: AppColors.frostBlue,
          ),
          const SizedBox(height: 10),
          const Text(
            'Progress updates automatically as you move through sections and course actions.',
            style: TextStyle(color: AppColors.frostBlue, fontSize: 12),
          ),
        ],
      ),
    );
  }

  // ── Lessons (unchanged) ───────────────────────────────────────────────────

  Widget _buildLessonsCard() {
    return AppCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Lessons',
            style: TextStyle(
              color: AppColors.moonlight,
              fontSize: 22,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'Choose a lesson to start learning and take its quiz.',
            style: TextStyle(color: AppColors.frostBlue),
          ),
          const SizedBox(height: 12),
          ..._lessons.map(
            (lesson) => Card(
              color: AppColors.storm.withValues(alpha: 0.6),
              margin: const EdgeInsets.only(bottom: 10),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(color: AppColors.steel.withValues(alpha: 0.5)),
              ),
              child: ListTile(
                title: Text(
                  lesson.title,
                  style: const TextStyle(
                    color: AppColors.moonlight,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                subtitle: Text(
                  '${lesson.durationMins} min • ${lesson.difficulty.capitalize()}',
                  style: const TextStyle(color: AppColors.frostBlue),
                ),
                trailing: const Icon(Icons.chevron_right, color: AppColors.frostBlue),
                onTap: () => context.push('/content/${lesson.id}'),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ── Quiz (unchanged logic) ────────────────────────────────────────────────

  Widget _buildQuizSection() {
    return AppCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Quiz',
            style: TextStyle(
              color: AppColors.moonlight,
              fontSize: 22,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 12),
          if (_questions.isEmpty)
            const Text(
              'No quiz/questions available yet for this content.',
              style: TextStyle(color: AppColors.frostBlue),
            )
          else
            _buildQuizCard(context),
        ],
      ),
    );
  }

  Widget _buildQuizCard(BuildContext context) {
    final question = _questions[_currentQuestionIndex];
    final options = question.getOptions();

    return Card(
      color: AppColors.storm.withValues(alpha: 0.7),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: AppColors.steel.withValues(alpha: 0.5)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Question ${_currentQuestionIndex + 1} of ${_questions.length}',
              style: const TextStyle(
                color: AppColors.frostBlue,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              question.questionText,
              style: const TextStyle(
                color: AppColors.moonlight,
                fontSize: 17,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 12),
            ...options.entries.map(
              (entry) => RadioListTile<String>(
                activeColor: AppColors.frostBlue,
                contentPadding: EdgeInsets.zero,
                title: Text(
                  '${entry.key}. ${entry.value}',
                  style: const TextStyle(color: AppColors.moonlight),
                ),
                value: entry.key,
                groupValue: _selectedAnswer,
                onChanged: (_isSubmittingAnswer || _quizCompleted || _lastAttempt != null)
                    ? null
                    : (value) => setState(() => _selectedAnswer = value),
              ),
            ),
            if (_lastAttempt == null) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: ElevatedButton(
                      onPressed: (_isSubmittingAnswer || _quizCompleted)
                          ? null
                          : _submitCurrentAnswer,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.frostBlue,
                        foregroundColor: AppColors.oxfordBlue,
                      ),
                      child: Text(
                        _isSubmittingAnswer ? 'Submitting...' : 'Submit Answer',
                      ),
                    ),
                  ),
                ],
              ),
            ],
            if (_lastAttempt != null) ...[
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: _lastAttempt!.isCorrect
                      ? const Color(0xFF66BB6A).withValues(alpha: 0.12)
                      : const Color(0xFFE57373).withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: _lastAttempt!.isCorrect
                        ? const Color(0xFF66BB6A)
                        : const Color(0xFFE57373),
                  ),
                ),
                child: Row(
                  children: [
                    Image.asset(
                      _lastAttempt!.isCorrect
                          ? 'assets/images/liz_happy.png'
                          : 'assets/images/liz-sad.png',
                      height: 44,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        _lastAttempt!.isCorrect
                            ? 'Correct! +${_lastAttempt!.pointsEarned} point'
                            : 'Incorrect. Try the next question.',
                        style: const TextStyle(color: AppColors.moonlight),
                      ),
                    ),
                  ],
                ),
              ),
              if (!_quizCompleted && _currentQuestionIndex < _questions.length - 1) ...[
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: _nextQuestion,
                    icon: const Icon(Icons.arrow_forward, size: 18),
                    label: const Text('Next Question'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.frostBlue,
                      side: const BorderSide(color: AppColors.frostBlue),
                    ),
                  ),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }

  // ── Complete button (unchanged) ───────────────────────────────────────────

  Widget _buildCompleteButton() {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: SizedBox(
        width: double.infinity,
        height: 56,
        child: ElevatedButton.icon(
          icon: Icon(_isCompleted ? Icons.check_circle : Icons.flag),
          label: Text(
            _isCompleted ? 'Completed' : 'Mark as Completed',
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
          ),
          onPressed: _isCompleted ? null : _handleComplete,
          style: ElevatedButton.styleFrom(
            backgroundColor:
                _isCompleted ? const Color(0xFF66BB6A) : AppColors.frostBlue,
            foregroundColor: AppColors.oxfordBlue,
          ),
        ),
      ),
    );
  }

  // ─── Helpers ────────────────────────────────────────────────────────────────

  /// Safely extract a String from a dynamic value.
  String _str(dynamic v) => v != null ? v.toString().trim() : '';

  /// Safely extract a List from a dynamic value.
  List<dynamic> _list(dynamic v) => v is List ? v : [];
}

// ─── Unchanged widgets ───────────────────────────────────────────────────────

class _CourseSectionItem {
  final String title;
  final IconData icon;
  final Widget view;

  const _CourseSectionItem({
    required this.title,
    required this.icon,
    required this.view,
  });
}

extension on String {
  String capitalize() {
    if (isEmpty) return this;
    return '${this[0].toUpperCase()}${substring(1)}';
  }
}
