import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../app_services.dart';
import '../data/invoice_repository.dart';
import '../models/invoice.dart';
import '../theme.dart';
import '../utils/money.dart';
import '../widgets/brand_app_bar.dart';

/// Earnings tab: paid totals per month for the last 6 months.
class EarningsScreen extends StatefulWidget {
  const EarningsScreen({super.key, required this.services});

  final AppServices services;

  @override
  State<EarningsScreen> createState() => _EarningsScreenState();
}

class _EarningsScreenState extends State<EarningsScreen> {
  static final DateFormat _shortMonth = DateFormat('MMM');
  static final DateFormat _longMonth = DateFormat('MMMM yyyy');
  static final NumberFormat _compact = NumberFormat.compact();

  List<MonthTotal>? _months;
  String? _error;

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  Future<void> _fetch() async {
    try {
      final months = await widget.services.invoices.loadMonthlyEarnings();
      if (!mounted) return;
      setState(() {
        _months = months;
        _error = null;
      });
    } on RepositoryException catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: BrandAppBar(services: widget.services),
      body: _buildBody(context),
    );
  }

  Widget _buildBody(BuildContext context) {
    final months = _months;
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(_error!, textAlign: TextAlign.center),
              const SizedBox(height: 16),
              FilledButton(
                style: FilledButton.styleFrom(minimumSize: const Size(160, 48)),
                onPressed: () {
                  setState(() => _error = null);
                  _fetch();
                },
                child: const Text('Try again'),
              ),
            ],
          ),
        ),
      );
    }
    if (months == null) {
      return const Center(child: CircularProgressIndicator());
    }

    final theme = Theme.of(context);
    final sum = Money.round2(months.fold<double>(0, (s, m) => s + m.total));
    MonthTotal? best;
    for (final m in months) {
      if (m.total > 0 && (best == null || m.total > best.total)) best = m;
    }

    return RefreshIndicator(
      onRefresh: _fetch,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(20, 24, 20, 40),
        children: [
          const PageHeader(
            overline: 'Earnings',
            title: 'Monthly earnings',
            subtitle: 'What you collected over the last 6 months.',
          ),
          const SizedBox(height: 22),
          HeroCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Overline('Paid · last 6 months', color: Color(0xCCFFFFFF)),
                const SizedBox(height: 16),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    Money.format(sum),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 40,
                      fontWeight: FontWeight.w600,
                      letterSpacing: -1,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  best == null
                      ? 'Mark an invoice as Paid to see it here.'
                      : 'Best month: ${_longMonth.format(best.month)}',
                  style: const TextStyle(
                    color: Color(0xE6FFFFFF),
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          SurfaceCard(
            padding: const EdgeInsets.fromLTRB(16, 20, 20, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Padding(
                  padding: EdgeInsets.only(left: 6),
                  child: Overline('By month'),
                ),
                const SizedBox(height: 20),
                SizedBox(height: 220, child: BarChart(_chartData(months, theme))),
              ],
            ),
          ),
          const SizedBox(height: 14),
          SurfaceCard(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(
              children: [
                for (final (i, m) in months.reversed.indexed) ...[
                  if (i > 0) const Divider(indent: 16, endIndent: 16),
                  ListTile(
                    title: Text(
                      _longMonth.format(m.month),
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    trailing: Text(
                      Money.format(m.total),
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        color: m.total > 0 ? AppColors.ink : AppColors.muted,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  BarChartData _chartData(List<MonthTotal> months, ThemeData theme) {
    final highest = months.fold<double>(0, (max, m) => m.total > max ? m.total : max);
    final maxY = highest <= 0 ? 1000.0 : highest * 1.2;
    final labelStyle = theme.textTheme.labelSmall?.copyWith(color: AppColors.muted);
    final lastIndex = months.length - 1;

    return BarChartData(
      minY: 0,
      maxY: maxY,
      alignment: BarChartAlignment.spaceAround,
      barTouchData: BarTouchData(enabled: true),
      gridData: FlGridData(
        show: true,
        drawVerticalLine: false,
        getDrawingHorizontalLine: (_) =>
            const FlLine(color: AppColors.border, strokeWidth: 1, dashArray: [4, 4]),
      ),
      borderData: FlBorderData(show: false),
      titlesData: FlTitlesData(
        topTitles: AxisTitles(sideTitles: SideTitles(showTitles: false)),
        rightTitles: AxisTitles(sideTitles: SideTitles(showTitles: false)),
        leftTitles: AxisTitles(
          sideTitles: SideTitles(
            showTitles: true,
            reservedSize: 44,
            getTitlesWidget: (value, meta) {
              if (value == meta.max) return const SizedBox.shrink();
              return Text(_compact.format(value), style: labelStyle);
            },
          ),
        ),
        bottomTitles: AxisTitles(
          sideTitles: SideTitles(
            showTitles: true,
            reservedSize: 28,
            getTitlesWidget: (value, meta) {
              final i = value.toInt();
              if (i < 0 || i >= months.length) return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(_shortMonth.format(months[i].month), style: labelStyle),
              );
            },
          ),
        ),
      ),
      barGroups: [
        for (var i = 0; i < months.length; i++)
          BarChartGroupData(
            x: i,
            barRods: [
              BarChartRodData(
                toY: months[i].total,
                width: 22,
                // Current month in full blue, earlier months lighter.
                color: i == lastIndex ? AppColors.brand : const Color(0xFF9DB6E8),
                borderRadius: const BorderRadius.vertical(top: Radius.circular(8)),
              ),
            ],
          ),
      ],
    );
  }
}
