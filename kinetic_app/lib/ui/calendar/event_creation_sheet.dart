import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import '../../models/event_model.dart';
import '../../core/database/db_helper.dart';
import 'recurrence_setup_screen.dart';

class EventCreationSheet extends StatefulWidget {
  final Function(EventModel) onSave;
  final DateTime initialDate;

  const EventCreationSheet({
    Key? key,
    required this.onSave,
    required this.initialDate,
  }) : super(key: key);

  @override
  State<EventCreationSheet> createState() => _EventCreationSheetState();
}

class _EventCreationSheetState extends State<EventCreationSheet> {
  final _titleController = TextEditingController();
  final _descController = TextEditingController();

  String? _recurrenceRuleJson = 'none';
  bool _isAllDay = false;
  DateTime _startDate = DateTime.now();
  TimeOfDay _startTime = const TimeOfDay(hour: 9, minute: 0);
  DateTime _endDate = DateTime.now().add(const Duration(hours: 1));
  TimeOfDay _endTime = const TimeOfDay(hour: 10, minute: 0);
  
  String _timezone = 'UTC';
  String _selectedColor = '#FFB800'; // Default Neon Amber
  
  bool _hasConflict = false;
  String _conflictMsg = '';

  static const _kAmber = Color(0xFFFFB800);
  static const _kDark = Color(0xFF111111);
  static const _kBorder = Color(0xFF222222);

  final List<String> _colors = [
    '#FFB800', // Neon Amber
    '#FF3B30', // Volatile Red
    '#34C759', // Clean Green
    '#007AFF', // Precise Blue
    '#AF52DE', // Deep Purple
    '#FFFFFF', // Absolute White
  ];

  @override
  void initState() {
    super.initState();
    _startDate = widget.initialDate;
    _endDate = widget.initialDate.add(const Duration(hours: 1));
    _timezone = DateTime.now().timeZoneName;
    _checkConflicts();
  }

  @override
  void dispose() {
    _titleController.dispose();
    _descController.dispose();
    super.dispose();
  }

  // Calculate start & end timestamps in UTC
  DateTime get _startDateTimeUtc {
    final localDateTime = DateTime(
      _startDate.year,
      _startDate.month,
      _startDate.day,
      _isAllDay ? 0 : _startTime.hour,
      _isAllDay ? 0 : _startTime.minute,
    );
    return localDateTime.toUtc();
  }

  DateTime get _endDateTimeUtc {
    final localDateTime = DateTime(
      _endDate.year,
      _endDate.month,
      _endDate.day,
      _isAllDay ? 23 : _endTime.hour,
      _isAllDay ? 59 : _endTime.minute,
    );
    return localDateTime.toUtc();
  }

  Future<void> _checkConflicts() async {
    final startIso = _startDateTimeUtc.toIso8601String();
    final endIso = _endDateTimeUtc.toIso8601String();

    final isOverlap = await DbHelper().hasOverlap(startIso, endIso);
    setState(() {
      _hasConflict = isOverlap;
      _conflictMsg = isOverlap 
          ? "⚠️ TELEMETRY OVERLAP: Conflicts with an existing event in this range."
          : "";
    });
  }

