import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:streeteye_test/services/auth/api_session.dart';

void main() {
  test('A debug token gives the user id from its sub claim', () async {
    String part(Object json) => base64Url.encode(utf8.encode(jsonEncode(json))).replaceAll('=', '');
    final token = '${part({'alg': 'ES256'})}.${part({'sub': 'user-a', 'exp': 1})}.signature';

    final session = await FixedTokenSessionProvider.fromJwt(token)!.current();
    expect(session!.userId, 'user-a');
    expect(session.accessToken, token);
    expect(FixedTokenSessionProvider.fromJwt(''), isNull);
    expect(FixedTokenSessionProvider.fromJwt('a.b.c'), isNull);
    expect(FixedTokenSessionProvider.fromJwt('${part({'alg': 'ES256'})}.${part({'exp': 1})}.s'), isNull);
  });
}
