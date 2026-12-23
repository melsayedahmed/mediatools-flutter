import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import '../core/native.dart';

typedef Json = Map<String, Object?>;

/// Public YouTube videos and playlists, read by the phone itself. YouTube turns
/// most servers away, whatever they ask for, but not people's own connections.
///
/// The answers have the shape of the website's API, so one page shows both.
/// Nothing is signed in to and no check is worked around: when YouTube says no,
/// that is the answer. It is asked the way yt-dlp asks by default when it has no
/// script engine; if YouTube stops answering, compare [_page], [_apple] and
/// [_kids] with INNERTUBE_CLIENTS in yt-dlp's `youtube/_base.py`.
abstract final class YouTube {
  static const _safari = 'Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15';
  static const _page = (number: 1, agent: _safari, about: {'clientName': 'WEB', 'clientVersion': '2.20260708.05.00'});
  static const _apple = (
    number: 101,
    agent: _safari,
    about: {'clientName': 'VISIONOS', 'clientVersion': '1.02', 'deviceMake': 'Apple', 'deviceModel': 'RealityDevice17,1', 'osName': 'visionOS', 'osVersion': '26.5.23O471'},
  );

  /// Videos made for children are not offered to the one above.
  static const _kids = (
    number: 92,
    agent: 'com.google.ios.youtubeproducer/0.147.945 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)',
    about: {'clientName': 'IOS_PRODUCER', 'clientVersion': '0.147.945', 'deviceMake': 'Apple', 'deviceModel': 'iPhone16,2', 'osName': 'iPhone', 'osVersion': '18.3.2.22D82'},
  );

  /// Longer playlists are listed up to here, and this many are downloaded at a time. Same as the website.
  static const mostListed = 1000, mostAtOnce = 50;

  static final _http = HttpClient()..connectionTimeout = const Duration(seconds: 15);

  static final _id = RegExp(r'^[\w-]{11}$');

  /// The video a link is about, or null for a channel, a search and the like.
  static String? idOf(String url) {
    final u = Uri.parse(url);
    final path = u.pathSegments.where((s) => s.isNotEmpty).toList();
    final id = u.host.endsWith('youtu.be')
        ? path.firstOrNull
        : path.length > 1 && const {'shorts', 'live', 'embed', 'v'}.contains(path.first)
            ? path[1]
            : u.queryParameters['v'];
    return id != null && _id.hasMatch(id) ? id : null;
  }

  /// What a video link holds, like the API's `/links/resolve`.
  static Future<Json> video(String url) async {
    final id = idOf(url);
    if (id == null) throw const AppError('CONTENT_UNAVAILABLE', 'no video in the link');
    // The page comes first, as for anyone who opens the link: it says who is asking in the next step.
    final page = await _ask(Uri.https('www.youtube.com', '/watch', {'v': id, 'hl': 'en'}), _safari);
    final visitor = RegExp(r'"VISITOR_DATA":"([^"]+)"').firstMatch(page)?[1];
    var by = _apple;
    var said = await _api('player', by, {'videoId': id, 'contentCheckOk': true, 'racyCheckOk': true}, visitor);
    if (const {'UNPLAYABLE', 'ERROR'}.contains(_status(said)) && page.contains('made for kids')) {
      by = _kids;
      said = await _api('player', by, {'videoId': id, 'contentCheckOk': true, 'racyCheckOk': true}, visitor);
    }
    return {...read(said), 'contentType': url.contains('/shorts/') ? 'short' : 'video', 'agent': by.agent};
  }

  static Object? _status(Json player) => (player['playabilityStatus'] as Map?)?['status'];

