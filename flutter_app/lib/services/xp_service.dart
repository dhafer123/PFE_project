import 'package:dio/dio.dart';

import '../models/xp_models.dart';
import 'api_client.dart';

class XpServiceException implements Exception {
  final String message;
  final int? statusCode;
  final Map<String, dynamic>? payload;

  const XpServiceException({
    required this.message,
    this.statusCode,
    this.payload,
  });

  @override
  String toString() {
    if (statusCode != null) {
      return 'XpServiceException($statusCode): $message';
    }
    return 'XpServiceException: $message';
  }
}

class XpService {
  const XpService._();

  static Future<XpActionResult> logAction(
    String action,
    {
    Map<String, dynamic>? metadata,
    required ApiClient apiClient,
  }) async {
    try {
      final raw = await apiClient.postXpLogAction(
        actionName: action,
        metadata: metadata,
      );
      return XpActionResult.fromJson(raw);
    } on DioException catch (e) {
      throw _mapDioException(e);
    } catch (e) {
      throw XpServiceException(message: 'Failed to log XP action: $e');
    }
  }

  static Future<XpProfileStatus> fetchProfile({required ApiClient apiClient}) async {
    try {
      final raw = await apiClient.getXpStatus();
      return XpProfileStatus.fromJson(raw);
    } on DioException catch (e) {
      throw _mapDioException(e);
    } catch (e) {
      throw XpServiceException(message: 'Failed to fetch XP profile: $e');
    }
  }

  static Future<void> setTheme(
    String themeKey,
    {
    required ApiClient apiClient,
  }) async {
    try {
      await apiClient.postXpTheme(themeKey);
    } on DioException catch (e) {
      throw _mapDioException(e);
    } catch (e) {
      throw XpServiceException(message: 'Failed to set theme: $e');
    }
  }

  static Future<void> setAvatar(
    String avatarKey,
    {
    required ApiClient apiClient,
  }) async {
    try {
      await apiClient.postXpAvatar(avatarKey);
    } on DioException catch (e) {
      throw _mapDioException(e);
    } catch (e) {
      throw XpServiceException(message: 'Failed to set avatar: $e');
    }
  }

  static XpServiceException _mapDioException(DioException e) {
    final statusCode = e.response?.statusCode;
    final dynamic body = e.response?.data;
    final payload = body is Map ? Map<String, dynamic>.from(body) : null;

    final message =
        payload?['error']?.toString() ??
        payload?['detail']?.toString() ??
        e.message ??
        'Request failed';

    return XpServiceException(
      message: message,
      statusCode: statusCode,
      payload: payload,
    );
  }
}
