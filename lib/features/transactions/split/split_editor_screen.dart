import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/sync_service.dart';
import '../../../core/utils/app_feedback.dart';
import '../../../core/utils/category_icons.dart';
import '../../../core/utils/input_formatters.dart';
import '../../../core/utils/money.dart';
import '../../../domain/entities/entry.dart';
import '../../recurring/providers/recurring_providers.dart' show recurringCategoryNamesProvider;
import '../providers/transactions_providers.dart';
import 'split_service.dart';
import '../../household/household_role.dart';
import '../../../core/theme/app_theme.dart';

/// Opens the split editor for the transaction [entryId] (anchor or any part).
/// Returns true when the split was saved or removed.
Future<bool> openSplitEditor(BuildContext context, String entryId) async {
  final saved = await Navigator.of(context).push<bool>(
    MaterialPageRoute(builder: (_) => SplitEditorScreen(entryId: entryId)),
  );
  return saved ?? false;
}

class _LineState {
  _LineState({this.entryId, this.categoryId, int? amountPaise})
      : ctrl = TextEditingController(
          text: amountPaise == null
              ? ''
              : (amountPaise % 100 == 0
                  ? (amountPaise ~/ 100).toString()
                  : (amountPaise / 100).toStringAsFixed(2)),
        );

  final String? entryId;
  String? categoryId;
  final TextEditingController ctrl;

  int get paise {
    final v = double.tryParse(ctrl.text.trim());
    if (v == null) return 0;
    return Money.fromRupees(v).paise;
  }
}

class SplitEditorScreen extends ConsumerStatefulWidget {
  const SplitEditorScreen({super.key, required this.entryId});

  final String entryId;

  @override
  ConsumerState<SplitEditorScreen> createState() => _SplitEditorScreenState();
}

