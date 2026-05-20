import 'package:ai_core/services/api_client.dart';
import 'package:ai_core/widgets/xp_profile_test_widget.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeApiClient extends ApiClient {
  @override
  Future<Map<String, dynamic>> getXpStatus() async {
    return {
      'total_xp': 150,
      'level': 5,
      'active_theme': 'aurora',
      'active_avatar': 'adventurer_avatar',
      'active_accent_color': '#4FC3F7',
      'next_level_threshold': 720,
    };
  }
}

void main() {
  testWidgets('XpProfileTestWidget prints typed fetchProfile payload', (tester) async {
    final logs = <String>[];

    await tester.pumpWidget(
      MaterialApp(
        home: XpProfileTestWidget(
          apiClient: _FakeApiClient(),
          onLog: logs.add,
        ),
      ),
    );
    await tester.pump();

    final joined = logs.join('\n');
    expect(joined.contains('XP_TEST fetchProfile:'), isTrue);
    expect(joined.contains('total_xp: 150'), isTrue);
    expect(joined.contains('level: 5'), isTrue);
    expect(joined.contains('active_accent_color: #4FC3F7'), isTrue);
  });
}
