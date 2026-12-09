import 'dart:typed_data';

import '../models/scan_history_entry.dart';
import '../models/scan_result.dart';
import '../screens/auth/auth_service.dart';

/// A history problem that is safe to show to the user.
class ScanHistoryException implements Exception {
  const ScanHistoryException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Some of the user's scans, and where the next page starts.
class ScanHistoryPage {
  const ScanHistoryPage(this.entries, {this.next});

  final List<ScanHistoryEntry> entries;

  /// Pass to [ScanHistoryRepository.fetchHistory]; null on the last page.
  final String? next;
}

/// Where the History screen gets the signed-in user's past scans.
abstract class ScanHistoryRepository {
  /// The signed-in user's scans, newest first; the first page, or the one at
  /// [before]. Throws [ScanHistoryException] on failure.
  Future<ScanHistoryPage> fetchHistory({String? before});

  /// The photo of a scan, or null when it can't be loaded.
  Future<Uint8List?> fetchThumbnail(ScanHistoryEntry entry);

  /// Saves a new scan to the signed-in user's history. Throws
  /// [ScanHistoryException] when nobody is signed in.
  Future<ScanHistoryEntry> saveScan(ScanResult result, {Uint8List? thumbnail});

  /// Removes one scan from the user's history.
  Future<void> deleteEntry(ScanHistoryEntry entry);

  /// Forgets anything cached for the current user (called on sign-out).
  void clear();
}

/// Mock history, for tests only.
class MockScanHistoryRepository implements ScanHistoryRepository {
  MockScanHistoryRepository({
    required this.authService,
    this.delay = const Duration(milliseconds: 600),
    List<ScanHistoryEntry>? entries,
  }) : _seed = entries ?? sampleEntries;

  final AuthService authService;

  /// Simulated network time, so the loading state is visible.
  final Duration delay;
  final List<ScanHistoryEntry> _seed;
  final _deletedIds = <String>{};

  /// Scans saved in this session, kept in memory only.
  final _saved = <ScanHistoryEntry>[];

  /// Example history, deliberately not in date order.
  static final sampleEntries = <ScanHistoryEntry>[
    ScanHistoryEntry(
      id: 'mock-2',
      result: const ScanResult(
        objectName: 'Charmander',
        confidence: 0.88,
        category: 'Pokémon Card',
        description: 'A Fire-type Pokémon card.',
      ),
      scannedAt: DateTime(2026, 10, 10, 9, 15),
    ),
    ScanHistoryEntry(
      id: 'mock-1',
      result: ScanResult.placeholder,
      scannedAt: DateTime(2026, 10, 12, 15, 42),
    ),
    ScanHistoryEntry(
      id: 'mock-4',
      result: const ScanResult(
        objectName: 'Squirtle',
        confidence: 0.47,
        category: 'Pokémon Card',
        description: 'A Water-type Pokémon card.',
      ),
      scannedAt: DateTime(2026, 10, 2, 18, 5),
    ),
    ScanHistoryEntry(
      id: 'mock-3',
      result: const ScanResult(
        objectName: 'Bulbasaur',
        confidence: 0.72,
        category: 'Pokémon Card',
        description: 'A Grass-type Pokémon card.',
      ),
      scannedAt: DateTime(2026, 10, 7, 12, 30),
    ),
  ];

  @override
  Future<ScanHistoryPage> fetchHistory({String? before}) async {
    await Future<void>.delayed(delay);
    if (!await authService.isLoggedIn()) {
      throw const ScanHistoryException('Please log in to see your scans.');
    }
    return ScanHistoryPage(
      [..._seed, ..._saved].where((e) => !_deletedIds.contains(e.id)).toList()
        ..sort((a, b) => b.scannedAt.compareTo(a.scannedAt)),
    );
  }

  @override
  Future<Uint8List?> fetchThumbnail(ScanHistoryEntry entry) async =>
      entry.thumbnail;

  @override
  Future<ScanHistoryEntry> saveScan(
    ScanResult result, {
    Uint8List? thumbnail,
  }) async {
    await Future<void>.delayed(delay ~/ 3);
    if (!await authService.isLoggedIn()) {
      throw const ScanHistoryException('Please log in to save scans.');
    }
    final entry = ScanHistoryEntry(
      id: 'saved-${_saved.length + 1}',
      result: result,
      scannedAt: DateTime.now(),
      thumbnail: thumbnail,
    );
    _saved.add(entry);
    return entry;
  }

  @override
  Future<void> deleteEntry(ScanHistoryEntry entry) async {
    await Future<void>.delayed(delay ~/ 3);
    if (!await authService.isLoggedIn()) {
      throw const ScanHistoryException('Please log in to delete scans.');
    }
    _deletedIds.add(entry.id);
  }

  @override
  void clear() {
    _deletedIds.clear();
    _saved.clear();
  }
}
