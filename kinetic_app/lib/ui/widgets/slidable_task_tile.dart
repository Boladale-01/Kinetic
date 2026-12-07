import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../models/task_model.dart';

class SlidableTaskTile extends StatelessWidget {
  final TaskModel task;
  final VoidCallback onCompleteToggle;
  final VoidCallback onDelete;
  final Function(DateTime) onReschedule;

  const SlidableTaskTile({
    Key? key,
    required this.task,
    required this.onCompleteToggle,
    required this.onDelete,
    required this.onReschedule,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final bool isDark = Theme.of(context).brightness == Brightness.dark;
    
    // Premium KINETIC colors (AMOLED Stark Theme)
    final Color textColor = isDark ? Colors.white : Colors.black;
    final Color subTextColor = isDark ? const Color(0xFF888888) : const Color(0xFF666666);
    final Color cardBgColor = isDark ? const Color(0xFF131313) : const Color(0xFFF5F5F5);
    final Color accentColor = const Color(0xFFFFB800); // Neon Amber

    return Dismissible(
      key: Key('task_dismiss_${task.id}'),
      // Swipe Right (Start to End) to Complete
      // Swipe Left (End to Start) to Delete
      confirmDismiss: (direction) async {
        HapticFeedback.mediumImpact();
        if (direction == DismissDirection.startToEnd) {
          onCompleteToggle();
          return false; // Don't remove from widget tree instantly; list state handles it
        } else if (direction == DismissDirection.endToStart) {
          // Present options to reschedule or delete
          final result = await showModalBottomSheet<String>(
            context: context,
            backgroundColor: isDark ? Colors.black : Colors.white,
            shape: const RoundedRectangleBorder(
              borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
            ),
            builder: (context) {
              return SafeArea(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 40,
                      height: 4,
                      margin: const EdgeInsets.only(top: 8, bottom: 16),
                      decoration: BoxDecoration(
                        color: isDark ? const Color(0xFF333333) : const Color(0xFFDDDDDD),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    ListTile(
                      leading: Icon(Icons.calendar_today, color: accentColor),
                      title: Text(
                        'Reschedule Task',
                        style: TextStyle(color: textColor, fontFamily: 'monospace'),
                      ),
                      onTap: () => Navigator.pop(context, 'reschedule'),
                    ),
                    ListTile(
                      leading: const Icon(Icons.delete_outline, color: Colors.redAccent),
                      title: Text(
                        'Delete Task',
                        style: TextStyle(color: textColor, fontFamily: 'monospace'),
                      ),
                      onTap: () => Navigator.pop(context, 'delete'),
                    ),
                  ],
                ),
              );
            },
          );

          if (result == 'delete') {
            onDelete();
            return true; // Dismiss item
          } else if (result == 'reschedule') {
            final picked = await showDatePicker(
              context: context,
              initialDate: DateTime.now(),
              firstDate: DateTime.now().subtract(const Duration(days: 365)),
              lastDate: DateTime.now().add(const Duration(days: 365 * 2)),
              builder: (context, child) {
                return Theme(
                  data: Theme.of(context).copyWith(
                    colorScheme: ColorScheme.dark(
                      primary: accentColor,
                      onPrimary: Colors.black,
                      surface: isDark ? Colors.black : Colors.white,
                      onSurface: textColor,
                    ),
                  ),
                  child: child!,
                );
              },
            );
            if (picked != null) {
              onReschedule(picked);
            }
          }
          return false;
        }
        return false;
      },
      // Swipe Right Background (Complete)
      background: Container(
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        color: const Color(0xFF1E3A1E), // Deep green
        child: Row(
          children: [
            Icon(
              task.isCompleted ? Icons.undo : Icons.check_circle_outline,
              color: Colors.greenAccent,
            ),
            const SizedBox(width: 8),
            Text(
              task.isCompleted ? "MARK INCOMPLETE" : "COMPLETE TASK",
              style: const TextStyle(
                color: Colors.greenAccent,
                fontFamily: 'monospace',
                fontWeight: FontWeight.bold,
              ),
            )
          ],
        ),
      ),
      // Swipe Left Background (Options / Delete)
      secondaryBackground: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        color: const Color(0xFF3D1B1B), // Deep red
        child: const Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            Text(
              "RESCHEDULE / DELETE",
              style: TextStyle(
                color: Colors.redAccent,
                fontFamily: 'monospace',
                fontWeight: FontWeight.bold,
              ),
            ),
            SizedBox(width: 8),
            Icon(Icons.more_horiz, color: Colors.redAccent),
          ],
        ),
      ),
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        decoration: BoxDecoration(
          color: cardBgColor,
          borderRadius: BorderRadius.circular(4),
          border: Border.all(
            color: isDark ? const Color(0xFF222222) : const Color(0xFFE0E0E0),
            width: 1,
          ),
        ),
        child: ListTile(
          dense: true,
          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          leading: IconButton(
            icon: Icon(
              task.isCompleted ? Icons.check_circle : Icons.circle_outlined,
              color: task.isCompleted ? accentColor : subTextColor,
              size: 24,
            ),
            onPressed: onCompleteToggle,
          ),
          title: Text(
            task.title,
            style: TextStyle(
              color: textColor,
              fontSize: 15,
              fontFamily: 'monospace',
              decoration: task.isCompleted ? TextDecoration.lineThrough : null,
              fontWeight: task.priority == 1 ? FontWeight.bold : FontWeight.normal,
            ),
          ),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (task.notes != null && task.notes!.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  task.notes!,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: subTextColor, fontSize: 12),
                ),
              ],
              const SizedBox(height: 6),
              Row(
                children: [
                  Icon(Icons.calendar_today, size: 12, color: subTextColor),
                  const SizedBox(width: 4),
                  Text(
                    task.dueDate,
                    style: TextStyle(color: subTextColor, fontSize: 11, fontFamily: 'monospace'),
                  ),
                  if (task.reminderTime != null) ...[
                    const SizedBox(width: 12),
                    Icon(Icons.alarm, size: 12, color: accentColor),
                    const SizedBox(width: 4),
                    Text(
                      "Alert",
                      style: TextStyle(color: accentColor, fontSize: 11, fontFamily: 'monospace'),
                    ),
                  ],
                  const Spacer(),
                  // Priority indicator tag
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: _getPriorityColor(task.priority).withOpacity(0.1),
                      borderRadius: BorderRadius.circular(2),
                    ),
                    child: Text(
                      _getPriorityName(task.priority),
                      style: TextStyle(
                        color: _getPriorityColor(task.priority),
                        fontSize: 9,
                        fontFamily: 'monospace',
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Color _getPriorityColor(int p) {
    switch (p) {
      case 1: return Colors.redAccent;
      case 2: return const Color(0xFFFFB800); // Amber
      default: return Colors.blueAccent;
    }
  }

  String _getPriorityName(int p) {
    switch (p) {
      case 1: return "HIGH";
      case 2: return "MEDIUM";
      default: return "LOW";
    }
  }
}
