import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mediatools/core/i18n.dart';
import 'package:mediatools/core/locales.dart';
import 'package:mediatools/core/theme.dart';
import 'package:mediatools/data/tools.dart';
import 'package:mediatools/features/shell.dart';
import 'package:mediatools/widgets/form.dart';

/// Screens at the sizes and settings people really use: nothing may overflow.
void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    Registry.parse(File('assets/registry.json').readAsStringSync());
    for (final (family, file) in const [('MT Sans', 'text-regular'), ('MT Sans', 'text-semibold'), ('Icons', 'icons')]) {
      await (FontLoader(family)..addFont(File('assets/fonts/$file.ttf').readAsBytes().then((b) => ByteData.sublistView(b)))).load();
    }
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('mt'),
      (call) async => switch (call.method) { 'files' || 'packs' => <Object?>[], _ => null },
    );
  });

  Widget app(String language, Widget home, {double scale = 1, Brightness brightness = Brightness.light}) {
    i18n.use(language, jsonDecode(File('assets/i18n/$language.json').readAsStringSync()) as Map<String, Object?>);
    return MaterialApp(
      theme: themeOf(brightness),
      locale: Locale(language),
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: localeDelegates,
      builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)), child: child!),
      home: home,
    );
  }

  void phone(WidgetTester tester, double width) {
    tester.view
      ..physicalSize = Size(width, 780)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  for (final language in I18n.languages) {
    for (final (width, scale) in const [(320.0, 1.0), (412.0, 1.0), (360.0, 1.6), (900.0, 1.0)]) {
      testWidgets('main screens, $language, $width wide, text ×$scale', (tester) async {
        phone(tester, width);
        await tester.pumpWidget(app(language, Shell(key: UniqueKey()), scale: scale));
        await tester.pumpAndSettle();
        expect(Directionality.of(tester.element(find.byType(Shell))), language == 'ar' ? TextDirection.rtl : TextDirection.ltr);
        await tester.drag(find.byType(CustomScrollView), const Offset(0, -2000));
        await tester.pumpAndSettle();
        for (final tab in const ['stickers', 'files', 'settings', 'home']) {
          await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text(t('app.$tab'))));
          await tester.pumpAndSettle();
        }
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('every tool\'s options, all switched on, $language', (tester) async {
      phone(tester, 320);
      for (final tool in Registry.tools) {
        final values = tool.defaults..updateAll((_, v) => v is bool ? true : v);
        await tester.pumpWidget(app(language, Scaffold(body: SingleChildScrollView(key: ValueKey(tool.id), padding: const EdgeInsets.all(16), child: OptionsForm(tool: tool, values: values, onChanged: (_, _) {}))), scale: 1.3, brightness: Brightness.dark));
        await tester.pump();
        expect(tester.takeException(), isNull, reason: tool.id);
      }
    });
  }

  testWidgets('a number keeps the last good value', (tester) async {
    phone(tester, 412);
    final editor = Registry.tool('video-editor');
    final values = editor.defaults
      ..['resize'] = true
      ..['target'] = 'custom';
    final changes = <Object>[];
    await tester.pumpWidget(app('ar', Scaffold(body: SingleChildScrollView(child: OptionsForm(tool: editor, values: values, onChanged: (key, v) => changes.add((key, v)))))));
    final width = find.byType(TextField).first;
    await tester.enterText(width, '٦٤٠');
    await tester.enterText(width, '999999');
    await tester.enterText(width, 'x');
    await tester.pump();
    expect(changes, [('width', 640)]);
  });
}
