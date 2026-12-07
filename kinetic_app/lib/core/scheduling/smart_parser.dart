class ParseResult {
  final String cleanedText;
  final DateTime? reminderDateTime; // UTC
  final String dueDate;             // YYYY-MM-DD

  ParseResult({
    required this.cleanedText,
    this.reminderDateTime,
    required this.dueDate,
  });
}

class SmartParser {
  static ParseResult parse(String input) {
    String text = input.trim();
    DateTime now = DateTime.now(); // Local time for parsing relative words
    DateTime targetDate = DateTime(now.year, now.month, now.day);
    int hour = 9; // Default reminder time is 9:00 AM
    int minute = 0;
    bool hasDate = false;
    bool hasTime = false;

    // Lowercase for easy matching
    String lower = text.toLowerCase();

    // 1. Date extraction
    // "tomorrow"
    if (RegExp(r'\btomorrow\b').hasMatch(lower)) {
      targetDate = targetDate.add(const Duration(days: 1));
      text = text.replaceAll(RegExp(r'\btomorrow\b', caseSensitive: false), '');
      hasDate = true;
    }
    // "today"
    else if (RegExp(r'\btoday\b').hasMatch(lower)) {
      targetDate = targetDate;
      text = text.replaceAll(RegExp(r'\btoday\b', caseSensitive: false), '');
      hasDate = true;
    }
    // Weekdays
    else {
      final weekdayMap = {
        'monday': 1, 'mon': 1,
        'tuesday': 2, 'tue': 2,
        'wednesday': 3, 'wed': 3,
        'thursday': 4, 'thu': 4,
        'friday': 5, 'fri': 5,
        'saturday': 6, 'sat': 6,
        'sunday': 7, 'sun': 7,
      };

      for (var entry in weekdayMap.entries) {
        final reg = RegExp('\\b(next\\s+)?${entry.key}\\b');
        final match = reg.firstMatch(lower);
        if (match != null) {
          int targetWeekday = entry.value;
          int currentWeekday = now.weekday;
          int daysToAdd = targetWeekday - currentWeekday;
          
          // If the day is today or earlier in the week, or the user typed "next ...", push to next week
          final isNext = match.group(1) != null;
          if (daysToAdd <= 0 || isNext) {
            daysToAdd += 7;
          }
          
          targetDate = targetDate.add(Duration(days: daysToAdd));
          text = text.replaceAll(match.pattern, '');
          hasDate = true;
          break;
        }
      }
    }

    // 2. Time extraction
    // Match patterns like "at 3:30 pm", "at 3pm", "at 15:30", "at 15"
    final timeReg = RegExp(
      r'\bat\s+(\d+)(?::(\d+))?\s*(pm|am)?\b',
      caseSensitive: false,
    );
    final timeMatch = timeReg.firstMatch(lower);

    if (timeMatch != null) {
      int parsedHour = int.parse(timeMatch.group(1)!);
      int parsedMin = timeMatch.group(2) != null ? int.parse(timeMatch.group(2)!) : 0;
      String? amPm = timeMatch.group(3);

      if (amPm != null) {
        if (amPm == 'pm' && parsedHour < 12) {
          parsedHour += 12;
        } else if (amPm == 'am' && parsedHour == 12) {
          parsedHour = 0;
        }
      } else {
        // Simple heuristic if no AM/PM provided:
        // If hour is 1-7, assume PM (e.g. at 5 -> 5 PM). Otherwise 24h or AM.
        if (parsedHour >= 1 && parsedHour <= 7) {
          parsedHour += 12;
        }
      }

      hour = parsedHour;
      minute = parsedMin;
      text = text.replaceAll(timeMatch.pattern, '');
      hasTime = true;
    } 
    // Specific word times
    else if (RegExp(r'\bin the morning\b').hasMatch(lower)) {
      hour = 9;
      minute = 0;
      text = text.replaceAll(RegExp(r'\bin the morning\b', caseSensitive: false), '');
      hasTime = true;
    } else if (RegExp(r'\bat night\b').hasMatch(lower)) {
      hour = 20;
      minute = 0;
      text = text.replaceAll(RegExp(r'\bat night\b', caseSensitive: false), '');
      hasTime = true;
    } else if (RegExp(r'\bin the afternoon\b|\bafternoon\b').hasMatch(lower)) {
      hour = 14;
      minute = 0;
      text = text.replaceAll(RegExp(r'\bin the afternoon\b|\bafternoon\b', caseSensitive: false), '');
      hasTime = true;
    } else if (RegExp(r'\bin the evening\b|\bevening\b').hasMatch(lower)) {
      hour = 18;
      minute = 0;
      text = text.replaceAll(RegExp(r'\bin the evening\b|\bevening\b', caseSensitive: false), '');
      hasTime = true;
    }

    // Clean up connecting prepositions like "on" or "at" that might be left over
    text = text.replaceAll(RegExp(r'\b(on|at|by|in)\b\s*$', caseSensitive: false), '');
    // Replace duplicate spaces
    text = text.replaceAll(RegExp(r'\s+'), ' ').trim();

    // Default heuristics if only parts were matched
    if (hasTime && !hasDate) {
      // If user said "at 3 PM" and it's already 4 PM today, assume tomorrow
      DateTime checkTime = DateTime(now.year, now.month, now.day, hour, minute);
      if (checkTime.isBefore(now)) {
        targetDate = targetDate.add(const Duration(days: 1));
      }
      hasDate = true; // We generated a valid date
    }

    // Format due date: YYYY-MM-DD
    String monthStr = targetDate.month.toString().padLeft(2, '0');
    String dayStr = targetDate.day.toString().padLeft(2, '0');
    String dueDate = '${targetDate.year}-$monthStr-$dayStr';

    DateTime? reminderDateTime;
    if (hasDate || hasTime) {
      reminderDateTime = DateTime(
        targetDate.year,
        targetDate.month,
        targetDate.day,
        hour,
        minute,
      ).toUtc(); // Always store in UTC
    }

    return ParseResult(
      cleanedText: text.isEmpty ? input : text,
      reminderDateTime: reminderDateTime,
      dueDate: dueDate,
    );
  }
}
