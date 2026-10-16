import 'package:meta/meta.dart';

import 'can_frame.dart';
import 'can_id.dart';
import 'exceptions.dart';

/// Acceptance filter: a frame passes when `(frame.id & mask) == (id & mask)` and
/// the ID format matches.
///
/// Several filters are combined with OR. Error frames always pass.
///
/// ```dart
/// // All OBD-II responses 0x7E8-0x7EF.
/// await bus.setFilters([const CanFilter(id: 0x7E8, mask: 0x7F8)]);
/// ```
@immutable
final class CanFilter {
  /// Creates an ID/mask filter.
  ///
  /// ```dart
  /// const CanFilter(id: 0x18DAF100, mask: 0x1FFFFF00, isExtended: true);
  /// ```
  const CanFilter({
    required this.id,
    required this.mask,
    this.isExtended = false,
  });

  /// Matches exactly one ID.
  ///
  /// ```dart
  /// const CanFilter.exact(0x7E8);
  /// ```
  const CanFilter.exact(this.id, {this.isExtended = false})
    : mask = isExtended ? CanId.maxExtended : CanId.maxStandard;

  /// ID bits to compare.
  final int id;

  /// Bits of [id] that must match; 1 = compare, 0 = ignore.
  final int mask;

  /// Whether the filter applies to 29-bit frames.
  final bool isExtended;

  /// Throws [CanConfigException] if [id] or [mask] are out of range for the format.
  ///
  /// ```dart
  /// const CanFilter(id: 0x800, mask: 0x7FF).validate(); // throws
  /// ```
  void validate() {
    CanId.validate(id, isExtended: isExtended);
    CanId.validate(mask, isExtended: isExtended);
  }

  /// Whether [frame] passes this filter.
  ///
  /// ```dart
  /// const CanFilter.exact(0x7E8).matches(CanFrame.standard(0x7E8, [])); // true
  /// ```
  bool matches(CanFrame frame) {
    if (frame.isError) return true;
    return frame.isExtended == isExtended && (frame.id & mask) == (id & mask);
  }

  /// Whether [frame] passes any of [filters]. An empty list accepts everything.
  ///
  /// ```dart
  /// CanFilter.matchesAny(const [], frame); // true
  /// ```
  static bool matchesAny(List<CanFilter> filters, CanFrame frame) {
    if (filters.isEmpty) return true;
    for (final f in filters) {
      if (f.matches(frame)) return true;
    }
    return false;
  }

  @override
  bool operator ==(Object other) =>
      other is CanFilter &&
      other.id == id &&
      other.mask == mask &&
      other.isExtended == isExtended;

  @override
  int get hashCode => Object.hash(id, mask, isExtended);

  @override
  String toString() =>
      'CanFilter(${CanId.formatHex(id, isExtended: isExtended)}/'
      '${CanId.formatHex(mask, isExtended: isExtended)})';
}
