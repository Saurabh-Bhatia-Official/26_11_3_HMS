import 'dart:math' as math;

/// Shared currency and mandatory 25% minimum advance payment helpers.
///
/// All arithmetic is performed in integer paise so rounding matches the Spring
/// Boot backend (`BigDecimal` with `RoundingMode.CEILING` to whole paise).
class AdvancePaymentValidator {
  const AdvancePaymentValidator._();

  static const int minimumAdvancePercent = 25;

  static const String minimumAdvanceErrorMessage =
      'Minimum advance payment required is 25% of the total payable amount.';

  /// Exact ceiling of `totalPayablePaise * 25%` in integer paise.
  ///
  /// Examples:
  /// - ₹1,000 (100000p) -> ₹250 (25000p)
  /// - ₹2,000 (200000p) -> ₹500 (50000p)
  /// - ₹8,000 (800000p) -> ₹2,000 (200000p)
  /// - ₹101p -> 26p (ceil(25.25))
  static int calculateMinimumAdvancePaise(int totalPayablePaise) {
    if (totalPayablePaise <= 0) return 0;
    return (totalPayablePaise + 3) ~/ 4;
  }

  /// Remaining balance after subtracting valid collected payments.
  static int calculateRemainingBalancePaise(
    int totalPayablePaise,
    int collectedPaise,
  ) {
    if (totalPayablePaise <= 0) return 0;
    final clampedCollected = math.max(0, collectedPaise);
    return math.max(0, totalPayablePaise - clampedCollected);
  }

  /// Parses a rupee string (e.g. `"650"`, `"650.5"`, `"650.50"`, `"₹1,250.25"`)
  /// into exact integer paise without floating-point truncation drift.
  ///
  /// Returns `null` for blank, malformed, or more-than-2-decimal inputs.
  static int? parseRupeesToPaise(String raw) {
    final cleaned = raw.trim().replaceAll('₹', '').replaceAll(',', '').trim();
    if (cleaned.isEmpty) return null;

    final match = RegExp(r'^(-?)(\d+)(?:\.(\d{1,2}))?$').firstMatch(cleaned);
    if (match == null) return null;

    final isNegative = match.group(1) == '-';
    final rupeesPart = int.tryParse(match.group(2)!);
    if (rupeesPart == null) return null;

    final decimalsRaw = match.group(3) ?? '';
    final paisePart = int.parse(decimalsRaw.padRight(2, '0'));
    final total = rupeesPart * 100 + paisePart;
    return isNegative ? -total : total;
  }

  /// Formats integer paise as Indian Rupee text (e.g. `₹2,000.00` or `₹2,000`).
  static String formatRupees(int paise, {bool showZeroDecimals = true}) {
    final isNeg = paise < 0;
    final absPaise = paise.abs();
    final rupees = absPaise ~/ 100;
    final frac = absPaise % 100;
    final rupeeStr = rupees.toString();
    final formattedRupees = _groupIndianDigits(rupeeStr);
    final prefix = isNeg ? '-₹' : '₹';
    if (!showZeroDecimals && frac == 0) {
      return '$prefix$formattedRupees';
    }
    return '$prefix$formattedRupees.${frac.toString().padLeft(2, '0')}';
  }

  static String _groupIndianDigits(String digits) {
    if (digits.length <= 3) return digits;
    final lastThree = digits.substring(digits.length - 3);
    final rest = digits.substring(0, digits.length - 3);
    final buffer = StringBuffer();
    for (var i = 0; i < rest.length; i++) {
      buffer.write(rest[i]);
      final remaining = rest.length - i - 1;
      if (remaining > 0 && remaining % 2 == 0) {
        buffer.write(',');
      }
    }
    buffer.write(',');
    buffer.write(lastThree);
    return buffer.toString();
  }

  /// Validates an advance payment against the total actual payable amount.
  ///
  /// Returns `null` when valid, or a user-facing validation message otherwise.
  static String? validateAdvancePaymentPaise({
    required int totalPayablePaise,
    required int? advancePaise,
    bool mandatory = true,
  }) {
    if (advancePaise == null) {
      return 'Enter a valid amount';
    }
    if (advancePaise < 0) {
      return 'Advance amount cannot be negative.';
    }
    if (totalPayablePaise <= 0) {
      return mandatory && advancePaise <= 0
          ? 'Enter a valid total payable amount greater than ₹0.'
          : null;
    }
    if (mandatory && advancePaise == 0) {
      return minimumAdvanceErrorMessage;
    }
    final minAdvancePaise = calculateMinimumAdvancePaise(totalPayablePaise);
    if (advancePaise < minAdvancePaise) {
      return minimumAdvanceErrorMessage;
    }
    if (advancePaise > totalPayablePaise) {
      return 'Advance payment cannot exceed total payable amount (${formatRupees(totalPayablePaise)}).';
    }
    return null;
  }
}
