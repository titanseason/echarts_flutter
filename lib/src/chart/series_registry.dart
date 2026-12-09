import 'series_context.dart';

/// Registry mapping `series.type` to [SeriesRenderer].
///
/// **Invariants**
/// - One type maps to exactly one renderer; a repeated registration is
///   overwritten by the later one (upper layers may swap implementations).
/// - An unregistered type resolves to `null`: the caller skips that series
///   instead of throwing — in Task 2, with only axes present, `line` /
///   `bar` etc. all take this branch.
/// - Only holds frozen SP3 contract types; never sees Widget / BuildContext.
class SeriesRegistry {
  /// Creates a registry; [renderers] can be injected in one go (type → renderer).
  SeriesRegistry([Map<String, SeriesRenderer>? renderers])
      : _renderers = <String, SeriesRenderer>{...?renderers};

  final Map<String, SeriesRenderer> _renderers;

  /// Registers (or overrides) the renderer for a type.
  ///
  /// [type] must be a non-empty string: an empty key can never match a
  /// `series.type`, which is a caller assembly error, so [ArgumentError]
  /// is thrown directly.
  void register(String type, SeriesRenderer renderer) {
    if (type.isEmpty) {
      throw ArgumentError.value(type, 'type', 'series type must not be empty');
    }
    _renderers[type] = renderer;
  }

  /// Registers in bulk; same semantics as [register].
  void registerAll(Map<String, SeriesRenderer> renderers) {
    renderers.forEach(register);
  }

  /// Returns the renderer for a type; `null` when unregistered.
  SeriesRenderer? resolve(String type) => _renderers[type];

  /// Whether no renderer has been registered yet (the Task 2 default state).
  bool get isEmpty => _renderers.isEmpty;

  /// Registered types, for debugging / test assertions only.
  Iterable<String> get types => _renderers.keys;

  /// Read-only view, preventing external code from bypassing [register] and mutating the table directly.
  Map<String, SeriesRenderer> get renderers =>
      Map<String, SeriesRenderer>.unmodifiable(_renderers);
}