class _SplitEditorScreenState extends ConsumerState<SplitEditorScreen> {
  SplitGroup? _group;
  String? _loadError;
  final List<_LineState> _lines = [];
  bool _saving = false;
  String? _initialSig;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final l in _lines) {
      l.ctrl.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    final group = await ref.read(splitServiceProvider).loadGroup(widget.entryId);
    if (!mounted) return;
    if (group == null) {
      setState(() => _loadError = 'Transaction not found.');
      return;
    }
    if (!SplitService.splittableKinds.contains(group.anchor.kind)) {
      setState(() => _loadError = 'Only expenses and income can be split.');
      return;
    }
    setState(() {
      _group = group;
      for (final row in group.rows) {
        _lines.add(_LineState(
          entryId: row.id,
          categoryId: row.categoryId,
          amountPaise: row.amountPaise,
        ));
      }
      if (_lines.length == 1) {
        // Fresh split: start with the full amount on the first part and an empty second part.
        _lines.add(_LineState());
      }
      _initialSig = _signature();
    });
  }

  int get _allocated => _lines.fold<int>(0, (s, l) => s + l.paise);

  EntryKind get _kind =>
      _group?.anchor.kind == 'income' ? EntryKind.income : EntryKind.spending;

  Future<void> _save() async {
    if (!ref.read(householdRoleProvider).canEdit) {
      AppFeedback.showWarning(context, 'You have view-only access to this household.');
      return;
    }
    final group = _group;
    if (group == null) return;
    final lines = [
      for (final l in _lines)
        SplitLine(entryId: l.entryId, categoryId: l.categoryId ?? '', amountPaise: l.paise),
    ];
    final error = SplitService.validate(lines, group.totalPaise);
    if (error != null) {
      AppFeedback.showWarning(context, error);
      return;
    }
    setState(() => _saving = true);
    try {
      await ref.read(splitServiceProvider).saveSplit(entryId: group.anchor.id, lines: lines);
      ref.read(syncServiceProvider).triggerSync();
      if (!mounted) return;
      AppFeedback.showSuccess(context, 'Split saved');
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      AppFeedback.showError(context, e is SplitException ? e.message : 'Could not save the split', error: e);
    }
  }

  Future<void> _removeSplit() async {
    if (!ref.read(householdRoleProvider).canEdit) {
      AppFeedback.showWarning(context, 'You have view-only access to this household.');
      return;
    }
    final group = _group;
    if (group == null) return;
    final ok = await AppFeedback.showConfirmDialog(
      context,
      title: 'Remove split?',
      message: 'The parts are merged back into one transaction of '
          '${MoneyFormatter.formatCompact(Money(group.totalPaise))}.',
      confirmLabel: 'Remove split',
      isDestructive: true,
    );
    if (!ok || !mounted) return;
    setState(() => _saving = true);
    try {
      await ref.read(splitServiceProvider).removeSplit(group.anchor.id);
      ref.read(syncServiceProvider).triggerSync();
      if (!mounted) return;
      AppFeedback.showSuccess(context, 'Split removed');
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      AppFeedback.showError(context, e is SplitException ? e.message : 'Could not remove the split', error: e);
    }
  }

  Future<void> _pickCategory(_LineState line) async {
    final picked = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => DraggableScrollableSheet(
        initialChildSize: 0.7,
        maxChildSize: 0.95,
        minChildSize: 0.4,
        expand: false,
        builder: (_, scrollCtrl) => _SplitCategorySheet(kind: _kind, scrollController: scrollCtrl),
      ),
    );
    if (picked != null && mounted) setState(() => line.categoryId = picked);
  }

  String _signature() => _lines.map((l) => '${l.entryId}:${l.categoryId}:${l.ctrl.text}').join('|');

  /// Android back / app-bar back: ask before throwing away an unsaved split.
  Widget _guard(Widget child) => PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) async {
          if (didPop || _saving) return;
          if (_initialSig == null || _signature() == _initialSig) {
            Navigator.of(context).pop();
            return;
          }
          final discard = await AppFeedback.showConfirmDialog(
            context,
            title: 'Discard split changes?',
            message: 'The transaction stays as it was.',
            confirmLabel: 'Discard',
            isDestructive: true,
          );
          if (discard && mounted) Navigator.of(context).pop();
        },
        child: child,
      );

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final names = ref.watch(recurringCategoryNamesProvider).valueOrNull ?? const <String, String>{};
    final group = _group;

    if (_loadError != null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Split')),
        body: Center(child: Text(_loadError!, style: TextStyle(color: cs.error))),
      );
    }
    if (group == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Split')),
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    final total = group.totalPaise;
    final remaining = total - _allocated;
    final balanced = remaining == 0;

    return _guard(Scaffold(
      appBar: AppBar(
        title: const Text('Split transaction'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: TextButton(
              onPressed: _saving ? null : _save,
              child: _saving
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : Text('Save', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: cs.primary)),
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: cs.primaryContainer.withValues(alpha: 0.3),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('TOTAL', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 0.6, color: cs.onSurfaceVariant)),
                      Text(MoneyFormatter.formatCompact(Money(total)),
                          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                    ],
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(balanced ? 'FULLY ALLOCATED' : (remaining > 0 ? 'LEFT TO ALLOCATE' : 'OVER BY'),
                        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 0.6, color: cs.onSurfaceVariant)),
                    Text(
                      MoneyFormatter.formatCompact(Money(remaining.abs())),
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: balanced ? LayerPalette.income : cs.error,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          for (var i = 0; i < _lines.length; i++)
            Padding(
              key: ObjectKey(_lines[i]),
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: Semantics(
                    container: true,
                    child: OutlinedButton(
                      onPressed: () => _pickCategory(_lines[i]),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size.fromHeight(52),
                        alignment: Alignment.centerLeft,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      ),
                      child: Text(
                        _lines[i].categoryId == null
                            ? 'Category *'
                            : (names[_lines[i].categoryId] ?? 'Category'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    flex: 2,
                    // Own semantics node, labelled, so screen readers (and UI
                    // tests) see the amount box and the Category button as two
                    // separate controls.
                    child: Semantics(
                    container: true,
                    label: 'Amount for part ${i + 1}',
                    child: TextField(
                      controller: _lines[i].ctrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      inputFormatters: [AppInputFormatters.positiveDecimal()],
                      textAlign: TextAlign.right,
                      decoration: const InputDecoration(prefixText: '₹ ', hintText: '0'),
                      onChanged: (_) => setState(() {}),
                    ),
                    ),
                  ),
                  SizedBox(
                    width: 40,
                    child: i == 0
                        ? null
                        : IconButton(
                            tooltip: 'Remove part',
                            icon: const Icon(Icons.close_rounded),
                            onPressed: () {
                              final removed = _lines[i];
                              setState(() => _lines.removeAt(i));
                              // Dispose after the row has left the tree.
                              WidgetsBinding.instance
                                  .addPostFrameCallback((_) => removed.ctrl.dispose());
                            },
                          ),
                  ),
                ],
              ),
            ),
          Row(
            children: [
              TextButton.icon(
                onPressed: () => setState(() => _lines.add(_LineState(
                      amountPaise: remaining > 0 ? remaining : null,
                    ))),
                icon: const Icon(Icons.add_rounded),
                label: const Text('Add part'),
              ),
              const Spacer(),
              if (!balanced && remaining > 0 && _lines.isNotEmpty)
                TextButton(
                  onPressed: () => setState(() {
                    final last = _lines.last;
                    final v = last.paise + remaining;
                    last.ctrl.text = v % 100 == 0 ? (v ~/ 100).toString() : (v / 100).toStringAsFixed(2);
                  }),
                  child: const Text('Put rest in last part'),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'Each part is recorded on its own category, so budgets and reports count it once. '
            'Date, account and note stay the same as the original.',
            style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
          ),
          if (group.isSplit) ...[
            const SizedBox(height: 24),
            OutlinedButton.icon(
              onPressed: _saving ? null : _removeSplit,
              icon: Icon(Icons.call_merge_rounded, color: cs.error),
              label: Text('Remove split', style: TextStyle(color: cs.error)),
            ),
          ],
        ],
      ),
    ));
  }
}

