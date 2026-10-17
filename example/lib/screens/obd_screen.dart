import 'dart:async';

import 'package:can_bus_toolkit/can_bus_toolkit.dart';
import 'package:flutter/material.dart';

import 'widgets.dart';

/// OBD-II: auto-detect, live PID dashboard, DTCs (clear behind a confirmation) and VIN.
class ObdScreen extends StatefulWidget {
  /// Creates the screen.
  const ObdScreen({super.key});

  @override
  State<ObdScreen> createState() => _ObdScreenState();
}

class _ObdScreenState extends State<ObdScreen> {
  ObdAddressing _addressing = ObdAddressing.standard11Bit;
  ObdClient? _client;
  CanBus? _clientBus;
  StreamSubscription<ObdPidSample>? _poll;
  final Map<(int, int), ObdPidValue> _live = {};
  Set<int> _selected = {0x0C, 0x0D, 0x05, 0x04, 0x11, 0x42};
  Set<int>? _supported;
  ObdEcuResponses<String>? _vin;
  final Map<String, ObdEcuResponses<List<Dtc>>> _dtcs = {};
  bool _busy = false;
  String? _detectResult;

  @override
  void dispose() {
    unawaited(_stop());
    super.dispose();
  }

  ObdClient _obd(CanBus bus, {bool allowWrites = false}) {
    if (allowWrites) {
      return ObdClient(bus, addressing: _addressing, allowWrites: true);
    }
    if (_client == null ||
        !identical(_clientBus, bus) ||
        _client!.addressing != _addressing) {
      unawaited(_client?.close());
      _client = ObdClient(bus, addressing: _addressing);
      _clientBus = bus;
    }
    return _client!;
  }

  Future<void> _stop() async {
    await _poll?.cancel();
    _poll = null;
    await _client?.close();
    _client = null;
  }

