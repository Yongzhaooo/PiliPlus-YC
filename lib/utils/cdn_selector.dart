import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:PiliPlus/http/browser_ua.dart';
import 'package:PiliPlus/models/common/video/cdn_type.dart';
import 'package:PiliPlus/utils/platform_utils.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/video_utils.dart';
import 'package:flutter/foundation.dart'
    show debugPrint, kDebugMode, visibleForTesting;

/// 竞速的结束方式
enum RaceEnd {
  /// 有节点下完整个样本，结果可靠
  finished,

  /// 到时间无人下完，取暂时领先的；可能只是起始段突发速度快
  timeout,

  /// 文件比样本短，测不出持续速度
  short,
  failed,
}

typedef RaceResult = ({String? url, RaceEnd end});

/// 自动择优：用当前视频的真实链接让候选 CDN 竞速，最先下完样本的胜出。
abstract final class CdnSelector {
  /// 部分 CDN 前 8 MB 左右很快，之后明显变慢，样本要大到能越过这一段；
  /// 移动端为节省流量只取 2 MB
  static final sampleSize = (PlatformUtils.isMobile ? 2 : 16) * 1024 * 1024;
  static const raceTimeout = Duration(milliseconds: 2500);
  static const _verifyTimeout = Duration(milliseconds: 1500);

  /// 同一节点连续这么多次超时领先，也视为可靠（网速不足以按时下完样本）
  static const _timeoutWinsNeeded = 3;
  static const _retestInterval = Duration(minutes: 2);

  /// 测速失败或视频太短、样本不足时，很快重新测
  static const _retryTtl = Duration(minutes: 1);

  /// 接口没有返回时，额外尝试替换的节点
  static const _extraServices = [
    CDNService.cosov,
    CDNService.ali,
    CDNService.cos,
  ];

  /// 上次测出的节点，重启后沿用，直到播放卡顿才重测
  static String? _bestHost = GStorage.localCache.get(LocalCacheKey.bestCdnHost);

  /// 结果不可靠时的重测时间，null 表示结果长期有效
  static DateTime? _retryAt;
  static DateTime? _lastRetest;
  static String? _timeoutLeader;
  static int _timeoutWins = 0;
  static Future<void>? _pending;

  static String? get bestHost => _bestHost;

  @visibleForTesting
  static bool get isReliable => _bestHost != null && _retryAt == null;

  @visibleForTesting
  static bool persist = true;

  @visibleForTesting
  static void reset([String? host]) {
    _bestHost = host;
    _retryAt = null;
    _lastRetest = null;
    _timeoutLeader = null;
    _timeoutWins = 0;
  }

  /// 在取播放链接之前调用；测过一次就一直沿用，失败时沿用备用 URL 规则。
  static Future<void> prepare(Iterable<String> urls) =>
      _exclusive(() => _prepare(urls.toList()));

  /// 播放卡顿时调用，从 [offset] 字节处取样重测；返回是否得到新结果
  static Future<bool> retest(Iterable<String> urls, {int offset = 0}) async {
    final last = _lastRetest;
    if (_pending != null ||
        (last != null && DateTime.now().difference(last) < _retestInterval)) {
      return false;
    }
    var updated = false;
    await _exclusive(() async {
      final result = await race(candidates(urls), offset: offset);
      _lastRetest = DateTime.now();
      // 全部失败多半是断网，保留原来的节点
      if (result.url == null) return;
      save(result);
      updated = true;
    });
    return updated;
  }

  static Future<void> _exclusive(Future<void> Function() action) async {
    if (VideoUtils.cdnService != CDNService.auto) return;
    final pending = _pending;
    if (pending != null) return pending;
    final future = action();
    _pending = future;
    try {
      await future;
    } finally {
      _pending = null;
    }
  }

  static Future<void> _prepare(List<String> urls) async {
    final host = _bestHost;
    final retryAt = _retryAt;
    final valid = retryAt == null
        ? host != null
        : DateTime.now().isBefore(retryAt);
    if (valid) {
      if (host == null) return;
      final url = resolve(urls);
      if (url == null) return;
      // 接口直接返回的链接签名有效；替换 host 得到的链接先确认可用
      if (urls.contains(url) ||
          (await race([url], size: 1, timeout: _verifyTimeout)).url != null) {
        return;
      }
    }
    save(await race(candidates(urls)));
  }

