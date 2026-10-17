import 'dart:convert';

import 'package:can_bus_toolkit/core.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A frame the user saved on the Send screen.
class SavedCommand {
  SavedCommand({required this.name, required this.frame, this.periodMs});

  factory SavedCommand.fromJson(Map<String, Object?> j) => SavedCommand(
    name: j['name']! as String,
    frame: CanFrame.parse(j['frame']! as String),
    periodMs: j['periodMs'] as int?,
  );

  final String name;
  final CanFrame frame;
  final int? periodMs;

  Map<String, Object?> toJson() => {
    'name': name,
    'frame': frame.toCandumpString(),
    'periodMs': periodMs,
  };
}

/// Small settings persisted with shared_preferences.
class Settings {
  Settings(this._prefs);

  static Future<Settings> load() async =>
      Settings(await SharedPreferences.getInstance());

  final SharedPreferences _prefs;

  bool get hasConnectedBefore => _prefs.getBool('hasConnectedBefore') ?? false;
  Future<void> markConnected() => _prefs.setBool('hasConnectedBefore', true);

  List<SavedCommand> get commands {
    final raw = _prefs.getString('commands');
    if (raw == null) return [];
    try {
      return [
        for (final j in jsonDecode(raw) as List<Object?>)
          SavedCommand.fromJson(j! as Map<String, Object?>),
      ];
    } on Object {
      return [];
    }
  }

  Future<void> saveCommands(List<SavedCommand> list) => _prefs.setString(
    'commands',
    jsonEncode([for (final c in list) c.toJson()]),
  );

  /// Custom adapters as `vid:pid:type:name` lines.
  List<String> get customDevices => _prefs.getStringList('customDevices') ?? [];
  Future<void> saveCustomDevices(List<String> list) =>
      _prefs.setStringList('customDevices', list);
}
