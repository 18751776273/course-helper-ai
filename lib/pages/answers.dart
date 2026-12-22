import 'package:flutter/material.dart';
import '../assistant/answer_monitor.dart';

class AnswersPage extends StatelessWidget {
  final AnswerMonitor? monitor;
  const AnswersPage({super.key, this.monitor});

  @override
  Widget build(BuildContext context) {
    final controller = monitor ?? answerMonitor;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final colors = Theme.of(context).colorScheme;
        final running = controller.running;
        return Scaffold(
          appBar: AppBar(
            title: const Text('答题'),
            backgroundColor: colors.primary,
            foregroundColor: Colors.white,
          ),
          body: SafeArea(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
                  child: SizedBox(
                    width: double.infinity,
                    height: 52,
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: running
                            ? colors.errorContainer
                            : colors.primary,
                        foregroundColor: running
                            ? colors.onErrorContainer
                            : colors.onPrimary,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                      onPressed: () {
                        if (running) {
                          controller.stop();
                        } else {
                          controller.start();
                        }
                      },
                      icon: Icon(
                        running ? Icons.stop_rounded : Icons.play_arrow_rounded,
                        size: 26,
                      ),
                      label: Text(
                        running ? '停止监听' : '开始监听',
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: ListView.separated(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    itemCount: controller.entries.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (context, index) =>
                        _Line(controller.entries[index]),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _Line extends StatelessWidget {
  final AnswerEntry entry;
  const _Line(this.entry);
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final time = TimeOfDay.fromDateTime(entry.at);
    final stamp =
        '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 15),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 62,
            child: Text(
              stamp,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colors.onSurfaceVariant,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (entry.accounts.isEmpty)
                  Text(entry.message, style: theme.textTheme.bodyMedium)
                else ...[
                  Wrap(
                    spacing: 14,
                    runSpacing: 8,
                    children: entry.accounts.map((r) {
                      final (mark, color) = switch (r.state) {
                        Receipt.success => (
                          '√',
                          theme.brightness == Brightness.dark
                              ? Colors.greenAccent
                              : Colors.green.shade800,
                        ),
                        Receipt.failed => ('×', colors.error),
                        Receipt.pending => ('…', colors.onSurfaceVariant),
                        Receipt.sending => ('…', colors.primary),
                        Receipt.skipped => ('–', colors.onSurfaceVariant),
                      };
                      return Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(text: r.user.name),
                            TextSpan(
                              text: ' $mark',
                              style: TextStyle(
                                color: color,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ],
                        ),
                        style: theme.textTheme.titleSmall,
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    [
                      entry.message,
                      for (final r in entry.accounts)
                        if (r.reason.isNotEmpty) '${r.user.name} ${r.reason}',
                    ].join(' · '),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
