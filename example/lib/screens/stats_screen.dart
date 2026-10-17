import 'package:flutter/material.dart';

import 'widgets.dart';

/// Frames per second, bus load, totals, bus state and error counters.
class StatsScreen extends StatelessWidget {
  /// Creates the screen.
  const StatsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        if (!state.isConnected) return const NotConnected();
        final s = state.statistics;
        final status = state.status;
        final theme = Theme.of(context);
        final top = (s?.perIdRate.entries.toList() ?? [])
          ..sort((a, b) => b.value.compareTo(a.value));
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Row(
              children: [
                Expanded(
                  child: _Metric(
                    'Frames / s',
                    s == null ? '–' : s.framesPerSecond.toStringAsFixed(0),
                  ),
                ),
                Expanded(
                  child: _Metric(
                    'Bus load',
                    s == null
                        ? '–'
                        : '${s.busLoadPercent.toStringAsFixed(1)} %',
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            LinearProgressIndicator(
              value: (s?.busLoadPercent ?? 0) / 100,
              minHeight: 8,
            ),
            const SizedBox(height: 4),
            Text(
              'Estimated from frame lengths with worst-case bit stuffing.',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 16),
            Card(
              child: Column(
                children: [
                  ListTile(
                    title: const Text('Bus state'),
                    trailing: BusStatusChip(state: state),
                  ),
                  if (status.reason != null)
                    ListTile(
                      title: const Text('Reason'),
                      subtitle: Text(status.reason!),
                    ),
                  ListTile(
                    title: const Text('Error counters (TEC / REC)'),
                    trailing: Text(
                      status.errorCounters == null
                          ? 'not reported'
                          : '${status.errorCounters!.tx} / ${status.errorCounters!.rx}',
                    ),
                  ),
                  ListTile(
                    title: const Text('Received'),
                    trailing: Text('${s?.rxFrames ?? 0}'),
                  ),
                  ListTile(
                    title: const Text('Transmitted'),
                    trailing: Text('${s?.txFrames ?? 0}'),
                  ),
                  ListTile(
                    title: const Text('Error frames'),
                    trailing: Text('${s?.errorFrames ?? 0}'),
                  ),
                  ListTile(
                    title: const Text('Dropped (app too slow)'),
                    trailing: Text('${s?.droppedFrames ?? 0}'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Text('Busiest IDs', style: theme.textTheme.titleMedium),
            for (final e in top.take(15))
              ListTile(
                dense: true,
                title: Text(e.key.hex, style: mono(context)),
                trailing: Text('${e.value.toStringAsFixed(1)} /s'),
              ),
          ],
        );
      },
    );
  }
}

class _Metric extends StatelessWidget {
  const _Metric(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: Theme.of(context).textTheme.labelMedium),
          Text(value, style: Theme.of(context).textTheme.headlineMedium),
        ],
      ),
    ),
  );
}
