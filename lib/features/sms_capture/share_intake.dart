import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

/// Receives text shared to CalBudget from another app (Android share sheet,
/// e.g. a bank SMS from the Messages app) and opens the SMS capture screen
/// with it. Uses a tiny platform channel in MainActivity; no SMS permission.
///
/// Mounted inside the signed-in shell, so shared text waits on the Android
/// side until the user is signed in and unlocked.
class ShareIntake extends StatefulWidget {
  const ShareIntake({super.key, required this.child});
  final Widget child;

  static const channel = MethodChannel('com.caldim.budgettracker/share');

  @override
  State<ShareIntake> createState() => _ShareIntakeState();
}

class _ShareIntakeState extends State<ShareIntake> {
  bool _opening = false;

  @override
  void initState() {
    super.initState();
    ShareIntake.channel.setMethodCallHandler((call) async {
      if (call.method == 'sharedTextAvailable') await _take();
      return null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _take());
  }

  @override
  void dispose() {
    ShareIntake.channel.setMethodCallHandler(null);
    super.dispose();
  }

  Future<void> _take() async {
    if (_opening || !mounted) return;
    _opening = true;
    try {
      final text = await ShareIntake.channel.invokeMethod<String>('takeSharedText');
      if (text != null && text.trim().isNotEmpty && mounted) {
        context.push('/more/sms-capture', extra: text);
      }
    } on MissingPluginException {
      // Not Android (or tests): nothing to receive.
    } on PlatformException {
      // Ignore: sharing is a convenience, the app keeps working.
    } finally {
      _opening = false;
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
