/// Formats a playback time as `m:ss`, or `h:mm:ss` from an hour up.
///
/// [padMinutes] writes `03:05` rather than `3:05`, for a readout that ticks
/// and shouldn't change width as it does.
String formatTrackTime(Duration time, {bool padMinutes = false}) {
  String two(int value) => value.toString().padLeft(2, '0');
  final seconds = two(time.inSeconds.remainder(60));
  final minutes = time.inMinutes.remainder(60);
  if (time.inHours > 0) return '${time.inHours}:${two(minutes)}:$seconds';
  return '${padMinutes ? two(minutes) : minutes}:$seconds';
}
