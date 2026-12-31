import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../data/queries.dart';
import '../../l10n/gen/app_localizations.dart';

class HomeShell extends ConsumerWidget {
  const HomeShell({super.key, required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final today = DateUtils.dateOnly(DateTime.now());
    final overdue = (ref.watch(deadlinesProvider).valueOrNull ?? const [])
        .where((d) => d.dueDate.isBefore(today))
        .length;
    return Scaffold(
      body: navigationShell,
      // Five labels share the width, so on a phone they do not grow with the
      // system text: "Операции" would break in two.
      bottomNavigationBar: MediaQuery.withClampedTextScaling(
        maxScaleFactor: switch (MediaQuery.sizeOf(context).width) {
          < 360 => 0.9,
          < 430 => 1.15,
          _ => 1.3,
        },
        // On iPhones (the web version) the rounded screen corners cut off the
        // first and last labels, so the bar is drawn a little inside them.
        child: Padding(
          padding: kIsWeb ? const EdgeInsets.fromLTRB(10, 0, 10, 6) : EdgeInsets.zero,
          child: NavigationBar(
        selectedIndex: navigationShell.currentIndex,
        onDestinationSelected: (index) => navigationShell.goBranch(
          index,
          initialLocation: index == navigationShell.currentIndex,
        ),
        destinations: [
          NavigationDestination(
            icon: const Icon(Icons.home_outlined),
            selectedIcon: const Icon(Icons.home),
            label: l10n.navHome,
          ),
          NavigationDestination(
            icon: const Icon(Icons.receipt_long_outlined),
            selectedIcon: const Icon(Icons.receipt_long),
            label: l10n.navOperations,
          ),
          NavigationDestination(
            icon: const Icon(Icons.account_balance_wallet_outlined),
            selectedIcon: const Icon(Icons.account_balance_wallet),
            label: l10n.navAccounts,
          ),
          NavigationDestination(
            icon: Badge.count(
              count: overdue,
              isLabelVisible: overdue > 0,
              child: const Icon(Icons.pie_chart_outline),
            ),
            selectedIcon: Badge.count(
              count: overdue,
              isLabelVisible: overdue > 0,
              child: const Icon(Icons.pie_chart),
            ),
            label: l10n.navBudgets,
          ),
          NavigationDestination(
            icon: const Icon(Icons.settings_outlined),
            selectedIcon: const Icon(Icons.settings),
            label: l10n.navSettings,
          ),
        ],
      ))),
    );
  }
}
