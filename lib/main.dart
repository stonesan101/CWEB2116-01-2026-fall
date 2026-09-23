import 'package:flutter/material.dart';

import 'camera_capture_page.dart';

void main() {
  runApp(const PokedexApp());
}

class PokedexApp extends StatelessWidget {
  const PokedexApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Card Scanner',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        scaffoldBackgroundColor: kDunwoodyBlack,
        colorScheme: ColorScheme.fromSeed(
          seedColor: kDunwoodyRed,
          brightness: Brightness.dark,
          primary: kDunwoodyRed,
        ),
      ),
      home: CameraCapturePage(
        onSubmit: (CapturedCard card) {
          // TODO: hand `card.bytes` to the matching pipeline — hash/OCR the
          // image and look the result up in the card database.
          debugPrint('Captured ${card.bytes.lengthInBytes} bytes for lookup.');
        },
      ),
    );
  }
}