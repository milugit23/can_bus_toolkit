import 'package:meta/meta.dart';

/// A network node (`BU_`).
///
/// ```dart
/// for (final n in db.nodes) print('${n.name}: ${n.comment ?? ''}');
/// ```
@immutable
final class DbcNode {
  /// Creates a node.
  ///
  /// ```dart
  /// const DbcNode(name: 'ECU1');
  /// ```
  const DbcNode({required this.name, this.comment, this.attributes = const {}});

  /// Node name.
  final String name;

  /// Comment from `CM_ BU_`.
  final String? comment;

  /// Attribute assignments from `BA_ ... BU_`, raw text.
  final Map<String, String> attributes;

  @override
  String toString() => 'DbcNode($name)';
}
