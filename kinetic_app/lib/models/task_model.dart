class TaskModel {
  final String id;
  final String title;
  final String? notes;
  final String listCategory;
  final bool isCompleted;
  final DateTime? completedAt; // UTC
  final String dueDate;        // YYYY-MM-DD
  final String? dueTime;        // HH:MM
  final String? alertStyle;     // light (push) or strong (full_screen)
  final DateTime? reminderTime; // UTC
  final int priority;           // 1=High, 2=Med, 3=Low

  // ── Void Engine fields ────────────────────────────────────────────────────
  final bool sendToVoid;
  final List<String> blockedPackages;   // e.g. ['com.instagram.android']
  final int lockDurationMinutes;         // 10, 20, 30, 45, 60
  final String? projectId;
  final String? recurrenceRule;

  TaskModel({
    required this.id,
    required this.title,
    this.notes,
    required this.listCategory,
    this.isCompleted = false,
    this.completedAt,
    required this.dueDate,
    this.dueTime,
    this.alertStyle = 'light',
    this.reminderTime,
    required this.priority,
    this.sendToVoid = false,
    this.blockedPackages = const [],
    this.lockDurationMinutes = 25,
    this.projectId,
    this.recurrenceRule,
  });

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'title': title,
      'notes': notes,
      'listCategory': listCategory,
      'isCompleted': isCompleted ? 1 : 0,
      'completedAt': completedAt?.toIso8601String(),
      'dueDate': dueDate,
      'dueTime': dueTime,
      'alertStyle': alertStyle,
      'reminderTime': reminderTime?.toIso8601String(),
      'priority': priority,
      'sendToVoid': sendToVoid ? 1 : 0,
      'blockedPackages': blockedPackages.join(','),
      'lockDurationMinutes': lockDurationMinutes,
      'projectId': projectId,
      'recurrenceRule': recurrenceRule,
    };
  }

  factory TaskModel.fromMap(Map<String, dynamic> map) {
    final packagesRaw = map['blockedPackages'] as String? ?? '';
    return TaskModel(
      id: map['id'] as String,
      title: map['title'] as String,
      notes: map['notes'] as String?,
      listCategory: map['listCategory'] as String,
      isCompleted: (map['isCompleted'] as int) == 1,
      completedAt: map['completedAt'] != null
          ? DateTime.parse(map['completedAt'] as String).toUtc()
          : null,
      dueDate: map['dueDate'] as String,
      dueTime: map['dueTime'] as String?,
      alertStyle: map['alertStyle'] as String? ?? 'light',
      reminderTime: map['reminderTime'] != null
          ? DateTime.parse(map['reminderTime'] as String).toUtc()
          : null,
      priority: map['priority'] as int,
      sendToVoid: (map['sendToVoid'] as int? ?? 0) == 1,
      blockedPackages:
          packagesRaw.isEmpty ? [] : packagesRaw.split(','),
      lockDurationMinutes: map['lockDurationMinutes'] as int? ?? 25,
      projectId: map['projectId'] as String?,
      recurrenceRule: map['recurrenceRule'] as String?,
    );
  }

  DateTime? get dueDateTime {
    if (dueDate.isEmpty) return null;
    if (dueTime == null || dueTime!.isEmpty) {
      return DateTime.parse('$dueDate 23:59:59');
    }
    // Handle format HH:MM
    return DateTime.parse('$dueDate $dueTime:00');
  }

  bool get isOverdue {
    if (isCompleted) return false;
    final dt = dueDateTime;
    if (dt == null) return false;
    return DateTime.now().isAfter(dt);
  }

  TaskModel copyWith({
    String? id,
    String? title,
    String? notes,
    String? listCategory,
    bool? isCompleted,
    DateTime? completedAt,
    String? dueDate,
    String? dueTime,
    String? alertStyle,
    DateTime? reminderTime,
    int? priority,
    bool? sendToVoid,
    List<String>? blockedPackages,
    int? lockDurationMinutes,
    String? projectId,
    String? recurrenceRule,
  }) {
    return TaskModel(
      id: id ?? this.id,
      title: title ?? this.title,
      notes: notes ?? this.notes,
      listCategory: listCategory ?? this.listCategory,
      isCompleted: isCompleted ?? this.isCompleted,
      completedAt: completedAt ?? this.completedAt,
      dueDate: dueDate ?? this.dueDate,
      dueTime: dueTime ?? this.dueTime,
      alertStyle: alertStyle ?? this.alertStyle,
      reminderTime: reminderTime ?? this.reminderTime,
      priority: priority ?? this.priority,
      sendToVoid: sendToVoid ?? this.sendToVoid,
      blockedPackages: blockedPackages ?? this.blockedPackages,
      lockDurationMinutes: lockDurationMinutes ?? this.lockDurationMinutes,
      projectId: projectId ?? this.projectId,
      recurrenceRule: recurrenceRule ?? this.recurrenceRule,
    );
  }
}
