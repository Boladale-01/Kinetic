class ProjectModel {
  final String id;
  final String name;
  final String? description;
  final String script;
  final String createdAt;

  ProjectModel({
    required this.id,
    required this.name,
    this.description,
    this.script = '',
    required this.createdAt,
  });

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'name': name,
      'description': description,
      'script': script,
      'createdAt': createdAt,
    };
  }

  factory ProjectModel.fromMap(Map<String, dynamic> map) {
    return ProjectModel(
      id: map['id'] as String,
      name: map['name'] as String,
      description: map['description'] as String?,
      script: map['script'] as String? ?? '',
      createdAt: map['createdAt'] as String,
    );
  }
}
