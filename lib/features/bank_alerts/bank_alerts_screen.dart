import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:path_provider/path_provider.dart';

import 'package:intl/intl.dart';

import '../sms_capture/sms_classifier.dart';
import '../sms_capture/sms_parser.dart';
import 'pending_alerts.dart';
import '../../core/theme/app_theme.dart';

const _channel = MethodChannel('com.caldim.budgettracker/bank_alerts');

/// "Bank alerts (auto)": money alerts picked up from notifications, waiting
/// for the user. Nothing is added to the budget until the user reviews it.
class BankAlertsScreen extends StatefulWidget {
  const BankAlertsScreen({super.key});

  @override
  State<BankAlertsScreen> createState() => _BankAlertsScreenState();
}

class _BankAlertsScreenState extends State<BankAlertsScreen> with WidgetsBindingObserver {
  bool? _enabled; // null = unknown / not Android
  bool _supported = true;
  bool _loading = true;
  List<PendingAlert> _alerts = const [];
  Timer? _poll;
  final Set<String> _open = {}; // cards whose details are shown

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
    // A new alert can arrive while this screen is already open. Check every few
    // seconds so it shows up without leaving and reopening the app.
    _poll = Timer.periodic(const Duration(seconds: 3), (_) {
      if (mounted) _refresh();
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<File> _file() async {
    final dir = await getApplicationSupportDirectory();
    return File('${dir.path}/pending_bank_alerts.json');
  }

  Future<List<PendingAlert>> _readSaved() async {
    try {
      final f = await _file();
      return await f.exists() ? decodeAlerts(await f.readAsString()) : const [];
    } catch (_) {
      return const [];
    }
  }

  Future<void> _save(List<PendingAlert> a) async {
    try {
      await (await _file()).writeAsString(encodeAlerts(a), flush: true);
    } catch (_) {/* shown list still works this session */}
  }

  Future<void> _refresh() async {
    var enabled = false;
    var drained = const <PendingAlert>[];
    var supported = true;
    try {
      enabled = (await _channel.invokeMethod<bool>('isEnabled')) ?? false;
      drained = decodeAlerts(await _channel.invokeMethod<String>('drain'));
    } on MissingPluginException {
      supported = false;
    } on PlatformException {
      supported = false;
    }
    final saved = await _readSaved();
    final merged = mergeAlerts(saved, drained, nowMs: DateTime.now().millisecondsSinceEpoch);
    if (drained.isNotEmpty || merged.length != saved.length) await _save(merged);
    if (!mounted) return;
    setState(() {
      _supported = supported;
      _enabled = enabled;
      _alerts = merged;
      _loading = false;
    });
  }

  Future<void> _turnOn() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Allow CalBudget to read bank alerts?'),
        content: const Text(
          'CalBudget will look at notifications from your messaging, UPI and bank apps, and keep only '
          'messages that show money debited or credited. OTPs are ignored.\n\n'
          'The text stays on this phone. It is not uploaded or shared. Nothing is added to your budget '
          'until you review it. You can turn this off any time in Android Settings.\n\n'
          'Next, Android will open the Notification access page. Switch CalBudget on there.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Not now')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Continue')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await _channel.invokeMethod('openSettings');
    } catch (_) {}
  }

  Future<void> _dismiss(PendingAlert a) async {
    final next = _alerts.where((x) => x.id != a.id).toList();
    setState(() => _alerts = next);
    await _save(next);
  }

