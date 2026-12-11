import 'package:intl/intl.dart';

/// Money helpers.
///
/// Amounts are doubles rounded to 2 decimals at every step. LA3 (TC-03)
/// lists moving to integer centavos as a planned improvement.
class Money {
  Money._();

  static final NumberFormat _amount = NumberFormat('#,##0.00', 'en_US');

  /// Rounds half away from zero to 2 decimal places.
  static double round2(double value) {
    if (value.isNaN || value.isInfinite) return value;
    final sign = value < 0 ? -1 : 1;
    // The tiny offset stops values like 1.005 (stored as 1.00499...) from
    // rounding down.
    return sign * ((value.abs() * 100) + 1e-9).round() / 100;
  }

  /// "1,234.50"
  static String plain(double value) => _amount.format(value);

  /// "₱1,234.50" (on screen; the app font has the peso sign)
  static String format(double value) => '₱${_amount.format(value)}';

  /// "PHP 1,234.50" (PDF: its built-in font has no peso sign)
  static String formatPdf(double value) => 'PHP ${_amount.format(value)}';

  /// "12" for 12.0, "12.5" for 12.5
  static String number(double value) => value == value.roundToDouble()
      ? value.toStringAsFixed(0)
      : round2(value).toString();
}

/// Reads a number that Supabase may return as int, double or string.
double asDouble(Object? value) {
  if (value is num) return value.toDouble();
  if (value is String) return double.tryParse(value) ?? 0;
  return 0;
}
