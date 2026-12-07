class IdeaItem {
  final String id;
  final String text;
  final String createdAt;
  final String? projectId;

  IdeaItem({
    required this.id,
    required this.text,
    String? createdAt,
    this.projectId,
  }) : this.createdAt = createdAt ?? DateTime.now().toUtc().toIso8601String();
}
