import 'dart:async';

import 'package:meta/meta.dart';

import 'usb_platform.dart';

/// Receives demultiplexed events for one bus.
@internal
abstract interface class RoutedBus {
  /// Native bus handle.
  int get busId;

  /// Called for each frame batch of this bus.
  void onBatch(RawFrameBatch batch);

  /// Called for each state change of this bus.
  void onState(BusStateUpdate update);

  /// Called for each statistics snapshot of this bus.
  void onStatistics(BusStatisticsUpdate update);
}

/// Subscribes once to the global native streams and routes events to buses by ID.
///
/// Native code discards events while nothing listens, so [ensureListening] must run
/// before a bus is opened. Events for a bus ID that is not registered yet (its open
/// reply is still in flight) are held back, up to [maxPendingPerBus] per bus, and
/// replayed on [register].
@internal
final class BusRouter {
  /// Creates a router over [platform].
  BusRouter(this.platform);

  /// Platform providing the streams.
  final UsbPlatform platform;

  /// Held-back events per unregistered bus.
  static const maxPendingPerBus = 256;

  /// Unregistered bus IDs tracked at most.
  static const maxPendingBuses = 8;

  static final Expando<BusRouter> _routers = Expando();

  /// The router for [platform].
  static BusRouter of(UsbPlatform platform) =>
      _routers[platform] ??= BusRouter(platform);

  final Map<int, RoutedBus> _buses = {};
  final Map<int, List<void Function(RoutedBus)>> _pending = {};
  final Set<int> _retired = {};
  int _opening = 0;
  final List<StreamSubscription<Object?>> _subscriptions = [];

  /// Whether the native streams are subscribed.
  bool get isListening => _subscriptions.isNotEmpty;

  /// Subscribes to the native streams if not already subscribed.
  void ensureListening() {
    if (isListening) return;
    _subscriptions
      ..add(
        platform.frameBatches.listen(
          (b) => _route(b.busId, (bus) => bus.onBatch(b)),
          onError: (Object _) {},
        ),
      )
      ..add(
        platform.busStates.listen(
          (s) => _route(s.busId, (bus) => bus.onState(s)),
          onError: (Object _) {},
        ),
      )
      ..add(
        platform.statistics.listen(
          (s) => _route(s.busId, (bus) => bus.onStatistics(s)),
          onError: (Object _) {},
        ),
      );
  }

  /// Marks an open as in flight: subscribes and keeps the subscription even if every
  /// other bus closes meanwhile. Pair with [register] or [openFailed].
  void beginOpen() {
    _opening++;
    ensureListening();
  }

  /// The open started with [beginOpen] failed.
  void openFailed() {
    _opening--;
    releaseIfIdle();
  }

  /// Starts routing to [bus] and replays held-back events.
  void register(RoutedBus bus) {
    if (_opening > 0) _opening--;
    _buses[bus.busId] = bus;
    final pending = _pending.remove(bus.busId);
    if (pending != null) {
      for (final deliver in pending) {
        deliver(bus);
      }
    }
  }

  /// Stops routing to [busId]; unsubscribes when no bus is left.
  void unregister(int busId) {
    _buses.remove(busId);
    _pending.remove(busId);
    _retired.add(busId);
    if (_retired.length > 64) _retired.remove(_retired.first);
    releaseIfIdle();
  }

  /// Unsubscribes from the native streams if no bus is registered.
  void releaseIfIdle() {
    if (_buses.isEmpty && _opening == 0) {
      for (final s in _subscriptions) {
        unawaited(s.cancel());
      }
      _subscriptions.clear();
      _pending.clear();
    }
  }

  void _route(int busId, void Function(RoutedBus) deliver) {
    final bus = _buses[busId];
    if (bus != null) {
      deliver(bus);
      return;
    }
    // Late events of a closed bus (for example its final disconnected state).
    if (_retired.contains(busId)) return;
    final queue = _pending[busId];
    if (queue == null) {
      if (_pending.length >= maxPendingBuses) {
        _pending.remove(_pending.keys.first);
      }
      _pending[busId] = [deliver];
    } else if (queue.length < maxPendingPerBus) {
      queue.add(deliver);
    }
  }
}
