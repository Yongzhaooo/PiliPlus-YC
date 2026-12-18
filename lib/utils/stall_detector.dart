import 'dart:async';
import 'dart:ui' show VoidCallback;

/// 从缓冲状态中识别真正的播放卡顿，排除开播和拖动进度后的正常加载
class StallDetector {
  StallDetector(this.onStall);

  static const settleTime = Duration(seconds: 2);
  static const loadingLimit = Duration(seconds: 4);
  static const stallLimit = Duration(seconds: 1);
  static const repeatWindow = Duration(seconds: 60);

  final VoidCallback onStall;

  bool _buffering = false;
  Timer? _pending;
  Timer? _settle;
  Timer? _recent;

  static void _noop() {}

  /// 打开视频或跳转进度时调用
  void onJump() {
    _settle?.cancel();
    _settle = Timer(settleTime, _noop);
    if (_buffering) _schedule(loadingLimit);
  }

  void onBuffering(bool buffering) {
    // 播放器会为同一次缓冲重复发送事件
    if (_buffering == buffering) return;
    _buffering = buffering;
    _pending?.cancel();
    if (!buffering) return;
    if (_settle?.isActive ?? false) {
      _schedule(loadingLimit);
      return;
    }
    final repeated = _recent?.isActive ?? false;
    _recent?.cancel();
    _recent = Timer(repeatWindow, _noop);
    _schedule(repeated ? Duration.zero : stallLimit);
  }

  void _schedule(Duration delay) {
    _pending?.cancel();
    _pending = Timer(delay, onStall);
  }

  void cancel() {
    _buffering = false;
    _pending?.cancel();
    _settle?.cancel();
    _recent?.cancel();
  }
}
