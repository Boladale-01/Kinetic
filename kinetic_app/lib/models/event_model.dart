class EventModel {
  final String id;
  final String title;
  final String? description;
  final bool isAllDay;
  final DateTime startTime; // UTC
  final DateTime endTime;   // UTC
  final String timeZone;
  final String? recurrenceRule;
  final String colorCode; // Hex string (e.g., #FFB800)
  final String? projectId;
  final String? category;
  final int? nativeCalendarEventId;

  EventModel({
    required this.id,
    required this.title,
    this.description,
    required this.isAllDay,
    required this.startTime,
    required this.endTime,
    required this.timeZone,
    this.recurrenceRule,
    required this.colorCode,
    this.projectId,
    this.category,
    this.nativeCalendarEventId,
  });

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'title': title,
      'description': description,
      'isAllDay': isAllDay ? 1 : 0,
      'startTime': startTime.toIso8601String(),
      'endTime': endTime.toIso8601String(),
      'timeZone': timeZone,
      'recurrenceRule': recurrenceRule,
      'colorCode': colorCode,
      'projectId': projectId,
      'category': category,
      'nativeCalendarEventId': nativeCalendarEventId,
    };
  }

  factory EventModel.fromMap(Map<String, dynamic> map) {
    return EventModel(
      id: map['id'] as String,
      title: map['title'] as String,
      description: map['description'] as String?,
      isAllDay: (map['isAllDay'] as int) == 1,
      startTime: DateTime.parse(map['startTime'] as String).toUtc(),
      endTime: DateTime.parse(map['endTime'] as String).toUtc(),
      timeZone: map['timeZone'] as String,
      recurrenceRule: map['recurrenceRule'] as String?,
      colorCode: map['colorCode'] as String,
      projectId: map['projectId'] as String?,
      category: map['category'] as String?,
      nativeCalendarEventId: map['nativeCalendarEventId'] as int?,
    );
  }

  EventModel copyWith({
    String? id,
    String? title,
    String? description,
    bool? isAllDay,
    DateTime? startTime,
    DateTime? endTime,
    String? timeZone,
    String? recurrenceRule,
    String? colorCode,
    String? projectId,
    String? category,
    int? nativeCalendarEventId,
  }) {
    return EventModel(
      id: id ?? this.id,
      title: title ?? this.title,
      description: description ?? this.description,
      isAllDay: isAllDay ?? this.isAllDay,
      startTime: startTime ?? this.startTime,
      endTime: endTime ?? this.endTime,
      timeZone: timeZone ?? this.timeZone,
      recurrenceRule: recurrenceRule ?? this.recurrenceRule,
      colorCode: colorCode ?? this.colorCode,
      projectId: projectId ?? this.projectId,
      category: category ?? this.category,
      nativeCalendarEventId: nativeCalendarEventId ?? this.nativeCalendarEventId,
    );
  }
}
