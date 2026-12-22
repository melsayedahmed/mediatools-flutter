import 'dart:async';

import 'package:flutter/services.dart';

/// The app's own door to Android (MainActivity.kt has the other half).
abstract final class Native {
  static const _calls = MethodChannel('mt');
  static final Stream<Map<Object?, Object?>> events = const EventChannel('mt/events').receiveBroadcastStream().map((e) => e as Map<Object?, Object?>).asBroadcastStream();

  static Future<T?> call<T>(String method, [Map<String, Object?>? args]) async {
    try {
      return await _calls.invokeMethod<T>(method, args);
    } on PlatformException catch (e) {
      throw AppError(e.code, e.message);
    }
  }

  static Stream<Map<Object?, Object?>> of(String type) => events.where((e) => e['type'] == type);
}

/// Something the user can be told about. [code] has its text under `errors.<code>`.
class AppError implements Exception {
  const AppError(this.code, [this.detail]);

  final String code;
  final String? detail;

  static AppError of(Object e) => e is AppError ? e : AppError('INTERNAL_ERROR', '$e');

  @override
  String toString() => 'AppError($code, $detail)';
}
