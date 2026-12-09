/// Numeric convergence utilities for the coordinate layer: converge floating-point results by “significant digits”,
/// eliminating IEEE 754 tail errors such as `0.30000000000000004`.
///
/// Why not a fixed number of decimal places: the magnitude of a scale's domain is not fixed. Fixing 10 decimal places would round
/// legitimate small-magnitude values like `1e-12` straight to `0` (a log axis can well land in
/// `[1e-12, 1e-9]`), causing duplicate ticks and a non-invertible `invert`.
library;

/// Default number of significant digits kept (consistent with the existing SP1/SP2 alignment results).
const int kDefaultSignificantDigits = 10;

/// Converges [value] to [significantDigits] significant digits.
///
/// Convergence is **relative to magnitude**: `0.2` stays `0.2`, `20` stays `20`, `1e6` stays
/// `1e6`, and `1e-12` does not degenerate to `0`.
///
/// - Non-finite values and `0` are returned as-is.
/// - Rounds “by significant digits” via `toStringAsExponential`, then takes the nearest double with
///   [double.parse], avoiding the precision loss of fixed-point formats at extreme magnitudes.
double roundSignificant(double value,
    {int significantDigits = kDefaultSignificantDigits}) {
  if (!value.isFinite || value == 0) {
    return value;
  }
  if (significantDigits < 1) {
    throw ArgumentError.value(
      significantDigits,
      'significantDigits',
      'must be >= 1',
    );
  }
  return double.parse(value.toStringAsExponential(significantDigits - 1));
}
