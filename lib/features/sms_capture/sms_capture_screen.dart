import 'package:drift/drift.dart' hide Column;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/utils/money.dart';
import '../../data/local/database.dart';
import '../../domain/entities/entry.dart';
import '../auth/providers/auth_providers.dart';
import '../categorize/category_rules.dart';
import '../transactions/presentation/add_entry_screen.dart' show EntryPrefill;
import '../transactions/providers/transactions_providers.dart';
import 'sms_classifier.dart';
import 'sms_parser.dart';
import '../../core/theme/app_reveal.dart';
import '../../core/theme/app_theme.dart';

/// More → Add from bank SMS (Tier 2 #13). Paste (or share) one or more bank /
/// UPI messages; each becomes a draft the user reviews in the normal Add
/// screen. The message text itself is never saved.
class SmsCaptureScreen extends ConsumerStatefulWidget {
  const SmsCaptureScreen({super.key, this.initialText});
  final String? initialText;

  @override
  ConsumerState<SmsCaptureScreen> createState() => _SmsCaptureScreenState();
}

class _SmsCaptureScreenState extends ConsumerState<SmsCaptureScreen> {
  late final TextEditingController _text;
  List<ParsedSms> _parsed = const [];
  final Set<int> _added = {}; // indexes added in this session
  bool _opening = false;

  @override
  void initState() {
    super.initState();
    _text = TextEditingController(text: _limit(widget.initialText ?? ''));
    _parsed = parseSmsBatch(_text.text);
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  String _limit(String s) => s.length > maxSmsInput ? s.substring(0, maxSmsInput) : s;

  void _parse() {
    setState(() {
      _parsed = parseSmsBatch(_text.text);
      _added.clear();
    });
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final t = data?.text?.trim() ?? '';
    if (!mounted) return;
    if (t.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Clipboard is empty. Long-press the SMS and choose Copy first.')),
      );
      return;
    }
    _text.text = _limit(t);
    _parse();
  }

  Future<void> _review(int index, ParsedSms sms, String? ruleCategoryId) async {
    if (_opening) return; // double taps
    _opening = true;
    try {
      final now = DateTime.now();
      final d = sms.date;
      final isToday = d == null || (d.year == now.year && d.month == now.month && d.day == now.day);
      // The user's own category rule wins; otherwise read the wording
      // (mutual fund -> Savings, insurance -> Protection, salary -> Income...).
      final cls = classifyAlert(sms.source, direction: sms.kind);
      final kind = ruleCategoryId != null ? (sms.kind ?? 'spending') : cls.kind;
      var categoryId = ruleCategoryId;
      if (categoryId == null && cls.categoryName != null) {
        final cats = await ref.read(activeCategoriesProvider(_entryKind(kind)).future);
        categoryId = cats.where((c) => c.name.toLowerCase() == cls.categoryName!.toLowerCase()).firstOrNull?.id;
      }
      if (!mounted) return;
      final saved = await context.push<bool>(
        '/transactions/add?kind=$kind',
        extra: EntryPrefill(
          amountPaise: sms.amountPaise,
          note: sms.merchant,
          date: isToday ? now : d,
          categoryId: categoryId,
          // Unknown category: leave it empty for the user, never an old default.
          noDefaultCategory: true,
        ),
      );
      if (saved == true && mounted) setState(() => _added.add(index));
    } finally {
      _opening = false;
    }
  }

  EntryKind _entryKind(String k) => switch (k) {
        'income' => EntryKind.income,
        'saving' => EntryKind.saving,
        'protection' => EntryKind.protection,
        _ => EntryKind.spending,
      };

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final matcher = ref.watch(categoryMatcherProvider).valueOrNull;
    final names = {
      for (final c in ref.watch(activeCategoriesProvider(EntryKind.spending)).valueOrNull ?? const <CategoriesTableData>[]) c.id: c.name,
      for (final c in ref.watch(activeCategoriesProvider(EntryKind.income)).valueOrNull ?? const <CategoriesTableData>[]) c.id: c.name,
    };