  @visibleForTesting
  static void save(RaceResult result) {
    final url = result.url;
    final host = _bestHost = url == null ? null : Uri.parse(url).host;
    var reliable = result.end == RaceEnd.finished;
    if (result.end == RaceEnd.timeout) {
      _timeoutWins = host == _timeoutLeader ? _timeoutWins + 1 : 1;
      _timeoutLeader = host;
      reliable = _timeoutWins >= _timeoutWinsNeeded;
    }
    _retryAt = reliable ? null : DateTime.now().add(_retryTtl);
    if (reliable && persist) {
      GStorage.localCache.put(LocalCacheKey.bestCdnHost, _bestHost);
    }
    if (kDebugMode) debugPrint('CDN auto select: $_bestHost');
  }

  static bool _isAkamai(String url) =>
      Uri.parse(url).host == CDNService.akamai.host;

  /// Akamai 的签名不能用于其他 host，因此只从非 Akamai 链接替换
  static String? _swapSource(Iterable<String> urls) {
    for (final url in urls) {
      if (VideoUtils.isMirrorUrl(url) && !_isAkamai(url)) return url;
    }
    return null;
  }

  static List<String> candidates(Iterable<String> urls) {
    final result = <String, String>{};
    for (final url in urls) {
      if (VideoUtils.isMirrorUrl(url)) {
        result.putIfAbsent(Uri.parse(url).host, () => url);
      }
    }
    final source = _swapSource(urls);
    if (source != null) {
      for (final service in _extraServices) {
        final host = service.host!;
        result.putIfAbsent(
          host,
          () => Uri.parse(source).replace(host: host).toString(),
        );
      }
    }
    return result.values.toList();
  }

  /// 返回最优节点的链接；没有结果或无法安全替换时返回 null
  static String? resolve(Iterable<String> urls) {
    final host = _bestHost;
    if (host == null) return null;
    for (final url in urls) {
      if (VideoUtils.isMirrorUrl(url) && Uri.parse(url).host == host) {
        return url;
      }
    }
    if (host == CDNService.akamai.host) return null;
    final source = _swapSource(urls);
    return source == null
        ? null
        : Uri.parse(source).replace(host: host).toString();
  }

  /// 同时下载样本，最先完成的胜出；超时则取已下载最多的，全部失败时 url 为 null
  static Future<RaceResult> race(
    List<String> urls, {
    int? size,
    int offset = 0,
    Duration timeout = raceTimeout,
  }) async {
    if (urls.isEmpty) return (url: null, end: RaceEnd.failed);
    final limit = size ?? sampleSize;
    // 主 isolate 要兼顾界面，接收速度不足以区分快的节点
    return Isolate.run(() => _race(urls, limit, offset, timeout));
  }

  static Future<RaceResult> _race(
    List<String> urls,
    int limit,
    int offset,
    Duration timeout,
  ) async {
    final client = HttpClient()..connectionTimeout = timeout;
    final completer = Completer<RaceResult>();
    final received = List.filled(urls.length, 0);
    var remaining = urls.length;

    void finish(String? url, RaceEnd end) {
      if (!completer.isCompleted) {
        completer.complete((url: url, end: url == null ? RaceEnd.failed : end));
      }
    }

    String? leader() {
      var best = -1;
      for (var i = 0; i < received.length; i++) {
        if (received[i] > 0 && (best < 0 || received[i] > received[best])) {
          best = i;
        }
      }
      return best < 0 ? null : urls[best];
    }

    Future<void> probe(int index) async {
      try {
        final request = await client.getUrl(Uri.parse(urls[index]));
        request.headers
          ..set(HttpHeaders.userAgentHeader, BrowserUa.pc)
          ..set(HttpHeaders.refererHeader, 'https://www.bilibili.com')
          ..set(HttpHeaders.rangeHeader, 'bytes=$offset-${offset + limit - 1}');
        final response = await request.close();
        if (response.statusCode != HttpStatus.ok &&
            response.statusCode != HttpStatus.partialContent) {
          return;
        }
        await for (final chunk in response) {
          if (completer.isCompleted) return;
          received[index] += chunk.length;
          if (received[index] >= limit) break;
        }
        if (received[index] > 0) {
          finish(
            urls[index],
            received[index] >= limit ? RaceEnd.finished : RaceEnd.short,
          );
        }
      } catch (_) {
        // 中途断开的节点不可靠，不参与超时后的比较
        received[index] = 0;
      } finally {
        if (--remaining == 0) finish(leader(), RaceEnd.timeout);
      }
    }

    final timer = Timer(timeout, () => finish(leader(), RaceEnd.timeout));
    for (var i = 0; i < urls.length; i++) {
      unawaited(probe(i));
    }
    try {
      return await completer.future;
    } finally {
      timer.cancel();
      client.close(force: true);
    }
  }
}
