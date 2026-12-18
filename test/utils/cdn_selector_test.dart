import 'dart:async';
import 'dart:io';

import 'package:PiliPlus/models/common/video/cdn_type.dart';
import 'package:PiliPlus/utils/cdn_selector.dart';
import 'package:PiliPlus/utils/video_utils.dart';
import 'package:flutter_test/flutter_test.dart';

Future<HttpServer> _serve(
  FutureOr<void> Function(HttpResponse response) handler,
) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    // 否则小于 8K 的数据会留在 dart:io 缓冲区，flush 也不发送
    request.response.bufferOutput = false;
    try {
      await handler(request.response);
      await request.response.close();
    } catch (_) {}
  });
  addTearDown(() => server.close(force: true));
  return server;
}

String _url(HttpServer server) => 'http://127.0.0.1:${server.port}/v.m4s';

void main() {
  const cosov =
      'https://upos-sz-mirrorcosov.bilivideo.com/upgcxcode/01/v.m4s?os=cosovbv&upsig=c';
  const akamai =
      'https://upos-hz-mirrorakam.akamaized.net/upgcxcode/01/v.m4s?os=akam&hdnts=exp%3D1';
  const hw =
      'https://upos-sz-mirrorhw.bilivideo.com/upgcxcode/01/v.m4s?os=hw&upsig=h';
  const size = 64 * 1024;

  setUp(() {
    VideoUtils.cdnService = CDNService.auto;
    VideoUtils.disableAudioCDN = false;
    CdnSelector.persist = false;
    CdnSelector.reset();
  });

  test('without a result auto behaves like backupUrl', () {
    expect(VideoUtils.getCdnUrl([akamai, cosov]), akamai);
  });

  test('uses the signed URL of the best host unchanged', () {
    CdnSelector.reset(CDNService.cosov.host);
    expect(VideoUtils.getCdnUrl([akamai, cosov]), cosov);
    CdnSelector.reset(CDNService.akamai.host);
    expect(VideoUtils.getCdnUrl([cosov, akamai]), akamai);
  });

  test('never reuses an Akamai signature on another host', () {
    CdnSelector.reset(CDNService.cosov.host);
    expect(VideoUtils.getCdnUrl([akamai]), akamai);
    expect(CdnSelector.candidates([akamai]), [akamai]);
    expect(
      VideoUtils.getCdnUrl([akamai, hw]),
      Uri.parse(hw).replace(host: CDNService.cosov.host).toString(),
    );
  });

  test('respects disableAudioCDN', () {
    CdnSelector.reset(CDNService.cosov.host);
    VideoUtils.disableAudioCDN = true;
    expect(VideoUtils.getCdnUrl([akamai, cosov], isAudio: true), akamai);
  });

  test('candidates keep API URLs and add known mirrors once', () {
    final hosts = CdnSelector.candidates([
      akamai,
      cosov,
    ]).map((e) => Uri.parse(e).host).toList();
    expect(hosts, [
      CDNService.akamai.host,
      CDNService.cosov.host,
      CDNService.ali.host,
      CDNService.cos.host,
    ]);
  });

  test('race picks throughput over low latency and skips errors', () async {
    final denied = await _serve((r) => r.statusCode = 403);
    final slow = await _serve((r) async {
      for (var i = 0; i < 64; i++) {
        r.add(List.filled(1024, 0));
        await r.flush();
        await Future<void>.delayed(const Duration(milliseconds: 30));
      }
    });
    final fast = await _serve((r) async {
      await Future<void>.delayed(const Duration(milliseconds: 150));
      r.add(List.filled(size, 0));
    });
    expect(
      await CdnSelector.race([
        _url(denied),
        _url(slow),
        _url(fast),
      ], size: size),
      (url: _url(fast), end: RaceEnd.finished),
    );
  });

  test('race returns the leader on timeout and null when all fail', () async {
    final stalled = await _serve((r) => Completer<void>().future);
    final slow = await _serve((r) async {
      r.add(List.filled(1024, 0));
      await r.flush();
      await Completer<void>().future;
    });
    final denied = await _serve((r) => r.statusCode = 403);
    expect(
      await CdnSelector.race(
        [_url(stalled), _url(slow)],
        size: size,
        timeout: const Duration(milliseconds: 500),
      ),
      (url: _url(slow), end: RaceEnd.timeout),
    );
    expect(await CdnSelector.race([_url(denied)], size: size), (
      url: null,
      end: RaceEnd.failed,
    ));
  });

  test('race looks past an initial burst', () async {
    final bursty = await _serve((r) async {
      r.add(List.filled(size ~/ 2, 0));
      await r.flush();
      await Future<void>.delayed(const Duration(seconds: 1));
      r.add(List.filled(size ~/ 2, 0));
    });
    final steady = await _serve((r) async {
      await Future<void>.delayed(const Duration(milliseconds: 200));
      r.add(List.filled(size, 0));
    });
    expect(
      await CdnSelector.race([_url(bursty), _url(steady)], size: size),
      (url: _url(steady), end: RaceEnd.finished),
    );
  });

  test('a timeout leader becomes reliable only after repeated wins', () {
    const leading = (url: akamai, end: RaceEnd.timeout);
    CdnSelector.save(leading);
    expect(CdnSelector.bestHost, CDNService.akamai.host);
    expect(CdnSelector.isReliable, isFalse);
    CdnSelector.save((url: cosov, end: RaceEnd.timeout));
    CdnSelector.save(leading);
    CdnSelector.save(leading);
    expect(CdnSelector.isReliable, isFalse);
    CdnSelector.save(leading);
    expect(CdnSelector.isReliable, isTrue);
  });

  test('a short file never becomes reliable, a finished race does', () {
    for (var i = 0; i < 5; i++) {
      CdnSelector.save((url: akamai, end: RaceEnd.short));
    }
    expect(CdnSelector.isReliable, isFalse);
    CdnSelector.save((url: cosov, end: RaceEnd.finished));
    expect(CdnSelector.isReliable, isTrue);
  });

  test('race samples from the requested offset', () async {
    String? range;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) {
      range = request.headers.value(HttpHeaders.rangeHeader);
      request.response
        ..statusCode = HttpStatus.partialContent
        ..add(List.filled(size, 0))
        ..close();
    });
    await CdnSelector.race([_url(server)], size: size, offset: 1000);
    expect(range, 'bytes=1000-${1000 + size - 1}');
  });

  test('a known host is kept without testing again', () async {
    CdnSelector.reset(CDNService.cosov.host);
    await CdnSelector.prepare([akamai, cosov]);
    expect(CdnSelector.bestHost, CDNService.cosov.host);
  });

  test('a failed retest keeps the host and is rate limited', () async {
    CdnSelector.reset(CDNService.cosov.host);
    expect(await CdnSelector.retest(const []), isFalse);
    expect(CdnSelector.bestHost, CDNService.cosov.host);
    expect(await CdnSelector.retest(const []), isFalse);
  });

  test('a file shorter than the sample is not conclusive', () async {
    final short = await _serve((r) => r.add(List.filled(1024, 0)));
    expect(
      await CdnSelector.race([_url(short)], size: size),
      (url: _url(short), end: RaceEnd.short),
    );
  });
}
