import 'package:flutter/material.dart';

import '../app_services.dart';
import '../screens/business_profile_screen.dart';
import '../theme.dart';
import 'wordmark.dart';

/// Top bar of the main tabs: the InvoiceEase wordmark on the left and the
/// account avatar (business initials) on the right. The page title is shown
/// once, in the page header below it.
class BrandAppBar extends StatelessWidget implements PreferredSizeWidget {
  const BrandAppBar({super.key, required this.services});

  final AppServices services;

  @override
  Size get preferredSize => const Size.fromHeight(64);

  @override
  Widget build(BuildContext context) {
    return AppBar(
      toolbarHeight: 64,
      titleSpacing: 20,
      title: const Wordmark(height: 30),
      actions: [
        AccountMenu(services: services),
        const SizedBox(width: 16),
      ],
    );
  }
}

/// Round avatar with the business initials. Opens a menu with the account
/// details and Log out.
class AccountMenu extends StatelessWidget {
  const AccountMenu({super.key, required this.services});

  final AppServices services;

  static String initialsOf(String name) {
    final words = name
        .trim()
        .split(RegExp(r'[\s@._-]+'))
        .where((w) => w.isNotEmpty)
        .toList();
    if (words.isEmpty) return '?';
    final first = words.first[0];
    final second = words.length > 1 ? words[1][0] : '';
    return (first + second).toUpperCase();
  }

  Future<void> _confirmSignOut(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Log out?'),
        content: const Text('You can log back in any time with your email.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Log out'),
          ),
        ],
      ),
    );
    if (ok == true) await services.auth.signOut();
  }

  @override
  Widget build(BuildContext context) {
    final name = services.auth.businessName;
    final email = services.auth.email ?? '';

    return PopupMenuButton<String>(
      tooltip: 'Account',
      offset: const Offset(0, 52),
      onSelected: (value) {
        if (value == 'logout') _confirmSignOut(context);
        if (value == 'profile') {
          Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => BusinessProfileScreen(services: services),
            ),
          );
        }
      },
      itemBuilder: (context) => [
        PopupMenuItem<String>(
          enabled: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                name,
                style: const TextStyle(
                  color: AppColors.ink,
                  fontWeight: FontWeight.w700,
                  fontSize: 15,
                ),
              ),
              if (email.isNotEmpty)
                Text(email, style: const TextStyle(color: AppColors.muted, fontSize: 13)),
            ],
          ),
        ),
        const PopupMenuDivider(),
        const PopupMenuItem<String>(
          value: 'profile',
          child: Row(
            children: [
              Icon(Icons.storefront_outlined, size: 20, color: AppColors.ink),
              SizedBox(width: 12),
              Text('Business profile', style: TextStyle(color: AppColors.ink)),
            ],
          ),
        ),
        const PopupMenuItem<String>(
          value: 'logout',
          child: Row(
            children: [
              Icon(Icons.logout_rounded, size: 20, color: AppColors.ink),
              SizedBox(width: 12),
              Text('Log out', style: TextStyle(color: AppColors.ink)),
            ],
          ),
        ),
      ],
      child: CircleAvatar(
        radius: 20,
        backgroundColor: AppColors.brandSoft,
        child: Text(
          initialsOf(name),
          style: const TextStyle(
            color: AppColors.brand,
            fontWeight: FontWeight.w800,
            fontSize: 14,
          ),
        ),
      ),
    );
  }
}
