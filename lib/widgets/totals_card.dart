import 'package:flutter/material.dart';

import '../models/invoice.dart';
import '../theme.dart';
import '../utils/money.dart';

/// Subtotal, discount, VAT breakdown, total, withholding tax and amount due.
/// Used by the form and the detail screen.
class TotalsCard extends StatelessWidget {
  const TotalsCard({
    super.key,
    required this.totals,
    required this.discountPct,
    required this.taxPct,
    this.cwtPct = 0,
    this.showVat,
    this.creditedAmount = 0,
  });

  final InvoiceTotals totals;
  final double discountPct;

  /// VAT rate (12 for VAT-registered sellers).
  final double taxPct;

  /// Withholding tax rate.
  final double cwtPct;

  /// Show the VAT breakdown. Defaults to true when [taxPct] is above 0.
  final bool? showVat;

  /// Total of credit memos (detail screen only).
  final double creditedAmount;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bold = theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700);
    final vat = showVat ?? taxPct > 0;
    final hasWithholding = totals.withholding > 0;
    final hasCredits = creditedAmount > 0;

    Widget finalRow(String label, double value) => Row(
          children: [
            Text(label, style: theme.textTheme.titleMedium),
            const Spacer(),
            Text(Money.format(value), style: bold),
          ],
        );

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            _row('Subtotal', Money.format(totals.subtotal)),
            if (totals.discount > 0 || discountPct > 0)
              _row(
                'Discount (${Money.number(discountPct)}%)',
                '- ${Money.format(totals.discount)}',
              ),
            if (vat) ...[
              _row('VATable sales', Money.format(totals.vatableSales)),
              if (totals.vatExemptSales > 0)
                _row('VAT-exempt sales', Money.format(totals.vatExemptSales)),
              if (totals.zeroRatedSales > 0)
                _row('Zero-rated sales', Money.format(totals.zeroRatedSales)),
              _row('VAT (${Money.number(taxPct)}%)', Money.format(totals.tax)),
            ],
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 10),
              child: Divider(),
            ),
            if (!hasWithholding && !hasCredits)
              finalRow('Total', totals.total)
            else ...[
              _row('Total', Money.format(totals.total), strong: true),
              if (hasWithholding) ...[
                _row(
                  'Less: Withholding tax (${Money.number(cwtPct)}%)',
                  '- ${Money.format(totals.withholding)}',
                ),
                if (!hasCredits) ...[
                  const SizedBox(height: 6),
                  finalRow('Amount due', totals.amountDue),
                ] else
                  _row('Amount due', Money.format(totals.amountDue), strong: true),
              ],
              if (hasCredits) ...[
                _row('Less: Credit memos', '- ${Money.format(creditedAmount)}'),
                const SizedBox(height: 6),
                finalRow(
                  'Balance due',
                  Money.round2(totals.amountDue - creditedAmount).clamp(0, double.infinity).toDouble(),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }

  Widget _row(String label, String value, {bool strong = false}) {
    final weight = strong ? FontWeight.w700 : FontWeight.w500;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                color: strong ? AppColors.ink : AppColors.muted,
                fontWeight: strong ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Text(value, style: TextStyle(fontWeight: weight)),
        ],
      ),
    );
  }
}
