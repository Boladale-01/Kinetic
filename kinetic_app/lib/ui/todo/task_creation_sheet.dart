import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../core/scheduling/smart_parser.dart';
import '../../models/task_model.dart';
import '../calendar/recurrence_setup_screen.dart';
import 'package:intl/intl.dart';

/// Available apps the user can block during a Void session.
const _kBlockableApps = [
  _AppEntry('Instagram',  'com.instagram.android',   Icons.camera_alt),
  _AppEntry('TikTok',     'com.zhiliaoapp.musically', Icons.music_video),
  _AppEntry('Twitter/X',  'com.twitter.android',     Icons.alternate_email),
  _AppEntry('YouTube',    'com.google.android.youtube', Icons.play_circle),
  _AppEntry('Reddit',     'com.reddit.frontpage',    Icons.explore),
  _AppEntry('Discord',    'com.discord',             Icons.sports_esports),
  _AppEntry('Chrome',     'com.android.chrome',      Icons.public),
  _AppEntry('WhatsApp',   'com.whatsapp',            Icons.chat),
  _AppEntry('Snapchat',   'com.snapchat.android',    Icons.remove_red_eye),
  _AppEntry('Facebook',   'com.facebook.katana',     Icons.facebook),
];

class _AppEntry {
  final String name;
  final String package;
  final IconData icon;
  const _AppEntry(this.name, this.package, this.icon);
}

class TaskCreationSheet extends StatefulWidget {
  final List<Map<String, dynamic>> installedApps;
  final Function(TaskModel) onSave;
  final TaskModel? initialTask;
  final String? initialDueDate;

  const TaskCreationSheet({
    Key? key,
    required this.onSave,
    this.installedApps = const [],
    this.initialTask,
    this.initialDueDate,
  }) : super(key: key);

  @override
  State<TaskCreationSheet> createState() => _TaskCreationSheetState();
}

class _TaskCreationSheetState extends State<TaskCreationSheet> {
  final _titleController = TextEditingController();
  final _notesController = TextEditingController();

  String _listCategory = 'Personal';
  int _priority = 3;
  String? _recurrenceRuleJson = 'none';

  // Smart-parse state
  String _dueDate = DateFormat('yyyy-MM-dd').format(DateTime.now());
  String _dueTime = '12:00';
  String _alertStyle = 'light';
  DateTime? _reminderTime;
  String _cleanedTitle = '';
  bool _hasSmartParse = false;

  // ── Void Engine state ─────────────────────────────────────────────────────
  bool _sendToVoid = false;
  int _lockDurationMinutes = 25;
  final Set<String> _selectedPackages = {};
  bool _showAppPicker = false;
  List<_AppEntry> _blockableAppsList = [];

  static const _kAmber = Color(0xFFFFB800);
  static const _kDark = Color(0xFF111111);
  static const _kBorder = Color(0xFF222222);

  @override
  void initState() {
    super.initState();

    if (widget.initialTask != null) {
      final task = widget.initialTask!;
      _titleController.text = task.title;
      _notesController.text = task.notes ?? '';
      _listCategory = task.listCategory;
      _priority = task.priority;
      _recurrenceRuleJson = task.recurrenceRule ?? 'none';
      _dueDate = task.dueDate;
      _dueTime = task.dueTime ?? '12:00';
      _alertStyle = task.alertStyle ?? 'light';
      _reminderTime = task.reminderTime;
      _sendToVoid = task.sendToVoid;
      _lockDurationMinutes = task.lockDurationMinutes;
      _selectedPackages.addAll(task.blockedPackages);
    } else if (widget.initialDueDate != null) {
      _dueDate = widget.initialDueDate!;
    }

    _titleController.addListener(_onTitleChanged);

    if (widget.installedApps.isNotEmpty) {
      _blockableAppsList = widget.installedApps.map((app) {
        final name = app['name'] as String? ?? 'App';
        final package = app['packageName'] as String? ?? '';

        IconData icon = Icons.android;
        final lower = name.toLowerCase();
        if (lower.contains('instagram')) icon = Icons.camera_alt;
        else if (lower.contains('tiktok')) icon = Icons.music_video;
        else if (lower.contains('twitter') || lower.contains('x')) icon = Icons.alternate_email;
        else if (lower.contains('youtube')) icon = Icons.play_circle;
        else if (lower.contains('reddit')) icon = Icons.explore;
        else if (lower.contains('discord')) icon = Icons.sports_esports;
        else if (lower.contains('whatsapp')) icon = Icons.chat;
        else if (lower.contains('snapchat')) icon = Icons.remove_red_eye;
        else if (lower.contains('facebook')) icon = Icons.facebook;
        else if (lower.contains('chrome') || lower.contains('browser')) icon = Icons.public;

        return _AppEntry(name, package, icon);
      }).toList();
      _blockableAppsList.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    } else {
      _blockableAppsList = _kBlockableApps;
    }
  }

