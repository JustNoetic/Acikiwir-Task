import 'package:flutter/material.dart';

import '../format/due_format.dart';

enum _Preset { today, tomorrow, dayAfter, nextWeek, none, custom }

/// One-tap deadline chips (Hari ini / Besok / Lusa / Minggu depan /
/// Tanpa tenggat) plus "Pilih…" for an exact date and time.
class DeadlinePicker extends StatelessWidget {
  const DeadlinePicker({
    super.key,
    required this.value,
    required this.onChanged,
    this.allowNone = true,
  });

  final DateTime? value;
  final ValueChanged<DateTime?> onChanged;
  final bool allowNone;

  static DateTime endOfDay(DateTime d) => DateTime(d.year, d.month, d.day, 23, 59);

  /// Default deadline for a new task: end of the day after tomorrow.
  static DateTime defaultDue([DateTime? now]) =>
      endOfDay((now ?? DateTime.now()).add(const Duration(days: 2)));

  static Map<_Preset, DateTime?> _presets(DateTime now) => {
        _Preset.today: endOfDay(now),
        _Preset.tomorrow: endOfDay(now.add(const Duration(days: 1))),
        _Preset.dayAfter: endOfDay(now.add(const Duration(days: 2))),
        _Preset.nextWeek: endOfDay(now.add(const Duration(days: 7))),
        _Preset.none: null,
      };

  static String _label(_Preset p) => switch (p) {
        _Preset.today => 'Hari ini',
        _Preset.tomorrow => 'Besok',
        _Preset.dayAfter => 'Lusa',
        _Preset.nextWeek => 'Minggu depan',
        _Preset.none => 'Tanpa tenggat',
        _Preset.custom => 'Pilih…',
      };

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final presets = _presets(now);
    if (!allowNone) presets.remove(_Preset.none);
    // "Hari ini 23:59" is pointless late at night.
    if (now.hour >= 22) presets.remove(_Preset.today);

    _Preset selected = _Preset.custom;
    for (final entry in presets.entries) {
      if (entry.value == value) {
        selected = entry.key;
        break;
      }
    }

    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final entry in presets.entries)
              ChoiceChip(
                label: Text(_label(entry.key)),
                selected: selected == entry.key,
                onSelected: (_) => onChanged(entry.value),
              ),
            ChoiceChip(
              avatar: Icon(
                Icons.event_outlined,
                size: 18,
                color: selected == _Preset.custom
                    ? theme.colorScheme.onPrimaryContainer
                    : theme.colorScheme.onSurfaceVariant,
              ),
              label: Text(
                selected == _Preset.custom && value != null
                    ? DueFormat.dueText(value!, now: now)
                    : _label(_Preset.custom),
              ),
              selected: selected == _Preset.custom,
              onSelected: (_) => _pickCustom(context),
            ),
          ],
        ),
      ],
    );
  }

  Future<void> _pickCustom(BuildContext context) async {
    final now = DateTime.now();
    final initial = value ?? defaultDue(now);
    final date = await showDatePicker(
      context: context,
      initialDate: initial.isBefore(now) ? now : initial,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: now.add(const Duration(days: 365)),
      helpText: 'Pilih tanggal tenggat',
    );
    if (date == null || !context.mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(initial),
      helpText: 'Jam tenggat',
    );
    final t = time ?? const TimeOfDay(hour: 23, minute: 59);
    onChanged(DateTime(date.year, date.month, date.day, t.hour, t.minute));
  }
}
