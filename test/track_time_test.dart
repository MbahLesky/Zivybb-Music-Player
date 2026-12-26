import 'package:flutter_test/flutter_test.dart';
import 'package:zivybb/core/utils/track_time.dart';

void main() {
  test('shows the hours once there are any', () {
    const long = Duration(hours: 1, minutes: 5, seconds: 9);
    expect(formatTrackTime(long), '1:05:09');
    expect(formatTrackTime(long, padMinutes: true), '1:05:09');
  });

  test('leaves shorter tracks as minutes and seconds', () {
    const short = Duration(minutes: 3, seconds: 5);
    expect(formatTrackTime(short), '3:05');
    expect(formatTrackTime(short, padMinutes: true), '03:05');
    expect(formatTrackTime(Duration.zero), '0:00');
  });
}
