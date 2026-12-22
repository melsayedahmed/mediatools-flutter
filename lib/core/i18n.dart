import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// The app's texts, shared with the website (tool/sync.ts).
final i18n = I18n();

/// Text by its path, e.g. `t('tool.start')`.
String t(String key, [Map<String, Object> args = const {}]) => i18n.text(key, args);

class I18n extends ChangeNotifier {
  static const languages = ['ar', 'en'];

  Map<String, Object?> _all = const {};
  String _language = 'ar';

  String get language => _language;
  Locale get locale => Locale(_language);
  bool get isArabic => _language == 'ar';

  Future<void> load(String language) async {
    _language = languages.contains(language) ? language : 'en';
    _all = jsonDecode(await rootBundle.loadString('assets/i18n/$_language.json', cache: false)) as Map<String, Object?>;
    notifyListeners();
  }

  /// For tests.
  void use(String language, Map<String, Object?> texts) {
    _language = language;
    _all = texts;
  }

  String? find(String key) {
    Object? at = _all;
    for (final part in key.split('.')) {
      if (at is! Map) return null;
      at = at[part];
    }
    return at is String ? at : null;
  }

  String text(String key, [Map<String, Object> args = const {}]) {
    final found = find(key);
    assert(found != null, 'no text for $key in $_language');
    return found == null ? key : format(found, args, _language);
  }

  /// `{name}` and `{count, plural, one {…} other {# …}}`, the parts of ICU messages the texts use.
  static String format(String message, Map<String, Object> args, String language) {
    if (!message.contains('{')) return message;
    final out = StringBuffer();
    var i = 0;
    while (i < message.length) {
      final c = message[i];
      if (c != '{') {
        out.write(c);
        i++;
        continue;
      }
      final end = _closing(message, i);
      final inside = message.substring(i + 1, end);
      i = end + 1;
      final comma = inside.indexOf(',');
      if (comma < 0) {
        out.write(args[inside.trim()] ?? '');
        continue;
      }
      final value = num.tryParse('${args[inside.substring(0, comma).trim()]}') ?? 0;
      final forms = _forms(inside.substring(inside.indexOf(',', comma + 1) + 1));
      final chosen = forms['=$value'] ?? forms[plural(value, language)] ?? forms['other'] ?? '';
      out.write(format(chosen.replaceAll('#', '$value'), args, language));
    }
    return out.toString();
  }

  static int _closing(String s, int open) {
    var depth = 0;
    for (var i = open; i < s.length; i++) {
      if (s[i] == '{') depth++;
      if (s[i] == '}' && --depth == 0) return i;
    }
    return s.length - 1;
  }

  static Map<String, String> _forms(String s) {
    final forms = <String, String>{};
    var i = 0;
    while (true) {
      final open = s.indexOf('{', i);
      if (open < 0) return forms;
      final close = _closing(s, open);
      forms[s.substring(i, open).trim()] = s.substring(open + 1, close);
      i = close + 1;
    }
  }

  /// Which form a number takes (Unicode CLDR).
  static String plural(num n, String language) {
    if (language != 'ar') return n == 1 ? 'one' : 'other';
    if (n == 0) return 'zero';
    if (n == 1) return 'one';
    if (n == 2) return 'two';
    final rest = n % 100;
    if (rest >= 3 && rest <= 10) return 'few';
    if (rest >= 11 && rest <= 99) return 'many';
    return 'other';
  }
}
