import 'dart:io' show Platform;

import 'package:PiliPlus/models/common/enum_with_label.dart';

/// 炸麦抑制：削波无法还原，只能避开录爆的声道并压低刺耳的部分
enum HarshMicMode with EnumWithLabel {
  disable('关闭'),
  soften('柔化'),
  left('只用左声道 + 柔化'),
  right('只用右声道 + 柔化'),
  ;

  @override
  final String label;
  const HarshMicMode(this.label);

  static final bool supported = Platform.isLinux || Platform.isAndroid;

  /// 是否只保留一侧声道
  bool get singleChannel => this == left || this == right;

  /// Linux：衰减 2～5kHz 和高频，再压缩过响的部分
  static const _softenAf =
      'equalizer=f=3200:t=o:w=1.6:g=-4,lowpass=f=9000,'
      'acompressor=threshold=0.33:ratio=3:attack=5:release=120:makeup=1.4';

  /// Android 自带的 libmpv 没有 pan / lowpass / acompressor，
  /// 只能用 equalizer 和 alimiter 近似
  static const _softenAfLite =
      'equalizer=f=3200:t=o:w=1.6:g=-4,equalizer=f=10000:t=o:w=1.5:g=-8';

  /// 用覆盖全频段的 equalizer 压掉 [channel]，再混成单声道
  static String _muteAfLite(String channel) =>
      'equalizer=f=1000:t=h:w=90000:g=-90:c=$channel,aresample=ochl=mono';

  String? af({required bool fullFilters}) {
    if (this == disable) return null;
    if (fullFilters) {
      return switch (this) {
        left => 'pan=args=[stereo|c0=c0|c1=c0],$_softenAf',
        right => 'pan=args=[stereo|c0=c1|c1=c1],$_softenAf',
        _ => _softenAf,
      };
    }
    return switch (this) {
      left => '${_muteAfLite('FR')},$_softenAfLite,$_limitMono',
      right => '${_muteAfLite('FL')},$_softenAfLite,$_limitMono',
      _ => '$_softenAfLite,alimiter=limit=0.7:level=0',
    };
  }

  /// 混成单声道会变轻，这里补回来
  static const _limitMono = 'alimiter=level_in=1.6:limit=0.7:level=0';
}
