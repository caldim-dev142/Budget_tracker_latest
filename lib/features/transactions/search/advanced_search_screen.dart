import 'dart:async';

import 'package:drift/drift.dart' show BooleanExpressionOperators, ComparableExpr, OrderingTerm;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/security/secure_store.dart';
import '../../../core/utils/app_feedback.dart';
import '../../../core/utils/money.dart';
import '../../../data/local/database.dart';
import '../../auth/providers/auth_providers.dart';
import '../providers/transactions_providers.dart';
import 'entry_filter.dart';
import '../../../core/theme/app_theme.dart';

const _savedKey = 'saved_search_filters_v1';
const _maxShown = 300;

const _kindLabels = <String, String>{
  'spending': 'Expense',
  'income': 'Income',
  'saving': 'Saving',
  'protection': 'Protection',
  'adjustment': 'Adjust',
};

/// Search every transaction (not just this month) by words, amount range, date
/// range, account and type. Filters can be saved and reused. Read-only: it
/// never changes an entry; tapping a result opens the normal edit screen.
class AdvancedSearchScreen extends ConsumerStatefulWidget {
  const AdvancedSearchScreen({super.key});

  @override
  ConsumerState<AdvancedSearchScreen> createState() => _AdvancedSearchScreenState();
}

class _AdvancedSearchScreenState extends ConsumerState<AdvancedSearchScreen> {
  final _text = TextEditingController();
  final _min = TextEditingController();
  final _max = TextEditingController();
  EntryFilter _filter = const EntryFilter();
  List<SavedFilter> _saved = const [];
  List<EntriesTableData> _results = const [];
  Map<String, String> _catNames = const {};
  bool _loading = true;
  Timer? _debounce;

