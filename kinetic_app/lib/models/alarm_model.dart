class AlarmModel {
  final String id;
  final String referenceId; // FK to event or task ID
  final DateTime triggerTime; // UTC
  final String type; // 'push', 'full_screen', 'silent'

  AlarmModel({
    required this.id,
    required this.referenceId,
    required this.triggerTime,
    required this.type,
  });

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'referenceId': referenceId,
      'triggerTime': triggerTime.toIso8601String(),
      'type': type,
    };
  }

  factory AlarmModel.fromMap(Map<String, dynamic> map) {
    return AlarmModel(
      id: map['id'] as String,
      referenceId: map['referenceId'] as String,
      triggerTime: DateTime.parse(map['triggerTime'] as String).toUtc(),
      type: map['type'] as String,
    );
  }
}