  @override
  void dispose() {
    _titleController.removeListener(_onTitleChanged);
    _titleController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  void _onTitleChanged() {
    final text = _titleController.text;
    if (text.isEmpty) {
      setState(() {
        _hasSmartParse = false;
        _dueDate = DateFormat('yyyy-MM-dd').format(DateTime.now());
        _dueTime = '12:00';
        _reminderTime = null;
        _cleanedTitle = '';
      });
      return;
    }
    final parsed = SmartParser.parse(text);
    setState(() {
      _cleanedTitle = parsed.cleanedText;
      _dueDate = parsed.dueDate;
      if (parsed.reminderDateTime != null) {
        final local = parsed.reminderDateTime!.toLocal();
        final hourStr = local.hour.toString().padLeft(2, '0');
        final minStr = local.minute.toString().padLeft(2, '0');
        _dueTime = '$hourStr:$minStr';
      }
      _reminderTime = parsed.reminderDateTime;
      _hasSmartParse = parsed.reminderDateTime != null ||
          parsed.dueDate != DateFormat('yyyy-MM-dd').format(DateTime.now());
    });
  }

  String _getRecurrenceLabel() {
    if (_recurrenceRuleJson == null || _recurrenceRuleJson == 'none') {
      return "DON'T REPEAT";
    }
    try {
      final Map<String, dynamic> rule = jsonDecode(_recurrenceRuleJson!);
      final freq = rule['frequency'] as String? ?? 'none';
      if (freq == 'none') return "DON'T REPEAT";
      final int interval = rule['interval'] as int? ?? 1;
      final labelSuffix = interval > 1 ? "S" : "";
      
      if (freq == 'daily') return "EVERY $interval DAY$labelSuffix";
      if (freq == 'weekly') {
        final List<int> days = List<int>.from(rule['daysOfWeek'] ?? []);
        if (days.isEmpty) return "EVERY $interval WEEK$labelSuffix";
        final List<String> dayNames = [];
        if (days.contains(7)) dayNames.add("SUN");
        if (days.contains(1)) dayNames.add("MON");
        if (days.contains(2)) dayNames.add("TUE");
        if (days.contains(3)) dayNames.add("WED");
        if (days.contains(4)) dayNames.add("THU");
        if (days.contains(5)) dayNames.add("FRI");
        if (days.contains(6)) dayNames.add("SAT");
        return "EVERY $interval WEEK$labelSuffix ON ${dayNames.join(', ')}";
      }
      if (freq == 'monthly') return "EVERY $interval MONTH$labelSuffix";
      if (freq == 'yearly') return "EVERY $interval YEAR$labelSuffix";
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

  Widget _divider() => Container(
        height: 1,
        margin: const EdgeInsets.symmetric(vertical: 16),
        color: _kBorder,
      );

  @override
  Widget build(BuildContext context) {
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
            // ── Drag handle ───────────────────────────────────────────────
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
                Text('NEW TASK',
                    style: GoogleFonts.spaceMono(
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                        letterSpacing: 2)),
                const Spacer(),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: _kAmber.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(2),
                    border: Border.all(
                        color: _kAmber.withValues(alpha: 0.4), width: 1),
                  ),
                  child: Text('TELEMETRY ACTIVE',
                      style: GoogleFonts.spaceMono(
                          fontSize: 8, color: _kAmber, letterSpacing: 1)),
                ),
              ],
            ),
            const SizedBox(height: 14),

