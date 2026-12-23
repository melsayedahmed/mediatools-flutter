import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../core/i18n.dart';
import '../core/native.dart';
import 'media.dart';
import 'server.dart';
import 'tools.dart';
import 'youtube.dart';

enum Phase { uploading, queued, working, saving, done, failed, cancelled }

/// A finished sticker, waiting to be put in a pack.
typedef Draft = ({String path, String? sound, bool moving, int size, String name});

/// One running task, here or on the server.
class Job extends ChangeNotifier {
  Job(this.title);

  /// What the user sees it called.
  final String title;

  /// Whether its page is on screen. If not, the bar on the main screens stands in for it.
  bool get seen => _seen;
  bool _seen = false;
  set seen(bool v) {
    _seen = v;
    if (v) Jobs.forget(this);
    Jobs.shown.value++;
  }

  Phase phase = Phase.working;
  double progress = 0;
  AppError? error;
  List<Saved> files = const [];
  Draft? draft;

  /// The server's view of a playlist download.
  Map<String, Object?>? playlist;

  String? _local, _remote;
  bool _stop = false;

  bool get running => phase.index < Phase.done.index;

  /// Asked to stop; a codec takes a moment to let go.
  bool get stopping => _stop && running;

  void _set(Phase p, [double value = 0]) {
    phase = p;
    progress = value;
    notifyListeners();
  }

  void _got(List<Saved> all) {
    files = all;
    notifyListeners();
  }

  void _go(double value) {
    if (value == progress) return;
    progress = value;
    notifyListeners();
  }

  void cancel() {
    if (_stop) return;
    _stop = true;
    notifyListeners();
    if (_local != null) Native.call<void>('cancel', {'id': _local});
    if (_remote != null) unawaited(Server.instance.cancel(_remote!).catchError((_) {}));
  }

  static int _count = 0;

  /// Start something on the Android side and wait for its end.
  Future<Map<Object?, Object?>> _native(String method, Map<String, Object?> args, {double from = 0, double to = 1}) async {
    if (_stop) throw const _Stopped();
    final id = _local = 'j${++_count}-${DateTime.now().millisecondsSinceEpoch}';
    final end = Completer<Map<Object?, Object?>>();
    final events = Native.of('job').where((e) => e['id'] == id).listen((e) {
      final p = e['progress'] as double?;
      if (p != null) {
        _go(from + p * (to - from));
      } else if (!end.isCompleted) {
        end.complete(e);
      }
    });
    try {
      await Native.call<void>(method, {'id': id, ...args});
      final e = await end.future;
      if (e['cancelled'] == true) throw const _Stopped();
      if (e['error'] != null) throw AppError(e['error']! as String);
      return e;
    } finally {
      _local = null;
      unawaited(events.cancel());
    }
  }

  /// Wait for a server job to end. Playlist files are fetched as they come.
  Future<Map<String, Object?>> _follow(String id, {void Function(Map<String, Object?>)? onState}) async {
    // Stopped while the server was still being asked.
    if (_stop) {
      unawaited(Server.instance.cancel(id).catchError((_) {}));
      throw const _Stopped();
    }
    _remote = id;
    try {
      await for (final s in Server.instance.watch(id)) {
        playlist = s['playlist'] as Map<String, Object?>?;
        onState?.call(s);
        switch (s['status']) {
          case 'queued':
            _set(Phase.queued);
          case 'active':
            if (phase != Phase.saving) _set(Phase.working, ((s['progress'] as num?) ?? 0) / 100);
          case 'failed':
            throw AppError((s['error'] as Map?)?['code'] as String? ?? 'PROCESSING_FAILED');
          case 'cancelled':
            throw const _Stopped();
          case 'expired':
            throw const AppError('DOWNLOAD_EXPIRED');
          case 'completed':
            return s;
        }
      }
      throw const AppError('NETWORK_ERROR');
    } finally {
      _remote = null;
    }
  }

  Future<Saved> _fetch(Map<String, Object?> file, {double from = 0, double to = 1}) async {
    final e = await _native('download', {'url': Server.instance.fileUrl(file['url']! as String), 'name': file['name']}, from: from, to: to);
    return Saved((e['files']! as List).first as Map);
  }

  /// Fetch a file without moving the progress bar, which shows the whole playlist.
  Future<Saved> _bring(Map<String, Object?> file) async {
    final side = Job(title);
    void stop() {
      if (_stop) side.cancel();
    }

    addListener(stop);
    try {
      return await side._fetch(file);
    } finally {
      removeListener(stop);
    }
  }

