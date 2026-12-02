import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Label above a group of cards. Give it [onToggle] to make the whole row
/// a fold/unfold switch with a chevron.
class SectionLabel extends StatelessWidget {
  const SectionLabel(
    this.text, {
    super.key,
    this.count,
    this.color,
    this.trailing,
    this.expanded,
    this.onToggle,
    this.padding = const EdgeInsets.fromLTRB(20, 20, 20, 8),
  });

  final String text;
  final int? count;
  final Color? color;
  final Widget? trailing;

  /// Current fold state; only used with [onToggle].
  final bool? expanded;
  final VoidCallback? onToggle;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final style = theme.textTheme.labelLarge?.copyWith(
      color: color ?? muted,
      letterSpacing: 0.2,
    );
    final row = Row(
      children: [
        Text(text, style: style),
        if (count != null) ...[
          const SizedBox(width: 6),
          Text('$count', style: style?.copyWith(fontWeight: FontWeight.w400, color: muted)),
        ],
        const Spacer(),
        if (trailing != null) trailing!,
        if (onToggle != null)
          AnimatedRotation(
            turns: expanded == true ? 0.5 : 0,
            duration: const Duration(milliseconds: 200),
            child: Icon(Icons.expand_more_rounded, color: muted),
          ),
      ],
    );
    if (onToggle == null) return Padding(padding: padding, child: row);
    // Slightly tighter vertical padding: the tap target adds its own.
    return Padding(
      padding: EdgeInsets.fromLTRB(padding.left - 8, padding.top - 6, padding.right - 8, padding.bottom - 2),
      child: Semantics(
        button: true,
        expanded: expanded,
        child: InkWell(
          onTap: onToggle,
          borderRadius: BorderRadius.circular(10),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 6),
            child: row,
          ),
        ),
      ),
    );
  }
}

class Pill extends StatelessWidget {
  const Pill({
    super.key,
    required this.label,
    required this.background,
    required this.foreground,
    this.icon,
  });

  final String label;
  final Color background;
  final Color foreground;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 16, color: foreground),
            const SizedBox(width: 5),
          ],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: foreground,
                    fontWeight: FontWeight.w600,
                  ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Small neutral tag, e.g. the course name on a task.
class Tag extends StatelessWidget {
  const Tag(this.label, {super.key});

  final String label;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: scheme.secondaryContainer,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: scheme.onSecondaryContainer,
              fontWeight: FontWeight.w600,
            ),
      ),
    );
  }
}

/// Round tick box used for completing tasks with a tactile spring scale.
class CircleCheck extends StatelessWidget {
  const CircleCheck({
    super.key,
    required this.checked,
    required this.onTap,
    this.semanticLabel,
    this.missed = false,
  });

  final bool checked;
  final VoidCallback onTap;
  final String? semanticLabel;

  /// Closed without being done (missed quiz): a muted dash instead of a tick.
  final bool missed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      checked: checked,
      label: semanticLabel,
      button: true,
      child: InkResponse(
        onTap: onTap,
        radius: 22,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: AnimatedScale(
            scale: checked ? 1.0 : 0.96,
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutBack,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              width: 24,
              height: 24,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: missed
                    ? scheme.outlineVariant
                    : checked
                        ? scheme.primary
                        : Colors.transparent,
                border: Border.all(
                  color: missed
                      ? scheme.outlineVariant
                      : checked
                          ? scheme.primary
                          : scheme.outline,
                  width: 1.8,
                ),
              ),
              child: missed
                  ? Icon(Icons.remove_rounded, size: 16, color: scheme.onSurfaceVariant)
                  : checked
                      ? Icon(Icons.check_rounded, size: 16, color: scheme.onPrimary)
                      : null,
            ),
          ),
        ),
      ),
    );
  }
}

class ProgressRing extends StatelessWidget {
  const ProgressRing({
    super.key,
    required this.value,
    this.size = 48,
    this.stroke = 5,
    this.child,
  });

  final double value;
  final double size;
  final double stroke;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        fit: StackFit.expand,
        children: [
          TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: value.clamp(0, 1)),
            duration: const Duration(milliseconds: 500),
            curve: Curves.easeOutCubic,
            builder: (context, v, _) => CircularProgressIndicator(
              value: v,
              strokeWidth: stroke,
              strokeCap: StrokeCap.round,
              backgroundColor: scheme.surfaceContainerHighest,
            ),
          ),
          if (child != null) Center(child: child),
        ],
      ),
    );
  }
}

String initialsOf(String name) {
  final parts = name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty);
  if (parts.isEmpty) return '?';
  final letters = parts.take(2).map((p) => p.characters.first.toUpperCase());
  return letters.join();
}