            // ── Title ─────────────────────────────────────────────────────
            _sectionLabel('TASK TITLE'),
            TextField(
              controller: _titleController,
              autofocus: true,
              style: GoogleFonts.spaceMono(color: Colors.white, fontSize: 14),
              decoration: InputDecoration(
                hintText: 'e.g. "Call John tomorrow at 3pm"',
                hintStyle: GoogleFonts.spaceMono(
                    color: Colors.white30, fontSize: 13),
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
            const SizedBox(height: 10),

            // ── Smart Parse Telemetry ─────────────────────────────────────
            if (_hasSmartParse)
              Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: _kAmber.withValues(alpha: 0.05),
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(
                      color: _kAmber.withValues(alpha: 0.3), width: 1),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.auto_awesome, color: _kAmber, size: 14),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('SMART PARSE',
                              style: GoogleFonts.spaceMono(
                                  color: _kAmber,
                                  fontSize: 9,
                                  fontWeight: FontWeight.bold,
                                  letterSpacing: 1)),
                          const SizedBox(height: 4),
                          Text('"$_cleanedTitle"',
                              style: GoogleFonts.spaceMono(
                                  color: Colors.white, fontSize: 11)),
                          Text(
                            'Due: $_dueDate'
                            '${_reminderTime != null ? " | ⏰ ${DateFormat('hh:mm a').format(_reminderTime!.toLocal())}" : ""}',
                            style: GoogleFonts.spaceMono(
                                color: Colors.white54, fontSize: 10),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),

            const SizedBox(height: 12),

            // ── Due Date & Time ───────────────────────────────────────────
            _sectionLabel('DUE DATE & TIME'),
            Row(
              children: [
                Expanded(
                  child: InkWell(
                    onTap: () async {
                      final parsed = DateTime.tryParse(_dueDate) ?? DateTime.now();
                      final picked = await showDatePicker(
                        context: context,
                        initialDate: parsed,
                        firstDate: DateTime.now().subtract(const Duration(days: 365)),
                        lastDate: DateTime.now().add(const Duration(days: 365 * 5)),
                        builder: (context, child) {
                          return Theme(
                            data: Theme.of(context).copyWith(
                              colorScheme: const ColorScheme.dark(
                                primary: _kAmber,
                                onPrimary: Colors.black,
                                surface: _kDark,
                                onSurface: Colors.white,
                              ),
                              dialogBackgroundColor: Colors.black,
                            ),
                            child: child!,
                          );
                        },
                      );
                      if (picked != null) {
                        setState(() {
                          _dueDate = DateFormat('yyyy-MM-dd').format(picked);
                        });
                      }
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 15),
                      decoration: BoxDecoration(
                        color: _kDark,
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(color: _kBorder),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.calendar_today, size: 16, color: _kAmber),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              _dueDate,
                              style: GoogleFonts.spaceMono(color: Colors.white, fontSize: 12),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: InkWell(
                    onTap: () async {
                      final timeParts = _dueTime.split(':');
                      final initialHour = timeParts.isNotEmpty ? (int.tryParse(timeParts[0]) ?? 12) : 12;
                      final initialMinute = timeParts.length > 1 ? (int.tryParse(timeParts[1]) ?? 0) : 0;

                      final picked = await showTimePicker(
                        context: context,
                        initialTime: TimeOfDay(hour: initialHour, minute: initialMinute),
                        builder: (context, child) {
                          return Theme(
                            data: Theme.of(context).copyWith(
                              colorScheme: const ColorScheme.dark(
                                primary: _kAmber,
                                onPrimary: Colors.black,
                                surface: _kDark,
                                onSurface: Colors.white,
                              ),
                              dialogBackgroundColor: Colors.black,
                            ),
                            child: child!,
                          );
                        },
                      );
                      if (picked != null) {
                        setState(() {
                          final hourStr = picked.hour.toString().padLeft(2, '0');
                          final minStr = picked.minute.toString().padLeft(2, '0');
                          _dueTime = '$hourStr:$minStr';
                        });
                      }
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 15),
                      decoration: BoxDecoration(
                        color: _kDark,
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(color: _kBorder),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.access_time, size: 16, color: _kAmber),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              _dueTime,
                              style: GoogleFonts.spaceMono(color: Colors.white, fontSize: 12),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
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
                      eventStartDate: DateTime.tryParse(_dueDate) ?? DateTime.now(),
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
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 15),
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
                        style: GoogleFonts.spaceMono(color: Colors.white, fontSize: 12),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const Icon(Icons.chevron_right, color: Colors.white54, size: 18),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),

            // ── Reminder Picker ───────────────────────────────────────────
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                _sectionLabel('REMIND ME'),
                Switch(
                  activeColor: _kAmber,
                  inactiveThumbColor: Colors.white24,
                  value: _reminderTime != null,
                  onChanged: (val) {
                    setState(() {
                      if (val) {
                        _reminderTime = DateTime.now().add(const Duration(minutes: 10));
                      } else {
                        _reminderTime = null;
                      }
                    });
                  },
                ),
              ],
            ),
            if (_reminderTime != null) ...[
              const SizedBox(height: 4),
              InkWell(
                onTap: () async {
                  final initialDate = _reminderTime ?? DateTime.now();
                  final pickedDate = await showDatePicker(
                    context: context,
                    initialDate: initialDate,
                    firstDate: DateTime.now().subtract(const Duration(days: 365)),
                    lastDate: DateTime.now().add(const Duration(days: 3650)),
                    builder: (context, child) {
                      return Theme(
                        data: Theme.of(context).copyWith(
                          colorScheme: const ColorScheme.dark(
                            primary: _kAmber,
                            onPrimary: Colors.black,
                            surface: _kDark,
                            onSurface: Colors.white,
                          ),
                          dialogBackgroundColor: Colors.black,
                        ),
                        child: child!,
                      );
                    },
                  );
                  if (pickedDate != null) {
                    final pickedTime = await showTimePicker(
                      context: context,
                      initialTime: TimeOfDay.fromDateTime(initialDate),
                      builder: (context, child) {
                        return Theme(
                          data: Theme.of(context).copyWith(
                            colorScheme: const ColorScheme.dark(
                              primary: _kAmber,
                              onPrimary: Colors.black,
                              surface: _kDark,
                              onSurface: Colors.white,
                            ),
                            dialogBackgroundColor: Colors.black,
                          ),
                          child: child!,
                        );
                      },
                    );
                    if (pickedTime != null) {
                      setState(() {
                        _reminderTime = DateTime(
                          pickedDate.year,
                          pickedDate.month,
                          pickedDate.day,
                          pickedTime.hour,
                          pickedTime.minute,
                        );
                      });
                    }
                  }
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 15),
                  decoration: BoxDecoration(
                    color: _kDark,
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(color: _kBorder),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.alarm, size: 16, color: _kAmber),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          DateFormat('yyyy-MM-dd hh:mm a').format(_reminderTime!.toLocal()),
                          style: GoogleFonts.spaceMono(color: Colors.white, fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
            const SizedBox(height: 12),

            // ── Alert Style ───────────────────────────────────────────────
            _sectionLabel('ALERT STYLE'),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              margin: const EdgeInsets.only(bottom: 12),
              decoration: BoxDecoration(
                color: _kDark,
                borderRadius: BorderRadius.circular(4),
                border: Border.all(color: _kBorder),
              ),
              child: DropdownButton<String>(
                value: _alertStyle,
                dropdownColor: Colors.black,
                style: GoogleFonts.spaceMono(color: Colors.white, fontSize: 13),
                underline: const SizedBox(),
                isExpanded: true,
                items: const [
                  DropdownMenuItem(value: 'light', child: Text("LIGHT (Push Notification)", style: TextStyle(fontSize: 12))),
                  DropdownMenuItem(value: 'strong', child: Text("STRONG (Full-Screen Alarm)", style: TextStyle(fontSize: 12))),
                ],
                onChanged: (v) => setState(() => _alertStyle = v ?? _alertStyle),
              ),
            ),
            const SizedBox(height: 12),

            // ── Notes ─────────────────────────────────────────────────────
            _sectionLabel('NOTES'),
            TextField(
              controller: _notesController,
              maxLines: 2,
              style: GoogleFonts.spaceMono(color: Colors.white70, fontSize: 13),
              decoration: InputDecoration(
                hintText: 'Optional context...',
                hintStyle:
                    GoogleFonts.spaceMono(color: Colors.white24, fontSize: 13),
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
            const SizedBox(height: 12),

            // ── Category & Priority ───────────────────────────────────────
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _sectionLabel('CATEGORY'),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        decoration: BoxDecoration(
                          color: _kDark,
                          borderRadius: BorderRadius.circular(4),
                          border: Border.all(color: _kBorder),
                        ),
                        child: DropdownButton<String>(
                          value: _listCategory,
                          dropdownColor: Colors.black,
                          style: GoogleFonts.spaceMono(
                              color: Colors.white, fontSize: 13),
                          underline: const SizedBox(),
                          isExpanded: true,
                          items: ['Personal', 'Work', 'Urgent', 'Shopping']
                              .map((v) => DropdownMenuItem(
                                  value: v,
                                  child: Text(v,
                                      style: GoogleFonts.spaceMono(
                                          fontSize: 12))))
                              .toList(),
                          onChanged: (v) =>
                              setState(() => _listCategory = v ?? _listCategory),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _sectionLabel('PRIORITY'),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        decoration: BoxDecoration(
                          color: _kDark,
                          borderRadius: BorderRadius.circular(4),
                          border: Border.all(color: _kBorder),
                        ),
                        child: DropdownButton<int>(
                          value: _priority,
                          dropdownColor: Colors.black,
                          style: GoogleFonts.spaceMono(
                              color: Colors.white, fontSize: 13),
                          underline: const SizedBox(),
                          isExpanded: true,
                          items: [
                            DropdownMenuItem(
                                value: 1,
                                child: Text('① HIGH',
                                    style:
                                        GoogleFonts.spaceMono(fontSize: 12))),
                            DropdownMenuItem(
                                value: 2,
                                child: Text('② MED',
                                    style:
                                        GoogleFonts.spaceMono(fontSize: 12))),
                            DropdownMenuItem(
                                value: 3,
                                child: Text('③ LOW',
                                    style:
                                        GoogleFonts.spaceMono(fontSize: 12))),
                          ],
                          onChanged: (v) =>
                              setState(() => _priority = v ?? _priority),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),

            _divider(),

            // ═══════════════════════════════════════════════════════════════
            //  VOID ENGINE SECTION
            // ═══════════════════════════════════════════════════════════════
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('SEND TO THE VOID',
                          style: GoogleFonts.spaceMono(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: _sendToVoid ? _kAmber : Colors.white54,
                              letterSpacing: 1.5)),
                      Text(
                        _sendToVoid
                            ? 'Distraction intercept ARMED'
                            : 'Enable to arm distraction blocking',
                        style: GoogleFonts.spaceMono(
                            fontSize: 10, color: Colors.white30),
                      ),
                    ],
                  ),
                ),
                Switch(
                  value: _sendToVoid,
                  activeColor: _kAmber,
                  activeTrackColor: _kAmber.withValues(alpha: 0.3),
                  inactiveThumbColor: Colors.white30,
                  inactiveTrackColor: _kBorder,
                  onChanged: (v) => setState(() => _sendToVoid = v),
                ),
              ],
            ),

            if (_sendToVoid) ...[
              const SizedBox(height: 16),

              // ── Lock Duration ───────────────────────────────────────────
              _sectionLabel('MINIMUM LOCK DURATION'),
              Wrap(
                spacing: 8,
                children: [10, 20, 25, 30, 45, 60].map((min) {
                  final selected = _lockDurationMinutes == min;
                  return GestureDetector(
                    onTap: () =>
                        setState(() => _lockDurationMinutes = min),
                    child: Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 7),
                      decoration: BoxDecoration(
                        color: selected
                            ? _kAmber.withValues(alpha: 0.15)
                            : _kDark,
                        borderRadius: BorderRadius.circular(3),
                        border: Border.all(
                          color: selected ? _kAmber : _kBorder,
                          width: selected ? 1.5 : 1,
                        ),
                      ),
                      child: Text(
                        '$min MIN',
                        style: GoogleFonts.spaceMono(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: selected ? _kAmber : Colors.white38,
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
              const SizedBox(height: 14),

              // ── App Blocklist ───────────────────────────────────────────
              GestureDetector(
                onTap: () =>
                    setState(() => _showAppPicker = !_showAppPicker),
                child: Row(
                  children: [
                    _sectionLabel('APPS TO BLOCK'
                        '${_selectedPackages.isEmpty ? "" : " (${_selectedPackages.length})"}'),
                    const Spacer(),
                    Icon(
                      _showAppPicker
                          ? Icons.keyboard_arrow_up
                          : Icons.keyboard_arrow_down,
                      color: _kAmber,
                      size: 18,
                    ),
                  ],
                ),
              ),
              if (_showAppPicker)
                Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  decoration: BoxDecoration(
                    color: _kDark,
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(color: _kBorder),
                  ),
                  child: Column(
                    children: _blockableAppsList.map((app) {
                      final selected =
                          _selectedPackages.contains(app.package);
                      return InkWell(
                        onTap: () => setState(() {
                          if (selected) {
                            _selectedPackages.remove(app.package);
                          } else {
                            _selectedPackages.add(app.package);
                          }
                        }),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 10),
                          child: Row(
                            children: [
                              Icon(app.icon,
                                  size: 16,
                                  color: selected
                                      ? _kAmber
                                      : Colors.white38),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  app.name,
                                  style: GoogleFonts.spaceMono(
                                    fontSize: 12,
                                    color: selected
                                        ? Colors.white
                                        : Colors.white54,
                                  ),
                                ),
                              ),
                              Icon(
                                selected
                                    ? Icons.check_box
                                    : Icons.check_box_outline_blank,
                                color: selected ? _kAmber : Colors.white24,
                                size: 18,
                              ),
                            ],
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ),
            ],

            const SizedBox(height: 20),

            // ── Save Button ───────────────────────────────────────────────
            SizedBox(
              width: double.infinity,
              height: 52,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: _kAmber,
                  foregroundColor: Colors.black,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(4)),
                  elevation: 0,
                ),
                onPressed: () {
                  final rawTitle = _titleController.text.trim();
                  if (rawTitle.isEmpty) return;
                  final finalTitle =
                      _hasSmartParse && _cleanedTitle.isNotEmpty
                          ? _cleanedTitle
                          : rawTitle;

                  final TaskModel task;
                  if (widget.initialTask != null) {
                    task = widget.initialTask!.copyWith(
                      title: finalTitle,
                      notes: _notesController.text.trim().isEmpty
                          ? null
                          : _notesController.text.trim(),
                      listCategory: _listCategory,
                      dueDate: _dueDate,
                      dueTime: _dueTime,
                      alertStyle: _alertStyle,
                      reminderTime: _reminderTime,
                      priority: _priority,
                      sendToVoid: _sendToVoid,
                      blockedPackages: _selectedPackages.toList(),
                      lockDurationMinutes: _lockDurationMinutes,
                      recurrenceRule: _recurrenceRuleJson == 'none' ? null : _recurrenceRuleJson,
                    );
                  } else {
                    task = TaskModel(
                      id: DateTime.now().millisecondsSinceEpoch.toString(),
                      title: finalTitle,
                      notes: _notesController.text.trim().isEmpty
                          ? null
                          : _notesController.text.trim(),
                      listCategory: _listCategory,
                      dueDate: _dueDate,
                      dueTime: _dueTime,
                      alertStyle: _alertStyle,
                      reminderTime: _reminderTime,
                      priority: _priority,
                      sendToVoid: _sendToVoid,
                      blockedPackages: _selectedPackages.toList(),
                      lockDurationMinutes: _lockDurationMinutes,
                      recurrenceRule: _recurrenceRuleJson == 'none' ? null : _recurrenceRuleJson,
                    );
                  }

                  widget.onSave(task);
                  Navigator.pop(context);
                },
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (_sendToVoid) ...[
                      const Icon(Icons.lock, size: 16),
                      const SizedBox(width: 8),
                    ],
                    Text(
                      _sendToVoid ? 'ARM & SAVE TASK' : 'SAVE TASK',
                      style: GoogleFonts.spaceMono(
                          fontSize: 14,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 1),
                    ),
                  ],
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
