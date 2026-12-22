import 'dart:convert';

import 'package:flutter/services.dart';

typedef Values = Map<String, Object>;

/// One option of a tool's form, as declared on the website (packages/shared/src/fields.ts).
class Field {
  Field(Map<String, Object?> j)
      : key = j['key']! as String,
        type = j['type']! as String,
        initial = j['default']!,
        group = j['group'] as String?,
        icon = j['icon'] as String?,
        half = j['half'] == true,
        segmented = j['segmented'] == true,
        slider = j['slider'] == true,
        role = j['role'] as String?,
        onlyFor = j['onlyFor'] as String?,
        unit = j['unit'] as String?,
        min = (j['min'] as num?)?.toDouble() ?? 0,
        max = (j['max'] as num?)?.toDouble() ?? 0,
        step = (j['step'] as num?)?.toDouble() ?? 1,
        options = [for (final o in (j['options'] as List? ?? const []).cast<Map<String, Object?>>()) (value: o['value']! as String, label: o['label'] as String?)],
        dependsOn = (j['visibleWhen'] as Map?)?['field'] as String?,
        dependsOnValues = ((j['visibleWhen'] as Map?)?['equals'] as List?)?.cast<Object>() ?? const [];

  final String key, type;
  final Object initial;
  final String? group, icon, role, onlyFor, unit, dependsOn;
  final bool half, segmented, slider;
  final double min, max, step;
  final List<({String value, String? label})> options;
  final List<Object> dependsOnValues;
}

class Tool {
  Tool(Map<String, Object?> j)
      : id = j['id']! as String,
        icon = j['icon']! as String,
        categories = (j['categories']! as List).cast(),
        ai = j['ai'] as String?,
        instant = j['instant'] == true,
        formats = (j['formats']! as List).cast<String>(),
        minFiles = j['minFiles']! as int,
        maxFiles = j['maxFiles']! as int,
        fields = [for (final f in j['fields']! as List) Field(f as Map<String, Object?>)];

  final String id, icon;
  final List<String> categories, formats;
  final String? ai;
  final bool instant;
  final int minFiles, maxFiles;
  final List<Field> fields;

  late final Set<String> kinds = {for (final f in formats) Registry.kindOf(f)};

  Values get defaults => {for (final f in fields) f.key: f.initial};

  /// A field shows only while the one that controls it shows too.
  bool visible(Field f, Values v, {bool moving = true, bool video = true}) {
    if (f.onlyFor == 'moving' && !moving || f.onlyFor == 'video' && !video) return false;
    if (f.dependsOn == null) return true;
    final parent = fields.where((p) => p.key == f.dependsOn).firstOrNull;
    if (parent != null && !visible(parent, v, moving: moving, video: video)) return false;
    return f.dependsOnValues.contains(v[f.dependsOn]);
  }

  /// Only what is on screen counts; the rest keeps its default.
  Values clean(Values v) => {for (final f in fields) f.key: visible(f, v) ? v[f.key] ?? f.initial : f.initial};

  static const edits = ['trim', 'cut', 'crop', 'rotate', 'resize', 'changeSpeed', 'mute'];

  /// What is wrong with the form: a field (or `_` for all of it) and a key under `validation`.
  ({String field, String issue})? check(Values v, int files) {
    double n(String key) => (v[key]! as num).toDouble();
    if (id == 'video-editor') {
      final trim = v['trim'] == true, cut = v['cut'] == true;
      if (trim && n('trimEnd') <= n('trimStart')) return (field: 'trimEnd', issue: 'endAfterStart');
      if (cut && n('cutEnd') <= n('cutStart')) return (field: 'cutEnd', issue: 'endAfterStart');
      if (trim && cut && n('cutStart') <= n('trimStart') && n('cutEnd') >= n('trimEnd')) return (field: 'cutEnd', issue: 'nothingLeft');
      if (!edits.any((e) => v[e] == true) && v['format'] == 'original' && files < 2) return (field: '_', issue: 'nothingToDo');
    }
    return null;
  }

  /// Formats Android can't write, speech recognition and translation are the server's work.
  bool needsServer(Values v) => ai != null || const {'mkv', 'avi'}.contains(v['format']);
}

class Platform {
  Platform(Map<String, Object?> j)
      : id = j['id']! as String,
        name = j['name']! as String,
        domains = (j['domains']! as List).cast(),
        color = int.parse((j['color']! as String).substring(1), radix: 16) | 0xFF000000;

  final String id, name;
  final List<String> domains;
  final int color;
}

abstract final class Registry {
  static late final List<Tool> tools;
  static late final List<Platform> platforms;
  static late final List<int> heights;
  static late final Map<String, ({String kind, String label})> formats;

  static Future<void> load() async => parse(await rootBundle.loadString('assets/registry.json', cache: false));

  static void parse(String text) {
    final j = jsonDecode(text) as Map<String, Object?>;
    formats = {
      for (final MapEntry(:key, :value) in (j['formats']! as Map<String, Object?>).entries)
        key: (kind: (value! as Map)['kind'] as String, label: (value as Map)['label'] as String),
    };
    tools = [for (final x in j['tools']! as List) Tool(x as Map<String, Object?>)];
    platforms = [for (final x in j['platforms']! as List) Platform(x as Map<String, Object?>)];
    heights = (j['heights']! as List).cast();
  }

  static Tool tool(String id) => tools.firstWhere((x) => x.id == id);

  /// GIFs move, but people keep them with their pictures.
  static String kindOf(String format) => formats[format]?.kind ?? 'text';

  static String label(String format) => formats[format]?.label ?? format.toUpperCase();

  /// The platform a link belongs to; the server checks it again properly.
  static ({Platform platform, String url})? platformOf(String text) {
    final link = RegExp(r'(?<![\w@.-])(https?://)?([\w-]+\.)+[a-z]{2,}(/\S*)?', caseSensitive: false).allMatches(text).map((m) => m[0]!);
    for (final found in link) {
      final uri = Uri.tryParse(found.startsWith('http') ? found : 'https://$found');
      if (uri == null || uri.userInfo.isNotEmpty) continue;
      final host = uri.host.toLowerCase();
      for (final p in platforms) {
        if (p.domains.any((d) => host == d || host.endsWith('.$d'))) return (platform: p, url: uri.replace(scheme: 'https').removeFragment().toString());
      }
    }
    return null;
  }
}
