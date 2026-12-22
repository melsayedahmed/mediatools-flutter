import 'package:flutter/services.dart';

import '../core/native.dart';
import 'tools.dart';

/// A file the user chose.
class Media {
  Media(this.uri, this.name, this.size);
  Media.of(Map<Object?, Object?> m) : this(m['uri']! as String, m['name']! as String, (m['size']! as num).toInt());

  final String uri, name;
  final int size;

  /// Filled by [inspect].
  String format = '';
  double? duration;
  int width = 0, height = 0;
  bool still = false;
  Map<Object?, Object?>? video, audio;
  int? bitrate;

  String get kind => Registry.kindOf(format);
  bool get hasPicture => video != null || still || format == 'gif';

  Future<void> inspect() async {
    // Subtitles hold no media: the server reads those.
    if (RegExp(r'\.(srt|vtt)$', caseSensitive: false).hasMatch(name)) {
      format = name.toLowerCase().endsWith('vtt') ? 'vtt' : 'srt';
      return;
    }
    final p = (await Native.call<Map<Object?, Object?>>('probe', {'uri': uri}))!;
    format = p['format']! as String;
    duration = p['duration'] as double?;
    width = p['width']! as int;
    height = p['height']! as int;
    still = p['still'] == true;
    video = p['video'] as Map?;
    audio = p['audio'] as Map?;
    bitrate = (p['bitrate'] as num?)?.toInt();
  }

  static Future<List<Media>> pick(Iterable<String> kinds, {required bool many, required bool gallery}) async {
    final found = await Native.call<List<Object?>>('pick', {'kinds': kinds.toList(), 'many': many, 'from': gallery ? 'gallery' : 'files'});
    return [for (final f in found ?? const []) Media.of(f! as Map)];
  }
}

/// A finished file on the phone.
class Saved {
  Saved(Map<Object?, Object?> m)
      : uri = m['uri']! as String,
        name = m['name']! as String,
        size = (m['size']! as num).toInt(),
        mime = m['mime']! as String,
        kind = m['kind']! as String,
        duration = (m['duration'] as num?)?.toDouble(),
        added = m['added'] == null ? null : DateTime.fromMillisecondsSinceEpoch((m['added']! as num).toInt());

  final String uri, name, mime, kind;
  final int size;
  final double? duration;
  final DateTime? added;

  static Future<List<Saved>> all() async => [for (final f in (await Native.call<List<Object?>>('files'))!) Saved(f! as Map)];

  Future<void> delete() => Native.call<void>('deleteFile', {'uri': uri});
  Future<void> open() => Native.call<void>('view', {'uri': uri, 'mime': mime});
  static Future<void> share(List<Saved> files) => Native.call<void>('share', {'uris': [for (final f in files) f.uri], 'mime': files.length == 1 ? files[0].mime : '*/*'});
}


/// Small previews, made once and then kept for as long as there is room.
abstract final class Thumbs {
  static const _most = 120;
  static final _kept = <String, Future<Uint8List?>>{};

  static Future<Uint8List?> of(String uri, int width) {
    final key = '$uri@$width';
    final found = _kept.remove(key) ?? Native.call<Uint8List>('thumb', {'uri': uri, 'width': width}).catchError((_) => null);
    _kept[key] = found;
    if (_kept.length > _most) _kept.remove(_kept.keys.first);
    return found;
  }
}
