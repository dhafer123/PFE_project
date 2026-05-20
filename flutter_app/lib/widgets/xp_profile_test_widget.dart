import 'package:flutter/material.dart';

import '../services/api_client.dart';
import '../services/xp_service.dart';

class XpProfileTestWidget extends StatefulWidget {
  const XpProfileTestWidget({
    super.key,
    required this.apiClient,
    this.onLog,
  });

  final ApiClient apiClient;
  final void Function(String message)? onLog;

  @override
  State<XpProfileTestWidget> createState() => _XpProfileTestWidgetState();
}

class _XpProfileTestWidgetState extends State<XpProfileTestWidget> {
  bool _didRun = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_didRun) {
      return;
    }
    _didRun = true;
    _runFetchProfileCheck();
  }

  Future<void> _runFetchProfileCheck() async {
    try {
      final profile = await XpService.fetchProfile(apiClient: widget.apiClient);
      final logger = widget.onLog ?? debugPrint;
      logger('XP_TEST fetchProfile: ${profile.toJson()}');
    } catch (e) {
      final logger = widget.onLog ?? debugPrint;
      logger('XP_TEST fetchProfile failed: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return const SizedBox.shrink();
  }
}
