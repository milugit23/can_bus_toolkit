import 'package:can_bus_toolkit/core.dart';
import 'package:flutter/material.dart';

import '../app/saved_commands.dart';
import 'widgets.dart';

/// Send single or periodic frames; save frames for later.
class SendScreen extends StatefulWidget {
  /// Creates the screen.
  const SendScreen({super.key});

  @override
  State<SendScreen> createState() => _SendScreenState();
}

class _SendScreenState extends State<SendScreen> {
  final _id = TextEditingController(text: '123');
  final _data = TextEditingController(text: '11 22 33 44');
  final _period = TextEditingController(text: '100');
  bool _extended = false;
  bool _periodic = false;
  List<SavedCommand> _saved = [];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _saved = AppScope.of(context).settings.commands;
  }

  @override
  void dispose() {
    _id.dispose();
    _data.dispose();
    _period.dispose();
    super.dispose();
  }

  CanFrame? _frame() {
    try {
      final id = int.parse(
        _id.text.trim().replaceFirst(RegExp('^0x', caseSensitive: false), ''),
        radix: 16,
      );
      return CanFrame(
        id: id,
        data: CanHex.decode(_data.text),
        isExtended: _extended || id > CanId.maxStandard,
      );
    } on Object catch (e) {
      showError(
        context,
        e is FormatException ? 'Invalid hex: ${e.message}' : e,
      );
      return null;
    }
  }

  Future<void> _send(CanFrame frame, {int? periodMs, String? label}) async {
    final state = AppScope.of(context);
    try {
      if (periodMs != null) {
        await state.addPeriodic(
          label ?? frame.toCandumpString(),
          frame,
          Duration(milliseconds: periodMs),
        );
      } else {
        await state.bus!.send(frame);
      }
    } on Object catch (e) {
      if (mounted) showError(context, e);
    }
  }

  Future<void> _save() async {
    final frame = _frame();
    if (frame == null) return;
    final name = TextEditingController(text: frame.toCandumpString());
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Save command'),
        content: TextField(
          controller: name,
          decoration: const InputDecoration(labelText: 'Name'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final period = _periodic ? int.tryParse(_period.text) : null;
    setState(
      () => _saved = [
        ..._saved,
        SavedCommand(name: name.text, frame: frame, periodMs: period),
      ],
    );
    await AppScope.of(context).settings.saveCommands(_saved);
  }

  Future<void> _remove(SavedCommand c) async {
    setState(() => _saved = [..._saved]..remove(c));
    await AppScope.of(context).settings.saveCommands(_saved);
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        if (!state.isConnected) return const NotConnected();
        final listenOnly = state.config.listenOnly;
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (listenOnly)
              Card(
                color: Theme.of(context).colorScheme.secondaryContainer,
                child: const ListTile(
                  leading: Icon(Icons.hearing),
                  title: Text('Listen-only'),
                  subtitle: Text('Reconnect without listen-only to transmit.'),
                ),
              ),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _id,
                    decoration: const InputDecoration(labelText: 'ID (hex)'),
                  ),
                ),
                const SizedBox(width: 12),
                FilterChip(
                  label: const Text('29-bit'),
                  selected: _extended,
                  onSelected: (v) => setState(() => _extended = v),
                ),
              ],
            ),
            TextField(
              controller: _data,
              decoration: const InputDecoration(
                labelText: 'Data (hex, up to 8 bytes)',
              ),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Periodic'),
              value: _periodic,
              onChanged: (v) => setState(() => _periodic = v),
            ),
            if (_periodic)
              TextField(
                controller: _period,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Period (ms)'),
              ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: listenOnly
                        ? null
                        : () {
                            final f = _frame();
                            if (f == null) return;
                            _send(
                              f,
                              periodMs: _periodic
                                  ? int.tryParse(_period.text) ?? 100
                                  : null,
                            );
                          },
                    icon: Icon(_periodic ? Icons.repeat : Icons.send),
                    label: Text(_periodic ? 'Start' : 'Send'),
                  ),
                ),
                const SizedBox(width: 12),
                OutlinedButton.icon(
                  onPressed: _save,
                  icon: const Icon(Icons.bookmark_add),
                  label: const Text('Save'),
                ),
              ],
            ),
            if (state.periodic.isNotEmpty) ...[
              const SizedBox(height: 24),
              Text('Running', style: Theme.of(context).textTheme.titleMedium),
              for (final p in state.periodic)
                ListTile(
                  leading: const Icon(Icons.repeat),
                  title: Text(p.label, style: mono(context)),
                  subtitle: Text('every ${p.task.period.inMilliseconds} ms'),
                  trailing: IconButton(
                    icon: const Icon(Icons.stop),
                    onPressed: () => state.stopPeriodic(p),
                  ),
                ),
            ],
            const SizedBox(height: 24),
            Text(
              'Saved commands',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if (_saved.isEmpty)
              const Padding(
                padding: EdgeInsets.all(8),
                child: Text('None yet'),
              ),
            for (final c in _saved)
              ListTile(
                title: Text(c.name),
                subtitle: Text(
                  '${c.frame.toCandumpString()}${c.periodMs != null ? ' every ${c.periodMs} ms' : ''}',
                  style: mono(context),
                ),
                onTap: listenOnly
                    ? null
                    : () => _send(c.frame, periodMs: c.periodMs, label: c.name),
                trailing: IconButton(
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => _remove(c),
                ),
              ),
          ],
        );
      },
    );
  }
}
