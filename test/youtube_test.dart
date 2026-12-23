import 'package:flutter_test/flutter_test.dart';
import 'package:mediatools/core/native.dart';
import 'package:mediatools/data/youtube.dart';

Json _stream(String mime, {int? height, int? width, int fps = 30, int size = 1000, int rate = 1000, String url = 'https://r1.googlevideo.com/videoplayback?itag=1', Json more = const {}}) =>
    {'url': url, 'mimeType': mime, 'height': ?height, if (height != null) 'width': width ?? height * 16 ~/ 9, 'fps': fps, 'contentLength': '$size', 'averageBitrate': rate, ...more};

Json _player(List<Json> streams, {Json about = const {}}) => {
      'playabilityStatus': {'status': 'OK'},
      'videoDetails': {'videoId': 'aqz-KE-bpKQ', 'title': 'A clip', 'author': 'Someone', 'lengthSeconds': '65', ...about},
      'streamingData': {'adaptiveFormats': streams},
    };

Matcher _fails(String code) => throwsA(isA<AppError>().having((e) => e.code, 'code', code));

/// The two ways YouTube writes a row of a playlist.
Json _new(String id, String title, List<String> badges, {String type = 'LOCKUP_CONTENT_TYPE_VIDEO'}) => {
      'lockupViewModel': {
        'contentId': id,
        'contentType': type,
        'contentImage': {
          'overlays': [
            {'badges': [for (final b in badges) {'thumbnailBadgeViewModel': {'text': b}}]},
          ],
        },
        'metadata': {'lockupMetadataViewModel': {'title': {'content': title}}},
      },
    };
Json _old(String id, String title, String? seconds) => {
      'playlistVideoRenderer': {'videoId': id, 'title': {'runs': [{'text': title}]}, 'lengthSeconds': ?seconds},
    };

