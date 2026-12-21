import 'dart:math' as math;

/// 根据左右声道电平判断是否需要均衡，并给出 mpv 的 `pan` 滤镜参数
class ChannelBalanceDetector {
  static const _window = 10;

  /// 两个声道都低于此电平视为静音，不参与判断
  static const _silenceDb = -50.0;
  static const _floorDb = -90.0;

  /// 自动模式：差值达到 [_enterDb] 才开启，回落到 [_exitDb] 以下才关闭
  static const _enterDb = 6.0;
  static const _exitDb = 3.0;

  /// 差值达到此值视为一侧没有声音：放大只会得到底噪，改为复制有声的一侧
  static const _deadDb = 20.0;

  /// 目标变化小于此值时不重建滤镜
  static const _stepDb = 2.0;

  final List<(double, double)> _samples = [];

  /// 当前按多大的差值（左 - 右，dB）做补偿
  double? _applied;

  String? get filter {
    final diff = _applied;
    if (diff == null) return null;
    if (diff >= _deadDb) return 'pan=args=[stereo|c0=c0|c1=c0]';
    if (diff <= -_deadDb) return 'pan=args=[stereo|c0=c1|c1=c1]';
    // 两侧各补偿一半，总响度基本不变，也不易削波
    final gain = math.pow(10, diff / 40);
    return 'pan=args=[stereo'
        '|c0=${(1 / gain).toStringAsFixed(3)}*c0'
        '|c1=${gain.toStringAsFixed(3)}*c1]';
  }

  void reset() {
    _samples.clear();
    _applied = null;
  }

  /// 解析 astats 输出的电平，静音时为 `-inf`
  static double? parseDb(String value) => switch (value) {
    '' => null,
    '-inf' => _floorDb,
    _ => switch (double.tryParse(value)) {
      final v? when v.isFinite => math.max(v, _floorDb),
      _ => null,
    },
  };

  /// 加入一次采样，[filter] 有变化时返回 true
  bool add(double left, double right, {required bool auto}) {
    if (math.max(left, right) < _silenceDb) return false;
    _samples.add((left, right));
    if (_samples.length > _window) _samples.removeAt(0);
    if (_samples.length < (auto ? 6 : 3)) return false;

    double l = 0, r = 0;
    for (final (a, b) in _samples) {
      l += math.pow(10, a / 10);
      r += math.pow(10, b / 10);
    }
    final diff = 10 * math.log(l / r) / math.ln10;

    final old = filter;
    final bool active;
    if (!auto) {
      active = diff.abs() >= 1;
    } else if (_applied != null) {
      active = diff.abs() >= _exitDb;
    } else {
      // 要求大部分采样偏向同一侧，避免个别很响的单侧音效触发
      final sameSide = _samples
          .where((e) => (e.$1 - e.$2) * diff.sign >= _exitDb)
          .length;
      active = diff.abs() >= _enterDb && sameSide >= _samples.length * 0.8;
    }
    if (!active) {
      _applied = null;
    } else if (_applied == null || (diff - _applied!).abs() >= _stepDb) {
      _applied = diff;
    }
    return filter != old;
  }
}
