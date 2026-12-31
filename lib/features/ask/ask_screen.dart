// "Ask CalBudget": a chat-style screen. Answers always come from the app's own
// calculations. The two AI switches are off until the user turns them on.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_reveal.dart';
import '../../core/theme/fluid_motion.dart';
import '../insights/insights_models.dart';
import 'ask_data.dart';
import 'ask_suggestions.dart';

/// The first suggestions shown before anything is typed.
final List<String> kAskSuggestions = [for (final s in kAskPool) s.text];

/// The suggestion questions, grouped so the first screen shows a few topic
/// buttons instead of a long list. Every question in [kAskPool] sits in exactly
/// one group, so none of them is lost.
class AskGroup {
  const AskGroup(this.title, this.icon, this.questions);
  final String title;
  final IconData icon;
  final List<String> questions;
}

const List<AskGroup> kAskGroups = [
  AskGroup('This month', Icons.calendar_month_rounded, [
    'Summarise this month',
    'Why is my Remaining low?',
    'How much did I spend this month?',
    'Compare with last month',
  ]),
  AskGroup('Spending & income', Icons.pie_chart_rounded, [
    'Where did my money go?',
    'What was my biggest expense?',
    'Any unusual spending?',
    'Which subscriptions repeat?',
    'How much income did I get?',
  ]),
  AskGroup('Saving & accounts', Icons.savings_rounded, [
    'How much did I save?',
    'Am I on track with my goals?',
    'What are my account balances?',
  ]),
  AskGroup('Debts & bills', Icons.receipt_long_rounded, [
    'How are my debts?',
    'How much do I owe on my credit cards?',
    'Which bills are upcoming?',
    'Will I run low on cash?',
  ]),
  AskGroup('Help with the app', Icons.help_outline_rounded, [
    'Where do I find the PDF report?',
    'How do I add a missed bank alert?',
    'Can I stop CalBudget reading my SMS?',
  ]),
];

class AskScreen extends ConsumerStatefulWidget {
  const AskScreen({super.key});

  @override
  ConsumerState<AskScreen> createState() => _AskScreenState();
}

class _AskScreenState extends ConsumerState<AskScreen> {
  final _controller = TextEditingController();
  final _scroll = ScrollController();

