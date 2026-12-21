import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:PiliPlus/models/common/channel_balance_mode.dart';
import 'package:PiliPlus/models/common/harsh_mic_mode.dart';
import 'package:PiliPlus/models/video/play/url.dart' show Volume;
import 'package:PiliPlus/utils/channel_balance.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:media_kit/media_kit.dart' show Player;

enum AudioNormalization {
  disable('禁用'),
  // ref https://github.com/KRTirtho/spotube/commit/da10ab2e291d4ba4d3082b9a6ae535639fb8f1b7
  dynaudnorm('预设 dynaudnorm', 'dynaudnorm=g=5:f=250:r=0.9:p=0.5'),
  loudnorm('预设 loudnorm', 'loudnorm=I=-16:LRA=11:TP=-1.5'),
  custom('自定义参数'),
  ;

  final String title;
  final String param;
  const AudioNormalization(this.title, [this.param = '']);

  static String getTitleFromConfig(String config) => switch (config) {
    '0' => disable.title,
    '1' => dynaudnorm.title,
    '2' => loudnorm.title,
    _ => config,
  };

  static String getParamFromConfig(String config) => switch (config) {
    '0' => disable.param,
    '1' => dynaudnorm.param,
    '2' => loudnorm.param,
    _ => config,
  };

  static final loudnormRegExp = RegExp('loudnorm=([^,]+)');

  static String parse(Volume? volume, String param) {
    if (volume != null && volume.isNotEmpty) {
      return param.replaceFirstMapped(
        loudnormRegExp,
        (i) =>
            'loudnorm=${volume.format(
              Map.fromEntries(
                i.group(1)!.split(':').map((item) {
                  final parts = item.split('=');
                  return MapEntry(parts[0].toLowerCase(), num.parse(parts[1]));
                }),
              ),
            )}',
      );
    } else {
      return param.replaceFirst(
        loudnormRegExp,
        AudioNormalization.getParamFromConfig(Pref.fallbackNormalization),
      );
    }
  }
}

