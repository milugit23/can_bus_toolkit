import 'package:can_bus_toolkit/can_bus_toolkit.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'widgets.dart';

/// Lists adapters, requests permission, opens a bus, starts the demo vehicle.
class DevicesScreen extends StatelessWidget {
  /// Creates the screen.
  const DevicesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) => Scaffold(
        floatingActionButton: FloatingActionButton.extended(
          onPressed: () => _addCustomDevice(context),
          icon: const Icon(Icons.add),
          label: const Text('Custom VID/PID'),
        ),
        body: RefreshIndicator(
          onRefresh: state.refreshDevices,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
            children: [
              if (state.isConnected)
                Card(
                  color: Theme.of(context).colorScheme.primaryContainer,
                  child: ListTile(
                    leading: const Icon(Icons.link),
                    title: Text('Connected: ${state.connectionLabel}'),
                    subtitle: Text(
                      '${state.config}${state.autoReconnect ? ', auto-reconnect' : ''}'
                      '${state.status.reason != null ? '\n${state.status.reason}' : ''}',
                    ),
                    trailing: FilledButton.tonal(
                      onPressed: state.disconnect,
                      child: const Text('Disconnect'),
                    ),
                  ),
                ),
              Text(
                'USB adapters',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              if (state.deviceError != null)
                Text(
                  state.deviceError!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                )
              else if (state.devices.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    'No supported adapter attached. Plug in a PCAN-USB, CANable or candleLight via OTG; the list refreshes automatically.',
                  ),
                ),
              for (final d in state.devices) _DeviceTile(device: d),
              const SizedBox(height: 24),
              Text(
                'No hardware?',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              Card(
                child: ListTile(
                  leading: const Icon(Icons.directions_car_filled),
                  title: const Text('Demo vehicle'),
                  subtitle: const Text(
                    'Simulated ECUs and traffic on a virtual bus. Every screen works without an adapter.',
                  ),
                  onTap: () => _connect(context, null),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _addCustomDevice(BuildContext context) async {
    final state = AppScope.of(context);
    final vid = TextEditingController();
    final pid = TextEditingController();
    final name = TextEditingController(text: 'My adapter');
    var type = CanAdapterType.slcan;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: const Text('Add adapter'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: vid,
                decoration: const InputDecoration(
                  labelText: 'Vendor ID (hex)',
                  hintText: '1209',
                ),
              ),
              TextField(
                controller: pid,
                decoration: const InputDecoration(
                  labelText: 'Product ID (hex)',
                  hintText: '0001',
                ),
              ),
              TextField(
                controller: name,
                decoration: const InputDecoration(labelText: 'Name'),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<CanAdapterType>(
                initialValue: type,
                decoration: const InputDecoration(labelText: 'Protocol'),
                items: const [
                  DropdownMenuItem(
                    value: CanAdapterType.slcan,
                    child: Text('SLCAN (CDC-ACM)'),
                  ),
                  DropdownMenuItem(
                    value: CanAdapterType.gsUsb,
                    child: Text('gs_usb / candleLight'),
                  ),
                ],
                onChanged: (v) => setState(() => type = v ?? type),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Add'),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !context.mounted) return;
    try {
      await state.addCustomDevice(
        int.parse(vid.text.trim(), radix: 16),
        int.parse(pid.text.trim(), radix: 16),
        type,
        name.text.trim(),
      );
    } on Object catch (e) {
      if (context.mounted) {
        showError(context, e is FormatException ? 'VID/PID must be hex' : e);
      }
    }
  }
}

class _DeviceTile extends StatelessWidget {
  const _DeviceTile({required this.device});

  final UsbCanDevice device;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final d = device;
    return Card(
      child: ListTile(
        leading: const Icon(Icons.usb),
        title: Row(
          children: [
            Flexible(child: Text(d.displayName)),
            if (d.adapterType.isExperimental) ...[
              const SizedBox(width: 8),
              const Chip(
                label: Text('experimental'),
                visualDensity: VisualDensity.compact,
              ),
            ],
          ],
        ),
        subtitle: Text(
          '${d.vidPid}  ${d.productName ?? ''}\n${d.hasPermission ? 'Permission granted' : 'Tap to request permission'}',
        ),
        isThreeLine: true,
        onTap: () async {
          if (!d.hasPermission) {
            final granted = await state.requestPermission(d);
            if (!granted) {
              if (context.mounted) showInfo(context, 'USB permission denied');
              return;
            }
          }
          if (context.mounted) await _connect(context, d);
        },
      ),
    );
  }
}

/// Bottom sheet: bitrate, listen-only (on by default for the first connection),
/// auto-reconnect. [device] null means the demo vehicle.
Future<void> _connect(BuildContext context, UsbCanDevice? device) async {
  final state = AppScope.of(context);
  var bitrate = CanBitrate.k500;
  var listenOnly = !state.settings.hasConnectedBefore;
  var autoReconnect = false;
  final caps = device?.capabilities;
  final ok = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                device?.displayName ?? 'Demo vehicle',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<CanBitrate>(
                initialValue: bitrate,
                decoration: const InputDecoration(labelText: 'Bitrate'),
                items: [
                  for (final b in CanBitrate.values)
                    DropdownMenuItem(value: b, child: Text('${b.label}bit/s')),
                ],
                onChanged: (v) => setState(() => bitrate = v ?? bitrate),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Listen-only'),
                subtitle: const Text(
                  'Recommended when first connecting to a vehicle: the adapter never transmits.',
                ),
                value: listenOnly,
                onChanged: caps == null || caps.listenOnly
                    ? (v) => setState(() => listenOnly = v)
                    : null,
              ),
              if (device != null)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Auto-reconnect'),
                  subtitle: const Text(
                    'Keep the bus and resume when the adapter is plugged in again.',
                  ),
                  value: autoReconnect,
                  onChanged: (v) => setState(() => autoReconnect = v),
                ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: const Text('Connect'),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
  if (ok != true || !context.mounted) return;
  final config = CanConfig(bitrate: bitrate, listenOnly: listenOnly);
  try {
    if (device == null) {
      await state.startDemo(config);
    } else {
      await state.connectUsb(device, config, autoReconnect: autoReconnect);
    }
    HapticFeedback.lightImpact();
  } on Object catch (e) {
    if (context.mounted) showError(context, e);
  }
}