  @override
  void dispose() {
    _controller.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _send(String text) async {
    final t = text.trim();
    if (t.isEmpty) return;
    _controller.clear();
    FocusScope.of(context).unfocus();
    await ref.read(askControllerProvider.notifier).ask(t);
    if (!mounted) return;
    await Future<void>.delayed(const Duration(milliseconds: 60));
    if (_scroll.hasClients) {
      _scroll.animateTo(
        _scroll.position.maxScrollExtent,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(askControllerProvider);
    final cs = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Ask CalBudget'),
        actions: [
          IconButton(
            tooltip: 'AI settings',
            icon: const Icon(Icons.tune_rounded),
            onPressed: () => showModalBottomSheet<void>(
              context: context,
              isScrollControlled: true,
              showDragHandle: true,
              builder: (_) => const _AiSettingsSheet(),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: state.messages.isEmpty
                ? _Intro(onPick: _send)
                : ListView.builder(
                    controller: _scroll,
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                    itemCount: state.messages.length + (state.busy ? 1 : 0),
                    itemBuilder: (_, i) {
                      if (i >= state.messages.length) {
                        return const _TypingBubble();
                      }
                      return AppReveal(
                        key: ValueKey('ask-msg-$i'),
                        duration: const Duration(milliseconds: 300),
                        dy: 10,
                        child: _Bubble(
                          message: state.messages[i],
                          onAsk: state.busy ? null : _send,
                        ),
                      );
                    },
                  ),
          ),
          // Suggestion chips above the keyboard. They re-rank as the user types,
          // so "bill" brings up the bills and debts questions first.
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: _controller,
            builder: (_, value, __) {
              final typing = value.text.trim().isNotEmpty;
              if (state.messages.isEmpty && !typing) return const SizedBox.shrink();
              final chips = rankSuggestions(value.text);
              return SizedBox(
                height: 44,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  itemCount: chips.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 8),
                  itemBuilder: (_, i) => ActionChip(
                    label: Text(chips[i]),
                    onPressed: state.busy
                        ? null
                        : () {
                            HapticFeedback.selectionClick();
                            _send(chips[i]);
                          },
                  ),
                ),
              );
            },
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _controller,
                      maxLength: 300,
                      textInputAction: TextInputAction.send,
                      onSubmitted: _send,
                      decoration: InputDecoration(
                        hintText: 'Ask about your money…',
                        counterText: '',
                        filled: true,
                        fillColor: cs.surfaceContainerHighest,
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 12),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(24),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    tooltip: 'Send',
                    onPressed: state.busy
                        ? null
                        : () {
                            HapticFeedback.lightImpact();
                            _send(_controller.text);
                          },
                    icon: const Icon(Icons.send_rounded),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Intro extends StatelessWidget {
  const _Intro({required this.onPick});
  final ValueChanged<String> onPick;

  /// The questions of one topic, in a sheet. Tapping one asks it.
  void _openGroup(BuildContext context, AskGroup g) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(g.title,
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            ),
            for (final q in g.questions)
              ListTile(
                title: Text(q),
                trailing: const Icon(Icons.north_east_rounded, size: 18),
                onTap: () {
                  HapticFeedback.selectionClick();
                  Navigator.pop(sheet);
                  onPick(q);
                },
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: AppFloat(
            amplitude: 4,
            cycles: 2,
            child: Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                color: cs.primaryContainer,
                shape: BoxShape.circle,
              ),
              child: Icon(Icons.auto_awesome_rounded, size: 32, color: cs.primary),
            ),
          ),
        ),
        const SizedBox(height: 14),
        const AppReveal(
          child: Text(
            'Ask about your own numbers',
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
          ),
        ),
        const SizedBox(height: 8),
        AppReveal(
          delay: const Duration(milliseconds: 80),
          child: Text(
            'Every figure comes from your CalBudget data and is calculated on '
            'your phone. Nothing is changed by asking.',
            style: TextStyle(color: cs.onSurfaceVariant, height: 1.4),
          ),
        ),
        const SizedBox(height: 20),
        AppReveal(
          delay: const Duration(milliseconds: 160),
          dy: 8,
          child: Align(
            alignment: Alignment.centerLeft,
            child: ActionChip(
              avatar: Icon(Icons.bolt_rounded, size: 18, color: cs.primary),
              label: const Text('Summarise this month'),
              onPressed: () {
                HapticFeedback.selectionClick();
                onPick('Summarise this month');
              },
            ),
          ),
        ),
        const SizedBox(height: 16),
        LayoutBuilder(
          builder: (context, box) {
            final w = (box.maxWidth - 10) / 2;
            return Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (var i = 0; i < kAskGroups.length; i++)
                  AppReveal(
                    delay: Duration(milliseconds: 200 + 60 * i),
                    dy: 8,
                    child: SizedBox(
                      width: w,
                      child: _TopicTile(
                        group: kAskGroups[i],
                        onTap: () => _openGroup(context, kAskGroups[i]),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _TopicTile extends StatelessWidget {
  const _TopicTile({required this.group, required this.onTap});
  final AskGroup group;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: Theme.of(context).cardColor,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: cs.outlineVariant),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 96),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: cs.primaryContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(group.icon, size: 20, color: cs.primary),
                ),
                const SizedBox(height: 10),
                Text(group.title,
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14, height: 1.2)),
                const SizedBox(height: 2),
                Text('${group.questions.length} questions',
                    style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Bubble extends StatefulWidget {
  const _Bubble({required this.message, this.onAsk});
  final AskMessage message;

  /// Sends a suggested question. Null while an answer is being worked out.
  final ValueChanged<String>? onAsk;

  @override
  State<_Bubble> createState() => _BubbleState();
}

class _BubbleState extends State<_Bubble> {
  bool _showNumbers = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final m = widget.message;

    if (m.isUser) {
      return Align(
        alignment: Alignment.centerRight,
        child: Container(
          margin: const EdgeInsets.only(bottom: 10, left: 48),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: cs.primary,
            borderRadius: BorderRadius.circular(18),
          ),
          child: Text(m.text, style: TextStyle(color: cs.onPrimary)),
        ),
      );
    }

    final report = m.report;
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.only(bottom: 12, right: 24),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: cs.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (m.reworded != null)
              Text(m.reworded!, style: const TextStyle(height: 1.4))
            else if (report != null)
              for (final l in report.lines)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(l.text,
                      style: TextStyle(
                        height: 1.4,
                        color: l.tone == InsightTone.watch
                            ? Colors.orange.shade800
                            : null,
                      )),
                )
            else
              Text(m.text, style: const TextStyle(height: 1.4)),
            if (m.reworded != null && report != null) ...[
              TextButton(
                style: TextButton.styleFrom(
                    padding: EdgeInsets.zero,
                    minimumSize: const Size(0, 32),
                    alignment: Alignment.centerLeft),
                onPressed: () => setState(() => _showNumbers = !_showNumbers),
                child: Text(_showNumbers ? 'Hide the numbers' : 'See the numbers'),
              ),
              if (_showNumbers)
                for (final l in report.lines)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(l.text,
                        style: TextStyle(
                            fontSize: 13, color: cs.onSurfaceVariant)),
                  ),
            ],
            if (report != null || m.reworded != null) ...[
              const SizedBox(height: 4),
              Text(
                m.reworded != null
                    ? 'Figures calculated by CalBudget; wording by AI and '
                        'checked against them.'
                    : 'Calculated by CalBudget from your own entries.',
                style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant),
              ),
            ],
            if (m.suggestions.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text('Did you mean one of these?',
                  style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (final q in m.suggestions)
                    ActionChip(
                      label: Text(q),
                      onPressed: widget.onAsk == null
                          ? null
                          : () {
                              HapticFeedback.selectionClick();
                              widget.onAsk!(q);
                            },
                    ),
                ],
              ),
            ],
            if (m.openPath != null) ...[
              const SizedBox(height: 4),
              TextButton.icon(
                style: TextButton.styleFrom(
                    padding: EdgeInsets.zero,
                    minimumSize: const Size(0, 32),
                    alignment: Alignment.centerLeft),
                onPressed: () {
                  final path = m.openPath!;
                  if (const ['/dashboard', '/transactions', '/budget', '/reports', '/more']
                      .contains(path)) {
                    context.go(path);
                  } else {
                    context.push(path);
                  }
                },
                icon: const Icon(Icons.open_in_new_rounded, size: 16),
                label: Text(m.openLabel ?? 'Open'),
              ),
            ],
            if (m.note != null) ...[
              const SizedBox(height: 4),
              Text(m.note!,
                  style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
            ],
          ],
        ),
      ),
    );
  }
}