  Future<void> _selectStartDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _startDate,
      firstDate: DateTime(2025),
      lastDate: DateTime(2035),
      builder: (context, child) => _applyTheme(child),
    );
    if (picked != null) {
      setState(() {
        _startDate = picked;
        if (_endDate.isBefore(_startDate)) {
          _endDate = _startDate.add(const Duration(hours: 1));
        }
      });
      _checkConflicts();
    }
  }

  Future<void> _selectEndDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _endDate,
      firstDate: _startDate,
      lastDate: DateTime(2035),
      builder: (context, child) => _applyTheme(child),
    );
    if (picked != null) {
      setState(() {
        _endDate = picked;
      });
      _checkConflicts();
    }
  }

  Future<void> _selectStartTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: _startTime,
      builder: (context, child) => _applyTheme(child),
    );
    if (picked != null) {
      setState(() {
        _startTime = picked;
        if (_startDate.year == _endDate.year &&
            _startDate.month == _endDate.month &&
            _startDate.day == _endDate.day) {
          final startMinutes = _startTime.hour * 60 + _startTime.minute;
          final endMinutes = _endTime.hour * 60 + _endTime.minute;
          if (endMinutes <= startMinutes) {
            _endTime = TimeOfDay(
              hour: (_startTime.hour + 1) % 24,
              minute: _startTime.minute,
            );
          }
        }
      });
      _checkConflicts();
    }
  }

  Future<void> _selectEndTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: _endTime,
      builder: (context, child) => _applyTheme(child),
    );
    if (picked != null) {
      setState(() {
        _endTime = picked;
      });
      _checkConflicts();
    }
  }

  Widget _applyTheme(Widget? child) {
    return Theme(
      data: ThemeData.dark().copyWith(
        colorScheme: const ColorScheme.dark(
          primary: _kAmber,
          onPrimary: Colors.black,
          surface: Colors.black,
          onSurface: Colors.white,
        ),
        dialogBackgroundColor: Colors.black,
      ),
      child: child!,
    );
  }

  String _getRecurrenceLabel() {
    if (_recurrenceRuleJson == null || _recurrenceRuleJson == 'none') {
      return "DON'T REPEAT";
    }
    try {
      final Map<String, dynamic> rule = jsonDecode(_recurrenceRuleJson!);
      final freq = rule['frequency'] as String? ?? 'none';
      if (freq == 'none') return "DON'T REPEAT";
      if (freq == 'daily') return "EVERY DAY";
      if (freq == 'weekly') {
        final List<int> days = List<int>.from(rule['daysOfWeek'] ?? []);
        if (days.isEmpty) return "EVERY WEEK";
        final List<String> dayNames = [];
        if (days.contains(7)) dayNames.add("SUN");
        if (days.contains(1)) dayNames.add("MON");
        if (days.contains(2)) dayNames.add("TUE");
        if (days.contains(3)) dayNames.add("WED");
        if (days.contains(4)) dayNames.add("THU");
        if (days.contains(5)) dayNames.add("FRI");
        if (days.contains(6)) dayNames.add("SAT");
        return "EVERY WEEK ON ${dayNames.join(', ')}";
      }
      if (freq == 'monthly') return "EVERY MONTH";
      if (freq == 'yearly') return "EVERY YEAR";
      return freq.toUpperCase();
    } catch (_) {
      return "DON'T REPEAT";
    }
  }

  Widget _sectionLabel(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Text(
          text,
          style: GoogleFonts.spaceMono(
              fontSize: 10, color: Colors.white38, letterSpacing: 1.5),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final dateFmt = DateFormat('yyyy-MM-dd');
    final timeFmt = DateFormat('hh:mm a');

    final startTimeDateTime = DateTime(2026, 1, 1, _startTime.hour, _startTime.minute);
    final endTimeDateTime = DateTime(2026, 1, 1, _endTime.hour, _endTime.minute);

    return Container(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom + 16,
        left: 16,
        right: 16,
        top: 8,
      ),
      color: Colors.black,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Drag handle
            Center(
              child: Container(
                width: 36,
                height: 4,
                margin: const EdgeInsets.only(bottom: 12),
                decoration: BoxDecoration(
                  color: _kBorder,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),

            Row(
              children: [
                Text('NEW CALENDAR EVENT',
                    style: GoogleFonts.spaceMono(
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                        letterSpacing: 1.5)),
              ],
            ),
            const SizedBox(height: 16),

            // Title
            _sectionLabel('EVENT TITLE'),
            TextField(
              controller: _titleController,
              autofocus: true,
              style: GoogleFonts.spaceMono(color: Colors.white, fontSize: 14),
              decoration: InputDecoration(
                hintText: 'e.g. "Review Focus telemetry"',
                hintStyle: GoogleFonts.spaceMono(color: Colors.white30, fontSize: 13),
                filled: true,
                fillColor: _kDark,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(4),
                  borderSide: const BorderSide(color: _kBorder),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(4),
                  borderSide: const BorderSide(color: _kAmber),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(4),
                  borderSide: const BorderSide(color: _kBorder),
                ),
              ),
            ),
            const SizedBox(height: 12),

            // Description
            _sectionLabel('DESCRIPTION'),
            TextField(
              controller: _descController,
              maxLines: 2,
              style: GoogleFonts.spaceMono(color: Colors.white70, fontSize: 13),
              decoration: InputDecoration(
                hintText: 'Optional context / details...',
                hintStyle: GoogleFonts.spaceMono(color: Colors.white24, fontSize: 13),
                filled: true,
                fillColor: _kDark,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(4),
                  borderSide: const BorderSide(color: _kBorder),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(4),
                  borderSide: const BorderSide(color: _kBorder),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(4),
                  borderSide: const BorderSide(color: _kAmber),
                ),
              ),
            ),
            const SizedBox(height: 16),

            // All Day switch
            SwitchListTile(
              title: Text('ALL DAY EVENT',
                  style: GoogleFonts.spaceMono(fontSize: 12, color: Colors.white70, fontWeight: FontWeight.bold)),
              value: _isAllDay,
              activeColor: _kAmber,
              contentPadding: EdgeInsets.zero,
              onChanged: (v) {
                setState(() => _isAllDay = v);
                _checkConflicts();
              },
            ),
            const SizedBox(height: 8),

            // Start Date & Time
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _sectionLabel('START DATE'),
                      InkWell(
                        onTap: _selectStartDate,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                          decoration: BoxDecoration(
                            color: _kDark,
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(color: _kBorder),
                          ),
                          child: Text(
                            dateFmt.format(_startDate),
                            style: GoogleFonts.spaceMono(color: Colors.white, fontSize: 13),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (!_isAllDay) ...[
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _sectionLabel('START TIME'),
                        InkWell(
                          onTap: _selectStartTime,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                            decoration: BoxDecoration(
                              color: _kDark,
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(color: _kBorder),
                            ),
                            child: Text(
                              timeFmt.format(startTimeDateTime),
                              style: GoogleFonts.spaceMono(color: Colors.white, fontSize: 13),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 12),

            // End Date & Time
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _sectionLabel('END DATE'),
                      InkWell(
                        onTap: _selectEndDate,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                          decoration: BoxDecoration(
                            color: _kDark,
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(color: _kBorder),
                          ),
                          child: Text(
                            dateFmt.format(_endDate),
                            style: GoogleFonts.spaceMono(color: Colors.white, fontSize: 13),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (!_isAllDay) ...[
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _sectionLabel('END TIME'),
                        InkWell(
                          onTap: _selectEndTime,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                            decoration: BoxDecoration(
                              color: _kDark,
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(color: _kBorder),
                            ),
                            child: Text(
                              timeFmt.format(endTimeDateTime),
                              style: GoogleFonts.spaceMono(color: Colors.white, fontSize: 13),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 16),

            // Timezone Display
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                _sectionLabel('ZONE METRIC'),
                Text(_timezone.toUpperCase(), style: GoogleFonts.spaceMono(color: _kAmber, fontSize: 11, fontWeight: FontWeight.bold)),
              ],
            ),
            const SizedBox(height: 12),

            _sectionLabel('REPEAT PATTERN'),
            InkWell(
              onTap: () async {
                final result = await Navigator.push<String>(
                  context,
                  MaterialPageRoute(
                    builder: (context) => RecurrenceSetupScreen(
                      initialRuleJson: _recurrenceRuleJson,
                      eventStartDate: _startDate,
                    ),
                  ),
                );
                if (result != null) {
                  setState(() {
                    _recurrenceRuleJson = result;
                  });
                }
              },
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                decoration: BoxDecoration(
                  color: _kDark,
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: _kBorder),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Text(
                        _getRecurrenceLabel(),
                        style: GoogleFonts.spaceMono(color: Colors.white, fontSize: 13),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const Icon(Icons.chevron_right, color: Colors.white54, size: 18),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),

            // Color Selector
            _sectionLabel('COLOR BADGE'),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: _colors.map((hex) {
                final color = Color(int.parse(hex.replaceAll('#', '0xFF')));
                final isSelected = _selectedColor == hex;
                return GestureDetector(
                  onTap: () => setState(() => _selectedColor = hex),
                  child: Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: color,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: isSelected ? Colors.white : Colors.transparent,
                        width: 2,
                      ),
                    ),
                    child: isSelected
                        ? const Icon(Icons.check, size: 16, color: Colors.black)
                        : null,
                  ),
                );
              }).toList(),
            ),
            const SizedBox(height: 24),

            // Outlook-Style Conflict Warning Card
            if (_hasConflict)
              Container(
                margin: const EdgeInsets.only(bottom: 20),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: _kAmber.withValues(alpha: 0.1),
                  border: Border.all(color: _kAmber, width: 1),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.warning_amber_rounded, color: _kAmber, size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _conflictMsg,
                        style: GoogleFonts.spaceMono(
                          color: _kAmber,
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          height: 1.4,
                        ),
                      ),
                    ),
                  ],
                ),
              ),

            // Save Button
            SizedBox(
              width: double.infinity,
              height: 52,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: _kAmber,
                  foregroundColor: Colors.black,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
                  elevation: 0,
                ),
                onPressed: () {
                  final title = _titleController.text.trim();
                  if (title.isEmpty) return;

                  final event = EventModel(
                    id: DateTime.now().millisecondsSinceEpoch.toString(),
                    title: title,
                    description: _descController.text.trim().isEmpty ? null : _descController.text.trim(),
                    isAllDay: _isAllDay,
                    startTime: _startDateTimeUtc,
                    endTime: _endDateTimeUtc,
                    timeZone: _timezone,
                    recurrenceRule: _recurrenceRuleJson == 'none' ? null : _recurrenceRuleJson,
                    colorCode: _selectedColor,
                  );

                  widget.onSave(event);
                  Navigator.pop(context);
                },
                child: Text(
                  'SAVE CALENDAR EVENT',
                  style: GoogleFonts.spaceMono(
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 1),
                ),
              ),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}
