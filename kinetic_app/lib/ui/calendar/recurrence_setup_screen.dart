import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';

class RecurrenceSetupScreen extends StatefulWidget {
  final String? initialRuleJson;
  final DateTime eventStartDate;

  const RecurrenceSetupScreen({
    Key? key,
    this.initialRuleJson,
    required this.eventStartDate,
  }) : super(key: key);

  @override
  State<RecurrenceSetupScreen> createState() => _RecurrenceSetupScreenState();
}

class _RecurrenceSetupScreenState extends State<RecurrenceSetupScreen> {
  String _frequency = 'none'; // 'none', 'daily', 'weekly', 'monthly', 'yearly'
  int _interval = 1;
  List<int> _daysOfWeek = []; // 1=Mon, ..., 7=Sun
  
  String _monthlyType = 'day_of_month'; // 'day_of_month', 'nth_day_of_week'
  int _monthlyDayOfMonth = 1;
  int _monthlyDayOfWeek = 1;
  List<int> _monthlyNthWeeks = [1];
  
  String _yearlyType = 'day_of_month'; // 'day_of_month', 'nth_day_of_week'
  int _yearlyMonth = 1;
  int _yearlyDayOfMonth = 1;
  int _yearlyDayOfWeek = 1;
  List<int> _yearlyNthWeeks = [1];

  String _duration = 'forever'; // 'forever', 'count', 'until'
  int _durationCount = 10;
  late DateTime _durationUntil;

  @override
  void initState() {
    super.initState();
    
    // Default initializations based on eventStartDate
    _monthlyDayOfMonth = widget.eventStartDate.day;
    _monthlyDayOfWeek = widget.eventStartDate.weekday;
    _monthlyNthWeeks = [(widget.eventStartDate.day - 1) ~/ 7 + 1];
    
    _yearlyMonth = widget.eventStartDate.month;
    _yearlyDayOfMonth = widget.eventStartDate.day;
    _yearlyDayOfWeek = widget.eventStartDate.weekday;
    _yearlyNthWeeks = [(widget.eventStartDate.day - 1) ~/ 7 + 1];
    
    _durationUntil = widget.eventStartDate.add(const Duration(days: 30));

    if (widget.initialRuleJson != null && widget.initialRuleJson != 'none' && widget.initialRuleJson!.trim().isNotEmpty) {
      try {
        final Map<String, dynamic> rule = jsonDecode(widget.initialRuleJson!);
        _frequency = rule['frequency'] as String? ?? 'none';
        _interval = rule['interval'] as int? ?? 1;
        if (rule.containsKey('daysOfWeek')) {
          _daysOfWeek = List<int>.from(rule['daysOfWeek']);
        }
        _monthlyType = rule['monthlyType'] as String? ?? 'day_of_month';
        _monthlyDayOfMonth = rule['monthlyDayOfMonth'] as int? ?? widget.eventStartDate.day;
        _monthlyDayOfWeek = rule['monthlyDayOfWeek'] as int? ?? widget.eventStartDate.weekday;
        if (rule.containsKey('monthlyNthWeeks')) {
          _monthlyNthWeeks = List<int>.from(rule['monthlyNthWeeks']);
        }
        
        _yearlyType = rule['yearlyType'] as String? ?? 'day_of_month';
        _yearlyMonth = rule['yearlyMonth'] as int? ?? widget.eventStartDate.month;
        _yearlyDayOfMonth = rule['yearlyDayOfMonth'] as int? ?? widget.eventStartDate.day;
        _yearlyDayOfWeek = rule['yearlyDayOfWeek'] as int? ?? widget.eventStartDate.weekday;
        if (rule.containsKey('yearlyNthWeeks')) {
          _yearlyNthWeeks = List<int>.from(rule['yearlyNthWeeks']);
        }

        _duration = rule['duration'] as String? ?? 'forever';
        _durationCount = rule['durationCount'] as int? ?? 10;
        if (rule.containsKey('durationUntil')) {
          _durationUntil = DateTime.parse(rule['durationUntil'] as String);
        }
      } catch (_) {}
    }
  }