/// Soft, stable colour per name so the same person always looks the same.
Color avatarColor(String name, Brightness brightness) {
  const light = [
    Color(0xFFE1F5EE),
    Color(0xFFFAEEDA),
    Color(0xFFE6E4F8),
    Color(0xFFFBE4EC),
    Color(0xFFE2EEF9),
    Color(0xFFEDEBE4),
  ];
  const dark = [
    Color(0xFF173A30),
    Color(0xFF45331A),
    Color(0xFF2C2A4A),
    Color(0xFF4A2433),
    Color(0xFF1E3348),
    Color(0xFF34332F),
  ];
  final palette = brightness == Brightness.dark ? dark : light;
  final hash = name.codeUnits.fold<int>(0, (h, c) => (h * 31 + c) & 0x7fffffff);
  return palette[hash % palette.length];
}

class Avatar extends StatelessWidget {
  const Avatar(this.name, {super.key, this.size = 28});

  final String name;
  final double size;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: avatarColor(name, theme.brightness),
        border: Border.all(color: theme.colorScheme.surfaceContainerLow, width: 2),
      ),
      child: Text(
        initialsOf(name),
        style: theme.textTheme.labelSmall?.copyWith(
          fontSize: size * 0.36,
          fontWeight: FontWeight.w700,
          color: theme.colorScheme.onSurface,
        ),
      ),
    );
  }
}

/// Overlapping row of member initials, "+N" when there are more.
class AvatarStack extends StatelessWidget {
  const AvatarStack({super.key, required this.names, this.max = 4, this.size = 28});

  final List<String> names;
  final int max;
  final double size;

  @override
  Widget build(BuildContext context) {
    if (names.isEmpty) return const SizedBox.shrink();
    final shown = names.take(max).toList();
    final extra = names.length - shown.length;
    final count = shown.length + (extra > 0 ? 1 : 0);
    final overlap = size * 0.2;
    return SizedBox(
      height: size,
      width: size + (count - 1) * (size - overlap),
      child: Stack(
        children: [
          for (var i = 0; i < shown.length; i++)
            Positioned(left: i * (size - overlap), child: Avatar(shown[i], size: size)),
          if (extra > 0)
            Positioned(
              left: shown.length * (size - overlap),
              child: Avatar('+$extra', size: size),
            ),
        ],
      ),
    );
  }
}

class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    this.actions = const [],
  });

  final IconData icon;
  final String title;
  final String message;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(32, 24, 32, 96),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 92,
                height: 92,
                decoration: BoxDecoration(
                  color: scheme.primaryContainer,
                  borderRadius: BorderRadius.circular(28),
                  border: Border.all(
                    color: scheme.primary.withValues(alpha: 0.14),
                    width: 1.5,
                  ),
                ),
                child: Icon(icon, size: 42, color: scheme.primary),
              ),
              const SizedBox(height: 20),
              Text(title, style: theme.textTheme.titleLarge, textAlign: TextAlign.center),
              const SizedBox(height: 8),
              Text(
                message,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                  height: 1.45,
                ),
              ),
              if (actions.isNotEmpty) ...[
                const SizedBox(height: 24),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 12,
                  runSpacing: 12,
                  children: actions,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Error placeholder with a retry button; never shows raw exception text
/// as the headline.
class ErrorState extends StatelessWidget {
  const ErrorState({
    super.key,
    required this.title,
    required this.error,
    required this.onRetry,
  });

  final String title;
  final Object error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return EmptyState(
      icon: Icons.cloud_off_outlined,
      title: title,
      message: friendlyError(error),
      actions: [
        FilledButton.tonalIcon(
          onPressed: onRetry,
          icon: const Icon(Icons.refresh_rounded),
          label: const Text('Coba lagi'),
        ),
      ],
    );
  }
}

String friendlyError(Object error) {
  final text = error.toString();
  if (text.contains('FormatException') || text.contains('is not a subtype')) {
    return 'Data tidak dikenali. Periksa lagi lalu coba ulang.';
  }
  if (text.contains('SocketException') || text.contains('Failed host lookup')) {
    return 'Tidak ada koneksi internet. Coba lagi saat online.';
  }
  if (text.contains('SqliteException') || text.contains('DatabaseException')) {
    return 'Penyimpanan lokal tidak bisa dibuka. Coba buka ulang aplikasi.';
  }
  return 'Terjadi kesalahan tak terduga. Coba lagi sebentar lagi.';
}

/// App logo: a ticked note on a rounded teal square.
class BrandMark extends StatelessWidget {
  const BrandMark({super.key, this.size = 72});

  final double size;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: scheme.primary,
        borderRadius: BorderRadius.circular(size * 0.3),
      ),
      child: Transform.rotate(
        angle: -math.pi / 40,
        child: Icon(Icons.task_alt_rounded, size: size * 0.52, color: scheme.onPrimary),
      ),
    );
  }
}

/// Title row at the top of a bottom sheet.
class SheetHeader extends StatelessWidget {
  const SheetHeader({super.key, required this.title, this.subtitle, this.trailing});

  final String title;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: theme.textTheme.headlineSmall),
                if (subtitle != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    subtitle!,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

/// Standard padding for bottom-sheet content that lifts above the keyboard.
class SheetBody extends StatelessWidget {
  const SheetBody({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        bottom: MediaQuery.viewInsetsOf(context).bottom + 20,
      ),
      child: SingleChildScrollView(child: child),
    );
  }
}

