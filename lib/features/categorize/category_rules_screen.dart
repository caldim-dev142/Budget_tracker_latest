import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/app_feedback.dart';
import '../../data/local/database.dart';
import '../../domain/entities/entry.dart';
import '../transactions/providers/transactions_providers.dart';
import 'category_rules.dart';
import '../household/household_role.dart';
import '../../shared/widgets/app_states.dart';
import '../../core/theme/app_theme.dart';

/// More → Auto-categorise. Lists the household's rules and lets the user add,
/// edit and delete them (with Undo).
class CategoryRulesScreen extends ConsumerWidget {
  const CategoryRulesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;
    final rulesAsync = ref.watch(categoryRulesProvider);
    final names = {
      for (final c in ref.watch(activeCategoriesProvider(EntryKind.spending)).valueOrNull ?? const <CategoriesTableData>[]) c.id: c.name,
      for (final c in ref.watch(activeCategoriesProvider(EntryKind.income)).valueOrNull ?? const <CategoriesTableData>[]) c.id: c.name,
    };

    return Scaffold(
      appBar: AppBar(title: const Text('Auto-categorise')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => showCategoryRuleEditor(context),
        icon: const Icon(Icons.add_rounded),
        label: const Text('New rule'),
      ),
      body: rulesAsync.when(
        loading: () => const AppLoadingList(),
        error: (e, _) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text('Could not load rules: ${AppFeedback.formatError(e)}', style: TextStyle(color: cs.error)),
          ),
        ),
        data: (rules) {
          if (rules.isEmpty) return const _EmptyState();
          return ListView.separated(
            padding: const EdgeInsets.only(top: 8, bottom: 96),
            itemCount: rules.length + 1,
            separatorBuilder: (_, i) => i == 0 ? const SizedBox.shrink() : const Divider(height: 1, indent: 72),
            itemBuilder: (context, i) {
              if (i == 0) {
                return Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                  child: Text(
                    'When a note or bank statement description contains the text, CalBudget picks the category for you. '
                    'You can still change it before saving.',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                  ),
                );
              }
              final r = rules[i - 1];
              final catName = names[r.categoryId];
              return ListTile(
                leading: CircleAvatar(
                  backgroundColor: (r.kind == 'income' ? LayerPalette.income : cs.primary).withValues(alpha: 0.12),
                  child: Icon(
                    r.kind == 'income' ? Icons.south_west_rounded : Icons.north_east_rounded,
                    color: r.kind == 'income' ? LayerPalette.income : cs.primary,
                    size: 20,
                  ),
                ),
                title: Text('"${r.pattern}"', style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Text(
                  catName == null
                      ? 'Category no longer available — this rule is ignored. Tap to fix.'
                      : '${r.kind == 'income' ? 'Income' : 'Expense'} → $catName',
                  style: catName == null ? TextStyle(color: cs.error) : null,
                ),
                onTap: () => showCategoryRuleEditor(context, rule: r),
                trailing: IconButton(
                  tooltip: 'Delete rule',
                  icon: const Icon(Icons.delete_outline_rounded),
                  onPressed: () => _delete(context, ref, r),
                ),
              );
            },
          );
        },
      ),
    );
  }

  Future<void> _delete(BuildContext context, WidgetRef ref, CategoryRulesTableData r) async {
    final db = ref.read(appDatabaseProvider);
    await deleteCategoryRule(db, r.id);
    triggerRulesSync(ref);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text('Rule "${r.pattern}" deleted'),
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () async {
            await restoreCategoryRule(db, r.id);
            triggerRulesSync(ref);
          },
        ),
      ));
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Center(
      child: SingleChildScrollView(child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.auto_awesome_rounded, size: 56, color: cs.primary),
            const SizedBox(height: 16),
            Text('No rules yet', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Text(
              'Teach CalBudget once — e.g. "swiggy" → Food — and it will pick that category '
              'when you type a note, import a bank statement or paste a bank SMS.',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
            ),
          ],
        ),
      )),
    );
  }
}

/// Add / edit a rule. Prefill values are used for a new rule (e.g. from a
/// transaction's note). Returns true when a rule was saved.
Future<bool> showCategoryRuleEditor(
  BuildContext context, {
  CategoryRulesTableData? rule,
  String? initialPattern,
  String? initialKind,
  String? initialCategoryId,
}) async {
  final saved = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
    builder: (_) => _RuleEditorSheet(
      rule: rule,
      initialPattern: initialPattern,
      initialKind: initialKind,
      initialCategoryId: initialCategoryId,
    ),
  );
  return saved ?? false;
}

