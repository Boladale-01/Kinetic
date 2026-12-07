class ShotItem {
  final String id;
  final String text;
  final String location;
  bool done;
  String lens;
  String fps;
  int priority;
  final String? projectId;
  final String? shootDate; // YYYY-MM-DD

  ShotItem({
    required this.id,
    required this.text,
    required this.location,
    this.done = false,
    this.lens = '24mm',
    this.fps = '24fps',
    this.priority = 0,
    this.projectId,
    this.shootDate,
  });

  ShotItem copyWith({
    String? id,
    String? text,
    String? location,
    bool? done,
    String? lens,
    String? fps,
    int? priority,
    String? projectId,
    String? shootDate,
  }) {
    return ShotItem(
      id: id ?? this.id,
      text: text ?? this.text,
      location: location ?? this.location,
      done: done ?? this.done,
      lens: lens ?? this.lens,
      fps: fps ?? this.fps,
      priority: priority ?? this.priority,
      projectId: projectId ?? this.projectId,
      shootDate: shootDate ?? this.shootDate,
    );
  }
}
