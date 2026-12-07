import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../models/task_model.dart';
import '../../models/event_model.dart';

class AgendaViewList extends StatelessWidget {
  final List<TaskModel> tasks;
  final List<EventModel> events;

  const AgendaViewList({
    Key? key,
    required this.tasks,
    required this.events,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final bool isDark = Theme.of(context).brightness == Brightness.dark;
    final Color textColor = isDark ? Colors.white : Colors.black;
    final Color subTextColor = isDark ? const Color(0xFF888888) : const Color(0xFF555555);
    final Color accentColor = const Color(0xFFFFB800); // Neon Amber

    // Group items by date
    final Map<String, List<dynamic>> groupedAgendas = {};

    for (var event in events) {
      final localDate = DateFormat('yyyy-MM-dd').format(event.startTime.toLocal());
      groupedAgendas.putIfAbsent(localDate, () => []).add(event);
    }

    for (var task in tasks) {
      groupedAgendas.putIfAbsent(task.dueDate, () => []).add(task);
    }

    // Sort the dates
    final sortedDates = groupedAgendas.keys.toList()..sort();

    if (sortedDates.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32.0),
          child: Text(
            "NO AGENDA telemetry LOGGED",
            style: TextStyle(
              color: subTextColor,
              fontSize: 13,
              fontFamily: 'monospace',
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
      );
    }

    return ListView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: sortedDates.length,
      itemBuilder: (context, index) {
        final dateStr = sortedDates[index];
        final items = groupedAgendas[dateStr]!;
        
        // Parse date for title
        final parsedDate = DateFormat('yyyy-MM-dd').parse(dateStr);
        final isToday = DateFormat('yyyy-MM-dd').format(DateTime.now()) == dateStr;
        final isTomorrow = DateFormat('yyyy-MM-dd').format(DateTime.now().add(const Duration(days: 1))) == dateStr;

        String dayTitle = DateFormat('EEEE, MMM d').format(parsedDate).toUpperCase();
        if (isToday) dayTitle = "TODAY - $dayTitle";
        if (isTomorrow) dayTitle = "TOMORROW - $dayTitle";

        // Sort items for this day: events first (by startTime), then tasks
        items.sort((a, b) {
          if (a is EventModel && b is EventModel) {
            return a.startTime.compareTo(b.startTime);
          } else if (a is EventModel && b is TaskModel) {
            return -1; // Event first
          } else if (a is TaskModel && b is EventModel) {
            return 1; // Event first
          } else {
            // Both tasks; sort by priority
            return (a as TaskModel).priority.compareTo((b as TaskModel).priority);
          }
        });

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Date Header
            Padding(
              padding: const EdgeInsets.only(left: 16, right: 16, top: 16, bottom: 8),
              child: Text(
                dayTitle,
                style: TextStyle(
                  color: isToday ? accentColor : subTextColor,
                  fontSize: 11,
                  fontFamily: 'monospace',
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            
            // Items List
            ...items.map((item) {
              if (item is EventModel) {
                final color = Color(int.parse(item.colorCode.replaceAll('#', '0xFF')));
                final timeStr = item.isAllDay
                    ? "ALL DAY"
                    : DateFormat('hh:mm a').format(item.startTime.toLocal());
                return Container(
                  margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF131313) : const Color(0xFFF5F5F5),
                    borderRadius: BorderRadius.circular(4),
                    border: Border(
                      left: BorderSide(color: color, width: 4),
                    ),
                  ),
                  child: Row(
                    children: [
                      Text(
                        timeStr,
                        style: TextStyle(
                          color: accentColor,
                          fontSize: 11,
                          fontFamily: 'monospace',
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              item.title,
                              style: TextStyle(
                                color: textColor,
                                fontSize: 14,
                                fontFamily: 'monospace',
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            if (item.description != null && item.description!.isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Text(
                                item.description!,
                                style: TextStyle(
                                  color: subTextColor,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              } else {
                final task = item as TaskModel;
                return Container(
                  margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF131313) : const Color(0xFFF5F5F5),
                    borderRadius: BorderRadius.circular(4),
                    border: Border(
                      left: BorderSide(
                        color: task.isCompleted ? Colors.green : accentColor,
                        width: 4,
                      ),
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        task.isCompleted ? Icons.check_circle : Icons.circle_outlined,
                        color: task.isCompleted ? Colors.green : subTextColor,
                        size: 18,
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              task.title,
                              style: TextStyle(
                                color: textColor,
                                fontSize: 14,
                                fontFamily: 'monospace',
                                decoration: task.isCompleted ? TextDecoration.lineThrough : null,
                              ),
                            ),
                            if (task.reminderTime != null) ...[
                              const SizedBox(height: 4),
                              Row(
                                children: [
                                  Icon(Icons.alarm, size: 10, color: accentColor),
                                  const SizedBox(width: 4),
                                  Text(
                                    DateFormat('hh:mm a').format(task.reminderTime!.toLocal()),
                                    style: TextStyle(color: accentColor, fontSize: 10, fontFamily: 'monospace'),
                                  ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              }
            }).toList(),
          ],
        );
      },
    );
  }
}
