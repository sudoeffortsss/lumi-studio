import 'package:beauty_persona/app/data/api_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'support.dart';

void main() {
  setUpAll(signInToDemo);

  testWidgets('a deletion that takes a while is not sent twice',
      (tester) async {
    var sent = 0;
    final deleted = http.runWithClient(
      () => ApiClient(baseUrl: 'https://api.test').deleteJson('/api/account'),
      () => MockClient((_) async {
        sent++;
        await Future<void>.delayed(const Duration(seconds: 40));
        return http.Response('{"success": true}', 200);
      }),
    );
    await tester.pump(const Duration(seconds: 41));
    expect(await deleted, {'success': true});
    expect(sent, 1);
  });
}