class _SplitCategorySheet extends ConsumerStatefulWidget {
  const _SplitCategorySheet({required this.kind, required this.scrollController});

  final EntryKind kind;
  final ScrollController scrollController;

  @override
  ConsumerState<_SplitCategorySheet> createState() => _SplitCategorySheetState();
}

class _SplitCategorySheetState extends ConsumerState<_SplitCategorySheet> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final wanted = widget.kind == EntryKind.income ? 'income' : 'spending';
    return ref.watch(activeCategoriesProvider(widget.kind)).when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => Center(child: Text('Error loading categories: $e')),
          data: (all) {
            final q = _query.toLowerCase();
            final list = all
                .where((c) => c.kind.toLowerCase() == wanted)
                .where((c) => q.isEmpty || c.name.toLowerCase().contains(q))
                .toList();
            return Column(
              children: [
                const SizedBox(height: 16),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: TextField(
                    decoration: const InputDecoration(
                      hintText: 'Search categories...',
                      prefixIcon: Icon(Icons.search_rounded),
                    ),
                    onChanged: (v) => setState(() => _query = v),
                  ),
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: list.isEmpty
                      ? Center(child: Text('No categories found', style: TextStyle(color: cs.onSurfaceVariant)))
                      : ListView.builder(
                          controller: widget.scrollController,
                          itemCount: list.length,
                          itemBuilder: (_, i) {
                            final c = list[i];
                            return ListTile(
                              leading: Icon(categoryIcon(c.name, c.kind, c.groupCode), color: categoryIconColor(c.kind)),
                              title: Text(c.name),
                              onTap: () => Navigator.of(context).pop(c.id),
                            );
                          },
                        ),
                ),
              ],
            );
          },
        );
  }
}