/// The app-wide messenger, for snackbars from work that outlives a screen
/// (e.g. a submission confirmed after its sheet was closed).
final rootMessengerKey = GlobalKey<ScaffoldMessengerState>();

void showAppSnack(
  BuildContext context,
  String message, {
  String? actionLabel,
  VoidCallback? onAction,
}) {
  final messenger = ScaffoldMessenger.of(context);
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(
    SnackBar(
      content: Text(message),
      duration: Duration(seconds: actionLabel != null ? 5 : 3),
      action: actionLabel != null && onAction != null
          ? SnackBarAction(label: actionLabel, onPressed: onAction)
          : null,
    ),
  );
}

/// Subtle marker telling Moodle-imported items apart from hand-made ones.
class SourceBadge extends StatelessWidget {
  const SourceBadge.moodle({super.key, this.compact = false, this.isQuiz = false})
      : isMoodle = true;
  const SourceBadge.manual({super.key, this.compact = false})
      : isMoodle = false,
        isQuiz = false;

  final bool isMoodle;

  /// Moodle quiz rather than assignment.
  final bool isQuiz;

  /// Icon-only version for dense rows (task cards).
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final color = isMoodle ? scheme.primary : scheme.onSurfaceVariant;
    final icon = isQuiz
        ? Icons.quiz_outlined
        : isMoodle
            ? Icons.cloud_download_outlined
            : Icons.edit_outlined;
    final label = isQuiz ? 'Kuis Moodle' : (isMoodle ? 'Moodle' : 'Manual');

    if (compact) {
      return Tooltip(
        message: isQuiz
            ? 'Kuis dari Moodle'
            : isMoodle
                ? 'Diambil dari Moodle'
                : 'Dibuat manual',
        child: Icon(icon, size: 17, color: color),
      );
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(6),
        color: isMoodle ? scheme.primaryContainer : null,
        border: isMoodle ? null : Border.all(color: scheme.outlineVariant),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 4),
          Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              color: color,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

/// Centers content within [maxWidth] on tablet and desktop screens while
/// remaining full-width on phones. Set [shrinkHeight] when placing inside a
/// height-sensitive slot such as `Scaffold.bottomNavigationBar`.
class ResponsiveCenter extends StatelessWidget {
  const ResponsiveCenter({
    super.key,
    required this.child,
    this.maxWidth = 880,
    this.shrinkHeight = false,
  });

  final Widget child;
  final double maxWidth;
  final bool shrinkHeight;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: shrinkHeight ? Alignment.center : Alignment.topCenter,
      heightFactor: shrinkHeight ? 1.0 : null,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: shrinkHeight ? SizedBox(width: double.infinity, child: child) : child,
      ),
    );
  }
}

/// Smoothly expands or collapses a section of content.
class AnimatedCollapsible extends StatelessWidget {
  const AnimatedCollapsible({
    super.key,
    required this.expanded,
    required this.child,
  });

  final bool expanded;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedSize(
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: expanded ? child : const SizedBox.shrink(),
    );
  }
}

/// Horizontal row of M3 Expressive filter chips.
class FilterPillBar<T> extends StatelessWidget {
  const FilterPillBar({
    super.key,
    required this.items,
    required this.selected,
    required this.onSelected,
    this.padding = const EdgeInsets.symmetric(horizontal: 16),
  });

  final List<(T value, String label, IconData? icon)> items;
  final T selected;
  final ValueChanged<T> onSelected;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 40,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: padding,
        child: Row(
          children: [
            for (var i = 0; i < items.length; i++) ...[
              if (i > 0) const SizedBox(width: 8),
              Builder(
                builder: (context) {
                  final item = items[i];
                  final isSelected = item.$1 == selected;
                  return ChoiceChip(
                    avatar: item.$3 != null
                        ? Icon(
                            item.$3,
                            size: 16,
                            color: isSelected
                                ? Theme.of(context).colorScheme.onPrimaryContainer
                                : Theme.of(context).colorScheme.onSurfaceVariant,
                          )
                        : null,
                    label: Text(item.$2),
                    selected: isSelected,
                    onSelected: (_) => onSelected(item.$1),
                  );
                },
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Clean tonal banner for guidance, privacy notices, and inline alerts.
class TonalInfoBanner extends StatelessWidget {
  const TonalInfoBanner({
    super.key,
    required this.icon,
    required this.text,
    this.trailing,
    this.backgroundColor,
    this.foregroundColor,
  });

  final IconData icon;
  final String text;
  final Widget? trailing;
  final Color? backgroundColor;
  final Color? foregroundColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final bg = backgroundColor ?? scheme.secondaryContainer;
    final fg = foregroundColor ?? scheme.onSecondaryContainer;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: fg),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: theme.textTheme.bodySmall?.copyWith(color: fg, height: 1.4),
            ),
          ),
          if (trailing != null) ...[
            const SizedBox(width: 8),
            trailing!,
          ],
        ],
      ),
    );
  }
}
