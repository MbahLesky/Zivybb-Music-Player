/// Formats a track [duration] for display: `H:MM:SS` when 1 hour or longer,
/// and `MM:SS` (or `M:SS` when [padMinutes] is false) otherwise.
String formatTrackDuration(Duration duration, {bool padMinutes = true}) {
  final safe = duration.isNegative ? Duration.zero : duration;
  final hours = safe.inHours;
  final minutes = safe.inMinutes.remainder(60);
  final seconds = safe.inSeconds.remainder(60).toString().padLeft(2, '0');
  if (hours > 0) {
    final paddedMinutes = minutes.toString().padLeft(2, '0');
    return '$hours:$paddedMinutes:$seconds';
  }
  final formattedMinutes = padMinutes
      ? minutes.toString().padLeft(2, '0')
      : '$minutes';
  return '$formattedMinutes:$seconds';
}
