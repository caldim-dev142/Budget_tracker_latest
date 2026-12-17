import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/security/secure_store.dart';
import '../auth/providers/auth_providers.dart';

/// Storage key for "this user has seen the welcome guide". One key per user so
/// a second account on the same phone also gets the tour.
String guideSeenKey(String userId) => 'app_guide_seen_$userId';

/// Marks the guide as seen for the signed-in user. Safe to call repeatedly;
/// storage errors are ignored (the guide may then show once more).
Future<void> markGuideSeen(WidgetRef ref) async {
  final userId = ref.read(authStateProvider).valueOrNull?.userId;
  if (userId == null) return;
  try {
    await SecureStore.write(guideSeenKey(userId), 'true');
  } catch (_) {}
}

/// Opens the welcome guide once for a user who has not seen it. Renders
/// [child] unchanged. Placed inside the signed-in shell.
class FirstRunGuide extends ConsumerStatefulWidget {
  const FirstRunGuide({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<FirstRunGuide> createState() => _FirstRunGuideState();
}

class _FirstRunGuideState extends ConsumerState<FirstRunGuide> {
  // One automatic prompt per app run, even if the shell is rebuilt.
  static String? _promptedFor;

  @override
  void initState() {
    super.initState();
    Future.microtask(_maybeShow);
  }

  Future<void> _maybeShow() async {
    final userId = ref.read(authStateProvider).valueOrNull?.userId;
    if (userId == null || _promptedFor == userId) return;
    _promptedFor = userId;
    String? seen;
    try {
      seen = await SecureStore.read(guideSeenKey(userId));
    } catch (_) {
      return; // Unknown storage state: do not nag.
    }
    if (seen == 'true' || !mounted) return;
    context.push('/guide');
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
