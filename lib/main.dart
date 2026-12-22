import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'core/i18n.dart';
import 'core/locales.dart';
import 'core/settings.dart';
import 'core/theme.dart';
import 'data/server.dart';
import 'data/tools.dart';
import 'features/shell.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(_licenses);
  await Future.wait([settings.load(), Registry.load()]);
  runApp(const App());
  unawaited(Server.instance.refresh());
}

Stream<LicenseEntry> _licenses() async* {
  for (final (file, names) in const [('lame', ['LAME']), ('plex', ['IBM Plex Sans']), ('lucide', ['Lucide']), ('apache', ['AndroidX and Media3', 'Kotlin', 'Guava'])]) {
    yield LicenseEntryWithLineBreaks(names, await rootBundle.loadString('assets/licenses/$file.txt', cache: false));
  }
}

class App extends StatelessWidget {
  const App({super.key});

  static final _light = themeOf(Brightness.light);
  static final _dark = themeOf(Brightness.dark);

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([settings, i18n]),
        builder: (context, _) => MaterialApp(
          title: 'MediaTools',
          debugShowCheckedModeBanner: false,
          theme: _light,
          darkTheme: _dark,
          themeMode: switch (settings.theme) { 'light' => ThemeMode.light, 'dark' => ThemeMode.dark, _ => ThemeMode.system },
          locale: i18n.locale,
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: localeDelegates,
          // A new language changes every text on every screen.
          home: Shell(key: ValueKey(i18n.language)),
        ),
      );
}