class _RuleEditorSheet extends ConsumerStatefulWidget {
  const _RuleEditorSheet({this.rule, this.initialPattern, this.initialKind, this.initialCategoryId});

  final CategoryRulesTableData? rule;
  final String? initialPattern;
  final String? initialKind;
  final String? initialCategoryId;

  @override
  ConsumerState<_RuleEditorSheet> createState() => _RuleEditorSheetState();
}

class _RuleEditorSheetState extends ConsumerState<_RuleEditorSheet> {
  late final TextEditingController _pattern;
  late String _kind;
  String? _categoryId;
  String? _error;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _pattern = TextEditingController(text: widget.rule?.pattern ?? normalizeForMatch(widget.initialPattern ?? ''));
    final k = widget.rule?.kind ?? widget.initialKind ?? 'spending';
    _kind = ruleKinds.contains(k) ? k : 'spending';
    _categoryId = widget.rule?.categoryId ?? widget.initialCategoryId;
  }

  @override
  void dispose() {
    _pattern.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!ref.read(householdRoleProvider).canEdit) {
      AppFeedback.showWarning(context, 'You have view-only access to this household.');
      return;
    }
    if (_saving) return; // duplicate taps
    final problem = validatePattern(_pattern.text);
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    if (_categoryId == null) {
      setState(() => _error = 'Choose a category.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final db = ref.read(appDatabaseProvider);
      await saveCategoryRule(
        db,
        householdId: ref.read(categoryRulesHouseholdIdProvider),
        id: widget.rule?.id,
        pattern: _pattern.text,
        kind: _kind,
        categoryId: _categoryId!,
      );
      triggerRulesSync(ref);
      if (mounted) Navigator.pop(context, true);
    } on RuleValidationException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _saving = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Could not save the rule: ${AppFeedback.formatError(e)}';
        _saving = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final kind = _kind == 'income' ? EntryKind.income : EntryKind.spending;
    final catsAsync = ref.watch(activeCategoriesProvider(kind));
    final cats = (catsAsync.valueOrNull ?? const <CategoriesTableData>[])
        .where((c) => c.kind.toLowerCase() == _kind)
        .toList();
    final selectedStillValid = _categoryId != null && cats.any((c) => c.id == _categoryId);

    return Padding(
      padding: EdgeInsets.fromLTRB(20, 16, 20, 16 + MediaQuery.of(context).viewInsets.bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(widget.rule == null ? 'New rule' : 'Edit rule',
              style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 16),
          TextField(
            controller: _pattern,
            autofocus: widget.rule == null && (widget.initialPattern ?? '').isEmpty,
            maxLength: maxPatternLength,
            textInputAction: TextInputAction.done,
            decoration: const InputDecoration(
              labelText: 'When the description contains',
              hintText: 'e.g. swiggy, uber, salary',
              helperText: 'Not case-sensitive. Use a short, distinctive word.',
            ),
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
          ),
          const SizedBox(height: 12),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'spending', label: Text('Expense'), icon: Icon(Icons.north_east_rounded)),
              ButtonSegment(value: 'income', label: Text('Income'), icon: Icon(Icons.south_west_rounded)),
            ],
            selected: {_kind},
            onSelectionChanged: (s) => setState(() {
              _kind = s.first;
              _categoryId = null; // categories differ per kind
            }),
          ),
          const SizedBox(height: 12),
          if (catsAsync.isLoading)
            const LinearProgressIndicator()
          else
            DropdownButtonFormField<String>(
              key: ValueKey('cat-$_kind'),
              initialValue: selectedStillValid ? _categoryId : null,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Use category'),
              items: [
                for (final c in cats) DropdownMenuItem(value: c.id, child: Text(c.name, overflow: TextOverflow.ellipsis)),
              ],
              onChanged: (v) => setState(() {
                _categoryId = v;
                _error = null;
              }),
            ),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(_error!, style: TextStyle(color: cs.error)),
          ],
          const SizedBox(height: 20),
          FilledButton(
            onPressed: _saving ? null : _save,
            child: _saving
                ? const SizedBox(height: 20, width: 20, child: CircularProgressIndicator(strokeWidth: 2))
                : const Text('Save rule'),
          ),
        ],
      ),
    );
  }
}
