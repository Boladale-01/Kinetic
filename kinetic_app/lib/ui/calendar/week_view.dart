import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import '../../models/task_model.dart';
import '../../models/event_model.dart';
import '../../core/scheduling/recurrence_engine.dart';

class WeekViewRow extends StatefulWidget {
  final DateTime selectedDay;
  final Function(DateTime) onDaySelected;
  final List<TaskModel> tasks;
  final List<EventModel> events;

  const WeekViewRow({
    Key? key,
    required this.selectedDay,
    required this.onDaySelected,
    required this.tasks,
    required this.events,
  }) : super(key: key);

  @override
  State<WeekViewRow> createState() => _WeekViewRowState();
}

class _WeekViewRowState extends State<WeekViewRow> {
  late FixedExtentScrollController _scrollController;
  late List<DateTime> _days;
  late int _centerOffset;

  @override
  void initState() {
    super.initState();
    _initDays();
  }

  void _initDays() {
    // Generate a window of 31 days around selectedDay
    final now = widget.selectedDay;
    _days = List.generate(31, (index) {
      return now.subtract(Duration(days: 15 - index));
    });
    _centerOffset = 15;
    _scrollController = FixedExtentScrollController(initialItem: _centerOffset);
  }

  @override
  void didUpdateWidget(WeekViewRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    // If selectedDay changed from outside (chevrons or calendar sheet), slide the controller
    if (oldWidget.selectedDay != widget.selectedDay) {
      int index = -1;
      for (int i = 0; i < _days.length; i++) {
        if (_days[i].year == widget.selectedDay.year &&
            _days[i].month == widget.selectedDay.month &&
            _days[i].day == widget.selectedDay.day) {
          index = i;
          break;
        }
      }
      if (index != -1) {
        if (_scrollController.hasClients && _scrollController.selectedItem != index) {
          _scrollController.animateToItem(
            index,
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeOut,
          );
        }
      } else {
        // Regenerate days centered around the new day
        _initDays();
      }
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bool isDark = Theme.of(context).brightness == Brightness.dark;
    final now = DateTime.now();
    final Color accentColor = const Color(0xFFFFB800); // Neon Amber
    final Color textColor = isDark ? Colors.white : Colors.black;
    final Color subTextColor = isDark ? const Color(0xFF666666) : const Color(0xFF888888);

    return Container(
      height: 80,
      decoration: BoxDecoration(
        color: isDark ? Colors.black : Colors.white,
        border: Border(
          bottom: BorderSide(
            color: isDark ? const Color(0xFF131313) : const Color(0xFFE5E5E5),
            width: 1,
          ),
        ),
      ),
      child: Row(
        children: [
          // Previous Week Chevron
          IconButton(
            icon: Icon(Icons.chevron_left, color: subTextColor, size: 20),
            onPressed: () {
              final target = widget.selectedDay.subtract(const Duration(days: 7));
              widget.onDaySelected(target);
            },
          ),

          // 3D Horizontal Wheel
          Expanded(
            child: ShaderMask(
              shaderCallback: (rect) {
                return const LinearGradient(
                  colors: [Colors.transparent, Colors.black, Colors.black, Colors.transparent],
                  stops: [0.0, 0.15, 0.85, 1.0],
                ).createShader(rect);
              },
              blendMode: BlendMode.dstIn,
              child: RotatedBox(
                quarterTurns: 3, // Rotate ListWheelScrollView to scroll horizontally
                child: ListWheelScrollView.useDelegate(
                  controller: _scrollController,
                  itemExtent: 52,
                  physics: const FixedExtentScrollPhysics(),
                  perspective: 0.003,
                  diameterRatio: 1.8,
                  onSelectedItemChanged: (index) {
                    if (index >= 0 && index < _days.length) {
                      // Play click sound on each slot change
                      SystemSound.play(SystemSoundType.click);
                      widget.onDaySelected(_days[index]);
                    }
                  },
                  childDelegate: ListWheelChildBuilderDelegate(
                    childCount: _days.length,
                    builder: (context, index) {
                      final day = _days[index];
                      final isSelected = day.year == widget.selectedDay.year &&
                          day.month == widget.selectedDay.month &&
                          day.day == widget.selectedDay.day;
                      final isToday = day.year == now.year &&
                          day.month == now.month &&
                          day.day == now.day;

                      final dayStr = DateFormat('yyyy-MM-dd').format(day);
                      final hasTasks = widget.tasks.any((t) {
                        if (t.dueDate == dayStr) return true;
                        if (t.recurrenceRule != null && t.recurrenceRule != 'none' && t.recurrenceRule!.trim().isNotEmpty) {
                          final startDt = DateTime.tryParse(t.dueDate);
                          if (startDt != null) {
                            return RecurrenceEngine.doesOccurOn(day, startDt, t.recurrenceRule);
                          }
                        }
                        return false;
                      });
                      final hasEvents = widget.events.any((e) {
                        final localStart = e.startTime.toLocal();
                        return localStart.year == day.year &&
                            localStart.month == day.month &&
                            localStart.day == day.day;
                      });

                      return RotatedBox(
                        quarterTurns: 1, // Restore child orientation
                        child: GestureDetector(
                          onTap: () {
                            if (_scrollController.hasClients) {
                              _scrollController.animateToItem(
                                index,
                                duration: const Duration(milliseconds: 250),
                                curve: Curves.easeOut,
                              );
                            }
                            widget.onDaySelected(day);
                          },
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 150),
                            padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
                            decoration: BoxDecoration(
                              color: isSelected
                                  ? (isDark ? const Color(0xFF131313) : const Color(0xFFEBEBEB))
                                  : Colors.transparent,
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(
                              color: isSelected
                                  ? accentColor
                                  : (isToday ? accentColor.withOpacity(0.4) : Colors.transparent),
                              width: 1,
                            ),
                          ),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(
                                DateFormat('E').format(day).substring(0, 1).toUpperCase(),
                                style: TextStyle(
                                  color: isSelected
                                      ? accentColor
                                      : (isToday
                                          ? accentColor
                                          : (isDark ? const Color(0xFF888888) : const Color(0xFF555555))),
                                  fontSize: 10,
                                  fontFamily: 'monospace',
                                  fontWeight: isSelected || isToday ? FontWeight.bold : FontWeight.normal,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                day.day.toString(),
                                style: TextStyle(
                                  color: textColor,
                                  fontSize: 13,
                                  fontFamily: 'monospace',
                                  fontWeight: isSelected || isToday ? FontWeight.bold : FontWeight.normal,
                                ),
                              ),
                              const SizedBox(height: 2),
                              // Dots indicator
                              Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  if (hasEvents)
                                    Container(
                                      width: 4,
                                      height: 4,
                                      decoration: const BoxDecoration(
                                        color: Colors.blueAccent,
                                        shape: BoxShape.circle,
                                      ),
                                    ),
                                  if (hasEvents && hasTasks) const SizedBox(width: 2),
                                  if (hasTasks)
                                    Container(
                                      width: 4,
                                      height: 4,
                                      decoration: BoxDecoration(
                                        color: accentColor,
                                        shape: BoxShape.circle,
                                      ),
                                    ),
                                  if (!hasEvents && !hasTasks)
                                    const SizedBox(height: 4),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                    },
                  ),
                ),
              ),
            ),
          ),

          // Next Week Chevron
          IconButton(
            icon: Icon(Icons.chevron_right, color: subTextColor, size: 20),
            onPressed: () {
              final target = widget.selectedDay.add(const Duration(days: 7));
              widget.onDaySelected(target);
            },
          ),
        ],
      ),
    );
  }
}
