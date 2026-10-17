import 'dart:async';
import 'dart:io';

import 'package:can_bus_toolkit/can_bus_toolkit.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import 'widgets.dart';

/// Background logging, in-app recording, and the list of candump files with share
/// and replay.
class LogsScreen extends StatefulWidget {
  /// Creates the screen.
  const LogsScreen({super.key});

  @override
  State<LogsScreen> createState() => _LogsScreenState();
}

/// A log file with its size and time read once, so the list never touches a file the
/// plugin removed in the meantime (empty background logs are deleted on stop).
typedef _LogFile = ({File file, int size, DateTime modified});

class _LogsScreenState extends State<LogsScreen> {
  BackgroundLoggingStatus _background = const BackgroundLoggingStatus(
    isRunning: false,
    framesWritten: 0,
  );
  List<_LogFile> _files = [];
  Timer? _poll;
  CanLogReplayer? _replayer;
  double _progress = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _refresh());
    _poll = Timer.periodic(const Duration(seconds: 2), (_) => _refresh());
  }

  @override
  void dispose() {
    _poll?.cancel();
    unawaited(_replayer?.dispose());
    super.dispose();
  }

  Future<void> _refresh() async {
    if (!mounted) return;
    final state = AppScope.read(context);
    try {
      _background = await CanUsb.backgroundLoggingStatus();
    } on Object {
      // No plugin (tests) or not supported.
    }
    final dir = Directory(await state.logDirectory());
    final files = <_LogFile>[];
    if (dir.existsSync()) {
      for (final f in dir.listSync().whereType<File>()) {
        if (!f.path.endsWith('.log')) continue;
        final stat = f.statSync();
        if (stat.type == FileSystemEntityType.notFound) continue;
        files.add((file: f, size: stat.size, modified: stat.modified));
      }
      files.sort((a, b) => b.modified.compareTo(a.modified));
    }
    if (mounted) setState(() => _files = files);
  }

  Future<void> _startBackground() async {
    final state = AppScope.read(context);
    final device = state.device;
    if (device == null) return;
    // Android 13+: the logging notification is hidden without this permission.
    try {
      await const MethodChannel('can_bus_toolkit_example/permissions')
          .invokeMethod<bool>('requestNotifications');
    } on Object {
      // Logging still works without the notification permission.
    }
    try {
      final path = await CanUsb.startBackgroundLogging(
        device,
        config: state.config,
        notificationTitle: 'Logging ${device.displayName}',
      );
      if (mounted) showInfo(context, 'Logging to $path');
    } on Object catch (e) {
      if (mounted) showError(context, e);
    }
    await _refresh();
  }

  Future<void> _stopBackground() async {
    final path = await CanUsb.stopBackgroundLogging();
    if (mounted) {
      showInfo(
        context,
        path == null ? 'No frames logged, no file saved' : 'Saved $path',
      );
    }
    await _refresh();
  }

  static String _formatTime(DateTime t) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${t.year}-${two(t.month)}-${two(t.day)} '
        '${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
  }

  Future<void> _replay(File file) async {
    final state = AppScope.read(context);
    final bus = state.bus;
    if (bus == null) return;
    if (bus.config.listenOnly) {
      showInfo(
        context,
        'Replay transmits frames; reconnect without listen-only.',
      );
      return;
    }
    if (!state.isDemo) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          icon: const Icon(Icons.warning_amber),
          title: const Text('Transmit recorded frames?'),
          content: const Text(
            'Replay sends every frame of the log on the connected bus. On a vehicle this can trigger ECU '
            'reactions. Only replay onto a bench setup unless you know what the frames do.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Replay'),
            ),
          ],
        ),
      );
      if (ok != true) return;
    }
    try {
      final records = CandumpLogReader.parse(await file.readAsString());
      final replayer = _replayer = CanLogReplayer(bus: bus, records: records);
      replayer.progress.listen((p) => setState(() => _progress = p));
      setState(() => _progress = 0);
      await replayer.start();
    } on Object catch (e) {
      if (mounted) showError(context, e);
    } finally {
      if (mounted) setState(() => _replayer = null);
    }
  }

  Future<void> _share(File file) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Share log?'),
        content: const Text(
          'CAN logs can contain the vehicle identification number (VIN) and driving data. '
          'Only share them with people you trust.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Share'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await SharePlus.instance.share(ShareParams(files: [XFile(file.path)]));
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) => RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Background logging',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Keeps the adapter open in a foreground service and writes a candump log, also with the '
                      'screen off or the app closed. Logs stay in app storage.',
                    ),
                    const SizedBox(height: 8),
                    if (_background.isRunning)
                      Text(
                        '${_background.framesWritten} frames → ${_background.filePath}',
                      )
                    else if (state.isDemo || state.device == null)
                      const Text('Needs a USB adapter connection.'),
                    const SizedBox(height: 8),
                    _background.isRunning
                        ? FilledButton.tonalIcon(
                            onPressed: _stopBackground,
                            icon: const Icon(Icons.stop),
                            label: const Text('Stop'),
                          )
                        : FilledButton.icon(
                            onPressed: state.device == null || state.isDemo
                                ? null
                                : _startBackground,
                            icon: const Icon(Icons.fiber_manual_record),
                            label: const Text('Start'),
                          ),
                  ],
                ),
              ),
            ),
            Card(
              child: SwitchListTile(
                title: const Text('Record in app'),
                subtitle: Text(
                  state.isRecording ? state.recordingPath ?? '' : 'Writes a candump log while the app is open (any bus, also demo).',
                ),
                value: state.isRecording,
                onChanged: !state.isConnected
                    ? null
                    : (v) async {
                        v
                            ? await state.startRecording()
                            : await state.stopRecording();
                        await _refresh();
                      },
              ),
            ),
            if (_replayer != null)
              Card(
                child: ListTile(
                  title: const Text('Replaying'),
                  subtitle: LinearProgressIndicator(value: _progress),
                  trailing: IconButton(
                    icon: const Icon(Icons.stop),
                    onPressed: () => _replayer?.stop(),
                  ),
                ),
              ),
            const SizedBox(height: 8),
            Text('Log files', style: Theme.of(context).textTheme.titleMedium),
            if (_files.isEmpty)
              const Padding(
                padding: EdgeInsets.all(8),
                child: Text('No logs yet'),
              ),
            for (final (:file, :size, :modified) in _files)
              ListTile(
                // Keep the file name on one line; scale it down on narrow screens.
                title: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    file.uri.pathSegments.last,
                    maxLines: 1,
                    softWrap: false,
                  ),
                ),
                subtitle: Text(
                  '${(size / 1024).toStringAsFixed(1)} KB · ${_formatTime(modified)}',
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: 'Replay',
                      icon: const Icon(Icons.replay),
                      onPressed: state.isConnected && _replayer == null
                          ? () => _replay(file)
                          : null,
                    ),
                    IconButton(
                      tooltip: 'Share',
                      icon: const Icon(Icons.share),
                      onPressed: () => _share(file),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
