import 'dart:async';

import 'package:meta/meta.dart';

/// Runs async operations one at a time, in call order.
@internal
final class SerialLock {
  Future<void> _tail = Future.value();

  /// Runs [action] after every previously queued action finished.
  Future<T> run<T>(Future<T> Function() action) {
    final result = _tail.then((_) => action());
    _tail = result.then((_) {}, onError: (Object _) {});
    return result;
  }
}