void main() {
  test('finds the video in every kind of link', () {
    for (final link in [
      'https://www.youtube.com/watch?v=aqz-KE-bpKQ&t=3',
      'https://m.youtube.com/watch?list=PLabcdefghij&v=aqz-KE-bpKQ',
      'https://youtu.be/aqz-KE-bpKQ?si=x',
      'https://youtube.com/shorts/aqz-KE-bpKQ',
      'https://www.youtube.com/live/aqz-KE-bpKQ?feature=share',
      'https://www.youtube-nocookie.com/embed/aqz-KE-bpKQ',
    ]) {
      expect(YouTube.idOf(link), 'aqz-KE-bpKQ', reason: link);
    }
    for (final link in ['https://www.youtube.com/@someone', 'https://www.youtube.com/', 'https://youtu.be/', 'https://www.youtube.com/watch?v=../../etc', 'https://www.youtube.com/playlist?list=PLabcdefghij']) {
      expect(YouTube.idOf(link), isNull, reason: link);
    }
  });

  test('offers each size once, in the form most phones play, with its sound', () {
    final link = YouTube.read(_player([
      _stream('video/webm; codecs="vp9"', height: 2160, size: 9000),
      _stream('video/mp4; codecs="av01.0.12M.08"', height: 2160, size: 7000),
      _stream('video/mp4; codecs="av01.0.08M.08"', height: 1080, size: 3000),
      _stream('video/mp4; codecs="avc1.640028"', height: 1080, size: 5000),
      _stream('video/mp4; codecs="avc1.64002a"', height: 1080, fps: 60, size: 6000),
      _stream('video/mp4; codecs="avc1.4d401f"', height: 1280, width: 720, size: 2000),
      _stream('video/mp4; codecs="avc1.4d401f"', height: 1440, size: 1, url: 'https://r1.googlevideo.com/videoplayback?xtags=sr%3D1'),
      _stream('audio/mp4; codecs="mp4a.40.2"', size: 100, rate: 129000),
      _stream('audio/webm; codecs="opus"', size: 120, rate: 140000),
      _stream('audio/webm; codecs="opus"', size: 999, rate: 999000, more: {'isDrc': true}),
      _stream('audio/mp4; codecs="mp4a.40.2"', size: 888, rate: 888000, more: {'audioTrack': {'audioIsDefault': false}}),
    ]));
    expect(link['title'], 'A clip');
    expect(link['duration'], 65);
    final formats = YouTube.formats(link);
    expect({for (final f in formats) f['label']: f['filesize']}, {'2160p': 9100, '1080p': 5100, '1080p60': 6100, '720p': 2100, 'Audio · 140 kbps': 120});
    expect(formats.last['aac'], containsPair('size', 100));
    expect(formats.last['audio'], containsPair('size', 120));
    expect(YouTube.within(link, null)!['label'], '2160p');
    expect(YouTube.within(link, 1000)!['label'], '720p');
    expect(YouTube.within(link, 100)!['label'], '720p');
  });

  test('a video without sound is still offered', () {
    final formats = YouTube.formats(YouTube.read(_player([_stream('video/mp4; codecs="avc1.4d401f"', height: 360)])));
    expect(formats.single['hasAudio'], isFalse);
    expect(formats.single.containsKey('audio'), isFalse);
  });

  test('says why a video can\'t be had', () {
    Json no(String status, String reason) => {'playabilityStatus': {'status': status, 'reason': reason}};
    expect(() => YouTube.read(no('LOGIN_REQUIRED', 'Sign in to confirm you’re not a bot')), _fails('PLATFORM_RATE_LIMITED'));
    expect(() => YouTube.read(no('LOGIN_REQUIRED', 'Sign in to confirm your age')), _fails('LOGIN_REQUIRED'));
    expect(() => YouTube.read(no('LOGIN_REQUIRED', 'This is a private video. Please sign in to verify that you may see it.')), _fails('CONTENT_PRIVATE'));
    expect(() => YouTube.read(no('UNPLAYABLE', 'Join this channel to get access to members-only content')), _fails('LOGIN_REQUIRED'));
    expect(() => YouTube.read(no('ERROR', 'This video is unavailable')), _fails('CONTENT_UNAVAILABLE'));
    expect(() => YouTube.read(no('LIVE_STREAM_OFFLINE', 'Premieres in 2 hours')), _fails('LIVE_NOT_SUPPORTED'));
    expect(() => YouTube.read(_player([_stream('video/mp4; codecs="avc1"', height: 360)], about: {'isLive': true})), _fails('LIVE_NOT_SUPPORTED'));
    expect(() => YouTube.read(_player([_stream('video/mp4; codecs="avc1"', height: 360, more: {'drmFamilies': ['WIDEVINE']})])), _fails('DRM_PROTECTED'));
    expect(() => YouTube.read(_player([])), _fails('OPERATION_NOT_SUPPORTED'));
  });

  test('reads a playlist in both of its looks, and nothing that is only suggested', () {
    final page = {
      'contents': [
        {
          'list': [
            _new('aaaaaaaaaaa', 'One', ['1:02:03']),
            _new('bbbbbbbbbbb', 'Now', ['LIVE']),
            _new('ccccccccccc', 'Short', ['SHORTS']),
            _new('ddddddddddd', '[Private video]', []),
            {
              'continuationItemViewModel': {'continuationCommand': {'innertubeCommand': {'continuationCommand': {'token': 'next'}}}},
            },
          ],
        },
        {'shelf': [_new('PLsomething', 'Another list', ['12 videos'], type: 'LOCKUP_CONTENT_TYPE_PLAYLIST'), _new('zzzzzzzzzzz', 'Suggested', ['3:00'])]},
        {'continuationItemViewModel': {'token': 'wrong'}},
      ],
    };
    final (:rows, :next) = YouTube.rowsOf(page);
    expect(next, 'next');
    expect(rows, [
      {'id': 'aaaaaaaaaaa', 'title': 'One', 'duration': 3723, 'available': true},
      {'id': 'bbbbbbbbbbb', 'title': 'Now', 'duration': null, 'available': false},
      {'id': 'ccccccccccc', 'title': 'Short', 'duration': null, 'available': true},
      {'id': 'ddddddddddd', 'title': null, 'duration': null, 'available': false},
    ]);
    final old = YouTube.rowsOf({
      'contents': [
        _old('aaaaaaaaaaa', 'One', '61'),
        _old('bbbbbbbbbbb', '[Deleted video]', null),
        {'continuationItemRenderer': {'continuationEndpoint': {'continuationCommand': {'token': 'next'}}}},
      ],
    });
    expect(old.next, 'next');
    expect(old.rows.map((r) => (r['duration'], r['available'])), [(61, true), (null, false)]);
    expect(YouTube.rowsOf({'alerts': []}).rows, isEmpty);
  });
}
