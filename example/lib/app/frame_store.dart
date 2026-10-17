import 'dart:async';
import 'dart:collection';

import 'package:can_bus_toolkit/core.dart';
import 'package:flutter/foundation.dart';

/// Latest frame per ID for the trace view.
class TraceEntry {
  TraceEntry(this.frame)
    : changedAt = List.filled(8, DateTime.fromMillisecondsSinceEpoch(0));

  CanFrame frame;
  int count = 1;
  CanFrame? previous;
  final List<DateTime> changedAt;
  DateTime lastSeen = DateTime.now();
  Duration? period;

  void update(CanFrame f) {
    final now = DateTime.now();
    period = now.difference(lastSeen);
    lastSeen = now;
    for (var i = 0; i < f.data.length; i++) {
      if (i >= frame.data.length || frame.data[i] != f.data[i]) {
        changedAt[i] = now;
      }
    }
    previous = frame;
    frame = f;
    count++;
  }
}

/// Frames for the monitor: a capped log and a per-ID trace. UI updates are
/// throttled to 10 per second so a busy bus does not rebuild the list per frame.
class FrameStore extends ChangeNotifier {
  FrameStore({this.capacity = 2000});

  final int capacity;
  final ListQueue<CanFrame> _log = ListQueue();
  final Map<CanId, TraceEntry> _trace = SplayTreeMap();
  final Map<String, TraceEntry> _errors = {};
  bool _paused = false;
  bool _dirty = false;
  Timer? _timer;
  int total = 0;

  List<CanFrame> get log => List.unmodifiable(_log);
  Iterable<TraceEntry> get trace => _trace.values;
  bool get paused => _paused;

  set paused(bool value) {
    _paused = value;
    notifyListeners();
  }

  void add(CanFrame f) {
    if (_disposed) return;
    total++;
    if (_paused) return;
    _log.addLast(f);
    while (_log.length > capacity) {
      _log.removeFirst();
    }
    if (f.isError) {
      _errors.update('err', (e) => e..update(f), ifAbsent: () => TraceEntry(f));
    } else {
      _trace.update(
        f.canId,
        (e) => e..update(f),
        ifAbsent: () => TraceEntry(f),
      );
    }
    _dirty = true;
    _timer ??= Timer.periodic(const Duration(milliseconds: 100), (_) {
      if (_dirty) {
        _dirty = false;
        notifyListeners();
      }
    });
  }

  void clear() {
    _log.clear();
    _trace.clear();
    _errors.clear();
    total = 0;
    notifyListeners();
  }

  bool _disposed = false;

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    super.dispose();
  }
}
