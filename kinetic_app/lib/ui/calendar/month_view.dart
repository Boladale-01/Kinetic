import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../models/task_model.dart';
import '../../models/event_model.dart';
import '../../core/scheduling/recurrence_engine.dart';

class MonthViewGrid extends StatefulWidget {
  final List<TaskModel> tasks;
  final List<EventModel> events;
  final DateTime selectedDay;
  final Function(DateTime) onDaySelected;

  const MonthViewGrid({
    Key? key,
    required this.tasks,
    required this.events,
    required this.selectedDay,
    required this.onDaySelected,
  }) : super(key: key);

  @override
  State<MonthViewGrid> createState() => _MonthViewGridState();
}

class _MonthViewGridState extends State<MonthViewGrid> {
  late DateTime _currentMonth;

  @override
  void initState() {
    super.initState();
    _currentMonth = widget.selectedDay;
  }

  void _prevMonth() {
    setState(() {
      _currentMonth = DateTime(_currentMonth.year, _currentMonth.month - 1, 1);
    });
  }

  void _nextMonth() {
    setState(() {
      _currentMonth = DateTime(_currentMonth.year, _currentMonth.month + 1, 1);
    });
  }

  @override
  Widget build(BuildContext context) {
    final bool isDark = Theme.of(context).brightness == Brightness.dark;
    final Color textColor = isDark ? Colors.white : Colors.black;
    final Color subTextColor = isDark ? const Color(0xFF888888) : const Color(0xFF555555);
    final Color gridBorderColor = isDark ? const Color(0xFF1A1A1A) : const Color(0xFFE5E5E5);
    final Color accentColor = const Color(0xFFFFB800); // Neon Amber

    final year = _currentMonth.year;
    final month = _currentMonth.month;

    // Number of days in month
    final firstDayOfMonth = DateTime(year, month, 1);
    final lastDayOfMonth = DateTime(year, month + 1, 0);
    final totalDays = lastDayOfMonth.day;
    
    // Day of week of the first day (Monday = 1, Sunday = 7)
    final firstWeekday = firstDayOfMonth.weekday;
    
    // Offset leading days from previous month
    final leadingDays = firstWeekday - 1; 

    // Generate grid items
    final totalGridItems = ((totalDays + leadingDays) / 7).ceil() * 7;
    final List<DateTime?> gridDays = List.generate(totalGridItems, (index) {
      final dayOffset = index - leadingDays;
      if (dayOffset >= 0 && dayOffset < totalDays) {
        return DateTime(year, month, dayOffset + 1);
      }
      return null;
    });

    return Column(
      children: [
        // Navigation Header
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              IconButton(
                icon: Icon(Icons.chevron_left, color: textColor),
                onPressed: _prevMonth,
              ),
              Text(
                DateFormat('MMMM yyyy').format(_currentMonth).toUpperCase(),
                style: TextStyle(
                  color: textColor,
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  fontFamily: 'monospace',
                ),
              ),
              IconButton(
                icon: Icon(Icons.chevron_right, color: textColor),
                onPressed: _nextMonth,
              ),
            ],
          ),
        ),
        
        // Weekday labels (M, T, W, T, F, S, S)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: ['M', 'T', 'W', 'T', 'F', 'S', 'S'].map((label) {
              return SizedBox(
                width: 40,
                child: Text(
                  label,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: subTextColor,
                    fontSize: 11,
                    fontFamily: 'monospace',
                    fontWeight: FontWeight.bold,
                  ),
                ),
              );
            }).toList(),
          ),
        ),

        // Grid Calendar
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: gridDays.length,
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 7,
            mainAxisSpacing: 1,
            crossAxisSpacing: 1,
            childAspectRatio: 1.0, // Square cells
          ),
          itemBuilder: (context, index) {
            final day = gridDays[index];
            if (day == null) {
              return Container(color: Colors.transparent);
            }

            final dayStr = DateFormat('yyyy-MM-dd').format(day);
            final dayTasks = widget.tasks.where((t) {
              if (t.dueDate == dayStr) return true;
              if (t.recurrenceRule != null && t.recurrenceRule != 'none' && t.recurrenceRule!.trim().isNotEmpty) {
                final startDt = DateTime.tryParse(t.dueDate);
                if (startDt != null) {
                  return RecurrenceEngine.doesOccurOn(day, startDt, t.recurrenceRule);
                }
              }
              return false;
            }).toList();
            final dayEvents = widget.events.where((e) {
              final localStart = e.startTime.toLocal();
              return localStart.year == day.year &&
                  localStart.month == day.month &&
                  localStart.day == day.day;
            }).toList();

            final isToday = day.year == DateTime.now().year &&
                day.month == DateTime.now().month &&
                day.day == DateTime.now().day;

            final isSelected = day.year == widget.selectedDay.year &&
                day.month == widget.selectedDay.month &&
                day.day == widget.selectedDay.day;

            return GestureDetector(
              onTap: () {
                widget.onDaySelected(day);
              },
              child: Container(
                decoration: BoxDecoration(
                  color: isSelected
                      ? (isDark ? const Color(0xFF1E1C15) : const Color(0xFFFFF8E7))
                      : (isToday 
                          ? (isDark ? const Color(0xFF131313) : const Color(0xFFF5F5F5))
                          : Colors.transparent),
                  border: Border.all(
                    color: isSelected ? accentColor : gridBorderColor,
                    width: isSelected ? 1.0 : 0.5,
                  ),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      day.day.toString(),
                      style: TextStyle(
                        color: isSelected ? accentColor : (isToday ? accentColor : textColor),
                        fontSize: 13,
                        fontFamily: 'monospace',
                        fontWeight: isSelected || isToday ? FontWeight.bold : FontWeight.normal,
                      ),
                    ),
                    const SizedBox(height: 4),
                    // Indicators row
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        if (dayEvents.isNotEmpty)
                          Container(
                            width: 4,
                            height: 4,
                            decoration: const BoxDecoration(
                              color: Colors.blueAccent,
                              shape: BoxShape.circle,
                            ),
                          ),
                        if (dayEvents.isNotEmpty && dayTasks.isNotEmpty) const SizedBox(width: 2),
                        if (dayTasks.isNotEmpty)
                          Container(
                            width: 4,
                            height: 4,
                            decoration: BoxDecoration(
                              color: accentColor,
                              shape: BoxShape.circle,
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}
