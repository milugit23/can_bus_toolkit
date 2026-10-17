import 'dart:async';
import 'dart:convert';

import 'package:can_bus_toolkit/can_bus_toolkit.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'widgets.dart';

/// Load a DBC file and show live decoded signals for the connected bus.
class DbcScreen extends StatefulWidget {
  /// Creates the screen.
  const DbcScreen({super.key});

  @override
  State<DbcScreen> createState() => _DbcScreenState();
}

class _DbcScreenState extends State<DbcScreen> {
  DbcDatabase? _db;
  String? _source;
  final Map<String, DecodedMessage> _latest = {};
  StreamSubscription<CanFrame>? _sub;
  CanBus? _subBus;
  Timer? _refresh;
  bool _dirty = false;
  String _filter = '';

  @override
  void initState() {
    super.initState();
    _refresh = Timer.periodic(const Duration(milliseconds: 200), (_) {
      if (_dirty && mounted) setState(() => _dirty = false);
    });
  }

  @override
  void dispose() {
    _refresh?.cancel();
    unawaited(_sub?.cancel());
    super.dispose();
  }

  Future<void> _load(Future<String> Function() read, String name) async {
    try {
      final db = DbcDatabase.parse(await read());
      setState(() {
        _db = db;
        _source = name;
        _latest.clear();
      });
      if (db.warnings.isNotEmpty && mounted) {
        showInfo(context, '${db.warnings.length} warning(s) while parsing');
      }
    } on DbcParseException catch (e) {
      if (mounted) showError(context, e.message);
    }
  }

  Future<void> _pick() async {
    final file = await FilePicker.pickFile(dialogTitle: 'Open DBC file');
    if (file == null) return;
    await _load(
      () async => utf8.decode(await file.readAsBytes(), allowMalformed: true),
      file.name,
    );
  }

  void _listen(CanBus? bus) {
    if (identical(bus, _subBus)) return;
    unawaited(_sub?.cancel());
    _subBus = bus;
    _sub = bus?.frames.listen((f) {
      final d = _db?.decode(f);
      if (d == null) return;
      _latest[d.message.name] = d;
      _dirty = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        _listen(state.isConnected ? state.bus : null);
        final db = _db;
        final theme = Theme.of(context);
        final messages = (db?.messages ?? const <DbcMessage>[])
            .where(
              (m) =>
                  _filter.isEmpty ||
                  m.name.toLowerCase().contains(_filter) ||
                  m.signals.any((s) => s.name.toLowerCase().contains(_filter)),
            )
            .toList();
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Wrap(
              spacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: _pick,
                  icon: const Icon(Icons.file_open),
                  label: const Text('Open .dbc'),
                ),
                OutlinedButton(
                  onPressed: () => _load(
                    () => rootBundle.loadString('assets/demo.dbc'),
                    'demo.dbc',
                  ),
                  child: const Text('Demo DBC'),
                ),
              ],
            ),
            if (db != null) ...[
              const SizedBox(height: 8),
              Text(
                '$_source: ${db.messages.length} messages, ${db.nodes.length} nodes${db.warnings.isEmpty ? '' : ', ${db.warnings.length} warnings'}',
              ),
              if (db.warnings.isNotEmpty)
                ExpansionTile(
                  title: const Text('Warnings'),
                  children: [
                    for (final w in db.warnings)
                      ListTile(dense: true, title: Text(w)),
                  ],
                ),
              TextField(
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search),
                  hintText: 'Filter messages or signals',
                ),
                onChanged: (v) => setState(() => _filter = v.toLowerCase()),
              ),
              if (!state.isConnected)
                const Padding(
                  padding: EdgeInsets.all(8),
                  child: Text('Connect a bus to see live values.'),
                ),
              for (final m in messages)
                Card(
                  child: ExpansionTile(
                    // Rebuilt (and opened) the first time the message is seen.
                    key: ValueKey('${m.name}-${_latest.containsKey(m.name)}'),
                    initiallyExpanded: _latest.containsKey(m.name),
                    title: Text(m.name),
                    subtitle: Text(
                      '${m.id.hex} · ${m.length} bytes${_latest.containsKey(m.name) ? '' : ' · not seen'}',
                      style: mono(context),
                    ),
                    children: [
                      for (final s in m.signals)
                        ListTile(
                          dense: true,
                          title: Text(s.name),
                          trailing: Text(
                            _valueText(_latest[m.name]?.signals[s.name]),
                            style: theme.textTheme.titleSmall,
                          ),
                        ),
                    ],
                  ),
                ),
            ],
          ],
        );
      },
    );
  }

  static String _valueText(DecodedSignal? s) {
    if (s == null) return '–';
    final v = s.value;
    final number = v == v.roundToDouble()
        ? v.toStringAsFixed(0)
        : v.toStringAsFixed(2);
    return '$number ${s.unit}${s.text != null ? ' (${s.text})' : ''}'.trim();
  }
}
