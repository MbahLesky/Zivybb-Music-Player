import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app.dart';
import 'core/services/audio_handler.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // A manually-created container (rather than ProviderScope's own) so the
  // audio handler can be built and registered with AudioService before
  // runApp, while still sharing every provider with the rest of the app.
  final container = ProviderContainer();
  await AudioService.init(
    builder: () => container.read(audioHandlerProvider),
    config: const AudioServiceConfig(
      androidNotificationChannelId: 'com.iamlespa.zivybb.audio',
      androidNotificationChannelName: 'Zivybb playback',
      // Must be a flat monochrome drawable. The default — mipmap/ic_launcher —
      // is an adaptive icon on Android 8+, which SystemUI cannot turn into a
      // status-bar icon: it fails to create the icon and shows no notification
      // at all.
      androidNotificationIcon: 'drawable/ic_notification',
      // Keeps the foreground service alive through pause (rather than the
      // default of stopping it) so resuming playback from the lock screen
      // never hits Android 12+'s ForegroundServiceStartNotAllowedException.
      androidStopForegroundOnPause: false,
    ),
  );

  runApp(
    UncontrolledProviderScope(container: container, child: const ZivybbApp()),
  );
}
