import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'health.dart';
import 'identify.dart';

/// Where the card-recognition service (ml-object-classifier/src/serve_matcher.py)
/// listens when `CARD_MATCHER_URL` is not set.
final defaultCardMatcherUrl = Uri.parse('http://127.0.0.1:8765');

/// How long to wait for the service before giving up with a 503.
const defaultCardMatcherTimeout = Duration(seconds: 15);

/// Reads `CARD_MATCHER_URL`, falling back to [defaultCardMatcherUrl].
Uri cardMatcherUrlFromEnv(Map<String, String> env) {
  final value = env['CARD_MATCHER_URL']?.trim() ?? '';
  if (value.isEmpty) return defaultCardMatcherUrl;
  final uri = Uri.tryParse(value);
  if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
    throw FormatException('CARD_MATCHER_URL is not a valid http URL', value);
  }
  return uri;
}

/// An [ImageClassifier] that sends each image to the card-recognition service
/// (`POST <baseUrl>/identify`, raw image body) and returns its best match.
///
/// Throws [ClassifierUnavailable] when the service is down, too slow, answers
/// with an error, or sends something that isn't a card match.
ImageClassifier cardMatcherClassifier(
  Uri baseUrl, {
  http.Client? client,
  Duration timeout = defaultCardMatcherTimeout,
}) {
  final httpClient = client ?? http.Client();
  final identifyUrl = baseUrl.resolve('/identify');

  return (Uint8List bytes, String contentType) async {
    final http.Response response;
    try {
      response = await httpClient
          .post(identifyUrl, headers: {'content-type': contentType}, body: bytes)
          .timeout(timeout);
    } on TimeoutException {
      throw const ClassifierUnavailable('the card matcher timed out');
    } on Exception catch (e) {
      // ClientException, SocketException, ... : the service isn't reachable.
      throw ClassifierUnavailable('the card matcher is unreachable ($e)');
    }

    if (response.statusCode != 200) {
      throw ClassifierUnavailable(
          'the card matcher answered ${response.statusCode}');
    }

    final Object? body;
    try {
      body = jsonDecode(response.body);
    } on FormatException {
      throw const ClassifierUnavailable('the card matcher sent invalid JSON');
    }
    if (body is! Map<String, dynamic> ||
        body['cardId'] is! String ||
        body['score'] is! num ||
        body['known'] is! bool) {
      throw const ClassifierUnavailable(
          'the card matcher sent an unexpected response');
    }

    final known = body['known'] as bool;
    final name = body['name'];
    final version = body['modelVersion'];
    return Classification(
      label: known && name is String && name.isNotEmpty ? name : 'unknown',
      confidence: (body['score'] as num).toDouble(),
      modelVersion: version is String ? version : null,
      cardId: body['cardId'] as String,
      known: known,
    );
  };
}

/// A [DependencyCheck] for GET /api/health (Story #54): asks the card matcher's
/// own `GET /health` whether it is up and which model it serves.
///
/// Up only when it answers 200 with `"status": "ok"`. Anything else (an error
/// status, bad JSON, no connection) throws, which [HealthService] reports as
/// "down" without passing the details on. The time limit comes from
/// [HealthService.checkTimeout].
DependencyCheck cardMatcherHealthCheck(Uri baseUrl, {http.Client? client}) {
  final httpClient = client ?? http.Client();
  final healthUrl = baseUrl.resolve('/health');

  return () async {
    final response = await httpClient.get(healthUrl);
    if (response.statusCode != 200) {
      throw StateError('card matcher health returned ${response.statusCode}');
    }
    final body = jsonDecode(response.body);
    if (body is! Map<String, dynamic> || body['status'] != 'ok') {
      throw StateError('card matcher health is not ok');
    }
    final version = body['modelVersion'];
    return DependencyResult(
      CheckState.ok,
      modelVersion: version is String ? version : null,
    );
  };
}
