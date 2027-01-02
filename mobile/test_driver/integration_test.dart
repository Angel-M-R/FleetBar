import 'dart:io';

import 'package:integration_test/integration_test_driver_extended.dart';

/// Saves the screenshots in SCREENSHOTS, or in build/screenshots.
Future<void> main() => integrationDriver(
  onScreenshot: (name, bytes, [arguments]) async {
    final folder = Platform.environment['SCREENSHOTS'] ?? 'build/screenshots';
    final file = await File('$folder/$name.png').create(recursive: true);
    await file.writeAsBytes(bytes);
    return true;
  },
);