  Future<T?> _run<T>(Future<T> Function() action) async {
    setState(() => _busy = true);
    try {
      return await action();
    } on Object catch (e) {
      if (mounted) showError(context, e);
      return null;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _autoDetect() async {
    final state = AppScope.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Auto-detect'),
        content: const Text(
          'Probes 500 and 250 kbit/s listen-only first, skips bitrates that only show errors, then sends '
          'OBD request 01 00 with 11-bit and 29-bit addressing. Engine running or ignition on.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Start'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _stop();
    final d = await _run(() => ObdClient.autoDetect(state.openAt));
    if (!mounted) return;
    if (d == null) {
      setState(
        () => _detectResult =
            'No vehicle answered. The previous connection was closed.',
      );
      await state.disconnect();
      return;
    }
    state.adopt(d.bus);
    setState(() {
      _addressing = d.addressing;
      _detectResult =
          'Found ${d.ecus.length} ECU(s) at ${d.bitrate.label}bit/s, ${d.addressing == ObdAddressing.standard11Bit ? '11-bit' : '29-bit'}';
    });
  }

  Future<void> _togglePoll(CanBus bus) async {
    if (_poll != null) {
      await _poll!.cancel();
      setState(() => _poll = null);
      return;
    }
    final obd = _obd(bus);
    setState(() {
      _poll = obd
          .poll(
            _selected.toList()..sort(),
            interval: const Duration(milliseconds: 300),
          )
          .listen(
            (s) => setState(() => _live[(s.ecu, s.value.pid)] = s.value),
            onError: (Object e) => mounted ? showError(context, e) : null,
          );
    });
  }

  Future<void> _clearDtcs(CanBus bus) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        icon: const Icon(Icons.warning_amber, color: Colors.orange),
        title: const Text('Clear diagnostic trouble codes?'),
        content: const Text(
          'Mode 04 erases stored and pending DTCs and freeze frames, and resets readiness monitors. '
          'The vehicle may fail an emissions inspection until its drive cycles have completed. '
          'Only do this with the engine off and ignition on.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Clear DTCs'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final writer = _obd(bus, allowWrites: true);
    await _run(() async {
      await writer.clearDtcs();
      if (mounted) showInfo(context, 'DTCs cleared');
    });
    await writer.close();
  }

  Future<void> _readDtcs(CanBus bus) => _run(() async {
    final obd = _obd(bus);
    final stored = await obd.readStoredDtcs();
    final pending = await obd.readPendingDtcs();
    ObdEcuResponses<List<Dtc>>? permanent;
    try {
      permanent = await obd.readPermanentDtcs();
    } on CanTimeoutException {
      permanent = null;
    }
    setState(() {
      _dtcs['Stored'] = stored;
      _dtcs['Pending'] = pending;
      if (permanent != null) _dtcs['Permanent'] = permanent;
    });
  });

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        final bus = state.isConnected ? state.bus! : null;
        final canTransmit = bus != null && !bus.config.listenOnly;
        if (bus != null && !identical(bus, _clientBus) && _poll != null) {
          unawaited(_stop());
        }
        final theme = Theme.of(context);
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (bus == null && state.device == null && !state.isDemo)
              const NotConnected(
                message: 'Connect an adapter (or the demo vehicle) first.',
              ),
            if (bus != null && !canTransmit)
              Card(
                color: theme.colorScheme.secondaryContainer,
                child: const ListTile(
                  leading: Icon(Icons.hearing),
                  title: Text('Listen-only'),
                  subtitle: Text(
                    'OBD-II requests need transmission. Use auto-detect or reconnect without listen-only.',
                  ),
                ),
              ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                FilledButton.icon(
                  onPressed: _busy || (state.device == null && !state.isDemo)
                      ? null
                      : _autoDetect,
                  icon: const Icon(Icons.travel_explore),
                  label: const Text('Auto-detect'),
                ),
                SegmentedButton<ObdAddressing>(
                  segments: const [
                    ButtonSegment(
                      value: ObdAddressing.standard11Bit,
                      label: Text('11-bit'),
                    ),
                    ButtonSegment(
                      value: ObdAddressing.extended29Bit,
                      label: Text('29-bit'),
                    ),
                  ],
                  selected: {_addressing},
                  onSelectionChanged: (s) =>
                      setState(() => _addressing = s.first),
                ),
              ],
            ),
            if (_detectResult != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(_detectResult!),
              ),
            if (_busy)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: LinearProgressIndicator(),
              ),
            const SizedBox(height: 16),
            Text('Live data', style: theme.textTheme.titleMedium),
            Wrap(
              spacing: 6,
              children: [
                for (final pid in {
                  ...?_supported,
                  ...ObdPids.definitions.keys,
                }.toList()..sort())
                  if (ObdPids.definitions.containsKey(pid))
                    FilterChip(
                      label: Text(ObdPids.name(pid)),
                      selected: _selected.contains(pid),
                      onSelected: _poll != null
                          ? null
                          : (v) => setState(
                              () => _selected = v
                                  ? {..._selected, pid}
                                  : ({..._selected}..remove(pid)),
                            ),
                    ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                FilledButton.tonalIcon(
                  onPressed: canTransmit ? () => _togglePoll(bus) : null,
                  icon: Icon(_poll == null ? Icons.play_arrow : Icons.stop),
                  label: Text(_poll == null ? 'Start dashboard' : 'Stop'),
                ),
                const SizedBox(width: 8),
                TextButton(
                  onPressed: canTransmit && _poll == null
                      ? () => _run(() async {
                          final s = await _obd(bus).supportedPids();
                          setState(
                            () => _supported = s.byEcu.values
                                .expand((e) => e)
                                .toSet(),
                          );
                        })
                      : null,
                  child: const Text('Supported PIDs'),
                ),
              ],
            ),
            if (_supported != null)
              Text(
                'Supported: ${(_supported!.toList()..sort()).map((p) => p.toRadixString(16).padLeft(2, '0').toUpperCase()).join(' ')}',
              ),
            GridView.count(
              crossAxisCount: MediaQuery.sizeOf(context).width > 600 ? 3 : 2,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              childAspectRatio: 1.6,
              children: [
                for (final MapEntry(key: (ecu, _), value: v) in _live.entries)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            v.name,
                            style: theme.textTheme.labelMedium,
                            maxLines: 2,
                          ),
                          const Spacer(),
                          Text(
                            v.value == null
                                ? '–'
                                : '${v.value!.toStringAsFixed(v.value! % 1 == 0 ? 0 : 1)} ${v.unit}',
                            style: theme.textTheme.titleLarge,
                          ),
                          Text(
                            'ECU ${ecu.toRadixString(16).toUpperCase()}',
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            Text('Vehicle', style: theme.textTheme.titleMedium),
            Row(
              children: [
                OutlinedButton(
                  onPressed: canTransmit
                      ? () => _run(() async {
                          final vin = await _obd(bus).readVin();
                          setState(() => _vin = vin);
                        })
                      : null,
                  child: const Text('Read VIN'),
                ),
                const SizedBox(width: 8),
                OutlinedButton(
                  onPressed: canTransmit ? () => _readDtcs(bus) : null,
                  child: const Text('Read DTCs'),
                ),
                const SizedBox(width: 8),
                TextButton(
                  onPressed: canTransmit ? () => _clearDtcs(bus) : null,
                  style: TextButton.styleFrom(
                    foregroundColor: theme.colorScheme.error,
                  ),
                  child: const Text('Clear DTCs'),
                ),
              ],
            ),
            if (_vin != null)
              for (final e in _vin!.byEcu.entries)
                ListTile(
                  title: Text(e.value, style: mono(context)),
                  subtitle: Text(
                    'VIN from ECU ${e.key.toRadixString(16).toUpperCase()}',
                  ),
                ),
            for (final MapEntry(key: kind, value: r) in _dtcs.entries)
              for (final e in r.byEcu.entries)
                ListTile(
                  title: Text(
                    e.value.isEmpty ? 'none' : e.value.join(', '),
                    style: mono(context),
                  ),
                  subtitle: Text(
                    '$kind DTCs, ECU ${e.key.toRadixString(16).toUpperCase()}',
                  ),
                ),
          ],
        );
      },
    );
  }
}
