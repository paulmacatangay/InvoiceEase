/// Philippine Tax Identification Number (TIN) helpers.
class Tin {
  Tin._();

  static String digits(String value) => value.replaceAll(RegExp(r'\D'), '');

  /// A 9-digit TIN, optionally followed by a 3- or 5-digit branch code.
  static bool isValid(String value) {
    final d = digits(value);
    return d.length == 9 || d.length == 12 || d.length == 14;
  }

  /// "123-456-789", "123-456-789-000" or "123-456-789-00000".
  static String format(String value) {
    final d = digits(value);
    if (d.length < 9) return value.trim();
    final base = '${d.substring(0, 3)}-${d.substring(3, 6)}-${d.substring(6, 9)}';
    return d.length > 9 ? '$base-${d.substring(9)}' : base;
  }
}