  void _saveAndPop() {
    final Map<String, dynamic> rule = {
      'frequency': _frequency,
      'interval': _interval,
    };
    if (_frequency == 'weekly') {
      rule['daysOfWeek'] = _daysOfWeek;
    } else if (_frequency == 'monthly') {
      rule['monthlyType'] = _monthlyType;
      rule['monthlyDayOfMonth'] = _monthlyDayOfMonth;
      rule['monthlyDayOfWeek'] = _monthlyDayOfWeek;
      rule['monthlyNthWeeks'] = _monthlyNthWeeks;
    } else if (_frequency == 'yearly') {
      rule['yearlyType'] = _yearlyType;
      rule['yearlyMonth'] = _yearlyMonth;
      rule['yearlyDayOfMonth'] = _yearlyDayOfMonth;
      rule['yearlyDayOfWeek'] = _yearlyDayOfWeek;
      rule['yearlyNthWeeks'] = _yearlyNthWeeks;
    }
    
    if (_frequency != 'none') {
      rule['duration'] = _duration;
      if (_duration == 'count') {
        rule['durationCount'] = _durationCount;
      } else if (_duration == 'until') {
        rule['durationUntil'] = _durationUntil.toIso8601String();
      }
    }

    final jsonStr = _frequency == 'none' ? 'none' : jsonEncode(rule);
    Navigator.pop(context, jsonStr);
  }

  String _getOrdinal(int day) {
    if (day >= 11 && day <= 13) return 'th';
    switch (day % 10) {
      case 1: return 'st';
      case 2: return 'nd';
      case 3: return 'rd';
      default: return 'th';
    }
  }

  String _getOrdinalNth(int nth) {
    switch (nth) {
      case 1: return '1st';
      case 2: return '2nd';
      case 3: return '3rd';
      case 4: return '4th';
      case 5: return '5th';
      default: return 'last';
    }
  }

  String _getWeekdayName(int weekday) {
    switch (weekday) {
      case 1: return 'Monday';
      case 2: return 'Tuesday';
      case 3: return 'Wednesday';
      case 4: return 'Thursday';
      case 5: return 'Friday';
      case 6: return 'Saturday';
      case 7: return 'Sunday';
      default: return '';
    }
  }

  String _getMonthName(int month) {
    switch (month) {
      case 1: return 'January';
      case 2: return 'February';
      case 3: return 'March';
      case 4: return 'April';
      case 5: return 'May';
      case 6: return 'June';
      case 7: return 'July';
      case 8: return 'August';
      case 9: return 'September';
      case 10: return 'October';
      case 11: return 'November';
      case 12: return 'December';
      default: return '';
    }
  }

