import 'dart:async';
import 'package:logger/logger.dart';
import 'api_client.dart';

enum EventType {
  contentLiked,
  contentCompleted,
  quizSubmitted,
  videoWatched,
  notesTaken,
}

class UserEvent {
  final int contentId;
  final EventType type;
  final Map<String, dynamic>? metadata;
  final DateTime timestamp;
  int retryCount = 0;

  UserEvent({
    required this.contentId,
    required this.type,
    this.metadata,
    DateTime? timestamp,
  }) : timestamp = timestamp ?? DateTime.now();

  String get typeName => type.toString().split('.').last;

  @override
  String toString() => '$typeName(contentId=$contentId, time=$timestamp)';
}

/// Real-time event tracking service
/// Captures user interactions and sends them to backend in batches
class EventTracker {
  final ApiClient apiClient;
  final Logger _logger = Logger();
  
  // Event batching configuration
  static const int batchSize = 5;
  static const Duration batchInterval = Duration(seconds: 10);
  
  final List<UserEvent> _eventQueue = [];
  Timer? _batchTimer;
  bool _isProcessing = false;

  EventTracker({required this.apiClient}) {
    _startBatchProcessor();
  }

  // ==================== EVENT TRACKING METHODS ====================

  /// Track content like
  Future<void> trackLike(int contentId) async {
    _addEvent(
      UserEvent(contentId: contentId, type: EventType.contentLiked),
    );
    _logger.i('❤️  Content liked: $contentId');
  }

  /// Track content completion
  Future<void> trackCompletion(int contentId) async {
    _addEvent(
      UserEvent(contentId: contentId, type: EventType.contentCompleted),
    );
    _logger.i('✅ Content completed: $contentId');
  }

  /// Track quiz submission
  Future<void> trackQuizSubmission(int contentId) async {
    _addEvent(
      UserEvent(contentId: contentId, type: EventType.quizSubmitted),
    );
    _logger.i('📝 Quiz submitted: $contentId');
  }

  /// Track video watched
  Future<void> trackVideoWatched(int contentId) async {
    _addEvent(
      UserEvent(contentId: contentId, type: EventType.videoWatched),
    );
    _logger.i('🎬 Video watched: $contentId');
  }

  /// Track notes taken
  Future<void> trackNotesTaken(int contentId) async {
    _addEvent(
      UserEvent(contentId: contentId, type: EventType.notesTaken),
    );
    _logger.i('📌 Notes taken: $contentId');
  }

  // ==================== INTERNAL METHODS ====================

  void _addEvent(UserEvent event) {
    _eventQueue.add(event);
    _logger.d('📢 Event queued: $event (queue size: ${_eventQueue.length})');
    
    // Flush if batch size reached
    if (_eventQueue.length >= batchSize) {
      _flushQueue();
    }
  }

  void _startBatchProcessor() {
    _batchTimer = Timer.periodic(batchInterval, (_) {
      if (_eventQueue.isNotEmpty) {
        _logger.d('⏱️  Batch interval elapsed, flushing queue...');
        _flushQueue();
      }
    });
    _logger.i('✓ Event batch processor started (interval: ${batchInterval.inSeconds}s)');
  }

  Future<void> _flushQueue() async {
    if (_isProcessing || _eventQueue.isEmpty) {
      return;
    }

    _isProcessing = true;
    final events = List<UserEvent>.from(_eventQueue);
    _eventQueue.clear();

    _logger.i('🚀 Flushing ${events.length} events to backend...');

    for (final event in events) {
      try {
        switch (event.type) {
          case EventType.contentLiked:
            await apiClient.likeContent(event.contentId);
            break;
          case EventType.contentCompleted:
            await apiClient.completeContent(event.contentId);
            break;
          case EventType.quizSubmitted:
            await apiClient.recordQuizScore(event.contentId);
            break;
          case EventType.videoWatched:
            await apiClient.recordVideoWatched(event.contentId);
            break;
          case EventType.notesTaken:
            await apiClient.recordNotesTaken(event.contentId);
            break;
        }
        _logger.d('✓ Event processed: $event');
      } catch (e) {
        _logger.w('⚠️  Failed to process event (will retry): $event - $e');
        event.retryCount++;
        if (event.retryCount < 3) {
          _eventQueue.add(event); // Re-queue for retry
        } else {
          _logger.e('❌ Event dropped after 3 retries: $event');
        }
      }
    }

    _isProcessing = false;
    _logger.i('✓ Batch flush complete (${events.length} events)');
  }

  /// Manual flush of event queue
  Future<void> flush() async {
    await _flushQueue();
  }

  /// Get current queue size (for debugging)
  int get queueSize => _eventQueue.length;

  /// Get current event count by type
  Map<String, int> getEventStats() {
    final stats = <String, int>{};
    for (final event in _eventQueue) {
      stats[event.typeName] = (stats[event.typeName] ?? 0) + 1;
    }
    return stats;
  }

  /// Cleanup
  void dispose() {
    _batchTimer?.cancel();
    _logger.i('✓ EventTracker disposed');
  }
}