class _AiSettingsSheet extends ConsumerWidget {
  const _AiSettingsSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final consent = ref.watch(askConsentProvider);
    final n = ref.read(askConsentProvider.notifier);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('AI help (optional)',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            const Text(
              'Both switches are off by default. With them off, Ask CalBudget '
              'works on your phone and sends nothing anywhere. The AI never '
              'does the maths: it only helps understand a question or reword '
              'an answer CalBudget has already calculated.',
              style: TextStyle(height: 1.4),
            ),
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('AI understanding'),
              subtitle: const Text(
                  'Sends only the question you type, when the built-in '
                  'matcher does not recognise it, so the AI can understand it '
                  'or answer a general question in words. None of your '
                  'figures are sent, and answers that contain amounts or '
                  'percentages are not shown.'),
              value: consent.understanding,
              onChanged: n.setUnderstanding,
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Friendlier wording'),
              subtitle: const Text(
                  'Sends the calculated answer, including its figures, to be '
                  'reworded. If the reworded text has any figure CalBudget did '
                  'not calculate, it is thrown away and the original is shown.'),
              value: consent.wording,
              onChanged: consent.understanding ? n.setWording : null,
            ),
            const SizedBox(height: 4),
            Text(
              'Needs an internet connection and a signed-in account. If AI help '
              'is unavailable or its daily limit is reached, the built-in '
              'matcher is used instead.',
              style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}

/// Three softly bouncing dots shown while CalBudget works out an answer.
class _TypingBubble extends StatefulWidget {
  const _TypingBubble();

  @override
  State<_TypingBubble> createState() => _TypingBubbleState();
}

class _TypingBubbleState extends State<_TypingBubble>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (!FluidMotion.isReducedMotion(context)) _c.repeat();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Semantics(
      label: 'CalBudget is working on your answer',
      child: ExcludeSemantics(
        child: Align(
          alignment: Alignment.centerLeft,
          child: Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              color: cs.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(18),
            ),
            child: AnimatedBuilder(
              animation: _c,
              builder: (context, _) {
                return Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < 3; i++)
                      Padding(
                        padding: EdgeInsets.only(right: i == 2 ? 0 : 5),
                        child: Opacity(
                          opacity: 0.35 + 0.65 * _pulse((_c.value - i * 0.18) % 1.0),
                          child: Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              color: cs.primary,
                              shape: BoxShape.circle,
                            ),
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  /// 0 to 1 and back to 0 over one cycle.
  double _pulse(double t) => t < 0.5 ? t * 2 : (1 - t) * 2;
}