  Widget _buildChoiceChip(String label, bool isSelected, VoidCallback onTap) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10.0),
      child: OutlinedButton(
        style: OutlinedButton.styleFrom(
          foregroundColor: isSelected ? const Color(0xFFFFB800) : Colors.white70,
          side: BorderSide(
            color: isSelected ? const Color(0xFFFFB800) : const Color(0xFF222222),
            width: 1.2,
          ),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
          ),
        ),
        onPressed: onTap,
        child: Text(
          label.toUpperCase(),
          style: GoogleFonts.spaceMono(
            fontSize: 10,
            fontWeight: FontWeight.bold,
            letterSpacing: 1.0,
          ),
        ),
      ),
    );
  }

  Widget _buildWeekDaySelector() {
    final List<Map<String, dynamic>> days = [
      {'label': 'S', 'day': 7},
      {'label': 'M', 'day': 1},
      {'label': 'T', 'day': 2},
      {'label': 'W', 'day': 3},
      {'label': 'T', 'day': 4},
      {'label': 'F', 'day': 5},
      {'label': 'S', 'day': 6},
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: days.map((d) {
            final label = d['label'] as String;
            final dayVal = d['day'] as int;
            final isSelected = _daysOfWeek.contains(dayVal);
            return GestureDetector(
              onTap: () {
                setState(() {
                  if (isSelected) {
                    _daysOfWeek.remove(dayVal);
                  } else {
                    _daysOfWeek.add(dayVal);
                  }
                });
              },
              child: Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: isSelected ? Colors.transparent : Colors.transparent,
                  border: Border.all(
                    color: isSelected ? Colors.white : Colors.transparent,
                    width: 1.2,
                  ),
                ),
                alignment: Alignment.center,
                child: Text(
                  label,
                  style: GoogleFonts.spaceMono(
                    color: isSelected ? Colors.white : Colors.white38,
                    fontSize: 13,
                    fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                  ),
                ),
              ),
            );
          }).toList(),
        ),
      ],
    );
  }

  Widget _buildMonthOptions() {
    final daySuffix = _getOrdinal(widget.eventStartDate.day);
    final weekdayName = _getWeekdayName(widget.eventStartDate.weekday);
    final nthName = _getOrdinalNth((widget.eventStartDate.day - 1) ~/ 7 + 1);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildChoiceChip(
          "Repeat on the $_monthlyDayOfMonth$daySuffix",
          _monthlyType == 'day_of_month',
          () {
            setState(() {
              _monthlyType = 'day_of_month';
            });
          },
        ),
        _buildChoiceChip(
          "Repeat on the $nthName $weekdayName",
          _monthlyType == 'nth_day_of_week',
          () {
            setState(() {
              _monthlyType = 'nth_day_of_week';
              _monthlyDayOfWeek = widget.eventStartDate.weekday;
              _monthlyNthWeeks = [(widget.eventStartDate.day - 1) ~/ 7 + 1];
            });
          },
        ),
      ],
    );
  }

  Widget _buildYearOptions() {
    final monthName = _getMonthName(widget.eventStartDate.month);
    final daySuffix = _getOrdinal(widget.eventStartDate.day);
    final weekdayName = _getWeekdayName(widget.eventStartDate.weekday);
    final nthName = _getOrdinalNth((widget.eventStartDate.day - 1) ~/ 7 + 1);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildChoiceChip(
          "Repeat on $monthName $_yearlyDayOfMonth$daySuffix",
          _yearlyType == 'day_of_month',
          () {
            setState(() {
              _yearlyType = 'day_of_month';
            });
          },
        ),
        _buildChoiceChip(
          "Repeat on the $nthName $weekdayName of $monthName",
          _yearlyType == 'nth_day_of_week',
          () {
            setState(() {
              _yearlyType = 'nth_day_of_week';
              _yearlyDayOfWeek = widget.eventStartDate.weekday;
              _yearlyNthWeeks = [(widget.eventStartDate.day - 1) ~/ 7 + 1];
            });
          },
        ),
      ],
    );
  }

  String _getFrequencyLabel(String key) {
    if (key == 'none') return "Don't repeat";
    if (key == 'daily') return "Every $_interval day${_interval > 1 ? 's' : ''}";
    if (key == 'weekly') return "Every $_interval week${_interval > 1 ? 's' : ''}";
    if (key == 'monthly') return "Every $_interval month${_interval > 1 ? 's' : ''}";
    if (key == 'yearly') return "Every $_interval year${_interval > 1 ? 's' : ''}";
    return '';
  }

  Future<int?> _showIntervalSelector(BuildContext context) async {
    int val = _interval;
    return showDialog<int>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: Colors.black,
        title: Text(
          "SET INTERVAL VALUE",
          style: GoogleFonts.spaceMono(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold),
        ),
        content: StatefulBuilder(
          builder: (context, setDialogState) => Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                icon: const Icon(Icons.remove, color: Colors.white70),
                onPressed: () {
                  if (val > 1) {
                    setDialogState(() => val--);
                  }
                },
              ),
              const SizedBox(width: 16),
              Text(
                "$val",
                style: GoogleFonts.spaceMono(color: Colors.white, fontSize: 24, fontWeight: FontWeight.bold),
              ),
              const SizedBox(width: 16),
              IconButton(
                icon: const Icon(Icons.add, color: Colors.white70),
                onPressed: () {
                  setDialogState(() => val++);
                },
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            child: Text("CANCEL", style: GoogleFonts.spaceMono(color: Colors.white38, fontSize: 11)),
            onPressed: () => Navigator.pop(context),
          ),
          TextButton(
            child: Text("CONFIRM", style: GoogleFonts.spaceMono(color: const Color(0xFFFFB800), fontSize: 11, fontWeight: FontWeight.bold)),
            onPressed: () => Navigator.pop(context, val),
          ),
        ],
      ),
    );
  }

  Widget _buildFrequencyOption(String key, String label, {Widget? subWidget}) {
    final isSelected = _frequency == key;
    final displayLabel = _getFrequencyLabel(key);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
          leading: Icon(
            isSelected ? Icons.radio_button_checked : Icons.radio_button_off,
            color: isSelected ? const Color(0xFFFFB800) : Colors.white24,
            size: 20,
          ),
          title: Text(
            displayLabel,
            style: GoogleFonts.inter(
              color: isSelected ? Colors.white : Colors.white60,
              fontSize: 14,
              fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
            ),
          ),
          trailing: isSelected && key != 'none'
              ? GestureDetector(
                  onTap: () async {
                    final picked = await _showIntervalSelector(context);
                    if (picked != null) {
                      setState(() {
                        _interval = picked;
                      });
                    }
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1E1E1E),
                      border: Border.all(color: const Color(0xFFFFB800), width: 1),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      "$_interval",
                      style: GoogleFonts.spaceMono(
                        color: const Color(0xFFFFB800),
                        fontWeight: FontWeight.bold,
                        fontSize: 12,
                      ),
                    ),
                  ),
                )
              : null,
          onTap: () {
            setState(() {
              _frequency = key;
            });
          },
        ),
        if (isSelected && subWidget != null)
          Padding(
            padding: const EdgeInsets.only(left: 52.0, bottom: 16.0, right: 16.0),
            child: subWidget,
          ),
        if (key != 'yearly')
          const Divider(height: 1, color: Color(0xFF181818), indent: 52),
      ],
    );
  }

  Widget _buildDurationOption(String key, String label, {Widget? subWidget}) {
    final isSelected = _duration == key;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
          leading: Icon(
            isSelected ? Icons.radio_button_checked : Icons.radio_button_off,
            color: isSelected ? const Color(0xFFFFB800) : Colors.white24,
            size: 20,
          ),
          title: Text(
            label,
            style: GoogleFonts.inter(
              color: isSelected ? Colors.white : Colors.white60,
              fontSize: 14,
              fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
            ),
          ),
          onTap: () {
            setState(() {
              _duration = key;
            });
          },
        ),
        if (isSelected && subWidget != null)
          Padding(
            padding: const EdgeInsets.only(left: 52.0, bottom: 16.0, right: 16.0),
            child: subWidget,
          ),
        if (key != 'until')
          const Divider(height: 1, color: Color(0xFF181818), indent: 52),
      ],
    );
  }

  Future<int?> _showCountSelector(BuildContext context) async {
    int count = _durationCount;
    return showDialog<int>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: Colors.black,
        title: Text(
          "SET OCCURRENCES",
          style: GoogleFonts.spaceMono(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold),
        ),
        content: StatefulBuilder(
          builder: (context, setDialogState) => Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                icon: const Icon(Icons.remove, color: Colors.white70),
                onPressed: () {
                  if (count > 1) {
                    setDialogState(() => count--);
                  }
                },
              ),
              const SizedBox(width: 16),
              Text(
                "$count",
                style: GoogleFonts.spaceMono(color: Colors.white, fontSize: 24, fontWeight: FontWeight.bold),
              ),
              const SizedBox(width: 16),
              IconButton(
                icon: const Icon(Icons.add, color: Colors.white70),
                onPressed: () {
                  setDialogState(() => count++);
                },
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            child: Text("CANCEL", style: GoogleFonts.spaceMono(color: Colors.white38, fontSize: 11)),
            onPressed: () => Navigator.pop(context),
          ),
          TextButton(
            child: Text("CONFIRM", style: GoogleFonts.spaceMono(color: const Color(0xFFFFB800), fontSize: 11, fontWeight: FontWeight.bold)),
            onPressed: () => Navigator.pop(context, count),
          ),
        ],
      ),
    );
  }

  String _getFrequencySubtitle() {
    if (_frequency == 'none') return "This event doesn't repeat.";
    if (_frequency == 'daily') return "This event will repeat every $_interval day${_interval > 1 ? 's' : ''}.";
    if (_frequency == 'weekly') {
      final List<String> dayNames = [];
      if (_daysOfWeek.contains(7)) dayNames.add("Sunday");
      if (_daysOfWeek.contains(1)) dayNames.add("Monday");
      if (_daysOfWeek.contains(2)) dayNames.add("Tuesday");
      if (_daysOfWeek.contains(3)) dayNames.add("Wednesday");
      if (_daysOfWeek.contains(4)) dayNames.add("Thursday");
      if (_daysOfWeek.contains(5)) dayNames.add("Friday");
      if (_daysOfWeek.contains(6)) dayNames.add("Saturday");
      if (dayNames.isEmpty) return "This event will repeat weekly every $_interval week${_interval > 1 ? 's' : ''}.";
      return "This event will repeat every $_interval week${_interval > 1 ? 's' : ''} on ${dayNames.join(', ')}.";
    }
    if (_frequency == 'monthly') {
      if (_monthlyType == 'day_of_month') {
        return "This event will repeat every $_interval month${_interval > 1 ? 's' : ''} on the $_monthlyDayOfMonth${_getOrdinal(_monthlyDayOfMonth)} day.";
      } else {
        return "This event will repeat every $_interval month${_interval > 1 ? 's' : ''} on the ${_getOrdinalNth(_monthlyNthWeeks.first)} ${_getWeekdayName(_monthlyDayOfWeek)}.";
      }
    }
    if (_frequency == 'yearly') {
      final monthName = _getMonthName(_yearlyMonth);
      if (_yearlyType == 'day_of_month') {
        return "This event will repeat every $_interval year${_interval > 1 ? 's' : ''} on $monthName $_yearlyDayOfMonth${_getOrdinal(_yearlyDayOfMonth)}.";
      } else {
        return "This event will repeat every $_interval year${_interval > 1 ? 's' : ''} on the ${_getOrdinalNth(_yearlyNthWeeks.first)} ${_getWeekdayName(_yearlyDayOfWeek)} of $monthName.";
      }
    }
    return '';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Colors.white),
          onPressed: _saveAndPop,
        ),
        title: Text(
          "REPEAT",
          style: GoogleFonts.spaceMono(
            color: Colors.white,
            fontSize: 14,
            fontWeight: FontWeight.bold,
            letterSpacing: 2.0,
          ),
        ),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Status Subtitle
            Padding(
              padding: const EdgeInsets.only(bottom: 24.0, left: 4.0),
              child: Text(
                _getFrequencySubtitle(),
                style: GoogleFonts.inter(
                  color: Colors.white38,
                  fontSize: 13,
                  height: 1.4,
                ),
              ),
            ),

            // Frequency Radio Card
            Container(
              decoration: BoxDecoration(
                color: const Color(0xFF0D0D0D),
                border: Border.all(color: const Color(0xFF1E1E1E)),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Column(
                children: [
                  _buildFrequencyOption('none', "Don't repeat"),
                  _buildFrequencyOption('daily', "Every 1 day"),
                  _buildFrequencyOption(
                    'weekly',
                    "Every 1 week",
                    subWidget: _buildWeekDaySelector(),
                  ),
                  _buildFrequencyOption(
                    'monthly',
                    "Every 1 month",
                    subWidget: _buildMonthOptions(),
                  ),
                  _buildFrequencyOption(
                    'yearly',
                    "Every 1 year",
                    subWidget: _buildYearOptions(),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 32),

            // Duration Section
            if (_frequency != 'none') ...[
              Padding(
                padding: const EdgeInsets.only(bottom: 12.0, left: 4.0),
                child: Text(
                  "DURATION",
                  style: GoogleFonts.spaceMono(
                    color: Colors.white38,
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 1.5,
                  ),
                ),
              ),
              Container(
                decoration: BoxDecoration(
                  color: const Color(0xFF0D0D0D),
                  border: Border.all(color: const Color(0xFF1E1E1E)),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Column(
                  children: [
                    _buildDurationOption('forever', "Forever"),
                    _buildDurationOption(
                      'count',
                      "Specific number of times",
                      subWidget: Row(
                        children: [
                          Text(
                            "LIMIT: ",
                            style: GoogleFonts.spaceMono(fontSize: 10, color: Colors.white38),
                          ),
                          const SizedBox(width: 12),
                          GestureDetector(
                            onTap: () async {
                              final picked = await _showCountSelector(context);
                              if (picked != null) {
                                setState(() {
                                  _durationCount = picked;
                                });
                              }
                            },
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                              decoration: BoxDecoration(
                                color: const Color(0xFF1E1E1E),
                                border: Border.all(color: const Color(0xFF333333)),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                "$_durationCount OCCURRENCES",
                                style: GoogleFonts.spaceMono(color: const Color(0xFFFFB800), fontWeight: FontWeight.bold, fontSize: 11),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    _buildDurationOption(
                      'until',
                      "Until",
                      subWidget: Row(
                        children: [
                          Text(
                            "DATE: ",
                            style: GoogleFonts.spaceMono(fontSize: 10, color: Colors.white38),
                          ),
                          const SizedBox(width: 12),
                          GestureDetector(
                            onTap: () async {
                              final picked = await showDatePicker(
                                context: context,
                                initialDate: _durationUntil,
                                firstDate: DateTime.now(),
                                lastDate: DateTime(2035),
                                builder: (context, child) => Theme(
                                  data: ThemeData.dark().copyWith(
                                    colorScheme: const ColorScheme.dark(
                                      primary: Color(0xFFFFB800),
                                      onPrimary: Colors.black,
                                      surface: Colors.black,
                                      onSurface: Colors.white,
                                    ),
                                    dialogBackgroundColor: Colors.black,
                                  ),
                                  child: child!,
                                ),
                              );
                              if (picked != null) {
                                setState(() {
                                  _durationUntil = picked;
                                });
                              }
                            },
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                              decoration: BoxDecoration(
                                color: const Color(0xFF1E1E1E),
                                border: Border.all(color: const Color(0xFF333333)),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                DateFormat('yyyy-MM-dd').format(_durationUntil),
                                style: GoogleFonts.spaceMono(color: const Color(0xFFFFB800), fontWeight: FontWeight.bold, fontSize: 11),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),
            ],

            // Save Recurrence Button
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFFFB800),
                foregroundColor: Colors.black,
                padding: const EdgeInsets.symmetric(vertical: 16),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
                elevation: 0,
              ),
              onPressed: _saveAndPop,
              child: Text(
                "APPLY REPEAT RULE",
                style: GoogleFonts.spaceMono(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 1.0,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
