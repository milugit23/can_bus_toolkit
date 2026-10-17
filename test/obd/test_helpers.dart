import 'dart:async';

import 'package:can_bus_toolkit/core.dart';
import 'package:fake_async/fake_async.dart';

/// Runs [body] in fake time, advancing [elapse] so timeouts fire instantly.
/// Returns the body's result or rethrows its error.
T fake<T>(
  Future<T> Function(FakeAsync async) body, {
  Duration elapse = const Duration(seconds: 60),
}) {
  late T result;
  Object? error;
  StackTrace? stack;
  var done = false;
  fakeAsync((async) {
    body(async).then(
      (v) {
        result = v;
        done = true;
      },
      onError: (Object e, StackTrace s) {
        error = e;
        stack = s;
        done = true;
      },
    );
    async.elapse(elapse);
  });
  if (error != null) Error.throwWithStackTrace(error!, stack!);
  if (!done) {
    throw StateError('test body did not complete within $elapse of fake time');
  }
  return result;
}

/// Records every frame seen by a passive monitor bus.
class Monitor {
  Monitor(VirtualCanNetwork network)
    : bus = network.createBus(name: 'monitor') {
    bus.frames.listen(frames.add);
  }

  final VirtualCanBus bus;
  final List<CanFrame> frames = [];

  List<CanFrame> withId(int id) => frames.where((f) => f.id == id).toList();
}
