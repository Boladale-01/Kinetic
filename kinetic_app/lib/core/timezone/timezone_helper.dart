import 'package:intl/intl.dart';

class TimezoneHelper {
  /// Converts a UTC DateTime to the device's local timezone.
  static DateTime utcToLocal(DateTime utcDateTime) {
    return utcDateTime.toLocal();
  }

  /// Converts a local DateTime back to UTC.
  static DateTime localToUtc(DateTime localDateTime) {
    return localDateTime.toUtc();
  }

  /// Helper to format a UTC DateTime into a readable local string.
  static String formatLocal(DateTime utcDateTime, String pattern) {
    final local = utcToLocal(utcDateTime);
    return DateFormat(pattern).format(local);
  }

  /// Parse a date string YYYY-MM-DD to a local DateTime at the start of that day.
  static DateTime parseLocalDate(String dateString) {
    final parts = dateString.split('-');
    if (parts.length != 3) return DateTime.now();
    return DateTime(
      int.parse(parts[0]),
      int.parse(parts[1]),
      int.parse(parts[2]),
    );
  }

  /// Get the YYYY-MM-DD representation of a local DateTime.
  static String formatDateString(DateTime dateTime) {
    return DateFormat('yyyy-MM-dd').format(dateTime);
  }
}