  /// For messages Android hides from other apps: copy the message, then tap this.
  Future<void> _pasteCopied() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (!mounted) return;
    if (text.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Nothing copied yet. Copy the bank message first.')),
      );
      return;
    }
    await context.push('/more/sms-capture', extra: text);
  }

  Future<void> _review(PendingAlert a) async {
    await context.push('/more/sms-capture', extra: a.text);
    if (!mounted) return;
    final added = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Did you add it?'),
        content: const Text('Remove this alert from the list if you saved the transaction.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Keep it')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Yes, remove')),
        ],
      ),
    );
    if (added == true) await _dismiss(a);
  }

  /// Opened only from the info button, so the screen itself stays short.
  void _whySheet() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (c) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: const [
            Text('Why can a message be missing?',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            SizedBox(height: 12),
            Text('Android hides some bank messages from apps, usually ones that carry a code.'),
            SizedBox(height: 8),
            Text('To add one: copy the SMS, then tap "Add one I copied".'),
            SizedBox(height: 8),
            Text('Or open it in Messages, tap Share, and choose "Add to CalBudget".'),
          ],
        ),
      ),
    );
  }

  String _money(int paise) => '₹${(paise / 100).toStringAsFixed(2)}';

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Bank alerts (auto)')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (!_supported)
                  const Text('This feature works on Android phones only.')
                else
                  Card(
                    color: _enabled == true ? null : cs.errorContainer,
                    child: ListTile(
                      leading: Icon(_enabled == true ? Icons.check_circle_rounded : Icons.notifications_off_outlined,
                          color: _enabled == true ? LayerPalette.income : cs.onSurfaceVariant),
                      title: Text(_enabled == true ? 'On' : 'Off'),
                      subtitle: Text(_enabled == true
                          ? 'New bank and UPI alerts appear here for you to review.'
                          : 'Bank alerts are off. Turn on Notification access.'),
                      trailing: TextButton(
                        onPressed: _turnOn,
                        child: Text(_enabled == true ? 'Settings' : 'Turn on'),
                      ),
                    ),
                  ),
                if (_supported) ...[
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: Text('Missing a message?',
                            style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
                      ),
                      TextButton.icon(
                        onPressed: _pasteCopied,
                        icon: const Icon(Icons.content_paste_rounded, size: 18),
                        label: const Text('Add one I copied'),
                      ),
                      IconButton(
                        onPressed: _whySheet,
                        icon: const Icon(Icons.info_outline_rounded),
                        tooltip: 'Why can a message be missing?',
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 4),
                if (_alerts.isEmpty && _supported)
                  const Padding(
                    padding: EdgeInsets.all(24),
                    child: Text('No alerts waiting.', textAlign: TextAlign.center),
                  ),
                for (final a in _alerts) _tile(a, cs),
              ],
            ),
    );
  }

  /// One short card per bank transaction: who, how much, when. The account,
  /// the bank reference and the cleaned message sit behind "Details".
  Widget _tile(PendingAlert a, ColorScheme cs) {
    final p = parseSms(a.text, now: a.at);
    final cls = classifyAlert(a.text, direction: p.kind);
    final text = Theme.of(context).textTheme;
    final cleaned = cleanSmsText(a.text);
    final open = _open.contains(a.id);
    final verb = switch (cls.kind) {
      'income' => 'Received',
      'saving' => 'Saved',
      'protection' => 'Insurance',
      _ => 'Spent',
    };
    final title = p.usable ? '$verb ${_money(p.amountPaise!)}' : 'Could not read this alert';
    final who = p.usable ? (p.merchant ?? 'Payee not found') : cleaned;
    final when = DateFormat('d MMM, h:mm a').format(a.at);
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16))),
                if (p.usable)
                  Chip(
                    label: Text(kindLabel(cls.kind)),
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
              ],
            ),
            Text(who, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: cs.onSurfaceVariant)),
            if (!p.usable)
              Text('Tap Review & add and type the amount.', style: text.bodySmall),
            Text(when, style: text.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
            if (open) ...[
              const SizedBox(height: 8),
              if (p.accountHint != null) Text('Account ••${p.accountHint}', style: text.bodySmall),
              if (p.refId != null) Text('Reference ${p.refId}', style: text.bodySmall),
              const SizedBox(height: 4),
              Text(cleaned, style: text.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
            ],
            const SizedBox(height: 4),
            Row(
              children: [
                TextButton(
                  onPressed: () => setState(() => open ? _open.remove(a.id) : _open.add(a.id)),
                  child: Text(open ? 'Hide details' : 'Details'),
                ),
                const Spacer(),
                TextButton(onPressed: () => _dismiss(a), child: const Text('Dismiss')),
                const SizedBox(width: 8),
                FilledButton(onPressed: () => _review(a), child: const Text('Review & add')),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
