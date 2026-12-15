import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/scan_feedback.dart';

/// Saves the answer to "Was this correct?" for a saved scan.
typedef FeedbackSaver = Future<void> Function(String scanId, ScanFeedback feedback);

/// Finds cards by name for the "pick the right card" list. Story #57's
/// `CardSearchApi.search` fits here once it exists.
typedef CardSearcher = Future<List<CardChoice>> Function(String query);

/// A feedback or search problem that is safe to show to the user.
class FeedbackException implements Exception {
  const FeedbackException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// `POST /api/feedback` (Story #58).
class FeedbackApi {
  FeedbackApi({
    required this.baseUrl,
    required this.tokenProvider,
    http.Client? client,
    this.timeout = const Duration(seconds: 15),
  }) : _client = client ?? http.Client();

  final Uri baseUrl;
  final Future<String?> Function() tokenProvider;
  final http.Client _client;
  final Duration timeout;

  /// Throws [FeedbackException] when the answer wasn't saved.
  Future<void> send(String scanId, ScanFeedback feedback) async {
    final token = await tokenProvider();
    final id = int.tryParse(scanId);
    if (token == null || token.isEmpty || id == null) {
      throw const FeedbackException('Please log in to give feedback.');
    }
    final http.Response response;
    try {
      response = await _client
          .post(
            baseUrl.resolve('/api/feedback'),
            headers: {
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json',
            },
            body: jsonEncode({
              'scanId': id,
              'isCorrect': feedback.isCorrect,
              'correctedCardId': ?feedback.correctedCard?.id,
            }),
          )
          .timeout(timeout);
    } on TimeoutException {
      throw const FeedbackException('The server took too long to respond.');
    } on http.ClientException {
      throw const FeedbackException(
        'Could not reach the server. Check your connection.',
      );
    }
    switch (response.statusCode) {
      case 200 || 201:
        return;
      case 401:
        throw const FeedbackException(
          'Your session has expired. Please log in again.',
        );
      default:
        throw const FeedbackException('Your answer could not be saved.');
    }
  }
}
