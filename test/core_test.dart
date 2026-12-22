import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Rect;

import 'package:flutter_test/flutter_test.dart';
import 'package:mediatools/core/format.dart';
import 'package:mediatools/core/i18n.dart';
import 'package:mediatools/core/icons.dart';
import 'package:mediatools/data/server.dart';
import 'package:mediatools/data/tools.dart';
import 'package:mediatools/features/link_page.dart';
import 'package:mediatools/features/tool_page.dart';

Map<String, Object?> texts(String language) => jsonDecode(File('assets/i18n/$language.json').readAsStringSync()) as Map<String, Object?>;

/// Every path to a text.
Set<String> keys(Map<String, Object?> m, [String at = '']) => {
      for (final MapEntry(:key, :value) in m.entries)
        if (value is Map<String, Object?>) ...keys(value, '$at$key.') else '$at$key',
    };

void main() {
  setUpAll(() => Registry.parse(File('assets/registry.json').readAsStringSync()));

  group('texts', () {
    test('both languages have the same ones', () => expect(keys(texts('ar')), keys(texts('en'))));

    test('every text the code asks for exists', () {
      final known = keys(texts('ar'));
      final asked = <String>{};
      for (final f in Directory('lib').listSync(recursive: true).whereType<File>()) {
        for (final m in RegExp(r"'((?:app|home|tool|server|pack|files|settings|validation|downloader|playlist|mediaInfo|contentTypes|units)\.[A-Za-z.]+)'").allMatches(f.readAsStringSync())) {
          asked.add(m[1]!);
        }
      }
      expect(asked.length, greaterThan(100));
      expect(asked.where((k) => !k.endsWith('.dart')).toSet().difference(known), isEmpty);
    });

    test('every tool, option and choice has its words and icon', () {
      for (final language in I18n.languages) {
        i18n.use(language, texts(language));
        for (final tool in Registry.tools) {
          expect(i18n.find('tools.${tool.id}.title'), isNotNull);
          expect(i18n.find('tools.${tool.id}.short'), isNotNull);
          expect(I.byName[tool.icon], isNotNull, reason: tool.icon);
          for (final f in tool.fields) {
            expect(i18n.find('fields.${f.key}.label'), isNotNull, reason: f.key);
            if (f.icon != null) expect(I.byName[f.icon], isNotNull, reason: f.icon);
            if (f.unit != null) expect(i18n.find('units.${f.unit}'), isNotNull, reason: f.unit);
            for (final o in f.options) {
              expect(o.label ?? i18n.find('fields.${f.key}.options.${o.value}'), isNotNull, reason: '${f.key} ${o.value}');
            }
          }
        }
      }
    });

    test('counting in Arabic', () {
      const m = '{count, plural, one {واحد} two {اثنان} few {# قليلة} many {# كثيرًا} other {# غير}}';
      String say(int n) => I18n.format(m, {'count': n}, 'ar');
      expect([1, 2, 3, 10, 11, 99, 100, 103].map(say), ['واحد', 'اثنان', '3 قليلة', '10 قليلة', '11 كثيرًا', '99 كثيرًا', '100 غير', '103 قليلة']);
      expect(I18n.format('{a} of {b}', {'a': 1, 'b': 'x'}, 'en'), '1 of x');
      expect(I18n.format('{n, plural, one {# file by {who}} other {# files by {who}}}', {'n': 2, 'who': 'me'}, 'en'), '2 files by me');
    });
  });

  group('numbers', () {
    test('time both ways', () {
      expect([0.0, 9.96, 75.0, 3675.0].map(Fmt.time), ['0:00', '0:09', '1:15', '1:01:15']);
      expect(Fmt.time(75.5, tenths: true), '1:15.5');
      expect(Fmt.time(59.99, tenths: true), '1:00');
      expect(['90', '1:30', '1:01:30.5', '٠١:٣٠', '١٫٥'].map(Fmt.parseTime), [90, 90, 3690.5, 90, 1.5]);
      expect(['', 'x', '1:75', '-3', '1:2:3:4', '1.5:20', 'NaN'].map(Fmt.parseTime), everyElement(isNull));
    });

    test('sizes', () => expect([999, 2048, 5 * 1024 * 1024, 300 * 1024 * 1024, 3 * 1024 * 1024 * 1024].map(Fmt.size), ['999 B', '2 KB', '5.0 MB', '300 MB', '3.00 GB']));
  });

  group('forms', () {
    test('a hidden choice hides what hangs on it and goes back to its default', () {
      final editor = Registry.tool('video-editor');
      final v = editor.defaults..['trimEnd'] = 3;
      expect(editor.visible(editor.fields.firstWhere((f) => f.key == 'trimEnd'), v), isFalse);
      expect(editor.clean(v)['trimEnd'], 10);
      v['trim'] = true;
      expect(editor.clean(v)['trimEnd'], 3);
    });

    test('mistakes are caught before the work starts', () {
      final editor = Registry.tool('video-editor');
      String? issue(Map<String, Object> change, [int files = 1]) => editor.check({...editor.defaults, ...change}, files)?.issue;
      expect(issue({}), 'nothingToDo');
      expect(issue({}, 2), isNull);
      expect(issue({'format': 'webm'}), isNull);
      expect(issue({'mute': true}), isNull);
      expect(issue({'trim': true, 'trimStart': 5, 'trimEnd': 5}), 'endAfterStart');
      expect(issue({'cut': true, 'cutStart': 4, 'cutEnd': 2}), 'endAfterStart');
      expect(issue({'trim': true, 'trimStart': 1, 'trimEnd': 5, 'cut': true, 'cutStart': 0, 'cutEnd': 6}), 'nothingLeft');
    });

    test('only what a phone cannot do goes to the server', () {
      expect({for (final x in Registry.tools) if (x.needsServer(x.defaults)) x.id}, {'video-to-text', 'auto-subtitles', 'subtitle-translator'});
      final converter = Registry.tool('video-converter');
      expect([for (final f in const ['mp4', 'mov', 'webm', 'mkv', 'avi', 'gif']) if (converter.needsServer({...converter.defaults, 'format': f})) f], ['mkv', 'avi']);
    });

    test('the crop shown is the crop made', () {
      Rect at(String aspect, String anchor, int w, int h) => cropFrame({'aspect': aspect, 'anchor': anchor}, w, h);
      expect(at('1:1', 'center', 200, 100), const Rect.fromLTRB(.25, 0, .75, 1));
      expect(at('1:1', 'end', 100, 200), const Rect.fromLTRB(0, .5, 1, 1));
      expect(at('16:9', 'start', 160, 90), const Rect.fromLTRB(0, 0, 1, 1));
      expect(cropFrame({'aspect': 'custom', 'cropX': 50, 'cropY': 10, 'cropWidth': 100, 'cropHeight': 40}, 100, 100), const Rect.fromLTRB(.5, .1, 1, .5));
    });
  });

  group('links', () {
    test('found in what other apps share', () {
      String? id(String text) => Registry.platformOf(text)?.platform.id;
      expect(id('شاهد هذا https://vm.tiktok.com/ZM123/ رائع'), 'tiktok');
      expect(id('instagram.com/reel/abc'), 'instagram');
      expect(id('https://m.facebook.com/watch?v=1'), 'facebook');
      expect(id('https://youtu.be/abc?si=1'), 'youtube');
    });

    test('look-alikes are not', () {
      for (final text in ['https://tiktok.com.evil.example/x', 'https://nottiktok.com/x', 'https://user:pw@tiktok.com/x', 'https://example.com/?u=tiktok.com', 'hello', '']) {
        expect(Registry.platformOf(text), isNull, reason: text);
      }
    });

    test('playlists', () {
      expect(playlistOf('https://www.youtube.com/playlist?list=PLabcdefghij'), 'PLabcdefghij');
      expect(playlistOf('https://www.youtube.com/watch?v=abc&list=PLabcdefghij'), 'PLabcdefghij');
      expect(playlistOf('https://www.youtube.com/watch?v=abc&list=RDabcdefghij'), isNull);
      expect(playlistOf('https://www.tiktok.com/x?list=PLabcdefghij'), isNull);
    });

    test('plain http is for the own network only', () {
      bool ok(String u) => Server.isAllowed(Uri.parse(u));
      expect(['https://media.example.com', 'http://192.168.1.10:4000', 'http://10.0.2.2:4000', 'http://172.20.0.5', 'http://localhost:4000'].map(ok), everyElement(isTrue));
      expect(['http://media.example.com', 'http://8.8.8.8', 'http://172.32.0.1', 'ftp://192.168.1.1', 'https://a:b@x.com', 'file:///etc/hosts'].map(ok), everyElement(isFalse));
    });
  });
}
