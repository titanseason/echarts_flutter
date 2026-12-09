/// One tick: a coordinate value + its display text.
///
/// Unlike ECharts' `ScaleTick` (`{ value }`, with labels computed later at the axis layer), this produces the label
/// together with the value: the coordinate layer only depends on `TextMeasurer` for measuring, with no further formatting dispatch.
class Tick {
  const Tick(this.value, this.label);

  /// The tick's value in the data domain.
  final num value;

  /// The formatted display text (trailing zeros trimmed to the interval precision).
  final String label;

  @override
  bool operator ==(Object other) =>
      other is Tick && other.value == value && other.label == label;

  @override
  int get hashCode => Object.hash(value, label);

  @override
  String toString() => 'Tick($value, "$label")';
}
