import 'dart:io';

import 'package:flutter/services.dart';

/// Pushes current track metadata and playback state to the native Android
/// home-screen widget (`ZivybbHomeWidgetProvider`).
class HomeWidgetService {
  const HomeWidgetService._();

  static const _channel = MethodChannel('com.lespa.zivybb/home_widget');

  static Future<void> update({
    required String? title,
    required String? artist,
    required bool isPlaying,
  }) async {
    try {
      if (!Platform.isAndroid) return;
      await _channel.invokeMethod<void>('updateWidget', {
        'title': title,
        'artist': artist,
        'isPlaying': isPlaying,
      });
    } on MissingPluginException {
      // Ignored in unit tests or when no activity channel is attached.
    } on PlatformException {
      // Best-effort home widget sync.
    }
  }
}

