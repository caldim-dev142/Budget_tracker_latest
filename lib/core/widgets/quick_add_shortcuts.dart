import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:quick_actions/quick_actions.dart';

/// Shortcut ids shown when the user long-presses the CalBudget icon.
const quickAddExpense = 'quick_add_expense';
const quickAddIncome = 'quick_add_income';

/// The screen a shortcut opens, or null for an id we do not know.
String? quickAddRoute(String type) => switch (type) {
      quickAddExpense => '/transactions/add?kind=spending',
      quickAddIncome => '/transactions/add?kind=income',
      _ => null,
    };

/// Adds "Add expense" and "Add income" to the app icon's long-press menu
/// (Android). Opens the normal Add entry screen: no new way of saving, so
/// every rule that applies to a normal entry still applies. Draws nothing.
class QuickAddShortcuts extends StatefulWidget {
  const QuickAddShortcuts({super.key, required this.child});

  final Widget child;

  @override
  State<QuickAddShortcuts> createState() => _QuickAddShortcutsState();
}

class _QuickAddShortcutsState extends State<QuickAddShortcuts> {
  @override
  void initState() {
    super.initState();
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      final qa = QuickActions();
      qa.initialize((type) {
        final route = quickAddRoute(type);
        if (route == null || !mounted) return;
        // Wait for the first frame so a cold start from a shortcut has a router.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) GoRouter.of(context).push(route);
        });
      });
      qa.setShortcutItems(const [
        ShortcutItem(type: quickAddExpense, localizedTitle: 'Add expense'),
        ShortcutItem(type: quickAddIncome, localizedTitle: 'Add income'),
      ]);
    } catch (e) {
      debugPrint('[QuickAdd] shortcuts not available: $e');
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
