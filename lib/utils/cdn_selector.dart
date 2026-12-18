import 'dart:async';
import 'dart:io';

import 'package:PiliPlus/http/browser_ua.dart';
import 'package:PiliPlus/models/common/video/cdn_type.dart';
import 'package:PiliPlus/utils/platform_utils.dart';
import 'package:PiliPlus/utils/video_utils.dart';
import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;

/// 自动择优：用当前视频的真实链接让候选 CDN 竞速，最先下完样本的胜出。
abstract final class CdnSelector {
  /// 部分 CDN 前 8 MB 左右很快，之后明显变慢，样本要大到能越过这一段；
  /// 移动端为节省流量只取 2 MB
  static final sampleSize = (PlatformUtils.isMobile ? 2 : 12) * 1024 * 1024;
  static const raceTimeout = Duration(milliseconds: 2500);
  static const _verifyTimeout = Duration(milliseconds: 1500);
  static const _resultTtl = Duration(minutes: 30);

  /// 测速失败或视频太短、样本不足时，很快重新测
  static const _retryTtl = Duration(minutes: 1);

  /// 接口没有返回时，额外尝试替换的节点
  static const _extraServices = [
    CDNService.cosov,
    CDNService.ali,
    CDNService.cos,
  ];

  static String? _bestHost;
  static DateTime? _expiresAt;
  static Future<void>? _pending;

  static String? get bestHost => _bestHost;

  static void reset([String? host]) {
    _bestHost = host;
    _expiresAt = host == null ? null : DateTime.now().add(_resultTtl);
  }

  /// 在取播放链接之前调用；结果在有效期内复用，失败时沿用备用 URL 规则。
  static Future<void> prepare(Iterable<String> urls) async {
    if (VideoUtils.cdnService != CDNService.auto) return;
    final pending = _pending;
    if (pending != null) return pending;
    final future = _prepare(urls.toList());
    _pending = future;
    try {
      await future;
    } finally {
      _pending = null;
    }
  }

  static Future<void> _prepare(List<String> urls) async {
    final expiresAt = _expiresAt;
    if (expiresAt != null && DateTime.now().isBefore(expiresAt)) {
      final host = _bestHost;
      if (host == null) return;
      final url = resolve(urls);
      if (url == null) return;
      // 接口直接返回的链接签名有效；替换 host 得到的链接先确认可用
      if (urls.contains(url) ||
          (await race([url], size: 1, timeout: _verifyTimeout)).url != null) {
        return;
      }
    }

    final (url: winner, :enough) = await race(candidates(urls));
    _bestHost = winner == null ? null : Uri.parse(winner).host;
    _expiresAt = DateTime.now().add(enough ? _resultTtl : _retryTtl);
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

  /// 同时下载样本，最先完成的胜出；超时则取已下载最多的，全部失败时 url 为 null。
  /// enough 表示结果不是由不足 size 的短文件得出的
  static Future<({String? url, bool enough})> race(
    List<String> urls, {
    int? size,
    Duration timeout = raceTimeout,
  }) async {
    if (urls.isEmpty) return (url: null, enough: false);
    final limit = size ?? sampleSize;
    final client = HttpClient()..connectionTimeout = timeout;
    final completer = Completer<({String? url, bool enough})>();
    final received = List.filled(urls.length, 0);
    var remaining = urls.length;

    void finish(String? url, {bool enough = true}) {
      if (!completer.isCompleted) {
        completer.complete((url: url, enough: url != null && enough));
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
          ..set(HttpHeaders.rangeHeader, 'bytes=0-${limit - 1}');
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
          finish(urls[index], enough: received[index] >= limit);
        }
      } catch (_) {
        // 中途断开的节点不可靠，不参与超时后的比较
        received[index] = 0;
      } finally {
        if (--remaining == 0) finish(leader());
      }
    }

    final timer = Timer(timeout, () => finish(leader()));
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