  /// Turn YouTube's answer about a video into qualities to choose from, or into the reason there are none.
  static Json read(Json player) {
    final about = player['videoDetails'] as Map? ?? const {};
    if (_status(player) != 'OK') {
      final why = '${(player['playabilityStatus'] as Map?)?['reason'] ?? ''}'.toLowerCase();
      bool says(String word) => why.contains(word);
      throw AppError(
        switch (_status(player)) {
          // About the connection, not about the video.
          _ when says('not a bot') => 'PLATFORM_RATE_LIMITED',
          _ when says('private') => 'CONTENT_PRIVATE',
          'LIVE_STREAM_OFFLINE' => 'LIVE_NOT_SUPPORTED',
          'LOGIN_REQUIRED' || 'AGE_CHECK_REQUIRED' || 'AGE_VERIFICATION_REQUIRED' => 'LOGIN_REQUIRED',
          _ when says('members') || says('payment') || says('sign in') => 'LOGIN_REQUIRED',
          _ => 'CONTENT_UNAVAILABLE',
        },
        why,
      );
    }
    if (about['isLive'] == true || about['isUpcoming'] == true) throw const AppError('LIVE_NOT_SUPPORTED');

    final streams = player['streamingData'] as Map? ?? const {};
    final all = ((streams['adaptiveFormats'] as List?) ?? const []).cast<Map<Object?, Object?>>();
    final open = [for (final f in all) if (f['drmFamilies'] == null) f];
    if (all.isNotEmpty && open.isEmpty) throw const AppError('DRM_PROTECTED');
    final usable = [for (final f in open) if (f['url'] is String && _size(f) > 0) f];

    final sounds = [
      for (final f in usable)
        if (_mime(f).startsWith('audio/') && f['isDrc'] != true && (f['audioTrack'] as Map?)?['audioIsDefault'] != false) f,
    ]..sort((a, b) => _rate(b).compareTo(_rate(a)));
    // AAC fits in MP4 and plays everywhere, so that is what goes with a picture.
    final aac = sounds.where((f) => _mime(f).startsWith('audio/mp4')).firstOrNull;
    final sound = aac ?? sounds.firstOrNull;

    // One per size, in the form most phones can play.
    final best = <String, Map<Object?, Object?>>{};
    for (final f in usable) {
      final height = _height(f);
      // "sr" marks copies YouTube enlarged by computer: no more detail, only more data.
      if (height == 0 || !_mime(f).startsWith('video/') || f['url'].toString().contains('sr%3D1')) continue;
      final label = '${height}p${_fast(f) ? f['fps'] : ''}';
      final now = best[label];
      if (now == null || _rank(f) > _rank(now)) best[label] = f;
    }
    if (best.isEmpty && sounds.isEmpty) throw const AppError('OPERATION_NOT_SUPPORTED', 'nothing to download');

    final id = '${about['videoId']}';
    final seconds = num.tryParse('${about['lengthSeconds']}') ?? 0;
    return {
      'id': id,
      'platform': 'youtube',
      'title': about['title'],
      'author': about['author'],
      'thumbnail': 'https://i.ytimg.com/vi/$id/hqdefault.jpg',
      'duration': seconds > 0 ? seconds : null,
      'items': [
        {
          'index': 0,
          'kind': 'video',
          'formats': <Json>[
            for (final MapEntry(key: label, value: f) in best.entries)
              {
                'id': label, 'kind': 'video', 'label': label, 'height': _height(f), 'ext': 'mp4',
                'filesize': _size(f) + (sound == null ? 0 : _size(sound)), 'hasAudio': sound != null,
                'video': _piece(f), if (sound != null) 'audio': _piece(sound),
              },
            if (sounds.isNotEmpty)
              {
                'id': 'audio', 'kind': 'audio', 'label': 'Audio · ${(_rate(sounds.first) / 1000).round()} kbps', 'ext': 'm4a',
                'filesize': _size(sounds.first), 'hasAudio': true,
                // Kept as it is for M4A; other formats are made from the best there is.
                'aac': aac == null ? null : _piece(aac), 'audio': _piece(sounds.first),
              },
          ],
        },
      ],
    };
  }

