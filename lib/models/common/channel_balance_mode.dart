import 'dart:io' show Platform;

import 'package:PiliPlus/models/common/enum_with_label.dart';

enum ChannelBalanceMode with EnumWithLabel {
  disable('关闭'),
  auto('自动（明显不对称时开启）'),
  enable('开启'),
  ;

  @override
  final String label;
  const ChannelBalanceMode(this.label);

  /// Linux 用系统 libmpv，滤镜齐全。Android 自带的 libmpv 没有 astats / pan，
  /// 读不到声道电平，只能手动开启。其他平台自带库的滤镜未核实，不提供
  static final List<ChannelBalanceMode> supported = Platform.isLinux
      ? values
      : Platform.isAndroid
      ? const [disable, enable]
      : const [];
}
