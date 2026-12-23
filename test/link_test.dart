import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mediatools/core/i18n.dart';
import 'package:mediatools/core/locales.dart';
import 'package:mediatools/core/settings.dart';
import 'package:mediatools/core/theme.dart';
import 'package:mediatools/data/tools.dart';
import 'package:mediatools/features/link_page.dart';

/// The link page against a small server that answers like the website's API.
void main() {
  late HttpServer server;

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    HttpOverrides.global = null;
    Registry.parse(File('assets/registry.json').readAsStringSync());
    i18n.use('en', jsonDecode(File('assets/i18n/en.json').readAsStringSync()) as Map<String, Object?>);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('mt'), (_) async => null);
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final answer = switch (request.uri.path) {
        '/v1/config' => {
            'platforms': {'tiktok': {'enabled': true}},
            'maxLinkDownloadBytes': 1000,
          },
        '/v1/links/resolve' => {
            'platform': 'tiktok', 'contentType': 'video', 'title': 'A clip', 'author': null, 'thumbnail': null, 'duration': 5,
            'items': [
              {
                'index': 0, 'kind': 'video',
                'formats': [
                  for (final (height, size) in const [(2160, 5000), (1080, 900), (720, 400)]) {'id': '$height', 'kind': 'video', 'label': '${height}p', 'height': height, 'ext': 'mp4', 'filesize': size, 'hasAudio': true},
                ],
              },
            ],
          },
        _ => null,
      };
      request.response
        ..statusCode = answer == null ? 404 : 200
        ..headers.contentType = ContentType.json
        ..write(jsonEncode(answer ?? {'error': {'code': 'CONTENT_UNAVAILABLE'}}));
      await request.response.close();
    });
  });

  tearDown(() async {
    settings.server = null;
    await server.close(force: true);
  });

  /// Real sockets need real time.
  Future<void> until(WidgetTester tester, Finder what) async {
    for (var i = 0; i < 100 && what.evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(what, findsWidgets);
  }

  testWidgets('a server added on the page itself is asked about the link', (tester) async {
    tester.view
      ..physicalSize = const Size(400, 1400)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: themeOf(Brightness.light),
      localizationsDelegates: localeDelegates,
      home: const LinkPage('https://www.tiktok.com/@someone/video/7300000000000000000'),
    ));
    await tester.enterText(find.byType(TextField), 'http://127.0.0.1:${server.port}');
    await tester.tap(find.text(t('server.test')));
    await until(tester, find.text('A clip'));

    // The best a phone can show and the server will fetch, not simply the largest.
    final chosen = tester.widgetList<Semantics>(find.byType(Semantics)).where((s) => s.properties.selected == true && s.properties.inMutuallyExclusiveGroup == true && s.child is! InkWell);
    expect(chosen.map((s) => find.descendant(of: find.byWidget(s), matching: find.text('1080p')).evaluate().length), contains(1));
    await tester.pumpAndSettle();
    // The connection's own clocks (kept open for a while in case of more questions).
    await tester.pump(const Duration(minutes: 2));
  });
}
