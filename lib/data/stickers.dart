import '../core/native.dart';

/// One sticker of a pack.
class Sticker {
  Sticker(Map<Object?, Object?> m) : file = m['file']! as String, path = m['path']! as String, sound = m['sound'] as String?, emoji = m['emoji']! as String;
  final String file, path, emoji;
  final String? sound;
}

/// A sticker pack, as WhatsApp will see it.
class Pack {
  Pack(Map<Object?, Object?> m)
      : id = m['id']! as String,
        name = m['name']! as String,
        moving = m['moving'] == true,
        added = m['added'] == true,
        items = [for (final i in m['items']! as List) Sticker(i as Map)];

  static const most = 30, least = 3;

  final String id, name;
  final bool moving, added;
  final List<Sticker> items;

  /// The newest first.
  static Future<List<Pack>> all() async => [for (final p in (await Native.call<List<Object?>>('packs'))!) Pack(p! as Map)];

  static Future<String> add({String? pack, required String name, required String sticker, String? sound, required bool moving, required String emoji}) async =>
      (await Native.call<String>('packAdd', {'pack': pack, 'name': name, 'sticker': sticker, 'sound': sound, 'moving': moving, 'emoji': emoji}))!;

  /// True once WhatsApp has it, false if the user said no there.
  static Future<bool> send(String pack) async => await Native.call<String>('packSend', {'pack': pack}) == 'added';

  Future<void> rename(String to) => Native.call<void>('packRename', {'pack': id, 'name': to});
  Future<void> remove(Sticker s) => Native.call<void>('packRemove', {'pack': id, 'file': s.file});
  Future<void> delete() => Native.call<void>('packDelete', {'pack': id});
}

/// Quick to pick from; WhatsApp uses it to find the sticker.
const stickerEmoji = ['😀', '😂', '🤣', '😍', '🥰', '😘', '😎', '🤔', '😮', '😢', '😭', '😡', '😱', '🥳', '😴', '🙄', '👍', '👎', '👏', '🙏', '💪', '❤️', '💔', '🔥', '✨', '🎉', '🌹', '☕', '⚽', '🐱'];
