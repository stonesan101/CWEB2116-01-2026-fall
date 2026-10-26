import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:flutter_application_1/screens/scan/camera_capture_page.dart';
import 'package:flutter_application_1/services/random_pokemon_api.dart';
import 'package:flutter_application_1/theme/app_theme.dart';
import 'package:flutter_application_1/widgets/pokemon_auth_background.dart';

const _pikachu = WildPokemon(id: 25, name: 'Pikachu', type: 'electric');

/// A trimmed PokéAPI `/pokemon/{id}` response.
Map<String, dynamic> _pokemonJson({
  int id = 6,
  String name = 'charizard',
  List<String> types = const ['fire', 'flying'],
}) =>
    {
      'id': id,
      'name': name,
      'types': [
        for (var i = 0; i < types.length; i++)
          {
            'slot': i + 1,
            'type': {'name': types[i], 'url': ''},
          },
      ],
    };

/// The background painter on screen, to check which palette it uses.
PokeBallBackgroundPainter _background(WidgetTester tester) => tester
    .widgetList<CustomPaint>(find.byType(CustomPaint))
    .map((paint) => paint.painter)
    .whereType<PokeBallBackgroundPainter>()
    .single;

void main() {
  group('PokemonTypeColors', () {
    test('has the standard color for all 18 types', () {
      expect(PokemonTypeColors.byType, hasLength(18));
      expect(PokemonTypeColors.of('fire'), const Color(0xFFEE8130));
      expect(PokemonTypeColors.of('water'), const Color(0xFF6390F0));
      expect(PokemonTypeColors.of('electric'), const Color(0xFFF7D02C));
      expect(PokemonTypeColors.of('grass'), const Color(0xFF7AC74C));
      expect(PokemonTypeColors.of('dragon'), const Color(0xFF6F35FC));
      expect(PokemonTypeColors.of('fairy'), const Color(0xFFD685AD));
    });

    test('ignores case and returns null for unknown types', () {
      expect(PokemonTypeColors.of('Ice'), const Color(0xFF96D9D6));
      expect(PokemonTypeColors.of('stellar'), isNull);
      expect(
        const WildPokemon(id: 1, name: 'X', type: 'unknown').color,
        isNull,
      );
    });
  });

  group('WildPokemon.fromJson', () {
    test('reads the id, display name and primary type', () {
      final pokemon = WildPokemon.fromJson(
        _pokemonJson(id: 122, name: 'mr-mime', types: ['psychic', 'fairy']),
      )!;
      expect(pokemon.id, 122);
      expect(pokemon.name, 'Mr Mime');
      expect(pokemon.type, 'psychic');
      expect(pokemon.color, const Color(0xFFF95587));
    });

    test('returns null for responses missing fields', () {
      expect(WildPokemon.fromJson(null), isNull);
      expect(WildPokemon.fromJson({'id': 1, 'name': 'a'}), isNull);
      expect(WildPokemon.fromJson(_pokemonJson(types: [])), isNull);
    });
  });

  group('RandomPokemonApi', () {
    test('fetches a random id between 1 and 1025 from PokéAPI', () async {
      final requested = <Uri>[];
      final api = RandomPokemonApi(
        random: math.Random(1),
        client: MockClient((request) async {
          requested.add(request.url);
          return http.Response(jsonEncode(_pokemonJson()), 200);
        }),
      );

      for (var i = 0; i < 20; i++) {
        expect((await api.fetchRandom())!.name, 'Charizard');
      }
      for (final url in requested) {
        expect(url.host, 'pokeapi.co');
        final id = int.parse(url.pathSegments.last);
        expect(id, inInclusiveRange(1, RandomPokemonApi.maxId));
      }
    });

    test('returns null on errors, bad statuses and bad bodies', () async {
      Future<WildPokemon?> fetchWith(MockClientHandler handler) =>
          RandomPokemonApi(client: MockClient(handler)).fetchRandom();

      expect(
        await fetchWith((_) async => throw http.ClientException('offline')),
        isNull,
      );
      expect(await fetchWith((_) async => http.Response('', 404)), isNull);
      expect(
        await fetchWith((_) async => http.Response('not json', 200)),
        isNull,
      );
    });

    test('returns null when PokéAPI is too slow', () async {
      final api = RandomPokemonApi(
        timeout: const Duration(milliseconds: 10),
        client: MockClient((_) => Completer<http.Response>().future),
      );
      expect(await api.fetchRandom(), isNull);
    });
  });

  group('PokemonAuthPalette.foreground', () {
    Color foregroundFor(String type) =>
        PokemonAuthPalette.fromColor(PokemonTypeColors.of(type)!).foreground;

    test('keeps white text on the default red', () {
      expect(PokemonAuthPalette.red.foreground, Colors.white);
    });

    test('uses dark text on light type colors', () {
      for (final type in ['electric', 'ice', 'steel', 'ground']) {
        expect(
          foregroundFor(type),
          PokemonAuthPalette.darkForeground,
          reason: type,
        );
      }
    });

    test('uses white text on dark type colors', () {
      for (final type in ['dragon', 'ghost', 'fighting', 'dark', 'poison']) {
        expect(foregroundFor(type), Colors.white, reason: type);
      }
    });

    test('the chosen text meets 3:1 contrast on every type color', () {
      for (final color in PokemonTypeColors.byType.values) {
        final palette = PokemonAuthPalette.fromColor(color);
        final text = palette.foreground;
        expect(
          PokemonAuthPalette.contrastRatio(text, palette.top),
          greaterThanOrEqualTo(3),
          reason: '$color',
        );
      }
    });
  });

  group('CameraCapturePage wild Pokémon', () {
    setUp(() {
      // Leave the camera permission request pending so the page stays on
      // its "Starting camera…" step without real camera plugins.
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('flutter.baseflow.com/permissions/methods'),
        (call) => Completer<Object?>().future,
      );
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('flutter.baseflow.com/permissions/methods'),
        null,
      );
    });

    Future<void> pumpPage(WidgetTester tester, WildPokemonLoader? loader) =>
        tester.pumpWidget(
          MaterialApp(home: CameraCapturePage(wildPokemonLoader: loader)),
        );

    testWidgets('fades to the type color and names the Pokémon',
        (tester) async {
      final loaded = Completer<WildPokemon?>();
      await pumpPage(tester, () => loaded.future);
      await tester.pump();

      // Red while loading.
      expect(_background(tester).palette, PokemonAuthPalette.red);
      expect(find.textContaining('appeared'), findsNothing);

      loaded.complete(_pikachu);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      // Partway through the fade.
      expect(_background(tester).palette.top, isNot(AppColors.red));
      expect(
        _background(tester).palette.top,
        isNot(const Color(0xFFF7D02C)),
      );

      await tester.pump(const Duration(milliseconds: 400));
      expect(_background(tester).palette.top, const Color(0xFFF7D02C));
      expect(find.text('A wild Pikachu appeared!'), findsOneWidget);
      expect(find.text('Electric type'), findsOneWidget);
      // Dark title on the light electric yellow.
      expect(
        tester.widget<Text>(find.text('Scan a Card')).style?.color,
        PokemonAuthPalette.darkForeground,
      );
    });

    testWidgets('stays red when the Pokémon fails to load', (tester) async {
      await pumpPage(tester, () async => throw Exception('offline'));
      await tester.pump(const Duration(seconds: 1));
      expect(_background(tester).palette, PokemonAuthPalette.red);
      expect(find.textContaining('appeared'), findsNothing);
      expect(
        tester.widget<Text>(find.text('Scan a Card')).style?.color,
        Colors.white,
      );
    });

    testWidgets('stays red when the loader finds nothing', (tester) async {
      await pumpPage(tester, () async => null);
      await tester.pump(const Duration(seconds: 1));
      expect(_background(tester).palette, PokemonAuthPalette.red);
    });

    testWidgets('stays red without a loader', (tester) async {
      await pumpPage(tester, null);
      await tester.pump(const Duration(seconds: 1));
      expect(_background(tester).palette, PokemonAuthPalette.red);
    });

    testWidgets('loads the Pokémon only once', (tester) async {
      var calls = 0;
      await pumpPage(tester, () async {
        calls++;
        return _pikachu;
      });
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(calls, 1);
    });
  });
}

