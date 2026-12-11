import 'package:flutter/material.dart';

import '../models/invoice.dart';
import '../theme.dart';

/// Paid / Unpaid / Cancelled label. Tapping it toggles Paid and Unpaid when
/// [onTap] is set; cancelled invoices can't be tapped.
class StatusPill extends StatelessWidget {
  const StatusPill({
    super.key,
    required this.status,
    this.onTap,
    this.busy = false,
  });

  final InvoiceStatus status;
  final VoidCallback? onTap;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final (color, background, icon) = switch (status) {
      InvoiceStatus.paid => (AppColors.paid, AppColors.paidBg, Icons.check_circle_rounded),
      InvoiceStatus.unpaid => (AppColors.unpaid, AppColors.unpaidBg, Icons.schedule_rounded),
      InvoiceStatus.cancelled => (AppColors.muted, const Color(0xFFEFF1F4), Icons.block_rounded),
    };
    final tap = status == InvoiceStatus.cancelled ? null : onTap;

    return Tooltip(
      message: tap == null ? status.label : 'Tap to mark as ${status.toggled.label}',
      child: Material(
        color: background,
        shape: const StadiumBorder(),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: busy ? null : tap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (busy)
                  SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2, color: color),
                  )
                else
                  Icon(icon, size: 14, color: color),
                const SizedBox(width: 4),
                Text(
                  status.label,
                  style: TextStyle(
                    color: color,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
