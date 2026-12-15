import 'dart:convert';
import 'dart:math';

/// A random JWT secret made fresh for every test run, so no secret is saved
/// in the repo (Story #60). Tests that start bin/server.dart pass it as
/// JWT_SECRET, and sign their own tokens with it.
final testJwtSecret = base64Url
    .encode(List<int>.generate(48, (_) => Random.secure().nextInt(256)));