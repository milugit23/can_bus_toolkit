import 'package:can_bus_toolkit/core.dart';
import 'package:flutter/material.dart';

import '../app/frame_store.dart';
import 'widgets.dart';

/// Live log (last 2000 frames) and trace (latest frame per ID with changed bytes
/// highlighted for one second).
class MonitorScreen extends StatefulWidget {
  /// Creates the screen.
  const MonitorScreen({super.key});

  @override
  State<MonitorScreen> createState() => _MonitorScreenState();
}

class _MonitorScreenState extends State<MonitorScreen> {
  // Characters in the widest regular row (29-bit ID, 8 bytes). Rows are padded to
  // this width so every row is scaled by the same factor and columns line up.
  static final _rowChars =
      '${''.padLeft(10)} RX  ${CanFrame.extended(0x1FFFFFFF, List.filled(8, 0))}'
          .length;

  bool _trace = false;
  final _filter = TextEditingController();
  Set<int>? _ids;

  @override
  void dispose() {
    _filter.dispose();
    super.dispose();
  }

  bool _matches(CanFrame f) =>
      _ids == null || f.isError || _ids!.contains(f.id);

  void _parseFilter(String text) {
    final parts = text.split(RegExp(r'[,\s]+')).where((p) => p.isNotEmpty);
    final ids = <int>{};
    for (final p in parts) {
      final v = int.tryParse(
        p.replaceFirst(RegExp('^0x', caseSensitive: false), ''),
        radix: 16,
      );
      if (v != null) ids.add(v);
    }
    setState(() => _ids = ids.isEmpty ? null : ids);
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final store = state.frames;
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        if (!state.isConnected && store.total == 0) return const NotConnected();
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
              child: Row(
                children: [
                  SegmentedButton<bool>(
                    segments: const [
                      ButtonSegment(
                        value: false,
                        label: Text('Log'),
                        icon: Icon(Icons.list),
                      ),
                      ButtonSegment(
                        value: true,
                        label: Text('Trace'),
                        icon: Icon(Icons.view_list),
                      ),
                    ],
                    selected: {_trace},
                    onSelectionChanged: (s) => setState(() => _trace = s.first),
                  ),
                  const Spacer(),
                  ListenableBuilder(
                    listenable: store,
                    builder: (context, _) => IconButton(
                      tooltip: store.paused ? 'Resume' : 'Pause',
                      icon: Icon(store.paused ? Icons.play_arrow : Icons.pause),
                      onPressed: () => store.paused = !store.paused,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Clear',
                    icon: const Icon(Icons.delete_sweep),
                    onPressed: store.clear,
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: TextField(
                controller: _filter,
                decoration: const InputDecoration(
                  isDense: true,
                  prefixIcon: Icon(Icons.filter_alt),
                  hintText: 'Filter IDs (hex, comma separated), e.g. 7E8, 100',
                ),
                onChanged: _parseFilter,
              ),
            ),
            const SizedBox(height: 4),
            Expanded(
              child: ListenableBuilder(
                listenable: store,
                builder: (context, _) => _trace
                    ? _traceView(context, store)
                    : _logView(context, store),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _logView(BuildContext context, FrameStore store) {
    final frames = store.log.where(_matches).toList();
    final scheme = Theme.of(context).colorScheme;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
          child: Row(
            children: [
              Text(
                '${frames.length} shown · ${store.total} received',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const Spacer(),
              _legend('RX', scheme.onSurface),
              _legend('TX', Colors.blue),
              _legend('ERR', scheme.error),
            ],
          ),
        ),
        Expanded(
          child: ListView.builder(
            reverse: true,
            itemCount: frames.length,
            itemExtent: 22,
            itemBuilder: (context, i) {
              final f = frames[frames.length - 1 - i];
              final color = f.isError
                  ? scheme.error
                  : (f.direction == CanDirection.tx ? Colors.blue : null);
              final dir = f.isError
                  ? 'ERR'
                  : (f.direction == CanDirection.tx ? 'TX ' : 'RX ');
              final ts = (f.timestamp.inMicroseconds / 1e6)
                  .toStringAsFixed(3)
                  .padLeft(10);
              // A 29-bit ID with 8 bytes is wider than a phone screen; scale the
              // padded line down instead of clipping data bytes.
              return Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    '$ts $dir $f'.padRight(_rowChars),
                    style: mono(context, color: color),
                    maxLines: 1,
                    softWrap: false,
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _legend(String label, Color color) => Padding(
    padding: const EdgeInsets.only(left: 8),
    child: Text(
      label,
      style: TextStyle(color: color, fontWeight: FontWeight.w600, fontSize: 12),
    ),
  );

  Widget _traceView(BuildContext context, FrameStore store) {
    final entries = store.trace.where((e) => _matches(e.frame)).toList();
    final now = DateTime.now();
    final highlight = Theme.of(context).colorScheme.tertiaryContainer;
    if (entries.isEmpty) return const Center(child: Text('No frames yet'));
    return ListView.separated(
      itemCount: entries.length,
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (context, i) {
        final e = entries[i];
        final f = e.frame;
        final period = e.period == null ? '' : '${e.period!.inMilliseconds} ms';
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Row(
            children: [
              SizedBox(
                width: 84,
                child: Text(
                  f.idHex,
                  style: mono(context, weight: FontWeight.w600),
                ),
              ),
              SizedBox(
                width: 28,
                child: Text('[${f.dlc}]', style: mono(context)),
              ),
              Expanded(
                child: Wrap(
                  spacing: 2,
                  children: [
                    if (f.isRtr) Text('remote', style: mono(context)),
                    for (var b = 0; b < f.data.length; b++)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 2),
                        color:
                            now.difference(e.changedAt[b]) <
                                const Duration(seconds: 1)
                            ? highlight
                            : null,
                        child: Text(
                          CanHex.byte(f.data[b]),
                          style: mono(context),
                        ),
                      ),
                  ],
                ),
              ),
              SizedBox(
                width: 80,
                child: Text(
                  '${e.count}\n$period',
                  textAlign: TextAlign.right,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
