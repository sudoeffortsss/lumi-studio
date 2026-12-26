import 'dart:async';

import 'package:beauty_persona/app/data/api_client.dart';
import 'package:beauty_persona/app/screens/full_look_screen.dart';
import 'package:beauty_persona/app/ui/creator_handles_sheet.dart';
import 'package:beauty_persona/app/ui/lumi_top_banner.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

/// Makes the look for as long as the test wants.
class _Server extends ApiClient {
  _Server() : super(baseUrl: '');

  final look = Completer<Map<String, dynamic>>();

  @override
  Future<Map<String, dynamic>> postJson(String path, {Object? body}) =>
      look.future;

  @override
  Future<Map<String, dynamic>> getJson(String path) async => {'_list': []};
}

void main() {
  setUpAll(signInToDemo);

  testWidgets('a tap on "Creating your look" opens the look, once',
      (tester) async {
    await pumpAppWithLook(
      tester,
      server: _Server(),
      page: (_) => const Scaffold(),
    );
    await tester.pump();
    expect(find.byType(FullLookScreen), findsNothing);
    for (var tap = 1; tap <= 2; tap++) {
      await tester.tap(find.byType(LumiCapsule).first);
      await frames(tester);
      expect(find.byType(FullLookScreen, skipOffstage: false), findsOneWidget);
    }
  });

  testWidgets('a look that is on screen is not announced as ready',
      (tester) async {
    final server = _Server();
    await pumpAppWithLook(
      tester,
      server: server,
      page: (_) => const Scaffold(),
    );
    await tester.pump();
    await tester.tap(find.byType(LumiCapsule).first);
    await frames(tester);
    server.look.complete({
      'signed_url': 'https://signed.test/look',
      'generation_id': 'look-1',
    });
    await frames(tester);
    expect(find.byType(FullLookScreen), findsOneWidget);
    expect(find.text('Your look is ready'), findsNothing);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('it does not cover a page that is waiting for something',
      (tester) async {
    await pumpAppWithLook(
      tester,
      server: _Server(),
      page: (_) => const PopScope(canPop: false, child: Scaffold()),
    );
    await tester.pump();
    await tester.tap(find.byType(LumiCapsule).first);
    await frames(tester);
    expect(find.byType(FullLookScreen), findsNothing);
  });

  testWidgets('it does not cover the sheet that is saving a handle',
      (tester) async {
    await pumpAppWithLook(
      tester,
      server: _Server(),
      page: (_) => Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showCreatorHandlesSheet(context),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('open'));
    await frames(tester);
    await tester.enterText(find.byType(TextField).first, 'ava');
    await tester.pump();
    await tester.tap(find.text('Save'));
    await frames(tester);
    await tester.tap(find.byType(LumiCapsule).first);
    await frames(tester);
    expect(find.byType(FullLookScreen), findsNothing);
  });
}