  static String _mime(Map<Object?, Object?> f) => '${f['mimeType']}';
  static int _size(Map<Object?, Object?> f) => int.tryParse('${f['contentLength']}') ?? 0;
  static int _rate(Map<Object?, Object?> f) => ((f['averageBitrate'] ?? f['bitrate'] ?? 0) as num).toInt();
  static int _height(Map<Object?, Object?> f) => min((f['width'] as num? ?? 0).toInt(), (f['height'] as num? ?? 0).toInt());
  static bool _fast(Map<Object?, Object?> f) => (f['fps'] as num? ?? 0) >= 50;
  static Json _piece(Map<Object?, Object?> f) => {'url': f['url'], 'size': _size(f)};
  static int _rank(Map<Object?, Object?> f) {
    final mime = _mime(f);
    final hdr = const {'COLOR_TRANSFER_CHARACTERISTICS_SMPTEST2084', 'COLOR_TRANSFER_CHARACTERISTICS_ARIB_STD_B67'}.contains((f['colorInfo'] as Map?)?['transferCharacteristics']);
    return hdr ? 0 : mime.contains('avc1') ? 3 : mime.contains('vp9') || mime.contains('vp09') ? 2 : 1;
  }

  /// The best picture no higher than [most], or the smallest there is.
  static Json? within(Json link, int? most) {
    final all = [for (final f in formats(link)) if (f['kind'] == 'video') f]..sort((a, b) => (b['height']! as int).compareTo(a['height']! as int));
    return all.where((f) => most == null || (f['height']! as int) <= most).firstOrNull ?? all.lastOrNull;
  }

  static List<Json> formats(Json link) => (((link['items']! as List).first as Map)['formats']! as List).cast();

  // ── Playlists ─────────────────────────────────────────────────────────

  /// What a public playlist holds, like the API's `/links/playlist`.
  static Future<Json> playlist(String id) async {
    final first = await _api('browse', _page, {'browseId': 'VL$id'});
    var (:rows, :next) = rowsOf(first);
    while (next != null && rows.length < mostListed) {
      final more = rowsOf(await _api('browse', _page, {'continuation': next}));
      if (more.rows.isEmpty) break;
      rows = [...rows, ...more.rows];
      next = more.next;
    }
    final seen = <Object?>{};
    // The same video can be in a playlist twice; once is enough.
    final entries = [for (final (i, r) in rows.take(mostListed).indexed) if (seen.add(r['id'])) {...r, 'index': i + 1}];
    if (entries.isEmpty) {
      final why = _all(first['alerts'], 'text').join().toLowerCase();
      throw AppError(why.contains('private') ? 'CONTENT_PRIVATE' : 'CONTENT_UNAVAILABLE', why);
    }
    final head = [for (final s in _all(first['header'], 'content').whereType<String>()) s];
    final count = head.map((s) => RegExp(r'^([\d,]+) videos?$').firstMatch(s)?[1]).nonNulls.firstOrNull;
    return {
      'platform': 'youtube',
      'id': id,
      'title': _all(first['metadata'], 'title').whereType<String>().firstOrNull,
      'author': head.where((s) => s.startsWith('by ')).firstOrNull?.substring(3),
      'thumbnail': 'https://i.ytimg.com/vi/${entries.first['id']}/hqdefault.jpg',
      'total': max(int.tryParse(count?.replaceAll(',', '') ?? '') ?? 0, entries.length),
      'entries': entries,
    };
  }

  /// The videos on one page of a playlist, and what to ask for to get the next page.
  static ({List<Json> rows, String? next}) rowsOf(Json page) {
    // The page suggests other things too, so only the list that holds the videos counts.
    final list = _lists(page).where((l) => l.any((x) => _row(x) != null)).firstOrNull ?? const [];
    final more = list.whereType<Map>().map((x) => x['continuationItemViewModel'] ?? x['continuationItemRenderer']).nonNulls.firstOrNull;
    return (rows: list.map(_row).nonNulls.toList(), next: _all(more, 'token').whereType<String>().firstOrNull);
  }

