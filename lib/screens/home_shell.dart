import 'package:flutter/material.dart';

import '../app_services.dart';
import '../theme.dart';
import 'earnings_screen.dart';
import 'invoice_list_screen.dart';

/// Main screen after login: Invoices and Earnings tabs with a bottom bar.
class HomeShell extends StatefulWidget {
  const HomeShell({super.key, required this.services});

  final AppServices services;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _tab = 0;

  /// Changes each time the Earnings tab is opened, so it reloads the latest
  /// paid totals.
  int _earningsVersion = 0;

  void _select(int index) {
    setState(() {
      if (index == 1 && _tab != 1) _earningsVersion++;
      _tab = index;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(
        index: _tab,
        children: [
          InvoiceListScreen(
            services: widget.services,
            onViewEarnings: () => _select(1),
          ),
          EarningsScreen(
            key: ValueKey(_earningsVersion),
            services: widget.services,
          ),
        ],
      ),
      bottomNavigationBar: DecoratedBox(
        decoration: const BoxDecoration(
          color: AppColors.surface,
          border: Border(top: BorderSide(color: AppColors.border)),
        ),
        child: NavigationBar(
          selectedIndex: _tab,
          onDestinationSelected: _select,
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.description_outlined),
              selectedIcon: Icon(Icons.description_rounded),
              label: 'Invoices',
            ),
            NavigationDestination(
              icon: Icon(Icons.bar_chart_outlined),
              selectedIcon: Icon(Icons.bar_chart_rounded),
              label: 'Earnings',
            ),
          ],
        ),
      ),
    );
  }
}