  /// Fetch a YouTube video, or only its [sound] in that format. [choose] picks the quality.
  Future<Saved> _grab(Json link, Json? Function(Json link) choose, {String? sound, double from = 0, double to = 1}) async {
    for (var again = false;; again = true) {
      if (_stop) throw const _Stopped();
      final f = choose(link);
      if (f == null) throw AppError(sound == null ? 'NO_VIDEO_TRACK' : 'NO_AUDIO_TRACK');
      final title = link['title'] as String? ?? 'YouTube';
      try {
        final e = await _native('grab', {
          'name': sound == null ? '$title (${f['label']})' : title,
          'format': sound ?? 'mp4',
          'agent': link['agent'],
          'video': sound == null ? f['video'] : null,
          'audio': sound == 'm4a' ? f['aac'] ?? f['audio'] : f['audio'],
        }, from: from, to: to);
        return Saved((e['files']! as List).first as Map);
      } on AppError catch (e) {
        // The addresses of the files hold for a few hours and for one network only, so a refused
        // one is looked up once more. YouTube also refuses some visitors' files while it tries
        // out a new check (about one in five in December 2026): a second no is the answer.
        if (e.code != 'DOWNLOAD_EXPIRED') rethrow;
        if (again) throw const AppError('PLATFORM_UNREACHABLE');
        link = await YouTube.video('https://youtu.be/${link['id']}');
      }
    }
  }

  Future<void> _collect(Map<String, Object?> job) async {
    final wanted = ((job['result'] as Map?)?['files'] as List? ?? const []).cast<Map<String, Object?>>();
    _set(Phase.saving);
    final got = <Saved>[];
    for (final (i, f) in wanted.indexed) {
      got.add(await _fetch(f, from: i / wanted.length, to: (i + 1) / wanted.length));
    }
    files = got;
  }
}

class _Stopped implements Exception {
  const _Stopped();
}

/// Starts tasks and knows which are running, for the bar on the main screens.
abstract final class Jobs {
  static final running = ValueNotifier<List<Job>>(const []);

  /// Ended while nobody was looking.
  static final ended = <Job>[];

  /// Goes up when the bar has something else to show.
  static final shown = ValueNotifier<int>(0);

  static void forget(Job job) => ended.remove(job);

  /// Goes up whenever a new file was saved.
  static final saved = ValueNotifier<int>(0);

  static Job tool(Tool tool, List<Media> clips, Values values, String? name) {
    final job = Job(t('tools.${tool.id}.title'));
    final options = tool.clean(values);
    unawaited(_run(job, network: tool.needsServer(options), () async {
      if (tool.needsServer(options)) return _onServer(job, tool, clips, options, name);
      final e = await job._native('run', {'tool': tool.id, 'inputs': [for (final c in clips) c.uri], 'options': options, 'name': name});
      final made = (e['files']! as List).cast<Map<Object?, Object?>>();
      if (made.first['sticker'] case final String path) {
        job.draft = (path: path, sound: made.first['sound'] as String?, moving: made.first['moving'] == true, size: (made.first['size']! as num).toInt(), name: made.first['name']! as String);
      } else {
        job.files = [for (final f in made) Saved(f)];
      }
    }));
    return job;
  }

  static Future<void> _onServer(Job job, Tool tool, List<Media> clips, Values options, String? name) async {
    job._set(Phase.uploading);
    final ids = <String>[];
    for (final (i, c) in clips.indexed) {
      final e = await job._native('upload', {'url': '${Server.instance.uploads}', 'uri': c.uri, 'name': c.name}, from: i / clips.length, to: (i + 1) / clips.length);
      ids.add((jsonDecode(e['body']! as String) as Map)['id'] as String);
    }
    // Fields the server doesn't expect for this form are left out, as the website does.
    final sent = {for (final f in tool.fields) if (tool.visible(f, options)) f.key: options[f.key]!};
    final made = await Server.instance.post('/jobs', {'tool': tool.id, 'uploadIds': ids, 'options': sent, if (name != null && name.isNotEmpty) 'outputName': name});
    await job._collect(await job._follow(made['id']! as String));
  }

  static Job link(String title, Map<String, Object?> request) {
    final job = Job(title);
    unawaited(_run(job, network: true, () async {
      job._set(Phase.queued);
      final made = await Server.instance.post('/links/download', request);
      await job._collect(await job._follow(made['id']! as String));
    }));
    return job;
  }