mixin AudioNormalizationMixin {
  late final _audioNormalization = Pref.audioNormalization;
  late final enableAudioNormalization =
      Platform.isAndroid && _audioNormalization != '0';
  late final _param = AudioNormalization.getParamFromConfig(
    _audioNormalization,
  );

  static const _kNormalizationKey = 'lavfi-complex';

  Map<String, String>? audioFilterExtras(
    Volume? volume, {
    Map<String, String>? map,
  }) {
    if (!enableAudioNormalization) return map;
    var audioNormalization = AudioNormalization.parse(volume, _param);
    if (audioNormalization.isEmpty) return map;
    audioNormalization = '"[aid1] $audioNormalization [ao]"';
    if (map != null) {
      map[_kNormalizationKey] = audioNormalization;
      return map;
    }
    return {_kNormalizationKey: audioNormalization};
  }

  bool get isLive;

  /// 降噪：afftdn 只压低稳定的底噪（电流声、风扇声）
  static final bool supportDenoise = Platform.isLinux;
  static const _denoiseAf = 'afftdn=nr=20:nf=-40';

  static const _statsLabel = 'pili_stats';
  static const _statsAf =
      '@$_statsLabel:astats=metadata=1:reset=24'
      ':measure_perchannel=RMS_level:measure_overall=none';

  late bool audioDenoise = Pref.audioDenoise;
  late ChannelBalanceMode channelBalance = Pref.channelBalance;
  final _balance = ChannelBalanceDetector();

  /// 只对当前视频生效，不保存：用在正常视频上会损失音质和立体声
  HarshMicMode harshMic = HarshMicMode.disable;

  bool get _balanceEnabled =>
      !isLive && channelBalance != .disable && !harshMic.singleChannel;

  bool get _measureBalance => Platform.isLinux && _balanceEnabled;

  String? _boost;
  String _appliedAf = '';

  /// 所有 af 滤镜统一在这里拼接，避免互相覆盖。直播页没有开关，不启用增强
  void applyAudioFilters(Player? player) {
    if (player == null) return;
    final af = [
      // 统计放在最前，测的始终是均衡前的原始电平
      if (_measureBalance) _statsAf,
      if (audioDenoise && supportDenoise && !isLive) _denoiseAf,
      if (_measureBalance)
        ?_balance.filter
      else if (Platform.isAndroid && _balanceEnabled)
        // 声道不联动，各自归一化到相近响度
        'dynaudnorm=f=250:g=15:n=0',
      if (!isLive && HarshMicMode.supported)
        ?harshMic.af(fullFilters: Platform.isLinux),
      ?_boost,
    ].join(',');
    if (af == _appliedAf) return;
    player.setProperty('af', af);
    _appliedAf = af;
  }

  void onAudioPlayerCreated() => _appliedAf = '';

  void resetChannelBalance() => _balance.reset();

  /// 播放中定时调用。返回 true 表示刚从未均衡变为均衡
  bool sampleChannelBalance(Player player) {
    if (!_measureBalance) return false;
    // 单声道和环绕声不处理，pan 会把环绕声压成立体声
    if (player.getProperty('audio-params/channel-count') != '2') {
      _balance.reset();
      applyAudioFilters(player);
      return false;
    }
    double? level(int channel) => ChannelBalanceDetector.parseDb(
      player.getProperty(
        'af-metadata/$_statsLabel/lavfi.astats.$channel.RMS_level',
      ),
    );
    final left = level(1);
    final right = level(2);
    if (left == null || right == null) return false;
    final wasActive = _balance.filter != null;
    if (!_balance.add(left, right, auto: channelBalance == .auto)) return false;
    applyAudioFilters(player);
    return !wasActive;
  }

  /// mpv 的 volume 属性是三次方曲线（`gain = (volume / 100) ^ 3`），且这层
  /// 增益直接乘在 PCM 样值上：200% 就是 8 倍（+18dB），300% 是 27 倍
  /// （+28.6dB）。B 站音频峰值本就接近满刻度，放大后越过 0dBFS 被硬削波，
  /// 听感就是粗糙、发闷、带毛刺。
  ///
  /// 这里让 mpv 的 volume 恒 <= 100，把 >100% 的增益挪进 af 滤镜链，用
  /// alimiter 自身的 level_in 放大、再限幅在 0dBFS 以内。增益按 mpv 原来的
  /// 三次方曲线换算，听感响度与旧版一致，只是不再破音。
  ///
  /// 只用 alimiter 是因为 Android 版 media_kit 自带的 libmpv 只编进了
  /// alimiter / aresample / equalizer / dynaudnorm / loudnorm 几个音频滤镜，
  /// 没有 libavfilter 的 volume 滤镜，用它会导致整条音频链初始化失败（静音）。
  ///
  /// mpv 的 af 链作用在 lavfi-complex（音频归一化）之后、实际输出之前
  /// （见 mpv 手册 --lavfi-complex 一节），两层互不冲突。
  ///
  /// [volume] 为线性倍数，1.0 即 100%
  Future<void>? setVolumeCapped(Player? player, double volume) {
    assert(volume >= 0);
    if (player == null) return null;
    // 拖动音量时增益连续变化，重建滤镜链开销偏大，
    // 增益按 0.5dB 取整，值未变化时跳过
    _boost = _boostAf(volume);
    applyAudioFilters(player);
    return player.setVolume(_boost == null ? volume * 100 : 100);
  }

  /// [volume] > 1.0 时返回防削波的增益滤镜串，否则返回 null。
  ///
  /// level=0 关闭 alimiter 的自动电平（不做归一化），limit=1 即 0dBFS。
  static String? _boostAf(double volume) {
    if (volume <= 1.0) return null;
    // mpv 的音量是三次方曲线：gain = v^3
    final db = (60 * math.log(volume) / math.ln10 * 2).round() / 2;
    final gain = math.pow(10, db / 20).toDouble();
    return 'alimiter=level_in=${gain.toStringAsFixed(3)}:limit=1:level=0';
  }
}