    return Scaffold(
      appBar: AppBar(title: const Text('Add from bank SMS')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: AppReveal.stagger([
          Text(
            'Copy a bank or UPI SMS and paste it here — or use Share → CalBudget in your Messages app. '
            'You review every transaction before it is saved. The SMS text is not stored.',
            style: text.bodySmall?.copyWith(color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _text,
            minLines: 3,
            maxLines: 8,
            maxLength: maxSmsInput,
            decoration: InputDecoration(
              hintText: 'e.g. Rs.450.00 debited from A/c XX1234 on 03-12-26 to VPA swiggy@icici…',
              border: const OutlineInputBorder(),
              suffixIcon: _text.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'Clear',
                      icon: const Icon(Icons.close_rounded),
                      onPressed: () {
                        _text.clear();
                        _parse();
                      },
                    ),
            ),
            onChanged: (_) => _parse(),
          ),
          Row(
            children: [
              FilledButton.tonalIcon(
                onPressed: _paste,
                icon: const Icon(Icons.content_paste_rounded),
                label: const Text('Paste'),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  'Several messages? Leave an empty line between them.',
                  style: text.labelSmall?.copyWith(color: cs.onSurfaceVariant),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          for (var i = 0; i < _parsed.length; i++)
            _SmsCard(
              sms: _parsed[i],
              added: _added.contains(i),
              ruleCategoryId: _parsed[i].kind == null ? null : matcher?.match(_parsed[i].merchant ?? _parsed[i].source, _parsed[i].kind!)?.categoryId,
              categoryNames: names,
              onReview: (ruleCat) => _review(i, _parsed[i], ruleCat),
            ),
        ]),
      ),
    );
  }
}

class _SmsCard extends ConsumerWidget {
  const _SmsCard({
    required this.sms,
    required this.added,
    required this.ruleCategoryId,
    required this.categoryNames,
    required this.onReview,
  });

  final ParsedSms sms;
  final bool added;
  final String? ruleCategoryId;
  final Map<String, String> categoryNames;
  final ValueChanged<String?> onReview;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;

    if (!sms.usable) {
      return Card(
        color: cs.errorContainer.withValues(alpha: 0.4),
        margin: const EdgeInsets.only(bottom: 10),
        child: ListTile(
          leading: Icon(Icons.info_outline_rounded, color: cs.error),
          title: Text(sms.rejectReason ?? 'Could not read this message.'),
          subtitle: Text(sms.source, maxLines: 2, overflow: TextOverflow.ellipsis),
        ),
      );
    }

    final cls = classifyAlert(sms.source, direction: sms.kind);
    final income = cls.kind == 'income';
    final date = sms.date;
    final catName = ruleCategoryId == null ? null : categoryNames[ruleCategoryId];
    final dup = ref.watch(_possibleDuplicateProvider((amount: sms.amountPaise!, kind: sms.kind ?? 'spending', date: date)));

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  '${income ? '+' : '−'}${MoneyFormatter.formatCompact(Money(sms.amountPaise!))}',
                  style: text.titleLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: income ? LayerPalette.income : cs.onSurface,
                  ),
                ),
                const SizedBox(width: 8),
                Chip(
                  label: Text(sms.kind == null && cls.kind == 'spending' ? 'Type?' : kindLabel(cls.kind)),
                  visualDensity: VisualDensity.compact,
                ),
                const Spacer(),
                if (added) Icon(Icons.check_circle_rounded, color: LayerPalette.income),
              ],
            ),
            if (sms.merchant != null) Text(sms.merchant!, style: text.titleSmall),
            Text(
              [
                date == null ? 'Today' : DateFormat('d MMM yyyy').format(date),
                if (sms.accountHint != null) 'A/c ••${sms.accountHint}',
                if (catName != null) '$catName (rule)' else if (cls.categoryName != null) 'Suggested: ${cls.categoryName}',
              ].join(' · '),
              style: text.bodySmall?.copyWith(color: cs.onSurfaceVariant),
            ),
            for (final w in sms.warnings)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(w, style: text.labelSmall?.copyWith(color: Colors.orange.shade800)),
              ),
            if (dup.valueOrNull == true)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  'You already have a transaction for this amount on this day. Check it is not a duplicate.',
                  style: text.labelSmall?.copyWith(color: Colors.orange.shade800),
                ),
              ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: added
                  ? const Text('Added')
                  : FilledButton.icon(
                      onPressed: () => onReview(ruleCategoryId),
                      icon: const Icon(Icons.edit_note_rounded),
                      label: const Text('Review & add'),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

typedef _DupKey = ({int amount, String kind, DateTime? date});

/// True when an entry with the same amount and kind already exists that day.
final _possibleDuplicateProvider = FutureProvider.autoDispose.family<bool, _DupKey>((ref, key) async {
  final db = ref.watch(appDatabaseProvider);
  final householdId = ref.watch(authStateProvider).valueOrNull?.householdId ?? 'local';
  final d = key.date ?? DateTime.now();
  final from = DateTime(d.year, d.month, d.day);
  final to = DateTime(d.year, d.month, d.day + 1);
  final rows = await (db.select(db.entriesTable)
        ..where((e) =>
            e.householdId.equals(householdId) &
            e.deletedAt.isNull() &
            e.kind.equals(key.kind) &
            e.amountPaise.equals(key.amount) &
            e.entryDate.isBiggerOrEqualValue(from) &
            e.entryDate.isSmallerThanValue(to)))
      .get();
  return rows.isNotEmpty;
});