  String get _householdId => ref.read(authStateProvider).valueOrNull?.householdId ?? 'local';

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final db = ref.read(appDatabaseProvider);
    final cats = await (db.select(db.categoriesTable)..where((c) => c.householdId.equals(_householdId))).get();
    final saved = decodeSavedFilters(await SecureStore.read(_savedKey));
    if (!mounted) return;
    setState(() {
      _catNames = {for (final c in cats) c.id: c.name};
      _saved = saved;
    });
    await _run();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _text.dispose();
    _min.dispose();
    _max.dispose();
    super.dispose();
  }

  void _changed() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), _run);
  }

  int? _paise(String s) {
    final v = double.tryParse(s.trim());
    if (v == null || !v.isFinite || v < 0 || v > 99999999999) return null;
    return (v * 100).round();
  }

  Future<void> _run() async {
    final db = ref.read(appDatabaseProvider);
    final from = _filter.from;
    final to = _filter.to;
    final rows = await (db.select(db.entriesTable)
          ..where((e) {
            var cond = e.householdId.equals(_householdId) & e.deletedAt.isNull() & e.parentId.isNull();
            if (from != null) cond = cond & e.entryDate.isBiggerOrEqualValue(DateTime(from.year, from.month, from.day));
            if (to != null) cond = cond & e.entryDate.isSmallerThanValue(DateTime(to.year, to.month, to.day + 1));
            return cond;
          })
          ..orderBy([(e) => OrderingTerm.desc(e.entryDate), (e) => OrderingTerm.desc(e.createdAt)]))
        .get();
    final f = _filter;
    final hits = rows
        .where((e) => f.matches(
              note: e.note ?? '',
              categoryName: _catNames[e.categoryId] ?? '',
              amountPaise: e.amountPaise,
              date: e.entryDate.toLocal(),
              kind: e.kind,
              accountId: e.accountId,
            ))
        .toList();
    if (!mounted) return;
    setState(() {
      _results = hits;
      _loading = false;
    });
  }

  void _apply(EntryFilter f, {bool syncFields = true}) {
    setState(() => _filter = f);
    if (syncFields) {
      _text.text = f.text;
      _min.text = f.minPaise == null ? '' : (f.minPaise! / 100).toString();
      _max.text = f.maxPaise == null ? '' : (f.maxPaise! / 100).toString();
    }
    _run();
  }

  Future<void> _pickDate({required bool isFrom}) async {
    final now = DateTime.now();
    final initial = (isFrom ? _filter.from : _filter.to) ?? now;
    final d = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2000),
      lastDate: DateTime(now.year + 2),
    );
    if (d == null || !mounted) return;
    _apply(isFrom ? _filter.copyWith(from: d) : _filter.copyWith(to: d), syncFields: false);
  }

  Future<void> _saveCurrent() async {
    if (_filter.isEmpty) {
      AppFeedback.showWarning(context, 'Set at least one filter before saving.');
      return;
    }
    final ctrl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Save this filter'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          maxLength: 30,
          decoration: const InputDecoration(labelText: 'Name, e.g. Big expenses'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              final v = ctrl.text.trim();
              if (v.isEmpty) return;
              Navigator.pop(ctx, v);
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    // Not at once: the dialog is still animating out and still listens to it.
    Future<void>.delayed(const Duration(milliseconds: 500), ctrl.dispose);
    if (name == null || !mounted) return;
    final list = upsertSavedFilter(_saved, SavedFilter(name, _filter));
    await SecureStore.write(_savedKey, encodeSavedFilters(list));
    if (!mounted) return;
    setState(() => _saved = list);
    AppFeedback.showSuccess(context, 'Saved "$name".');
  }

  Future<void> _deleteSaved(SavedFilter s) async {
    final list = [
      for (final x in _saved)
        if (x.name != s.name) x,
    ];
    await SecureStore.write(_savedKey, encodeSavedFilters(list));
    if (!mounted) return;
    setState(() => _saved = list);
  }

  String _day(DateTime d) => '${d.day}/${d.month}/${d.year}';

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final accounts = ref.watch(activeAccountsProvider).valueOrNull ?? const <AccountsTableData>[];
    final accountNames = {for (final a in accounts) a.id: a.name};

    var out = 0;
    var inn = 0;
    for (final e in _results) {
      if (e.kind == 'income') {
        inn += e.amountPaise.abs();
      } else if (e.kind != 'adjustment') {
        out += e.amountPaise.abs();
      }
    }
    final shown = _results.length > _maxShown ? _results.sublist(0, _maxShown) : _results;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Search all transactions'),
        actions: [
          IconButton(
            tooltip: 'Save this filter',
            icon: const Icon(Icons.bookmark_add_outlined),
            onPressed: _saveCurrent,
          ),
          if (!_filter.isEmpty)
            IconButton(
              tooltip: 'Clear all',
              icon: const Icon(Icons.filter_alt_off_rounded),
              onPressed: () => _apply(const EntryFilter()),
            ),
        ],
      ),
      body: ListView.builder(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
        itemCount: shown.length + 2,
        itemBuilder: (context, i) {
          if (i == 0) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: _text,
                  textInputAction: TextInputAction.search,
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search_rounded),
                    labelText: 'Words in note or category',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  onChanged: (v) {
                    _filter = _filter.copyWith(text: v);
                    _changed();
                  },
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _min,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: const InputDecoration(
                          labelText: 'Min amount (₹)',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                        onChanged: (v) {
                          _filter = _filter.copyWith(minPaise: _paise(v));
                          _changed();
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _max,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: const InputDecoration(
                          labelText: 'Max amount (₹)',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                        onChanged: (v) {
                          _filter = _filter.copyWith(maxPaise: _paise(v));
                          _changed();
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    ActionChip(
                      avatar: const Icon(Icons.event_rounded, size: 16),
                      label: Text(_filter.from == null ? 'From date' : 'From ${_day(_filter.from!)}'),
                      onPressed: () => _pickDate(isFrom: true),
                    ),
                    ActionChip(
                      avatar: const Icon(Icons.event_rounded, size: 16),
                      label: Text(_filter.to == null ? 'To date' : 'To ${_day(_filter.to!)}'),
                      onPressed: () => _pickDate(isFrom: false),
                    ),
                    if (_filter.from != null || _filter.to != null)
                      ActionChip(
                        avatar: const Icon(Icons.close_rounded, size: 16),
                        label: const Text('Any date'),
                        onPressed: () => _apply(_filter.copyWith(from: null, to: null), syncFields: false),
                      ),
                  ],
                ),
                const SizedBox(height: 4),
                if (accounts.isNotEmpty)
                  DropdownButtonFormField<String?>(
                    initialValue: accountNames.containsKey(_filter.accountId) ? _filter.accountId : null,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Account', border: OutlineInputBorder(), isDense: true),
                    items: [
                      const DropdownMenuItem<String?>(value: null, child: Text('Any account')),
                      for (final a in accounts) DropdownMenuItem<String?>(value: a.id, child: Text(a.name)),
                    ],
                    onChanged: (v) => _apply(_filter.copyWith(accountId: v), syncFields: false),
                  ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    for (final k in _kindLabels.entries)
                      FilterChip(
                        label: Text(k.value),
                        selected: _filter.kinds.contains(k.key),
                        onSelected: (on) {
                          final next = {..._filter.kinds};
                          on ? next.add(k.key) : next.remove(k.key);
                          _apply(_filter.copyWith(kinds: next), syncFields: false);
                        },
                      ),
                  ],
                ),
                if (_saved.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text('Saved filters', style: Theme.of(context).textTheme.labelLarge),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      for (final s in _saved)
                        InputChip(
                          label: Text(s.name),
                          onPressed: () => _apply(s.filter),
                          onDeleted: () => _deleteSaved(s),
                          deleteButtonTooltipMessage: 'Delete saved filter',
                        ),
                    ],
                  ),
                ],
                const Divider(height: 24),
              ],
            );
          }
          if (i == 1) {
            if (_loading) {
              return const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()));
            }
            return Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                _results.isEmpty
                    ? 'No transactions match.'
                    : '${_results.length} found · Spent ${MoneyFormatter.format(Money(out))}'
                        ' · Income ${MoneyFormatter.format(Money(inn))}'
                        '${_results.length > _maxShown ? '\nShowing the latest $_maxShown. Narrow the filters to see the rest.' : ''}',
                style: TextStyle(color: cs.onSurfaceVariant),
              ),
            );
          }
          final e = shown[i - 2];
          final d = e.entryDate.toLocal();
          final isIn = e.kind == 'income';
          final cat = _catNames[e.categoryId] ?? 'Uncategorized';
          final acc = e.accountId == null ? null : accountNames[e.accountId];
          return ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text(
              (e.note ?? '').isEmpty ? cat : e.note!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              '${_day(d)} · ${_kindLabels[e.kind] ?? e.kind} · $cat${acc == null ? '' : ' · $acc'}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: Text(
              '${isIn ? '+' : '−'}${MoneyFormatter.formatCompact(Money(e.amountPaise.abs()))}',
              style: TextStyle(fontWeight: FontWeight.w700, color: isIn ? LayerPalette.income : cs.onSurface),
            ),
            onTap: () => context.push('/transactions/${e.id}/edit'),
          );
        },
      ),
    );
  }
}
