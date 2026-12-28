import 'dart:convert';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:levit_flutter/levit_flutter.dart';
import 'package:levit_monitor/spi.dart';

const mono = TextStyle(fontFamily: 'monospace', fontSize: 12);
const panePadding = EdgeInsets.all(20);

Color objectColor(BuildContext context, String kind) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  return switch (kind) {
    'scope' => dark ? const Color(0xff86b6ef) : const Color(0xff255c97),
    'controller' => dark ? const Color(0xffb7a4f1) : const Color(0xff65419e),
    'service' ||
    'store' =>
      dark ? const Color(0xffe8b679) : const Color(0xff8a571a),
    'view' => dark ? const Color(0xff8fd1d9) : const Color(0xff256570),
    _ => dark ? const Color(0xff89e6bc) : const Color(0xff186546),
  };
}

Color warningColor(BuildContext context) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  return dark ? const Color(0xfff0b865) : const Color(0xff9a6700);
}

Color severityColor(BuildContext context, LevitDiagnosticSeverity severity) {
  final colors = Theme.of(context).colorScheme;
  return switch (severity) {
    LevitDiagnosticSeverity.error => colors.error,
    LevitDiagnosticSeverity.warning => warningColor(context),
    LevitDiagnosticSeverity.info => objectColor(context, 'scope'),
  };
}

Color taskStatusColor(BuildContext context, String status) {
  final colors = Theme.of(context).colorScheme;
  return switch (status.toLowerCase()) {
    'running' || 'started' || 'active' => colors.primary,
    'succeeded' || 'completed' || 'complete' => objectColor(context, 'var'),
    'failed' || 'error' || 'timedout' => colors.error,
    'cancelled' || 'canceled' || 'dropped' => warningColor(context),
    'queued' || 'pending' || 'retrywaiting' => objectColor(context, 'scope'),
    _ => colors.onSurfaceVariant,
  };
}

class StatusDot extends StatelessWidget {
  const StatusDot(this.color, {super.key, this.size = 8});

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      );
}

class StatusPill extends StatelessWidget {
  const StatusPill(this.label, {super.key, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        decoration: BoxDecoration(
          color: color.withAlpha(26),
          border: Border.all(color: color.withAlpha(90)),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          label,
          style: mono.copyWith(
            fontSize: 10,
            fontWeight: FontWeight.w700,
            color: color,
          ),
        ),
      );
}

class ClearableSearchField extends StatelessWidget {
  const ClearableSearchField({
    super.key,
    required this.controller,
    required this.query,
    required this.onChanged,
    required this.onClear,
    required this.labelText,
    this.hintText,
    this.focusNode,
    this.prefixIcon,
    this.outlined = false,
  });

  final TextEditingController controller;
  final LxReadable<String> query;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;
  final String labelText;
  final String? hintText;
  final FocusNode? focusNode;
  final IconData? prefixIcon;
  final bool outlined;

  @override
  Widget build(BuildContext context) {
    return LWatch.value<String>(
      query,
      (text) => TextField(
        controller: controller,
        focusNode: focusNode,
        onChanged: onChanged,
        decoration: InputDecoration(
          labelText: labelText,
          hintText: hintText,
          prefixIcon: prefixIcon != null ? Icon(prefixIcon, size: 18) : null,
          suffixIcon: text.isEmpty
              ? null
              : IconButton(
                  tooltip: 'Clear $labelText',
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(
                    minWidth: 28,
                    minHeight: 28,
                  ),
                  icon: const Icon(Icons.close, size: 16),
                  onPressed: onClear,
                ),
          border: outlined ? const OutlineInputBorder() : null,
          isDense: true,
        ),
      ),
    );
  }
}

class KindBadge extends StatelessWidget {
  final String kind;
  const KindBadge(this.kind, {super.key});

  @override
  Widget build(BuildContext context) {
    final color = objectColor(context, kind);
    final label = switch (kind) {
      'scope' => 'S',
      'controller' => 'C',
      'store' => 'ST',
      'service' => 'DI',
      'view' => 'UI',
      'computed' => 'comp',
      'asyncComputed' => 'async comp',
      'reactive' || 'other' => 'rx',
      _ => kind,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withAlpha(22),
        border: Border.all(color: color.withAlpha(85)),
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(
        label,
        style: mono.copyWith(
          fontSize: 10,
          fontWeight: FontWeight.bold,
          color: color,
        ),
      ),
    );
  }
}

class Panel extends StatelessWidget {
  const Panel(this.child, {super.key});
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerLow,
          border: Border.all(color: Theme.of(context).dividerColor),
          borderRadius: BorderRadius.circular(8),
        ),
        child: child,
      );
}

class JsonPayload extends StatelessWidget {
  const JsonPayload(this.data, {super.key});
  final Object? data;

  @override
  Widget build(BuildContext context) {
    final text = const JsonEncoder.withIndent('  ').convert(data);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: SelectableText(
            text,
            key: const PageStorageKey('payload-scroll'),
            semanticsLabel: text,
            style: mono,
          ),
        ),
        IconButton(
          tooltip: 'Copy JSON',
          visualDensity: VisualDensity.compact,
          icon: const Icon(Icons.copy, size: 15),
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: text));
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text('Copied JSON.'),
                  duration: Duration(seconds: 2),
                ),
              );
            }
          },
        ),
      ],
    );
  }
}

class FactList extends StatelessWidget {
  const FactList(this.facts, {super.key});
  final Map<String, Object?> facts;

  @override
  Widget build(BuildContext context) => Wrap(
        spacing: 24,
        runSpacing: 12,
        children: [
          for (final e in facts.entries)
            Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  e.key,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                ),
                Text('${e.value ?? '—'}', style: mono),
              ],
            ),
        ],
      );
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.title, {super.key});
  final String title;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 18, bottom: 8),
        child: Text(
          title,
          style: Theme.of(context)
              .textTheme
              .titleSmall
              ?.copyWith(fontSize: 14, fontWeight: FontWeight.bold),
        ),
      );
}

/// Keeps the list and the selected record usable in narrow embedded DevTools panes.
class InspectorSplit extends StatelessWidget {
  final Widget list, detail;
  final bool showDetail;
  final VoidCallback back;
  final String backLabel;

  const InspectorSplit({
    super.key,
    required this.list,
    required this.detail,
    required this.showDetail,
    required this.back,
    this.backLabel = 'Back to list',
  });

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, size) {
          if (size.maxWidth < 650) {
            if (!showDetail) return list;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextButton.icon(
                  onPressed: back,
                  icon: const Icon(Icons.arrow_back, size: 16),
                  label: Text(backLabel),
                ),
                Expanded(child: detail),
              ],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                width: (size.maxWidth * .27).clamp(232, 350).toDouble(),
                child: Material(
                  color: Theme.of(context).colorScheme.surfaceContainerLow,
                  child: list,
                ),
              ),
              const VerticalDivider(width: 1),
              Expanded(child: detail),
            ],
          );
        },
      );
}
