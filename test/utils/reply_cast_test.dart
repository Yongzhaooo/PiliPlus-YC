import 'dart:convert' show jsonDecode, jsonEncode;

import 'package:PiliPlus/utils/request_utils.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a freshly posted reply carries the author shown by the card', () {
    final reply = RequestUtils.replyCast(
      // 与接口一致，使用 dynamic 类型的 Map
      jsonDecode(
        jsonEncode({
          'rpid': 1,
          'mid': 2,
          'content': {'message': 'hi', 'members': []},
          'member': {
            'mid': '2',
            'uname': 'name',
            'sex': '男',
            'avatar': 'https://example.com/a.jpg',
            'level_info': {'current_level': 6},
            'vip': {'vipStatus': 1, 'vipType': 2},
            'official_verify': {'type': -1},
            'pendant': {'image': 'https://example.com/p.png'},
            'is_senior_member': 1,
          },
        }),
      ) as Map,
    );
    final author = reply.memberV2;
    expect(author.basic.name, 'name');
    expect(author.basic.face, 'https://example.com/a.jpg');
    expect(author.basic.level.toInt(), 6);
    expect(author.basic.mid.toInt(), 2);
    expect(author.vip.status.toInt(), 1);
    expect(author.vip.type.toInt(), 2);
    expect(author.official.verifyType.toInt(), -1);
    expect(author.senior.isSeniorMember, 1);
    expect(author.garb.pendantImage, 'https://example.com/p.png');
  });
}
