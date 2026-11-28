import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../alerts/alert_providers.dart';
import '../ask/ask_button.dart';
import '../alerts/alerts_screen.dart';
import '../dashboard/dashboard_screen.dart';
import '../profile/profile_screen.dart';
import '../upi/upi_pay_screen.dart';
import 'app_drawer.dart';

/// Main shell shown after unlock: sidebar + dashboard + alert/profile actions.
class HomeShell extends ConsumerWidget {
  const HomeShell({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final unread = ref.watch(unreadAlertCountProvider);
    return Scaffold(
      drawer: const AppDrawer(),
      appBar: AppBar(
        title: const Text('Accounflow'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: FilledButton.icon(
              style: FilledButton.styleFrom(
                // The theme makes buttons full-width; in the app bar that is
                // an unbounded width.
                minimumSize: const Size(0, 36),
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 14),
              ),
              icon: const Icon(Icons.currency_rupee, size: 18),
              label: const Text('Pay'),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const UpiPayScreen()),
              ),
            ),
          ),
          IconButton(
            tooltip: 'Alerts',
            icon: Badge(
              isLabelVisible: unread > 0,
              label: Text('$unread'),
              child: const Icon(Icons.notifications_outlined),
            ),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const AlertsScreen()),
            ),
          ),
          IconButton(
            tooltip: 'Profile',
            icon: const Icon(Icons.person_outline),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const ProfileScreen()),
            ),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: const DashboardScreen(),
      floatingActionButton: const AskButton(),
    );
  }
}
