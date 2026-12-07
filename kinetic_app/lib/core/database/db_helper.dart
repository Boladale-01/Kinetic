import 'dart:async';
import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart';
import '../../models/event_model.dart';
import '../../models/task_model.dart';
import '../../models/alarm_model.dart';
import '../../models/shot_model.dart';
import '../../models/idea_model.dart';
import '../../models/project_model.dart';

class DbHelper {
  static final DbHelper _instance = DbHelper._internal();
  factory DbHelper() => _instance;
  DbHelper._internal();

  static Database? _database;

  Future<Database> get database async {
    if (_database != null) return _database!;
    _database = await _initDb();
    return _database!;
  }

  Future<Database> _initDb() async {
    final dbPath = await getDatabasesPath();
    final path = join(dbPath, 'kinetic_productivity.db');

    return await openDatabase(
      path,
      version: 5,
      onCreate: _onCreate,
      onUpgrade: _onUpgrade,
    );
  }

  Future<void> _onCreate(Database db, int version) async {
    await db.execute('''
      CREATE TABLE events (
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        description TEXT,
        isAllDay INTEGER NOT NULL,
        startTime TEXT NOT NULL,
        endTime TEXT NOT NULL,
        timeZone TEXT NOT NULL,
        recurrenceRule TEXT,
        colorCode TEXT NOT NULL,
        projectId TEXT,
        category TEXT,
        nativeCalendarEventId INTEGER
      )
    ''');

    await db.execute('''
      CREATE TABLE tasks (
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        notes TEXT,
        listCategory TEXT NOT NULL,
        isCompleted INTEGER NOT NULL,
        completedAt TEXT,
        dueDate TEXT NOT NULL,
        dueTime TEXT,
        alertStyle TEXT,
        reminderTime TEXT,
        priority INTEGER NOT NULL,
        sendToVoid INTEGER NOT NULL DEFAULT 0,
        blockedPackages TEXT NOT NULL DEFAULT '',
        lockDurationMinutes INTEGER NOT NULL DEFAULT 25,
        projectId TEXT,
        recurrenceRule TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE alarms (
        id TEXT PRIMARY KEY,
        referenceId TEXT NOT NULL,
        triggerTime TEXT NOT NULL,
        type TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE shots (
        id TEXT PRIMARY KEY,
        text TEXT NOT NULL,
        location TEXT NOT NULL,
        lens TEXT,
        fps TEXT,
        done INTEGER NOT NULL DEFAULT 0,
        priority INTEGER NOT NULL DEFAULT 0,
        projectId TEXT,
        shootDate TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE ideas (
        id TEXT PRIMARY KEY,
        text TEXT NOT NULL,
        createdAt TEXT NOT NULL,
        projectId TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE projects (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        description TEXT,
        script TEXT NOT NULL DEFAULT '',
        createdAt TEXT NOT NULL
      )
    ''');
  }

  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 2) {
      try {
        await db.execute(
            'ALTER TABLE tasks ADD COLUMN sendToVoid INTEGER NOT NULL DEFAULT 0');
      } catch (_) {}
      try {
        await db.execute(
            "ALTER TABLE tasks ADD COLUMN blockedPackages TEXT NOT NULL DEFAULT ''");
      } catch (_) {}
      try {
        await db.execute(
            'ALTER TABLE tasks ADD COLUMN lockDurationMinutes INTEGER NOT NULL DEFAULT 25');
      } catch (_) {}
    }
    if (oldVersion < 3) {
      try {
        await db.execute('''
          CREATE TABLE IF NOT EXISTS shots (
            id TEXT PRIMARY KEY,
            text TEXT NOT NULL,
            location TEXT NOT NULL,
            lens TEXT,
            fps TEXT,
            done INTEGER NOT NULL DEFAULT 0,
            priority INTEGER NOT NULL DEFAULT 0
          )
        ''');
      } catch (_) {}
      try {
        await db.execute('''
          CREATE TABLE IF NOT EXISTS ideas (
            id TEXT PRIMARY KEY,
            text TEXT NOT NULL,
            createdAt TEXT NOT NULL
          )
        ''');
      } catch (_) {}
    }
    if (oldVersion < 4) {
      try {
        await db.execute('ALTER TABLE tasks ADD COLUMN dueTime TEXT');
      } catch (_) {}
      try {
        await db.execute('ALTER TABLE tasks ADD COLUMN alertStyle TEXT');
      } catch (_) {}
      try {
        await db.execute('ALTER TABLE tasks ADD COLUMN projectId TEXT');
      } catch (_) {}
      try {
        await db.execute('ALTER TABLE events ADD COLUMN projectId TEXT');
      } catch (_) {}
      try {
        await db.execute('ALTER TABLE shots ADD COLUMN projectId TEXT');
      } catch (_) {}
      try {
        await db.execute('ALTER TABLE ideas ADD COLUMN projectId TEXT');
      } catch (_) {}
      try {
        await db.execute('''
          CREATE TABLE IF NOT EXISTS projects (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            description TEXT,
            script TEXT NOT NULL DEFAULT '',
            createdAt TEXT NOT NULL
          )
        ''');
      } catch (_) {}
    }
    if (oldVersion < 5) {
      try {
        await db.execute('ALTER TABLE tasks ADD COLUMN recurrenceRule TEXT');
      } catch (_) {}
      try {
        await db.execute('ALTER TABLE events ADD COLUMN category TEXT');
      } catch (_) {}
      try {
        await db.execute('ALTER TABLE events ADD COLUMN nativeCalendarEventId INTEGER');
      } catch (_) {}
      try {
        await db.execute('ALTER TABLE shots ADD COLUMN shootDate TEXT');
      } catch (_) {}
    }
  }

  // ── Event Operations ──────────────────────────────────────────────────────

  Future<void> insertEvent(EventModel event) async {
    final db = await database;
    await db.insert('events', event.toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<List<EventModel>> getEvents() async {
    final db = await database;
    final maps = await db.query('events');
    return maps.map((m) => EventModel.fromMap(m)).toList();
  }

  Future<void> deleteEvent(String id) async {
    final db = await database;
    await db.delete('events', where: 'id = ?', whereArgs: [id]);
    await deleteAlarmByReference(id);
  }

  Future<bool> hasOverlap(String newStartIso, String newEndIso,
      {String? excludeEventId}) async {
    final db = await database;
    String query =
        'SELECT COUNT(*) FROM events WHERE startTime < ? AND endTime > ?';
    List<dynamic> args = [newEndIso, newStartIso];
    if (excludeEventId != null) {
      query += ' AND id != ?';
      args.add(excludeEventId);
    }
    final result = await db.rawQuery(query, args);
    final count = Sqflite.firstIntValue(result) ?? 0;
    return count > 0;
  }

  // ── Task Operations ───────────────────────────────────────────────────────

  Future<void> insertTask(TaskModel task) async {
    final db = await database;
    await db.insert('tasks', task.toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<List<TaskModel>> getTasks() async {
    final db = await database;
    final maps = await db.query('tasks');
    return maps.map((m) => TaskModel.fromMap(m)).toList();
  }

  Future<List<TaskModel>> getTasksForDay(String dayDate) async {
    final db = await database;
    final maps = await db.query('tasks',
        where: 'dueDate = ?', whereArgs: [dayDate]);
    return maps.map((m) => TaskModel.fromMap(m)).toList();
  }

  Future<List<TaskModel>> getActiveVoidTasks() async {
    final db = await database;
    final maps = await db.query('tasks',
        where: 'sendToVoid = 1 AND isCompleted = 0');
    return maps.map((m) => TaskModel.fromMap(m)).toList();
  }

  Future<void> updateTask(TaskModel task) async {
    final db = await database;
    await db.update('tasks', task.toMap(),
        where: 'id = ?', whereArgs: [task.id]);
  }

  Future<void> deleteTask(String id) async {
    final db = await database;
    await db.delete('tasks', where: 'id = ?', whereArgs: [id]);
    await deleteAlarmByReference(id);
  }

  // ── Alarm Operations ──────────────────────────────────────────────────────

  Future<void> insertAlarm(AlarmModel alarm) async {
    final db = await database;
    await db.insert('alarms', alarm.toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<List<AlarmModel>> getAlarms() async {
    final db = await database;
    final maps = await db.query('alarms');
    return maps.map((m) => AlarmModel.fromMap(m)).toList();
  }

  Future<void> deleteAlarm(String id) async {
    final db = await database;
    await db.delete('alarms', where: 'id = ?', whereArgs: [id]);
  }

  Future<void> deleteAlarmByReference(String referenceId) async {
    final db = await database;
    await db.delete('alarms',
        where: 'referenceId = ?', whereArgs: [referenceId]);
  }

  // ── Shot Operations ───────────────────────────────────────────────────────

  Future<void> insertShot(ShotItem shot) async {
    final db = await database;
    await db.insert('shots', {
      'id': shot.id,
      'text': shot.text,
      'location': shot.location,
      'lens': shot.lens,
      'fps': shot.fps,
      'done': shot.done ? 1 : 0,
      'priority': shot.priority,
      'projectId': shot.projectId,
      'shootDate': shot.shootDate,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<List<ShotItem>> getShots() async {
    final db = await database;
    final maps = await db.query('shots', orderBy: 'priority ASC');
    return maps.map((m) => ShotItem(
      id: m['id'] as String,
      text: m['text'] as String,
      location: m['location'] as String,
      lens: (m['lens'] as String?) ?? '24mm',
      fps: (m['fps'] as String?) ?? '24fps',
      done: (m['done'] as int) == 1,
      priority: m['priority'] as int? ?? 0,
      projectId: m['projectId'] as String?,
      shootDate: m['shootDate'] as String?,
    )).toList();
  }

  Future<void> deleteShot(String id) async {
    final db = await database;
    await db.delete('shots', where: 'id = ?', whereArgs: [id]);
  }

  Future<void> updateShot(ShotItem shot) async {
    final db = await database;
    await db.update('shots', {
      'text': shot.text,
      'location': shot.location,
      'lens': shot.lens,
      'fps': shot.fps,
      'done': shot.done ? 1 : 0,
      'priority': shot.priority,
      'projectId': shot.projectId,
      'shootDate': shot.shootDate,
    }, where: 'id = ?', whereArgs: [shot.id]);
  }

  // ── Idea Operations ───────────────────────────────────────────────────────

  Future<void> insertIdea(IdeaItem idea) async {
    final db = await database;
    await db.insert('ideas', {
      'id': idea.id,
      'text': idea.text,
      'createdAt': idea.createdAt,
      'projectId': idea.projectId,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<List<IdeaItem>> getIdeas() async {
    final db = await database;
    final maps = await db.query('ideas', orderBy: 'createdAt DESC');
    return maps.map((m) => IdeaItem(
      id: m['id'] as String,
      text: m['text'] as String,
      createdAt: m['createdAt'] as String?,
      projectId: m['projectId'] as String?,
    )).toList();
  }

  Future<void> deleteIdea(String id) async {
    final db = await database;
    await db.delete('ideas', where: 'id = ?', whereArgs: [id]);
  }

  // ── Project Operations ───────────────────────────────────────────────────

  Future<void> insertProject(ProjectModel project) async {
    final db = await database;
    await db.insert('projects', project.toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<List<ProjectModel>> getProjects() async {
    final db = await database;
    final maps = await db.query('projects', orderBy: 'createdAt DESC');
    return maps.map((m) => ProjectModel.fromMap(m)).toList();
  }

  Future<void> deleteProject(String id) async {
    final db = await database;
    await db.delete('projects', where: 'id = ?', whereArgs: [id]);
  }

  Future<void> updateProject(ProjectModel project) async {
    final db = await database;
    await db.update('projects', project.toMap(),
        where: 'id = ?', whereArgs: [project.id]);
  }

  Future<void> clearAllTables() async {
    final db = await database;
    await db.delete('events');
    await db.delete('tasks');
    await db.delete('alarms');
    await db.delete('shots');
    await db.delete('ideas');
    await db.delete('projects');
  }
}
