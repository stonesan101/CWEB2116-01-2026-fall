// Story #53 (AC7, AC8): card details from TCGdex for the matched card id.
import 'dart:async';
import 'dart:convert';

import 'package:flutter_application_1/services/card_details_api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// A trimmed TCGdex `/v2/en/cards/sv03.5-025` response (fake data shape).
const _pikachu = {
  'category': 'Pokemon',
  'id': 'sv03.5-025',
  'image': 'https://assets.tcgdex.net/en/sv/sv03.5/025',
  'localId': '025',
  'name': 'Pikachu',
  'rarity': 'Common',
  'set': {
    'cardCount': {'official': 165, 'total': 207},
    'id': 'sv03.5',
    'name': '151',
  },
};

CardDetailsApi _api(MockClientHandler handler,
        {Duration timeout = const Duration(seconds: 5)}) =>
    CardDetailsApi(client: MockClient(handler), timeout: timeout);

void main() {
  test('fetches /v2/en/cards/<id> and reads name, set, number and image', () async {
    late Uri asked;
    final details = await _api((request) async {
      asked = request.url;
      return http.Response(jsonEncode(_pikachu), 200);
    }).fetch('sv03.5-025');

    expect(asked.toString(), 'https://api.tcgdex.net/v2/en/cards/sv03.5-025');
    expect(details, isNotNull);
    expect(details!.id, 'sv03.5-025');
    expect(details.name, 'Pikachu');
    expect(details.setName, '151');
    expect(details.number, '025/165');
    expect(details.rarity, 'Common');
    expect(details.imageUrl,
        'https://assets.tcgdex.net/en/sv/sv03.5/025/high.png');
  });

  test('handles a card with no image or official count', () async {
    final bare = Map<String, dynamic>.of(_pikachu)
      ..remove('image')
      ..remove('rarity')
      ..['set'] = {'id': 'sv03.5', 'name': '151'};
    final details = await _api(
            (_) async => http.Response(jsonEncode(bare), 200))
        .fetch('sv03.5-025');
    expect(details!.imageUrl, isNull);
    expect(details.number, '025');
    expect(details.rarity, isNull);
  });

  test('#73 accepts a Mega Evolution card id', () async {
    late Uri asked;
    final details = await _api((request) async {
      asked = request.url;
      return http.Response(
          jsonEncode({
            'id': 'me01-003',
            'image': 'https://assets.tcgdex.net/en/me/me01/003',
            'localId': '003',
            'name': 'Mega Venusaur ex',
            'rarity': 'Double rare',
            'set': {
              'cardCount': {'official': 132, 'total': 188},
              'id': 'me01',
              'name': 'Mega Evolution',
            },
          }),
          200);
    }).fetch('me01-003');

    expect(asked.toString(), 'https://api.tcgdex.net/v2/en/cards/me01-003');
    expect(details!.name, 'Mega Venusaur ex');
    expect(details.setName, 'Mega Evolution');
    expect(details.number, '003/132');
    expect(details.rarity, 'Double rare');
    expect(details.imageUrl, 'https://assets.tcgdex.net/en/me/me01/003/high.png');
  });

  test('returns null on 404', () async {
    final details = await _api((_) async =>
        http.Response('{"status":404}', 404)).fetch('sv03.5-999');
    expect(details, isNull);
  });

  test('returns null on a network error', () async {
    final details = await _api(
            (_) async => throw http.ClientException('offline'))
        .fetch('sv03.5-025');
    expect(details, isNull);
  });

  test('returns null on a timeout', () async {
    final details = await _api((_) => Completer<http.Response>().future,
            timeout: const Duration(milliseconds: 20))
        .fetch('sv03.5-025');
    expect(details, isNull);
  });

  test('returns null on bad JSON or the wrong shape', () async {
    for (final reply in ['<html>', '[]', '{"id":"sv03.5-025"}', '{"name":5}']) {
      final details = await _api((_) async => http.Response(reply, 200))
          .fetch('sv03.5-025');
      expect(details, isNull, reason: reply);
    }
  });

  test('never requests an id that could change the path', () async {
    var called = false;
    final api = _api((_) async {
      called = true;
      return http.Response(jsonEncode(_pikachu), 200);
    });
    for (final id in ['', '../sets/sv03.5', 'sv03.5-025?x=1', 'a/b', ' ']) {
      expect(await api.fetch(id), isNull, reason: id);
    }
    expect(called, isFalse);
  });
}
