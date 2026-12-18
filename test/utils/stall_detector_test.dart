import 'package:PiliPlus/utils/stall_detector.dart';
// ignore: depend_on_referenced_packages
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late int stalls;
  late StallDetector detector;

  void run(void Function(FakeAsync async) body) => fakeAsync((async) {
    stalls = 0;
    detector = StallDetector(() => stalls++);
    body(async);
    detector.cancel();
  });

  test('loading after open or seek is not a stall', () {
    run((async) {
      detector
        ..onJump()
        ..onBuffering(true);
      async.elapse(const Duration(seconds: 3));
      detector.onBuffering(false);
      async.elapse(const Duration(seconds: 10));
      expect(stalls, 0);
    });
  });

  test('loading that never finishes is a stall', () {
    run((async) {
      detector
        ..onJump()
        ..onBuffering(true);
      async.elapse(const Duration(seconds: 5));
      expect(stalls, 1);
    });
  });

  test('buffering in the middle of playback is a stall', () {
    run((async) {
      detector.onJump();
      async.elapse(const Duration(seconds: 30));
      detector.onBuffering(true);
      async.elapse(const Duration(milliseconds: 1100));
      expect(stalls, 1);
    });
  });

  test('a brief hiccup counts only when it repeats', () {
    run((async) {
      detector.onBuffering(true);
      async.elapse(const Duration(milliseconds: 300));
      detector.onBuffering(false);
      async.elapse(const Duration(seconds: 20));
      expect(stalls, 0);
      detector.onBuffering(true);
      async.elapse(const Duration(milliseconds: 10));
      expect(stalls, 1);
    });
  });

  test('duplicate events for one hiccup are not a repeat', () {
    run((async) {
      detector
        ..onBuffering(true)
        ..onBuffering(true);
      async.elapse(const Duration(milliseconds: 300));
      detector.onBuffering(false);
      async.elapse(const Duration(seconds: 5));
      expect(stalls, 0);
    });
  });

  test('seeking during a stall restarts the wait', () {
    run((async) {
      detector.onBuffering(true);
      async.elapse(const Duration(milliseconds: 500));
      detector.onJump();
      async.elapse(const Duration(seconds: 3));
      expect(stalls, 0);
      async.elapse(const Duration(seconds: 2));
      expect(stalls, 1);
    });
  });
}
