import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../models/scan_feedback.dart';
import '../models/scan_history_entry.dart';
import '../models/scan_result.dart';
import 'identify_api.dart';
import 'scan_history_repository.dart';

/// The signed-in user's scans on the server (Story #56).
class ApiScanHistoryRepository implements ScanHistoryRepository {
  ApiScanHistoryRepository({
    required this.baseUrl,
    required this.tokenProvider,
    required this.identifyApi,
    http.Client? client,
    this.timeout = const Duration(seconds: 15),
  }) : _client = client ?? http.Client();

  final Uri baseUrl;
  final Future<String?> Function() tokenProvider;

  /// Saves a scan made before logging in, by uploading its photo again.
  final IdentifyApi identifyApi;
  final http.Client _client;
  final Duration timeout;

  static const _pageSize = 20;
  static const _maxThumbnails = 60;
  static const _loadFailed = 'Your scan history could not be loaded.';

  /// The latest thumbnails by scan id, oldest first, until sign-out.
  var _thumbnails = <String, Uint8List>{};

  @override
  Future<ScanHistoryPage> fetchHistory({String? before}) async {
    final response = await _send('GET', '/api/history', {
      'limit': '$_pageSize',
      'before': ?before,
    });
    if (response.statusCode != 200) {
      throw const ScanHistoryException(_loadFailed);
    }
    try {
      final body = jsonDecode(utf8.decode(response.bodyBytes)) as Map;
      return ScanHistoryPage(
        [for (final scan in body['scans'] as List) _entry(scan as Map)],
        next: body['next'] as String?,
      );
    } catch (_) {
      // Not JSON, or not the shape the server promises.
      throw const ScanHistoryException(_loadFailed);
    }
  }

  static ScanHistoryEntry _entry(Map scan) {
    final name = scan['cardName'] as String?;
    return ScanHistoryEntry(
      id: '${scan['id'] as int}',
      result: ScanResult(
        objectName: name ?? 'Not recognised',
        confidence: (scan['confidence'] as num?)?.toDouble() ?? 0,
        category: [
          scan['set'] as String?,
          scan['number'] as String?,
        ].nonNulls.join(' · '),
        description: '',
        // Story #118: so the Result screen can look up the card's details.
        // An older server sends none, and a bad value is just ignored.
        cardId: switch (scan['cardId']) {
          final String id when id.trim().isNotEmpty => id.trim(),
          _ => null,
        },
        known: name != null,
      ),
      scannedAt: DateTime.parse(scan['createdAt'] as String).toLocal(),
      feedback: switch (scan['feedback']) {
        'correct' => const ScanFeedback.correct(),
        'wrong' => ScanFeedback.wrong(switch (scan['correctedCard']) {
          {'id': final String id, 'name': final String name} => CardChoice(
            id: id,
            name: name,
          ),
          _ => null,
        }),
        _ => null,
      },
    );
  }

  @override
  Future<Uint8List?> fetchThumbnail(ScanHistoryEntry entry) async {
    // Replaced by clear(), so an image that arrives later isn't kept.
    final thumbnails = _thumbnails;
    final cached = thumbnails[entry.id];
    if (cached != null) return cached;
    try {
      final response = await _send('GET', '/api/history/${entry.id}/image');
      if (response.statusCode != 200) return null;
      if (thumbnails.length >= _maxThumbnails) {
        thumbnails.remove(thumbnails.keys.first);
      }
      return thumbnails[entry.id] = response.bodyBytes;
    } on ScanHistoryException {
      return null;
    }
  }

  @override
  Future<ScanHistoryEntry> saveScan(
    ScanResult result, {
    Uint8List? thumbnail,
  }) async {
    if (thumbnail == null) {
      throw const ScanHistoryException('The scan could not be saved.');
    }
    final int? id;
    try {
      id = (await identifyApi.identify(thumbnail)).scanId;
    } on IdentifyApiException catch (e) {
      throw ScanHistoryException(e.message);
    }
    if (id == null) {
      throw const ScanHistoryException('The scan could not be saved.');
    }
    return ScanHistoryEntry(
      id: '$id',
      result: result,
      scannedAt: DateTime.now(),
      thumbnail: thumbnail,
    );
  }

  @override
  Future<void> deleteEntry(ScanHistoryEntry entry) async {
    final response = await _send('DELETE', '/api/history/${entry.id}');
    // 404: already deleted, e.g. on another device.
    if (response.statusCode != 204 && response.statusCode != 404) {
      throw const ScanHistoryException('The scan could not be deleted.');
    }
    _thumbnails.remove(entry.id);
  }

  @override
  void clear() => _thumbnails = {};

  Future<http.Response> _send(
    String method,
    String path, [
    Map<String, String>? query,
  ]) async {
    final token = await tokenProvider();
    if (token == null || token.isEmpty) {
      throw const ScanHistoryException('Please log in to see your scans.');
    }
    final request = http.Request(
      method,
      baseUrl.resolve(path).replace(queryParameters: query),
    )..headers['Authorization'] = 'Bearer $token';
    final http.Response response;
    try {
      response = await _client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(timeout);
    } on TimeoutException {
      throw const ScanHistoryException('The server took too long to respond.');
    } on http.ClientException {
      throw const ScanHistoryException(
        'Could not reach the server. Check your connection.',
      );
    }
    if (response.statusCode == 401) {
      throw const ScanHistoryException(
        'Your session has expired. Please log in again.',
      );
    }
    return response;
  }
}
