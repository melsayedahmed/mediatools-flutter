import 'package:flutter/widgets.dart';

import 'i18n.dart';
import 'native.dart';

/// Kept with Android's own small key–value store.
final settings = Settings();

class Settings extends ChangeNotifier {
  Map<Object?, Object?> _all = {};
  String version = '';

  /// What another app shared when it opened this one.
  Map<Object?, Object?>? shared;

  Future<void> load() async {
    final start = await Native.call<Map<Object?, Object?>>('init') ?? const {};
    _all = {...?start['settings'] as Map?};
    version = start['version'] as String? ?? '';
    shared = start['shared'] as Map?;
    final phone = WidgetsBinding.instance.platformDispatcher.locale.languageCode;
    await i18n.load(_all['language'] as String? ?? (phone == 'ar' ? 'ar' : 'en'));
  }

  void _set(String key, String? value) {
    if (value == null) {
      _all.remove(key);
    } else {
      _all[key] = value;
    }
    Native.call<void>('set', {'key': key, 'value': value});
    notifyListeners();
  }

  /// `light`, `dark` or null to follow the phone.
  String? get theme => _all['theme'] as String?;
  set theme(String? v) => _set('theme', v);

  Future<void> setLanguage(String v) async {
    _set('language', v);
    await i18n.load(v);
  }

  /// Address of the API, found by [Server.connect].
  String? get server {
    final v = _all['server'] as String? ?? const String.fromEnvironment('SERVER');
    return v.isEmpty ? null : v;
  }

  set server(String? v) => _set('server', v ?? '');
}