  /// Each video is brought to the phone as soon as the server has it.
  static Job playlist(String title, Map<String, Object?> request) {
    final job = Job(title);
    unawaited(_run(job, network: true, () async {
      job._set(Phase.queued);
      final made = await Server.instance.post('/links/playlist/download', request);
      final taken = <int>{};
      final got = <Saved>[];
      Future<void> line = Future.value();
      Object? trouble;
      void take(Map<String, Object?> s) {
        for (final item in ((s['playlist'] as Map?)?['items'] as List? ?? const []).cast<Map<String, Object?>>()) {
          final file = item['file'] as Map<String, Object?>?;
          if (file == null || !taken.add(item['index']! as int)) continue;
          line = line.then((_) async {
            if (trouble != null || job._stop) return;
            try {
              got.add(await job._bring(file));
              saved.value++;
              job._got([...got]);
            } catch (e) {
              trouble = e;
            }
          });
        }
      }

      final last = await job._follow(made['id']! as String, onState: take);
      take(last);
      job._set(Phase.saving, 1);
      await line;
      if (trouble != null) throw trouble!;
      if (got.isEmpty) throw const AppError('PROCESSING_FAILED');
    }));
    return job;
  }

  /// The phone fetches YouTube videos itself (youtube.dart says why).
  static Job youtube(Json link, Json format, {String? sound}) {
    final job = Job(link['title'] as String? ?? 'YouTube');
    unawaited(_run(job, network: true, () async {
      Json? same(Json l) => YouTube.formats(l).where((f) => f['id'] == format['id']).firstOrNull ?? YouTube.within(l, format['height'] as int?);
      job.files = [await job._grab(link, same, sound: sound)];
    }));
    return job;
  }

  /// One video after the other. One that can't be had doesn't stop the rest.
  static Job youtubeList(String title, List<Json> entries, {int? height, String? sound}) {
    final job = Job(title);
    unawaited(_run(job, network: true, () async {
      final items = [for (final e in entries) {'index': e['index'], 'title': e['title'], 'status': 'waiting'}];
      final got = <Saved>[];
      AppError? trouble;
      for (final (i, e) in entries.indexed) {
        final part = 1 / entries.length;
        void tell(String status, [String? error]) {
          items[i] = {...items[i], 'status': status, 'error': error};
          job
            ..playlist = {'items': items}
            .._set(Phase.working, i * part);
        }

        // YouTube is refusing this connection, not one video: no more questions for now.
        if (trouble?.code == 'PLATFORM_RATE_LIMITED') {
          tell('failed', trouble!.code);
          continue;
        }
        tell('active');
        try {
          final link = await YouTube.video('https://youtu.be/${e['id']}');
          got.add(await job._grab(link, (l) => sound == null ? YouTube.within(l, height) : YouTube.formats(l).where((f) => f['kind'] == 'audio').firstOrNull, sound: sound, from: i * part, to: (i + 1) * part));
          tell('done');
          saved.value++;
          job._got([...got]);
        } on AppError catch (error) {
          if (job._stop) throw const _Stopped();
          if (error.code == 'STORAGE_FULL') rethrow;
          tell('failed', (trouble = error).code);
        }
      }
      if (got.isEmpty) throw trouble!;
    }));
    return job;
  }

  static Future<void> _run(Job job, Future<void> Function() work, {required bool network}) async {
    running.value = [...running.value, job];
    unawaited(Native.call<void>('work', {'on': true, 'title': '${t('tool.workTitle')}: ${job.title}', 'channel': t('tool.workChannel'), 'network': network}));
    void tell() => Native.call<void>('workProgress', {'percent': (job.progress * 100).round()});
    job.addListener(tell);
    try {
      await work();
      job._set(Phase.done, 1);
      if (job.files.isNotEmpty) saved.value++;
    } on _Stopped {
      job._set(Phase.cancelled);
    } catch (e) {
      job.error = job._stop ? null : AppError.of(e);
      job._set(job._stop ? Phase.cancelled : Phase.failed);
    } finally {
      job.removeListener(tell);
      if (!job.seen && job.phase != Phase.cancelled) ended.add(job);
      running.value = [for (final j in running.value) if (j != job) j];
      if (running.value.isEmpty) {
        final message = switch (job.phase) {
          Phase.done => t('tool.workDone'),
          Phase.failed => t('tool.workFailed'),
          _ => null,
        };
        unawaited(Native.call<void>('work', {'on': false, 'message': message}));
      }
    }
  }
}