  static Json? _row(Object? x) {
    if (x is! Map) return null;
    final String? id, title;
    num? seconds;
    var live = false;
    if (x['lockupViewModel'] case final Map v when v['contentType'] == 'LOCKUP_CONTENT_TYPE_VIDEO') {
      id = v['contentId'] as String?;
      title = (((v['metadata'] as Map?)?['lockupMetadataViewModel'] as Map?)?['title'] as Map?)?['content'] as String?;
      for (final badge in _all(v['contentImage'], 'thumbnailBadgeViewModel').whereType<Map>().map((b) => '${b['text']}')) {
        if (RegExp(r'^\d+(:\d\d)+$').hasMatch(badge)) seconds = badge.split(':').fold<int>(0, (all, part) => all * 60 + int.parse(part));
        live |= const {'LIVE', 'UPCOMING', 'PREMIERE'}.contains(badge.toUpperCase());
      }
    } else if (x['playlistVideoRenderer'] case final Map v) {
      // The older look of the same page, which some people still get.
      id = v['videoId'] as String?;
      title = _all(v['title'], 'text').join();
      seconds = num.tryParse('${v['lengthSeconds']}');
      live = seconds == null;
    } else {
      return null;
    }
    if (id == null || !_id.hasMatch(id)) return null;
    final gone = title == null || RegExp(r'^\[(private|deleted|unavailable) video\]$', caseSensitive: false).hasMatch(title);
    return {'id': id, 'title': gone ? null : title, 'duration': seconds, 'available': !gone && !live};
  }

  // ── Asking ────────────────────────────────────────────────────────────

  /// Every value kept under [key], however deep: YouTube moves things around.
  static Iterable<Object?> _all(Object? o, String key) sync* {
    if (o is Map) {
      for (final MapEntry(key: k, :value) in o.entries) {
        if (k == key) yield value;
        yield* _all(value, key);
      }
    } else if (o is List) {
      for (final x in o) {
        yield* _all(x, key);
      }
    }
  }

  static Iterable<List<Object?>> _lists(Object? o) sync* {
    if (o is List) yield o;
    for (final x in o is Map ? o.values : o is List ? o : const []) {
      yield* _lists(x);
    }
  }

  static Future<Json> _api(String what, ({int number, String agent, Json about}) by, Json question, [String? visitor]) async {
    final text = await _ask(Uri.https('www.youtube.com', '/youtubei/v1/$what', {'prettyPrint': 'false'}), by.agent, {
      'context': {
        'client': {...by.about, 'userAgent': by.agent, 'hl': 'en', 'timeZone': 'UTC', 'utcOffsetMinutes': 0},
      },
      ...question,
    }, {
      'origin': 'https://www.youtube.com',
      'x-youtube-client-name': '${by.number}',
      'x-youtube-client-version': '${by.about['clientVersion']}',
      if (visitor != null) 'x-goog-visitor-id': Uri.decodeComponent(visitor),
    });
    try {
      return jsonDecode(text) as Json;
    } on FormatException {
      throw const AppError('PLATFORM_UNREACHABLE', 'not JSON');
    }
  }

  static Future<String> _ask(Uri uri, String agent, [Object? body, Map<String, String> headers = const {}]) async {
    try {
      final request = await _http.openUrl(body == null ? 'GET' : 'POST', uri);
      request.headers
        ..set('user-agent', agent)
        ..set('accept-language', 'en');
      headers.forEach(request.headers.set);
      if (body != null) {
        request.headers.contentType = ContentType.json;
        request.add(utf8.encode(jsonEncode(body)));
      }
      final response = await request.close().timeout(const Duration(seconds: 30));
      final text = await utf8.decodeStream(response).timeout(const Duration(seconds: 60));
      if (response.statusCode == 429) throw const AppError('PLATFORM_RATE_LIMITED');
      if (response.statusCode == 404) throw const AppError('CONTENT_UNAVAILABLE');
      if (response.statusCode >= 400) throw AppError('PLATFORM_UNREACHABLE', 'HTTP ${response.statusCode}');
      return text;
    } on IOException catch (e) {
      throw AppError('PLATFORM_UNREACHABLE', '$e');
    } on TimeoutException {
      throw const AppError('PLATFORM_UNREACHABLE', 'timeout');
    }
  }
}
