import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../core/native.dart';
import '../core/settings.dart';

/// The website's API (docs/api.md there), for what a phone can't do itself.
/// Small questions only; files go through Android directly (Net.kt).
class Server {
  Server._();
  static final instance = Server._();

  final _http = HttpClient()
    ..connectionTimeout = const Duration(seconds: 12)
    ..userAgent = 'MediaTools-Android';

  /// What the server said it can do, kept since the last time it answered.
  final config = ValueNotifier<Map<String, Object?>?>(null);

  bool isOn(String platform) => ((config.value?['platforms'] as Map?)?[platform] as Map?)?['enabled'] != false;
  bool hasAi(String kind) => (config.value?['ai'] as Map?)?[kind] != false;

  /// Ask again at the start; a server that is asleep changes nothing.
  Future<void> refresh() async {
    if (settings.server == null) return;
    try {
      config.value = await get('/config');
    } on AppError {
      return;
    }
  }

  String get _base {
    final base = settings.server;
    if (base == null) throw const AppError('SERVICE_UNAVAILABLE');
    return base;
  }

  /// Plain HTTP is fine for a computer on the same network, and for nothing else.
  static bool isAllowed(Uri u) {
    if (u.host.isEmpty || u.userInfo.isNotEmpty) return false;
    if (u.scheme == 'https') return true;
    if (u.scheme != 'http') return false;
    if (u.host == 'localhost') return true;
    final ip = InternetAddress.tryParse(u.host);
    if (ip == null) return false;
    if (ip.isLoopback || ip.isLinkLocal) return true;
    final b = ip.rawAddress;
    return b.length == 4 && (b[0] == 10 || b[0] == 172 && b[1] >= 16 && b[1] < 32 || b[0] == 192 && b[1] == 168);
  }

  /// Find the API behind an address someone typed, and keep it if it answers.
  Future<void> connect(String typed) async {
    var text = typed.trim();
    if (!text.contains('://')) text = 'https://$text';
    final u = Uri.tryParse(text);
    if (u == null || !isAllowed(u)) throw const AppError('INVALID_URL');
    final root = '${u.scheme}://${u.authority}${u.path.replaceFirst(RegExp(r'/+$'), '')}';
    // The website serves its API under /api; a bare API answers directly.
    for (final base in ['$root/api/v1', '$root/v1']) {
      try {
        final said = await _ask('GET', Uri.parse('$base/config'));
        if (said['platforms'] is Map) {
          config.value = said;
          settings.server = base;
          return;
        }
      } on AppError {
        continue;
      }
    }
    throw const AppError('SERVICE_UNAVAILABLE');
  }

  Future<Map<String, Object?>> _ask(String method, Uri uri, [Object? body]) async {
    try {
      final request = await _http.openUrl(method, uri);
      request.followRedirects = false;
      if (body != null) {
        request.headers.contentType = ContentType.json;
        request.add(utf8.encode(jsonEncode(body)));
      }
      final response = await request.close().timeout(const Duration(seconds: 90));
      final text = await utf8.decodeStream(response);
      final Object? data;
      try {
        data = jsonDecode(text);
      } on FormatException {
        throw const AppError('SERVICE_UNAVAILABLE');
      }
      if (data is! Map<String, Object?>) throw const AppError('SERVICE_UNAVAILABLE');
      if (response.statusCode >= 400) throw AppError((data['error'] as Map?)?['code'] as String? ?? 'SERVICE_UNAVAILABLE');
      return data;
    } on IOException catch (e) {
      throw AppError('NETWORK_ERROR', '$e');
    } on TimeoutException {
      throw const AppError('NETWORK_ERROR', 'timeout');
    }
  }

  Future<Map<String, Object?>> get(String path) => _ask('GET', Uri.parse('$_base$path'));
  Future<Map<String, Object?>> post(String path, Object body) => _ask('POST', Uri.parse('$_base$path'), body);
  Future<void> cancel(String job) => _ask('DELETE', Uri.parse('$_base/jobs/$job'));

  Uri get uploads => Uri.parse('$_base/uploads');

  /// Result links are given from the API's root.
  String fileUrl(String path) => Uri.parse('$_base/').resolve(path.startsWith('/v1/') ? path.substring(4) : path).toString();

  /// The state of a job each time it changes, until it ends. If the live
  /// connection drops (a tunnel, a lift), it is picked up again.
  Stream<Map<String, Object?>> watch(String job) async* {
    var failures = 0;
    while (true) {
      try {
        final request = await _http.getUrl(Uri.parse('$_base/jobs/$job/events'));
        request.headers.set('accept', 'text/event-stream');
        final response = await request.close();
        if (response.statusCode != 200) {
          await response.drain<void>();
        } else {
          await for (final line in response.transform(utf8.decoder).transform(const LineSplitter()).timeout(const Duration(seconds: 60))) {
            if (!line.startsWith('data:')) continue;
            final state = jsonDecode(line.substring(5)) as Map<String, Object?>;
            failures = 0;
            yield state;
            if (_ended(state)) return;
          }
        }
      } on IOException {
        // Asked again below.
      } on TimeoutException {
        // Same.
      }
      try {
        final state = await get('/jobs/$job');
        failures = 0;
        yield state;
        if (_ended(state)) return;
      } on AppError catch (e) {
        if (e.code != 'NETWORK_ERROR' || ++failures > 20) rethrow;
      }
      await Future<void>.delayed(Duration(seconds: failures < 3 ? 1 : 3));
    }
  }

  static bool _ended(Map<String, Object?> job) => const {'completed', 'failed', 'cancelled', 'expired'}.contains(job['status']);
}
