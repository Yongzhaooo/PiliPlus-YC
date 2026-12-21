import 'package:PiliPlus/utils/channel_balance.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late ChannelBalanceDetector detector;
  setUp(() => detector = ChannelBalanceDetector());

  void feed(double l, double r, {int times = 10, bool auto = true}) {
    for (int i = 0; i < times; i++) {
      detector.add(l, r, auto: auto);
    }
  }

  test('auto stays off for ordinary stereo', () {
    feed(-20, -23);
    expect(detector.filter, isNull);
  });

  test('auto needs a sustained difference', () {
    feed(-32, -20, times: 5);
    expect(detector.filter, isNull);
    feed(-32, -20, times: 1);
    // 右侧响 12dB：左 +6dB，右 -6dB
    expect(detector.filter, 'pan=args=[stereo|c0=1.995*c0|c1=0.501*c1]');
  });

  test('a few loud one-sided effects do not trigger auto', () {
    feed(-30, -30, times: 7);
    feed(-5, -30, times: 3);
    expect(detector.filter, isNull);
  });

  test('silence is ignored', () {
    feed(-90, -60);
    expect(detector.filter, isNull);
  });

  test('a dead channel is replaced by the other one', () {
    feed(-20, ChannelBalanceDetector.parseDb('-inf')!);
    expect(detector.filter, 'pan=args=[stereo|c0=c0|c1=c0]');
  });

  test('auto turns off once the channels match again', () {
    feed(-20, -30);
    expect(detector.filter, isNotNull);
    feed(-20, -21);
    expect(detector.filter, isNull);
  });

  test('manual mode corrects small differences', () {
    feed(-20, -23, auto: false);
    expect(detector.filter, isNotNull);
  });

  test('parseDb', () {
    expect(ChannelBalanceDetector.parseDb(''), isNull);
    expect(ChannelBalanceDetector.parseDb('nan'), isNull);
    expect(ChannelBalanceDetector.parseDb('-32.837700'), -32.8377);
  });
}
