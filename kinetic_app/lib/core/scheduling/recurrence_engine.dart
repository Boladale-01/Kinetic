import 'dart:convert';

class RecurrenceEngine {
  /// Checks if a given target [date] falls on an occurrence of a recurring schedule 
  /// that began at [start], according to [ruleJson].
  static bool doesOccurOn(DateTime date, DateTime start, String? ruleJson) {
    // Normalize times to midnight for date-only comparison
    final targetDate = DateTime(date.year, date.month, date.day);
    final startDate = DateTime(start.year, start.month, start.day);

    if (targetDate.isBefore(startDate)) {
      return false;
    }

    if (ruleJson == null || ruleJson.trim().isEmpty || ruleJson == 'none') {
      return targetDate.isAtSameMomentAs(startDate);
    }

    try {
      final Map<String, dynamic> rule = jsonDecode(ruleJson);
      final String frequency = rule['frequency'] as String? ?? 'none';
      final int interval = rule['interval'] as int? ?? 1;

      switch (frequency) {
        case 'daily':
          final daysDiff = targetDate.difference(startDate).inDays;
          return daysDiff % interval == 0;

        case 'weekly':
          final startWeekMonday = startDate.subtract(Duration(days: startDate.weekday - 1));
          final targetWeekMonday = targetDate.subtract(Duration(days: targetDate.weekday - 1));
          final weeksDiff = targetWeekMonday.difference(startWeekMonday).inDays ~/ 7;
          if (weeksDiff % interval != 0) return false;

          final daysOfWeek = List<int>.from(rule['daysOfWeek'] ?? []);
          if (daysOfWeek.isEmpty) {
            return targetDate.weekday == startDate.weekday;
          }
          return daysOfWeek.contains(targetDate.weekday);

        case 'monthly':
          final monthsDiff = (targetDate.year - startDate.year) * 12 + (targetDate.month - startDate.month);
          if (monthsDiff % interval != 0) return false;

          final String monthlyType = rule['monthlyType'] as String? ?? 'day_of_month';
          if (monthlyType == 'day_of_month') {
            final dayOfMonth = rule['monthlyDayOfMonth'] as int? ?? startDate.day;
            final lastDay = DateTime(targetDate.year, targetDate.month + 1, 0).day;
            final targetDayToMatch = dayOfMonth > lastDay ? lastDay : dayOfMonth;
            return targetDate.day == targetDayToMatch;
          } else if (monthlyType == 'nth_day_of_week') {
            final monthlyDayOfWeek = rule['monthlyDayOfWeek'] as int? ?? startDate.weekday;
            if (targetDate.weekday != monthlyDayOfWeek) {
              return false;
            }
            final nthWeeks = List<int>.from(rule['monthlyNthWeeks'] ?? [1]);
            final nth = (targetDate.day - 1) ~/ 7 + 1;
            final isLast = targetDate.day + 7 > DateTime(targetDate.year, targetDate.month + 1, 0).day;

            for (final week in nthWeeks) {
              if (week == nth) return true;
              if (week == -1 && isLast) return true;
              if (week == 5 && isLast) return true;
            }
            return false;
          }
          return false;

        case 'yearly':
          final yearsDiff = targetDate.year - startDate.year;
          if (yearsDiff % interval != 0) return false;

          final String yearlyType = rule['yearlyType'] as String? ?? 'day_of_month';
          final month = rule['yearlyMonth'] as int? ?? startDate.month;
          if (targetDate.month != month) return false;
          if (yearlyType == 'day_of_month') {
            final day = rule['yearlyDayOfMonth'] as int? ?? startDate.day;
            return targetDate.day == day;
          } else if (yearlyType == 'nth_day_of_week') {
            final dayOfWeek = rule['yearlyDayOfWeek'] as int? ?? startDate.weekday;
            if (targetDate.weekday != dayOfWeek) return false;
            final nthWeeks = List<int>.from(rule['yearlyNthWeeks'] ?? [1]);
            final nth = (targetDate.day - 1) ~/ 7 + 1;
            final isLast = targetDate.day + 7 > DateTime(targetDate.year, targetDate.month + 1, 0).day;
            for (final week in nthWeeks) {
              if (week == nth) return true;
              if (week == -1 && isLast) return true;
              if (week == 5 && isLast) return true;
            }
            return false;
          }
          return false;

        default:
          return targetDate.isAtSameMomentAs(startDate);
      }
    } catch (_) {
      // Fallback to simple matching if parsing fails
      return targetDate.isAtSameMomentAs(startDate);
    }
  }

  /// Calculates the next occurrence date after [current] according to [ruleJson].
  static DateTime calculateNextOccurrence(DateTime current, String? ruleJson) {
    if (ruleJson == null || ruleJson.trim().isEmpty || ruleJson == 'none') {
      return current.add(const Duration(days: 1)); // Default fallback
    }

    DateTime testDate = current.add(const Duration(days: 1));
    // Search forward up to 366 days to find the next occurrence
    for (int i = 0; i < 366; i++) {
      if (doesOccurOn(testDate, current, ruleJson)) {
        return testDate;
      }
      testDate = testDate.add(const Duration(days: 1));
    }
    return current.add(const Duration(days: 1)); // Default safety fallback
  }
}
