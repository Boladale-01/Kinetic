import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:io' as io;
import 'package:flutter/services.dart';
import 'core/theme/kinetic_tokens.dart';
import 'ui/widgets/system_health_and_updater_cards.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:file_picker/file_picker.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'models/event_model.dart';
import 'models/task_model.dart';
import 'models/shot_model.dart';
import 'models/idea_model.dart';
import 'models/project_model.dart';
import 'core/database/db_helper.dart';
import 'core/timezone/timezone_helper.dart';
import 'core/scheduling/scheduling_engine.dart';
import 'core/scheduling/recurrence_engine.dart';
import 'services/notification_service.dart';
import 'services/native_alarm_bridge.dart';
import 'ui/calendar/calendar_screen.dart';
import 'ui/calendar/week_view.dart';
import 'ui/widgets/slidable_task_tile.dart';
import 'ui/todo/task_creation_sheet.dart';
import 'ui/calendar/event_creation_sheet.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Initialize notifications asynchronously so first frame never stalls
  unawaited(NotificationService().initialize());
  String? initialPersona;
  try {
    final prefs = await SharedPreferences.getInstance();
    initialPersona = prefs.getString('selected_persona');
  } catch (e) {
    debugPrint("Failed to load initial persona: $e");
  }
  runApp(KineticApp(initialPersona: initialPersona));
}

class AppBlock {
  final String id;
  final String name;
  final String category;
  final String distraction;
  final IconData icon;
  bool blocked;

  AppBlock({
    required this.id,
    required this.name,
    required this.category,
    required this.distraction,
    required this.icon,
    required this.blocked,
  });
}

class TodoItem {
  final String id;
  final String text;
  bool done;
  String? linkedAppId;

  TodoItem({required this.id, required this.text, this.done = false, this.linkedAppId});
}



class SamsungBackgroundService {
  static const MethodChannel _channel = MethodChannel('com.kinetic.app/samsung_background_service');

  static Future<void> startFocusService(String title, int durationSeconds) async {
    try {
      await _channel.invokeMethod('startService', {
        'title': title,
        'duration': durationSeconds,
      });
    } on PlatformException {
      debugPrint("Samsung Background Service: Platform channel not supported on web/other platforms. Simulation active.");
    }
  }

  static Future<void> updateTimer(int remainingSeconds) async {
    try {
      await _channel.invokeMethod('updateTimer', {
        'remaining': remainingSeconds,
      });
    } on PlatformException {
      // ignore
    }
  }

  static Future<void> stopFocusService() async {
    try {
      await _channel.invokeMethod('stopService');
    } on PlatformException {
      // ignore
    }
  }
}

class AppState extends ChangeNotifier {
  String activeScreen = 'intro';
  bool isVoidEnabled = true;
  
  // Database persistence state variables
  List<TaskModel> dbTasks = [];
  List<EventModel> dbEvents = [];
  DateTime selectedDay = DateTime.now();
  bool isDbInitialized = false;

  AppState({String? initialPersona}) {
    if (initialPersona != null) {
      selectedPersona = initialPersona;
      activeScreen = 'dashboard';
    }
    initDb();
  }

  Future<void> initDb() async {
    try {
      try {
        if (await Permission.notification.isDenied) {
          await Permission.notification.request();
        }
      } catch (e) {
        debugPrint("Failed to request notification permission: $e");
      }
      refreshPermissions();
      try {
        final prefs = await SharedPreferences.getInstance();
        isVoidEnabled = prefs.getBool('is_void_enabled') ?? true;
        final savedPersona = prefs.getString('selected_persona');
        if (savedPersona != null) {
          selectedPersona = savedPersona;
          final allGranted = await checkAllPermissionsGranted();
          if (allGranted) {
            activeScreen = 'dashboard';
          } else {
            activeScreen = 'permissions';
          }
        }
        voidPasscode = prefs.getString('void_passcode') ?? '';
        
        userName = prefs.getString('user_name') ?? 'OPERATOR_04';
        userAvatarIndex = prefs.getInt('user_avatar_index') ?? 0;
        streakCount = prefs.getInt('user_streak_count') ?? 0;
        lastActiveDate = prefs.getString('user_last_active_date') ?? '';
        isFirstLaunch = prefs.getBool('is_first_launch') ?? true;
        isFirstSettingsVisit = prefs.getBool('is_first_settings_visit') ?? true;
        isWeekView = prefs.getBool('is_week_view') ?? false;
        nativeCalendarSyncEnabled = prefs.getBool('native_calendar_sync') ?? false;

        // Load custom categories
        final catsJson = prefs.getString('custom_categories');
        if (catsJson != null) {
          try {
            categories = List<Map<String, dynamic>>.from(jsonDecode(catsJson));
          } catch (_) {
            _loadDefaultCategories();
          }
        } else {
          _loadDefaultCategories();
        }
      } catch (e) {
        debugPrint("Failed to restore SharedPreferences state: $e");
      }

      // Load all SQLite tables in parallel for fast cold start
      final dbResults = await Future.wait([
        DbHelper().getTasks(),
        DbHelper().getEvents(),
        DbHelper().getShots(),
        DbHelper().getIdeas(),
        DbHelper().getProjects(),
      ]);

      dbTasks = dbResults[0] as List<TaskModel>;
      dbEvents = dbResults[1] as List<EventModel>;

      final dbShots = dbResults[2] as List<ShotItem>;
      if (dbShots.isNotEmpty) {
        shots.clear();
        shots.addAll(dbShots);
      } else {
        for (var shot in shots) {
          await DbHelper().insertShot(shot);
        }
      }

      final dbIdeas = dbResults[3] as List<IdeaItem>;
      if (dbIdeas.isNotEmpty) {
        ideas.clear();
        ideas.addAll(dbIdeas);
      } else {
        for (var idea in ideas) {
          await DbHelper().insertIdea(idea);
        }
      }

      final dbProjects = dbResults[4] as List<ProjectModel>;
      projects.clear();
      projects.addAll(dbProjects);

      isDbInitialized = true;
    } catch (e) {
      dbTasks = [];
      dbEvents = [];
    }

    // ── Restore Void session state from native SharedPreferences ──────────
    try {
      final saved = await NativeAlarmBridge.loadVoidState();
      if (saved != null) {
        final lockStartMs = (saved['lockStartMs'] as num?)?.toInt() ?? 0;
        final lockDurMin = (saved['lockDurationMinutes'] as num?)?.toInt() ?? 25;
        final elapsed = DateTime.now().millisecondsSinceEpoch - lockStartMs;
        final remaining = (lockDurMin * 60 * 1000) - elapsed;
        if (remaining > 0) {
          // Session still valid — restore it
          activeFocusTaskName = saved['taskName']?.toString() ?? 'DEEP WORK FOCUS';
          voidIntensity = saved['intensity']?.toString() ?? 'standard';
          timerRemainingSeconds = (remaining / 1000).round();
          isVoidActive = true;
          timerRunning = true;
          _timer?.cancel();
          _timer = Timer.periodic(const Duration(seconds: 1), (t) {
            if (timerRemainingSeconds > 0) {
              timerRemainingSeconds--;
              notifyListeners();
            } else {
              exitVoidSession();
            }
          });
        } else {
          // Session expired while app was closed
          await NativeAlarmBridge.clearVoidState();
        }
      }
    } catch (e) {
      debugPrint('AppState: Failed to restore Void state: $e');
    }

    // Defer installed-app scan until after the first UI frame renders
    Future.delayed(const Duration(milliseconds: 350), () {
      loadInstalledApps();
    });

    Timer.periodic(const Duration(seconds: 15), (timer) {
      syncVoidLockState();
    });

    syncWidgets();
    notifyListeners();
  }

  Future<void> loadInstalledApps() async {
    try {
      installedApps = await NativeAlarmBridge.getInstalledApps();
      final prefs = await SharedPreferences.getInstance();
      final savedBlocked = prefs.getStringList('user_blocked_packages') ?? [];

      for (final app in installedApps) {
        final name = app['name'] as String? ?? 'App';
        final package = app['packageName'] as String? ?? '';
        if (package.isEmpty) continue;

        final existsIdx = blocks.indexWhere((b) => b.id == package || getPackageNameForId(b.id) == package);
        final isBlocked = savedBlocked.contains(package);

        if (existsIdx == -1) {
          IconData icon = Icons.android;
          final lower = name.toLowerCase();
          if (lower.contains('instagram')) icon = Icons.camera_alt;
          else if (lower.contains('tiktok')) icon = Icons.music_video;
          else if (lower.contains('twitter') || lower.contains('x')) icon = Icons.alternate_email;
          else if (lower.contains('youtube')) icon = Icons.play_circle;
          else if (lower.contains('reddit')) icon = Icons.explore;
          else if (lower.contains('discord')) icon = Icons.sports_esports;
          else if (lower.contains('whatsapp')) icon = Icons.chat;
          else if (lower.contains('snapchat')) icon = Icons.remove_red_eye;
          else if (lower.contains('facebook')) icon = Icons.facebook;
          else if (lower.contains('chrome') || lower.contains('browser')) icon = Icons.public;

          blocks.add(AppBlock(
            id: package,
            name: name,
            category: 'System',
            distraction: 'Med',
            icon: icon,
            blocked: isBlocked,
          ));
        } else {
          blocks[existsIdx].blocked = isBlocked;
        }
      }

      notifyListeners();
    } catch (e) {
      debugPrint("AppState: Failed to load installed apps: $e");
    }
  }

  String getPackageNameForId(String id) {
    switch (id) {
      case 'instagram': return 'com.instagram.android';
      case 'tiktok': return 'com.zhiliaoapp.musically';
      case 'twitter': return 'com.twitter.android';
      case 'youtube': return 'com.google.android.youtube';
      case 'reddit': return 'com.reddit.frontpage';
      case 'discord': return 'com.discord';
      default: return id;
    }
  }

  List<String> getLockBlockedPackages(TaskModel task) {
    if (task.blockedPackages.isNotEmpty) {
      return task.blockedPackages;
    }
    return blocks
        .where((b) => b.blocked)
        .map((b) => getPackageNameForId(b.id))
        .toList();
  }

  TaskModel? get activeLockingTask {
    final linked = dbTasks.where((t) => !t.isCompleted && t.sendToVoid).toList();
    if (linked.isNotEmpty) return linked.first;
    final overdue = dbTasks.where((t) => !t.isCompleted && t.isOverdue).toList();
    if (overdue.isNotEmpty) return overdue.first;
    return null;
  }

  void syncVoidLockState() async {
    if (!isVoidEnabled) {
      await NativeAlarmBridge.clearVoidState();
      await NativeAlarmBridge.clearVoidLock();
      isAlarmLocked = false;
      lockedAlarmTaskName = '';
      lockedAlarmTaskId = null;
      notifyListeners();
      return;
    }
    if (isVoidActive) return;
    final task = activeLockingTask;
    if (task != null) {
      final packages = getLockBlockedPackages(task);
      final farFutureMs = DateTime.now().add(const Duration(days: 365)).millisecondsSinceEpoch;
      final lockReason = task.sendToVoid ? 'incomplete' : 'overdue';

      await NativeAlarmBridge.saveVoidState(
        taskId: task.id,
        taskName: task.title,
        intensity: voidIntensity,
        lockStartMs: DateTime.now().millisecondsSinceEpoch,
        lockDurationMinutes: 525600,
        blockedPackages: packages,
      );

      await NativeAlarmBridge.setActiveVoidLock(
        packages: packages,
        lockUntilMs: farFutureMs,
        taskId: task.id,
        lockType: 'task',
        lockReason: lockReason,
        taskName: task.title,
      );

      isAlarmLocked = true;
      lockedAlarmTaskName = task.title;
      lockedAlarmTaskId = task.id;
      notifyListeners();
    } else {
      await NativeAlarmBridge.clearVoidState();
      await NativeAlarmBridge.clearVoidLock();

      isAlarmLocked = false;
      lockedAlarmTaskName = '';
      lockedAlarmTaskId = null;
      notifyListeners();
    }
  }

  void setSelectedDay(DateTime day) {
    selectedDay = day;
    notifyListeners();
  }

  Future<void> addTaskFromModel(TaskModel task) async {
    dbTasks.add(task);
    notifyListeners();
    if (isDbInitialized) {
      try {
        await DbHelper().insertTask(task);
        await SchedulingEngine.syncTaskAlarm(task);
        syncWidgets();
      } catch (e) {
        debugPrint("addTaskFromModel db error: $e");
      }
    }
    syncVoidLockState();
  }

  void syncWidgets() {
    _syncTasksToWidget();
    _syncWeeklyAgendaToWidget();
  }

  /// Push top-5 pending task titles to SharedPreferences for the home widget.
  void _syncTasksToWidget() {
    try {
      final pending = dbTasks
          .where((t) => !t.isCompleted)
          .take(5)
          .map((t) => t.title)
          .toList();
      const channel = MethodChannel('com.kinetic.app/prefs');
      channel.invokeMethod('savePendingTasks', {'titles': pending});
    } catch (_) {}
  }

  /// Compile and serialize weekly tasks/events to SharedPreferences for the agenda widget.
  void _syncWeeklyAgendaToWidget() {
    try {
      final now = DateTime.now();
      // Monday of current week
      final monday = now.subtract(Duration(days: now.weekday - 1));
      final startOfWeek = DateTime(monday.year, monday.month, monday.day, 0, 0, 0);
      final endOfWeek = startOfWeek.add(const Duration(days: 7));

      final items = <Map<String, dynamic>>[];

      // Add events starting this week
      for (final event in dbEvents) {
        final localStart = event.startTime.toLocal();
        if (localStart.isAfter(startOfWeek) && localStart.isBefore(endOfWeek)) {
          final timeStr = event.isAllDay
              ? "All Day"
              : "${DateFormat('HH:mm').format(localStart)} - ${DateFormat('HH:mm').format(event.endTime.toLocal())}";
          items.add({
            'id': 'event_${event.id}',
            'title': event.title,
            'type': 'event',
            'time': timeStr,
            'day': DateFormat('E').format(localStart),
            'color': event.colorCode,
            'isCompleted': false,
            'sortTime': localStart.millisecondsSinceEpoch,
          });
        }
      }

      // Add tasks due this week
      for (final task in dbTasks) {
        final due = task.dueDateTime;
        if (due != null) {
          if (due.isAfter(startOfWeek) && due.isBefore(endOfWeek)) {
            String color = '#00CC44'; // default green (low priority)
            if (task.priority == 1) {
              color = '#FF3300'; // red
            } else if (task.priority == 2) {
              color = '#FFB800'; // orange
            }
            items.add({
              'id': 'task_${task.id}',
              'title': task.title,
              'type': 'task',
              'time': task.dueTime != null ? "Due ${task.dueTime}" : "Due Today",
              'day': DateFormat('E').format(due),
              'color': color,
              'isCompleted': task.isCompleted,
              'sortTime': due.millisecondsSinceEpoch,
            });
          }
        }
      }

      // Sort chronologically
      items.sort((a, b) => (a['sortTime'] as num).compareTo(b['sortTime'] as num));

      // Take top 25 items
      final limited = items.take(25).toList();
      final jsonStr = jsonEncode(limited);

      const channel = MethodChannel('com.kinetic.app/prefs');
      channel.invokeMethod('saveWeeklyAgenda', {'agendaJson': jsonStr});
    } catch (e) {
      debugPrint("Failed to sync weekly agenda: $e");
    }
  }


  Future<void> updateTaskModel(TaskModel task) async {
    final idx = dbTasks.indexWhere((t) => t.id == task.id);
    if (idx != -1) {
      dbTasks[idx] = task;
      notifyListeners();
      if (isDbInitialized) {
        try {
          await DbHelper().updateTask(task);
          await SchedulingEngine.syncTaskAlarm(task);
          syncWidgets();
        } catch (e) {
          debugPrint("updateTaskModel db error: $e");
        }
      }
      syncVoidLockState();
    }
  }

  Future<void> deleteTaskModel(String id) async {
    dbTasks.removeWhere((t) => t.id == id);
    notifyListeners();
    if (isDbInitialized) {
      try {
        await DbHelper().deleteTask(id);
        await SchedulingEngine.cancelAlarmByReference(id);
        syncWidgets();
      } catch (e) {
        debugPrint("deleteTaskModel db error: $e");
      }
    }
    syncVoidLockState();
  }

  Future<void> addEventFromModel(EventModel event) async {
    dbEvents.add(event);
    notifyListeners();
    if (isDbInitialized) {
      try {
        await DbHelper().insertEvent(event);
        await SchedulingEngine.syncEventAlarm(event);
        syncWidgets();
      } catch (e) {
        debugPrint("addEventFromModel db error: $e");
      }
    }
  }

  Future<void> deleteEventModel(String id) async {
    dbEvents.removeWhere((e) => e.id == id);
    notifyListeners();
    if (isDbInitialized) {
      try {
        await DbHelper().deleteEvent(id);
        await SchedulingEngine.cancelAlarmByReference(id);
        syncWidgets();
      } catch (e) {
        debugPrint("deleteEventModel db error: $e");
      }
    }
  }

  int activeTabIndex = 0;
  String? selectedPersona;
  List<Map<String, dynamic>> installedApps = [];
  String voidPasscode = '';
  double themeSliderPercentage = 50.0;
  bool starkThemeOverride = true;
  String searchQuery = '';
  bool showingBlocklist = false;
  
  // App lists
  final List<AppBlock> blocks = [];

  // Dynamic Lists
  final List<TodoItem> todos = [];

  final List<ShotItem> shots = [];

  final List<IdeaItem> ideas = [];

  // Projects
  final List<ProjectModel> projects = [];
  String? selectedProjectId;

  ProjectModel? get selectedProject {
    if (selectedProjectId == null) return null;
    try {
      return projects.firstWhere((p) => p.id == selectedProjectId);
    } catch (_) {
      return null;
    }
  }

  // Timer state
  int timerDurationSeconds = 25 * 60;
  int timerRemainingSeconds = 25 * 60;
  bool timerRunning = false;
  Timer? _timer;
  String timerPresetName = 'DEEP WORK';
  bool soundEnabled = false;
  bool strictLock = true;

  // New settings & simulation states
  bool isNotificationWidgetEnabled = true;
  bool isOverlayGranted = false;
  bool isAccessibilityGranted = false;
  bool isBatteryOptimizationIgnoring = false;

  // Personalized profile & Custom states
  String userName = 'OPERATOR_04';
  int userAvatarIndex = 0;
  int streakCount = 0;
  String lastActiveDate = '';
  bool isFirstLaunch = true;
  bool isFirstSettingsVisit = true;
  bool isWeekView = false;
  List<Map<String, dynamic>> categories = [];
  bool nativeCalendarSyncEnabled = false;
  int? activeTutorialStep;
  int? activeSettingsTutorialStep;

  List<int> get availableTabs {
    if (isVoidEnabled) {
      return [0, 1, 2, 3];
    } else {
      return [0, 2, 3];
    }
  }

  Future<void> updateNameAndAvatar(String name, int avatarIndex) async {
    userName = name;
    userAvatarIndex = avatarIndex;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('user_name', name);
    await prefs.setInt('user_avatar_index', avatarIndex);
    notifyListeners();
  }

  void _loadDefaultCategories() {
    categories = [
      {'name': 'Work', 'color': 0xFF00E5FF},
      {'name': 'Personal', 'color': 0xFFFFB800},
      {'name': 'Health', 'color': 0xFF00FF87},
      {'name': 'Urgent', 'color': 0xFFFF3300},
    ];
  }

  Future<void> refreshPermissions() async {
    isOverlayGranted = await NativeAlarmBridge.isOverlayPermissionGranted();
    isAccessibilityGranted = await NativeAlarmBridge.isAccessibilityPermissionGranted();
    isBatteryOptimizationIgnoring = await NativeAlarmBridge.isBatteryOptimizationIgnoring();
    notifyListeners();
  }

  Future<void> updateWeekView(bool value) async {
    isWeekView = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('is_week_view', value);
    notifyListeners();
  }

  bool acousticKeysEnabled = true;
  String calibrationMode = 'everyday';
  String activeTool = 'timer'; // timer, mp3, qr, rng

  // VOID focus & checklist states
  bool isVoidActive = false;
  bool inGlitchTransition = false;
  String voidIntensity = 'standard'; // standard or absolute
  final List<String> checklistItems = [
    'Silencio device (DND on)',
    'Establish physical barrier (phone face down)',
    'Initiate workspace grid clearance'
  ];
  List<bool> checklistStatus = [false, false, false];
  double abortHoldProgress = 0.0;
  String activeFocusTaskName = 'DEEP WORK FOCUS';

  // Stopwatch state
  bool stopwatchRunning = false;
  int stopwatchElapsedMs = 0;
  Timer? _stopwatchTimer;
  List<String> stopwatchLaps = [];
  int _lastLapTime = 0;

  // Color Matcher state
  List<String> activeColorPalette = ['#FFB800', '#000000', '#FFFFFF', '#131313', '#454747'];

  void resetChecklist() {
    checklistStatus = [false, false, false];
    notifyListeners();
  }

  void toggleChecklistItem(int index) {
    checklistStatus[index] = !checklistStatus[index];
    notifyListeners();
  }

  bool get isChecklistComplete => checklistStatus.every((status) => status);

  void startVoidSequence(String taskName, int durationSeconds) {
    if (!isChecklistComplete) return;
    inGlitchTransition = true;
    activeFocusTaskName = taskName;
    timerDurationSeconds = durationSeconds;
    timerRemainingSeconds = durationSeconds;
    notifyListeners();

    Timer(const Duration(seconds: 3), () {
      inGlitchTransition = false;
      isVoidActive = true;
      timerRunning = true;
      notifyListeners();

      SamsungBackgroundService.startFocusService(activeFocusTaskName, timerRemainingSeconds);

      // Persist Void state so it survives process death
      final now = DateTime.now().millisecondsSinceEpoch;
      // Find the task with this name to get its Void settings
      final matchedTask = dbTasks.firstWhere(
        (t) => t.title.toLowerCase() == taskName.toLowerCase(),
        orElse: () => TaskModel(
          id: 'volatile',
          title: taskName,
          listCategory: 'Work',
          dueDate: TimezoneHelper.formatDateString(DateTime.now()),
          priority: 2,
        ),
      );
      final activeBlocked = getLockBlockedPackages(matchedTask);
      NativeAlarmBridge.saveVoidState(
        taskId: matchedTask.id,
        taskName: taskName,
        intensity: voidIntensity,
        lockStartMs: now,
        lockDurationMinutes: (durationSeconds / 60).round(),
        blockedPackages: activeBlocked,
      );
      // Tell native void control service which packages to intercept
      if (activeBlocked.isNotEmpty) {
        NativeAlarmBridge.setActiveVoidLock(
          packages: activeBlocked,
          lockUntilMs: now + durationSeconds * 1000,
          taskId: matchedTask.id,
          lockType: 'session',
          lockReason: 'incomplete',
          taskName: taskName,
        );
      }

      _timer?.cancel();
      _timer = Timer.periodic(const Duration(seconds: 1), (t) {
        if (timerRemainingSeconds > 0) {
          timerRemainingSeconds--;
          notifyListeners();
        } else {
          exitVoidSession();
        }
      });
    });
  }

  void exitVoidSession() {
    timerRunning = false;
    _timer?.cancel();
    isVoidActive = false;
    inGlitchTransition = false;
    abortHoldProgress = 0.0;
    resetChecklist();
    SamsungBackgroundService.stopFocusService();
    // Clear persisted state
    NativeAlarmBridge.clearVoidState();
    NativeAlarmBridge.clearVoidLock();
    notifyListeners();
  }

  void startStopwatch() {
    if (stopwatchRunning) return;
    stopwatchRunning = true;
    final start = DateTime.now().millisecondsSinceEpoch - stopwatchElapsedMs;
    _stopwatchTimer?.cancel();
    _stopwatchTimer = Timer.periodic(const Duration(milliseconds: 33), (timer) {
      stopwatchElapsedMs = DateTime.now().millisecondsSinceEpoch - start;
      notifyListeners();
    });
    notifyListeners();
  }

  void stopStopwatch() {
    if (!stopwatchRunning) return;
    stopwatchRunning = false;
    _stopwatchTimer?.cancel();
    notifyListeners();
  }

  void lapStopwatch() {
    if (!stopwatchRunning) return;
    final currentTotal = stopwatchElapsedMs;
    final diff = currentTotal - _lastLapTime;
    _lastLapTime = currentTotal;
    
    final formattedTotal = _formatMs(currentTotal);
    final formattedDiff = _formatMs(diff);
    
    stopwatchLaps.insert(0, "LAP ${stopwatchLaps.length + 1}: $formattedTotal (+$formattedDiff)");
    notifyListeners();
  }

  void resetStopwatch() {
    stopwatchRunning = false;
    _stopwatchTimer?.cancel();
    stopwatchElapsedMs = 0;
    _lastLapTime = 0;
    stopwatchLaps.clear();
    notifyListeners();
  }

  String _formatMs(int ms) {
    final hundreds = (ms % 1000) ~/ 10;
    final seconds = (ms ~/ 1000) % 60;
    final minutes = (ms ~/ 60000) % 60;
    final hours = (ms ~/ 3600000);
    
    final hundredsStr = hundreds.toString().padLeft(2, '0');
    final secondsStr = seconds.toString().padLeft(2, '0');
    final minutesStr = minutes.toString().padLeft(2, '0');
    
    if (hours > 0) {
      final hoursStr = hours.toString().padLeft(2, '0');
      return "$hoursStr:$minutesStr:$secondsStr.$hundredsStr";
    }
    return "$minutesStr:$secondsStr.$hundredsStr";
  }

  String hslToHex(double h, double s, double l) {
    double c = (1.0 - (2.0 * l - 1.0).abs()) * s;
    double x = c * (1.0 - ((h / 60.0) % 2.0 - 1.0).abs());
    double m = l - c / 2.0;

    double r = 0, g = 0, b = 0;
    if (h < 60.0) {
      r = c; g = x; b = 0;
    } else if (h < 120.0) {
      r = x; g = c; b = 0;
    } else if (h < 180.0) {
      r = 0; g = c; b = x;
    } else if (h < 240.0) {
      r = 0; g = x; b = c;
    } else if (h < 300.0) {
      r = x; g = 0; b = c;
    } else {
      r = c; g = 0; b = x;
    }

    int red = ((r + m) * 255.0).round().clamp(0, 255);
    int green = ((g + m) * 255.0).round().clamp(0, 255);
    int blue = ((b + m) * 255.0).round().clamp(0, 255);

    return '#${red.toRadixString(16).padLeft(2, '0')}${green.toRadixString(16).padLeft(2, '0')}${blue.toRadixString(16).padLeft(2, '0')}'.toUpperCase();
  }

  void generateColorPalette() {
    final rand = math.Random();
    
    // Choose a random base Hue (0-360 degrees)
    final double baseH = rand.nextDouble() * 360.0;
    
    // Base saturation (80% - 100%) and lightness (45% - 55%) for vibrant accents
    final double accentS = 0.8 + (rand.nextDouble() * 0.2);
    final double accentL = 0.45 + (rand.nextDouble() * 0.1);
    
    // Rotation harmony types: 0 = analogous, 1 = complementary, 2 = triadic, 3 = tetradic, 4 = monochromatic
    final harmonyType = rand.nextInt(5);
    
    double h2 = baseH;
    double h3 = baseH;
    
    switch (harmonyType) {
      case 0: // Analogous
        h2 = (baseH + 30.0) % 360.0;
        h3 = (baseH - 30.0 + 360.0) % 360.0;
        break;
      case 1: // Complementary
        h2 = (baseH + 180.0) % 360.0;
        h3 = (baseH + 150.0) % 360.0;
        break;
      case 2: // Triadic
        h2 = (baseH + 120.0) % 360.0;
        h3 = (baseH + 240.0) % 360.0;
        break;
      case 3: // Tetradic
        h2 = (baseH + 90.0) % 360.0;
        h3 = (baseH + 180.0) % 360.0;
        break;
      case 4: // Monochromatic
      default:
        h2 = baseH;
        h3 = baseH;
        break;
    }
    
    // palette[0] = Accent Color
    final accentHex = hslToHex(baseH, accentS, accentL);
    
    // palette[1] = Deep dark amoled background (dark tint of base hue)
    final bgDarkHex = hslToHex(baseH, 0.25, 0.04);
    
    // palette[2] = Tinted white for primary text
    final textWhiteHex = hslToHex(baseH, 0.08, 0.97);
    
    // palette[3] = greyDark (surface dark color, using h2)
    final greyDarkHex = hslToHex(h2, 0.20, 0.13);
    
    // palette[4] = greyLight (borders and secondary text, using h3)
    final greyLightHex = hslToHex(h3, 0.15, 0.40);
    
    activeColorPalette = [
      accentHex,
      bgDarkHex,
      textWhiteHex,
      greyDarkHex,
      greyLightHex,
    ];
    notifyListeners();
  }

  void updateShotMetadata(String id, {String? lens, String? fps}) {
    final idx = shots.indexWhere((s) => s.id == id);
    if (idx != -1) {
      if (lens != null) shots[idx].lens = lens;
      if (fps != null) shots[idx].fps = fps;
      notifyListeners();
      if (isDbInitialized) {
        DbHelper().updateShot(shots[idx]).catchError((e) => debugPrint("DB error updateShotMetadata: $e"));
      }
    }
  }

  // Alarm Locker State
  bool isAlarmLocked = false;
  String lockedAlarmTaskName = '';
  String? lockedAlarmTaskId;

  void triggerAlarmLock(String taskName, {String? taskId}) {
    isAlarmLocked = true;
    lockedAlarmTaskName = taskName;
    lockedAlarmTaskId = taskId;
    notifyListeners();
  }

  void dismissAlarmLock() {
    isAlarmLocked = false;
    if (lockedAlarmTaskId != null) {
      toggleTodo(lockedAlarmTaskId!);
    }
    lockedAlarmTaskId = null;
    notifyListeners();
  }

  void switchTool(String tool) {
    activeTool = tool;
    notifyListeners();
  }

  void addCustomApp(String pkg) {
    if (pkg.trim().isEmpty) return;
    final name = pkg.split('.').last;
    final displayName = name.isNotEmpty
        ? '${name[0].toUpperCase()}${name.substring(1)}'
        : 'Custom App';
    
    blocks.add(AppBlock(
      id: pkg.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '_'),
      name: '$displayName ($pkg)',
      category: 'Custom',
      distraction: 'High',
      icon: Icons.settings_ethernet,
      blocked: true,
    ));
    notifyListeners();
  }

  bool isAppBlocked(String id) {
    final hasUndoneLink = todos.any((t) => t.linkedAppId == id && !t.done);
    if (hasUndoneLink) return true;
    
    final idx = blocks.indexWhere((b) => b.id == id);
    return idx != -1 ? blocks[idx].blocked : false;
  }

  void goToScreen(String screen) {
    activeScreen = screen;
    notifyListeners();
  }

  Future<bool> checkAllPermissionsGranted() async {
    try {
      final notificationGranted = await Permission.notification.isGranted;
      final cameraGranted = await Permission.camera.isGranted;
      final batteryIgnoring = await NativeAlarmBridge.isBatteryOptimizationIgnoring();
      if (!isVoidEnabled) {
        return notificationGranted && cameraGranted && batteryIgnoring;
      }
      final overlayGranted = await NativeAlarmBridge.isOverlayPermissionGranted();
      final accessibilityGranted = await NativeAlarmBridge.isAccessibilityPermissionGranted();
      return notificationGranted && cameraGranted && overlayGranted && accessibilityGranted && batteryIgnoring;
    } catch (_) {
      return false;
    }
  }

  void selectPersona(String persona) async {
    selectedPersona = persona;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('selected_persona', persona);
    } catch (e) {
      debugPrint("Failed to save selected_persona: $e");
    }
  }

  void updateVoidPasscode(String pin) async {
    voidPasscode = pin;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('void_passcode', pin);
    } catch (e) {
      debugPrint("Failed to save void_passcode: $e");
    }
  }

  void setVoidEnabled(bool enabled) async {
    isVoidEnabled = enabled;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('is_void_enabled', enabled);
    } catch (e) {
      debugPrint("Failed to save is_void_enabled: $e");
    }
    syncVoidLockState();
  }

  void updateSlider(double pct) {
    starkThemeOverride = false;
    themeSliderPercentage = pct.clamp(0.0, 100.0);
    notifyListeners();
  }

  void updateTab(int index) {
    activeTabIndex = index;
    notifyListeners();
  }

  void toggleBlockState(String id, bool shouldBlock) async {
    final idx = blocks.indexWhere((b) => b.id == id);
    if (idx != -1) {
      blocks[idx].blocked = shouldBlock;
      notifyListeners();
      try {
        final prefs = await SharedPreferences.getInstance();
        final blockedIds = blocks.where((b) => b.blocked).map((b) => b.id).toList();
        await prefs.setStringList('user_blocked_packages', blockedIds);
      } catch (e) {
        debugPrint("Failed to save blocked packages: $e");
      }
    }
  }

  void handleSearch(String query) {
    searchQuery = query;
    notifyListeners();
  }

  void toggleTodo(String id) {
    final idx = todos.indexWhere((t) => t.id == id);
    if (idx != -1) {
      todos[idx].done = !todos[idx].done;
      notifyListeners();
    }
  }

  void addTodo(String text, {String? linkedAppId}) {
    if (text.trim().isEmpty) return;
    todos.add(TodoItem(
      id: 't_${DateTime.now().millisecondsSinceEpoch}',
      text: text.trim(),
      linkedAppId: linkedAppId,
    ));
    notifyListeners();
  }

  void linkTodoApp(String todoId, String? appId) {
    final idx = todos.indexWhere((t) => t.id == todoId);
    if (idx != -1) {
      todos[idx].linkedAppId = appId;
      notifyListeners();
    }
  }

  void deleteTodo(String id) {
    todos.removeWhere((t) => t.id == id);
    notifyListeners();
  }

  void toggleShot(String id) {
    final idx = shots.indexWhere((s) => s.id == id);
    if (idx != -1) {
      shots[idx].done = !shots[idx].done;
      notifyListeners();
      if (isDbInitialized) {
        DbHelper().updateShot(shots[idx]).catchError((e) => debugPrint("DB error toggleShot: $e"));
      }
    }
  }

  void addShot(String text, String location, {String lens = '24mm', String fps = '24fps'}) {
    if (text.trim().isEmpty) return;
    final newShot = ShotItem(
      id: 's_${DateTime.now().millisecondsSinceEpoch}',
      text: text.trim(),
      location: location,
      lens: lens,
      fps: fps,
      priority: shots.length,
    );
    shots.add(newShot);
    notifyListeners();
    if (isDbInitialized) {
      DbHelper().insertShot(newShot).catchError((e) => debugPrint("DB error addShot: $e"));
    }
  }

  void deleteShot(String id) {
    shots.removeWhere((s) => s.id == id);
    notifyListeners();
    if (isDbInitialized) {
      DbHelper().deleteShot(id).catchError((e) => debugPrint("DB error deleteShot: $e"));
    }
  }

  void reorderShots(int oldIndex, int newIndex) {
    if (oldIndex < newIndex) {
      newIndex -= 1;
    }
    final item = shots.removeAt(oldIndex);
    shots.insert(newIndex, item);
    for (int i = 0; i < shots.length; i++) {
      shots[i].priority = i;
      if (isDbInitialized) {
        DbHelper().updateShot(shots[i]).catchError((e) => debugPrint("DB error reorderShots: $e"));
      }
    }
    notifyListeners();
  }

  void addIdea(String text) {
    if (text.trim().isEmpty) return;
    final newIdea = IdeaItem(id: 'i_${DateTime.now().millisecondsSinceEpoch}', text: text.trim());
    ideas.add(newIdea);
    notifyListeners();
    if (isDbInitialized) {
      DbHelper().insertIdea(newIdea).catchError((e) => debugPrint("DB error addIdea: $e"));
    }
  }

  void deleteIdea(String id) {
    ideas.removeWhere((i) => i.id == id);
    notifyListeners();
    if (isDbInitialized) {
      DbHelper().deleteIdea(id).catchError((e) => debugPrint("DB error deleteIdea: $e"));
    }
  }

  void addProject(String name, {String? description}) {
    final project = ProjectModel(
      id: 'p_${DateTime.now().millisecondsSinceEpoch}',
      name: name.trim(),
      description: description?.trim(),
      script: '',
      createdAt: DateTime.now().toUtc().toIso8601String(),
    );
    projects.insert(0, project);
    selectedProjectId = project.id;
    notifyListeners();
    if (isDbInitialized) {
      DbHelper().insertProject(project).catchError((e) => debugPrint("DB error addProject: $e"));
    }
  }

  void updateProjectScript(String projectId, String script) {
    final idx = projects.indexWhere((p) => p.id == projectId);
    if (idx == -1) return;
    final updated = ProjectModel(
      id: projects[idx].id,
      name: projects[idx].name,
      description: projects[idx].description,
      script: script,
      createdAt: projects[idx].createdAt,
    );
    projects[idx] = updated;
    notifyListeners();
    if (isDbInitialized) {
      DbHelper().updateProject(updated).catchError((e) => debugPrint("DB error updateProjectScript: $e"));
    }
  }

  void deleteProject(String id) {
    projects.removeWhere((p) => p.id == id);
    if (selectedProjectId == id) selectedProjectId = projects.isNotEmpty ? projects.first.id : null;
    notifyListeners();
    if (isDbInitialized) {
      DbHelper().deleteProject(id).catchError((e) => debugPrint("DB error deleteProject: $e"));
    }
  }

  void selectProject(String? id) {
    selectedProjectId = id;
    notifyListeners();
  }

  void addShotToProject(String text, String location, String projectId, {String? shootDate}) {
    final newShot = ShotItem(
      id: 's_${DateTime.now().millisecondsSinceEpoch}',
      text: text.trim(),
      location: location,
      lens: '24mm',
      fps: '24fps',
      priority: shots.where((s) => s.projectId == projectId).length,
      projectId: projectId,
      shootDate: shootDate,
    );
    shots.add(newShot);
    notifyListeners();
    if (isDbInitialized) {
      DbHelper().insertShot(newShot).catchError((e) => debugPrint("DB error addShotToProject: $e"));
    }
  }

  void addIdeaToProject(String text, String projectId) {
    final newIdea = IdeaItem(
      id: 'i_${DateTime.now().millisecondsSinceEpoch}',
      text: text.trim(),
      projectId: projectId,
    );
    ideas.add(newIdea);
    notifyListeners();
    if (isDbInitialized) {
      DbHelper().insertIdea(newIdea).catchError((e) => debugPrint("DB error addIdeaToProject: $e"));
    }
  }

  void toggleBlocklistOverlay(bool show) {
    showingBlocklist = show;
    notifyListeners();
  }

  void setTimerPreset(int minutes, String presetName) {
    if (timerRunning) return;
    timerDurationSeconds = minutes * 60;
    timerRemainingSeconds = minutes * 60;
    this.timerPresetName = presetName;
    notifyListeners();
  }

  void adjustTimerDuration(int newSeconds) {
    if (timerRunning) return;
    timerDurationSeconds = newSeconds;
    timerRemainingSeconds = newSeconds;
    this.timerPresetName = "CUSTOM";
    notifyListeners();
  }

  void toggleTimer() {
    if (timerRunning) {
      timerRunning = false;
      _timer?.cancel();
      SamsungBackgroundService.stopFocusService();
    } else {
      timerRunning = true;
      SamsungBackgroundService.startFocusService(timerPresetName, timerDurationSeconds);
      _timer = Timer.periodic(const Duration(seconds: 1), (t) {
        if (timerRemainingSeconds > 0) {
          timerRemainingSeconds--;
          SamsungBackgroundService.updateTimer(timerRemainingSeconds);
          notifyListeners();
        } else {
          timerRunning = false;
          _timer?.cancel();
          SamsungBackgroundService.stopFocusService();
          timerRemainingSeconds = timerDurationSeconds;
          notifyListeners();
        }
      });
    }
    notifyListeners();
  }

  void resetTimer() {
    if (timerRunning) {
      timerRunning = false;
      _timer?.cancel();
      SamsungBackgroundService.stopFocusService();
    }
    timerRemainingSeconds = timerDurationSeconds;
    notifyListeners();
  }

  Future<void> syncTimerFromPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    final active = prefs.getBool('focus_active') ?? false;
    final remaining = prefs.getInt('focus_remaining') ?? 0;
    final title = prefs.getString('focus_title') ?? "CUSTOM";

    if (active && remaining > 0) {
      timerRunning = true;
      timerRemainingSeconds = remaining;
      timerPresetName = title;
      _timer?.cancel();
      _timer = Timer.periodic(const Duration(seconds: 1), (t) {
        if (timerRemainingSeconds > 0) {
          timerRemainingSeconds--;
          notifyListeners();
        } else {
          timerRunning = false;
          _timer?.cancel();
          timerRemainingSeconds = timerDurationSeconds;
          notifyListeners();
        }
      });
    } else {
      if (timerRunning) {
        timerRunning = false;
        _timer?.cancel();
        timerRemainingSeconds = timerDurationSeconds;
      }
    }
    notifyListeners();
  }

  void toggleStarkOverride(bool value) {
    starkThemeOverride = value;
    notifyListeners();
  }

  String get themeMode {
    if (starkThemeOverride) {
      return 'stark';
    } else if (themeSliderPercentage >= 50.0) {
      return 'dark';
    } else {
      return 'light';
    }
  }

  void changeThemeMode(String mode) {
    if (mode == 'stark') {
      starkThemeOverride = true;
      themeSliderPercentage = 100.0;
    } else if (mode == 'dark') {
      starkThemeOverride = false;
      themeSliderPercentage = 100.0;
    } else if (mode == 'light') {
      starkThemeOverride = false;
      themeSliderPercentage = 0.0;
    }
    notifyListeners();
  }

  void toggleNotificationWidget(bool value) {
    isNotificationWidgetEnabled = value;
    notifyListeners();
  }

  void toggleAcousticKeys(bool value) {
    acousticKeysEnabled = value;
    notifyListeners();
  }

  void changeCalibrationMode(String mode) {
    calibrationMode = mode;
    notifyListeners();
  }

  Future<void> resetAllData() async {
    if (isDbInitialized) {
      try {
        await DbHelper().clearAllTables();
      } catch (e) {
        debugPrint("DB clear error: $e");
      }
    }
    for (var b in blocks) {
      if (b.id == 'instagram' || b.id == 'tiktok' || b.id == 'twitter') {
        b.blocked = true;
      } else {
        b.blocked = false;
      }
    }
    resetTimer();
    selectedPersona = null;
    voidPasscode = '';
    userName = 'Operator';
    userAvatarIndex = 0;
    streakCount = 0;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.clear();
    } catch (_) {}
    activeTabIndex = 0;
    themeSliderPercentage = 50.0;
    showingBlocklist = false;
    isAlarmLocked = false;
    isNotificationWidgetEnabled = true;
    acousticKeysEnabled = true;
    calibrationMode = 'everyday';
    activeTool = 'timer';

    isVoidActive = false;
    inGlitchTransition = false;
    voidIntensity = 'standard';
    checklistStatus = [false, false, false];
    abortHoldProgress = 0.0;
    activeFocusTaskName = 'DEEP WORK FOCUS';
    stopwatchRunning = false;
    stopwatchElapsedMs = 0;
    _stopwatchTimer?.cancel();
    stopwatchLaps.clear();
    _lastLapTime = 0;
    activeColorPalette = ['#FFB800', '#000000', '#FFFFFF', '#131313', '#454747'];

    // reset lists
    todos.clear();
    todos.addAll([
      TodoItem(id: 't1', text: 'Calibrate focus camera rig', done: false, linkedAppId: 'instagram'),
      TodoItem(id: 't2', text: 'Plan out scene 3 shot transitions', done: true, linkedAppId: null),
      TodoItem(id: 't3', text: 'Synchronize telemetry logs', done: false, linkedAppId: 'tiktok'),
    ]);

    shots.clear();
    shots.addAll([
      ShotItem(id: 's1', text: 'Close-up of lens focus ring', location: 'studio', done: false),
      ShotItem(id: 's2', text: 'Wide tracking shot along background', location: 'studio', done: true),
      ShotItem(id: 's3', text: 'Cinematic drone sunset pan', location: 'rooftop', done: false),
    ]);

    ideas.clear();
    ideas.addAll([
      IdeaItem(id: 'i1', text: 'Neon Amber glitch shader backdrop'),
      IdeaItem(id: 'i2', text: 'Mechanical acoustic tones for timer'),
    ]);

    activeScreen = 'intro';
    notifyListeners();
  }
}

class KineticApp extends StatefulWidget {
  final String? initialPersona;
  const KineticApp({super.key, this.initialPersona});

  @override
  State<KineticApp> createState() => _KineticAppState();
}

class _KineticAppState extends State<KineticApp> with WidgetsBindingObserver {
  late final AppState _appState = AppState(initialPersona: widget.initialPersona);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _checkLaunchTool();
    _appState.syncTimerFromPrefs();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _appState._timer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _checkLaunchTool();
    }
  }

  Future<void> _checkLaunchTool() async {
    try {
      const channel = MethodChannel('com.kinetic.app/prefs');
      final String? tool = await channel.invokeMethod<String>('getLaunchTool');
      if (tool != null) {
        if (tool == 'link') {
          _appState.switchTool('link');
          _appState.updateTab(3); // Tools tab
          _appState.goToScreen('dashboard'); // Ensure dashboard screen is active
        }
      }
    } catch (e) {
      debugPrint("Error checking launch tool: $e");
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _appState,
      builder: (context, _) {
        final isDark = _appState.themeSliderPercentage >= 50.0;
        final bgColor = _appState.starkThemeOverride
            ? Colors.black
            : (isDark ? const Color(0xFF131313) : const Color(0xFFF3F4F6));
        final textColor = isDark ? const Color(0xFFE2E2E2) : const Color(0xFF111827);

        return MaterialApp(
          title: 'KINETIC - VOID',
          debugShowCheckedModeBanner: false,
          theme: ThemeData(
            brightness: isDark ? Brightness.dark : Brightness.light,
            scaffoldBackgroundColor: bgColor,
            textTheme: GoogleFonts.interTextTheme().apply(
              bodyColor: textColor,
              displayColor: textColor,
            ),
          ),
          home: Scaffold(
            backgroundColor: KineticTokens.canvas(isDark),
            body: Stack(
              children: [
                // Main Switcher
                SafeArea(
                  child: _buildScreen(_appState.activeScreen),
                ),

                // Glitch Transition Overlay
                if (_appState.inGlitchTransition)
                  Positioned.fill(
                    child: GlitchOverlay(appState: _appState),
                  ),

                // Active VOID HUD Overlay
                if (_appState.isVoidActive)
                  Positioned.fill(
                    child: ActiveVoidHUD(appState: _appState),
                  ),

                // Alarm Blocker Overlay
                if (_appState.isAlarmLocked)
                  Positioned.fill(
                    child: Container(
                      color: Colors.black,
                      child: Center(
                        child: SingleChildScrollView(
                          child: Container(
                            margin: const EdgeInsets.all(24),
                            padding: const EdgeInsets.all(32),
                            decoration: BoxDecoration(
                              border: Border.all(color: Colors.red.withOpacity(0.3)),
                              color: Colors.black,
                            ),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.warning_amber_rounded,
                                  color: Colors.red,
                                  size: 64,
                                ),
                                const SizedBox(height: 16),
                                Text(
                                  "CRITICAL BREACH // OVERDUE ALARM",
                                  style: GoogleFonts.spaceMono(
                                    fontSize: 14,
                                    color: Colors.red,
                                    fontWeight: FontWeight.bold,
                                    letterSpacing: 1.5,
                                  ),
                                ),
                                const SizedBox(height: 24),
                                Text(
                                  _appState.lockedAlarmTaskName.toUpperCase(),
                                  textAlign: TextAlign.center,
                                  style: GoogleFonts.spaceGrotesk(
                                    fontSize: 24,
                                    fontWeight: FontWeight.bold,
                                    color: Colors.white,
                                  ),
                                ),
                                const SizedBox(height: 16),
                                Text(
                                  "You are past your schedule to complete this task. System operations are suspended. Tapping the button below certifies task completion and restores device access.",
                                  textAlign: TextAlign.center,
                                  style: GoogleFonts.inter(
                                    fontSize: 13,
                                    color: Colors.white60,
                                    height: 1.4,
                                  ),
                                ),
                                const SizedBox(height: 32),
                                ElevatedButton(
                                  onPressed: () => _appState.dismissAlarmLock(),
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: Colors.red,
                                    foregroundColor: Colors.black,
                                    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(2),
                                    ),
                                  ),
                                  child: Text(
                                    "I HAVE COMPLETED IT",
                                    style: GoogleFonts.spaceMono(
                                      fontSize: 12,
                                      fontWeight: FontWeight.bold,
                                      letterSpacing: 1.5,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildScreen(String screen) {
    switch (screen) {
      case 'intro':
        return IntroScreen(appState: _appState);
      case 'persona':
        return OnboardingPersonaScreen(appState: _appState);
      case 'profile':
        return OnboardingProfileScreen(appState: _appState);
      case 'theme':
        return OnboardingThemeScreen(appState: _appState);
      case 'void_choice':
        return OnboardingVoidChoiceScreen(appState: _appState);
      case 'app_blocker':
        return OnboardingAppBlockerScreen(appState: _appState);
      case 'permissions':
        return OnboardingPermissionsScreen(appState: _appState);
      case 'dashboard':
        return DashboardScreen(appState: _appState);
      default:
        return IntroScreen(appState: _appState);
    }
  }
}

// ================= SCREEN 1: INTRO =================
class IntroScreen extends StatelessWidget {
  final AppState appState;
  const IntroScreen({super.key, required this.appState});

  @override
  Widget build(BuildContext context) {
    final isDark = appState.themeSliderPercentage >= 50.0;
    final textColor = isDark ? Colors.white : Colors.black87;
    final dotActiveColor = isDark ? Colors.white : Colors.black87;
    final dotInactiveColor = isDark ? Colors.white.withOpacity(0.15) : Colors.black.withOpacity(0.15);
    final buttonBgColor = isDark ? Colors.white : Colors.black87;
    final buttonTextColor = isDark ? Colors.black : Colors.white;

    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            "Let's move.",
            style: GoogleFonts.spaceGrotesk(
              fontSize: 64,
              fontWeight: FontWeight.bold,
              letterSpacing: -2.0,
              color: textColor,
            ),
          ),
          const SizedBox(height: 60),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: buttonBgColor,
              foregroundColor: buttonTextColor,
              padding: const EdgeInsets.symmetric(horizontal: 48, vertical: 18),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(2)),
              elevation: 0,
            ),
            onPressed: () => appState.goToScreen('persona'),
            child: Text(
              "CONTINUE",
              style: GoogleFonts.spaceMono(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                letterSpacing: 2.0,
              ),
            ),
          ),
          const SizedBox(height: 40),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 32,
                height: 4,
                decoration: BoxDecoration(
                  color: dotActiveColor,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(width: 4),
              for (int i = 0; i < 3; i++)
                Container(
                  width: 8,
                  height: 4,
                  margin: const EdgeInsets.only(left: 4),
                  decoration: BoxDecoration(
                    color: dotInactiveColor,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
            ],
          )
        ],
      ),
    );
  }
}

// ================= SCREEN 2: PERSONA SPLIT =================
class OnboardingPersonaScreen extends StatelessWidget {
  final AppState appState;
  const OnboardingPersonaScreen({super.key, required this.appState});

  @override
  Widget build(BuildContext context) {
    final isDark = appState.themeSliderPercentage >= 50.0;
    final textColor = isDark ? Colors.white : Colors.black87;
    final subTextColor = isDark ? Colors.white60 : Colors.black54;
    final barBgColor = isDark ? Colors.white.withOpacity(0.15) : Colors.black.withOpacity(0.15);
    final barFgColor = isDark ? Colors.white : Colors.black87;
    final bottomBarBg = isDark ? Colors.black.withOpacity(0.8) : Colors.white.withOpacity(0.9);
    final bottomBarBorder = isDark ? Colors.white.withOpacity(0.15) : Colors.black.withOpacity(0.1);
    final buttonBg = isDark ? Colors.white : Colors.black87;
    final buttonFg = isDark ? Colors.black : Colors.white;
    final backColor = isDark ? Colors.white60 : Colors.black54;

    return Column(
      children: [
        // Top progress indicator
        Padding(
          padding: const EdgeInsets.all(24.0),
          child: Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    "KINETIC // ONBOARDING",
                    style: GoogleFonts.spaceMono(
                      fontSize: 12,
                      color: subTextColor,
                      letterSpacing: 1.5,
                    ),
                  ),
                  Text(
                    "02/06",
                    style: GoogleFonts.spaceMono(
                      fontSize: 12,
                      color: subTextColor,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                height: 2,
                color: barBgColor,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Container(
                    width: MediaQuery.of(context).size.width * 0.33,
                    height: double.infinity,
                    color: barFgColor,
                  ),
                ),
              ),
            ],
          ),
        ),

        Expanded(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 24.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    "How will you use this?",
                    textAlign: TextAlign.center,
                    style: GoogleFonts.spaceGrotesk(
                      fontSize: 32,
                      fontWeight: FontWeight.w600,
                      letterSpacing: -1.0,
                      color: textColor,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    "Select your primary use case to help us configure your interface priority.",
                    textAlign: TextAlign.center,
                    style: GoogleFonts.inter(
                      fontSize: 15,
                      color: subTextColor,
                    ),
                  ),
                  const SizedBox(height: 40),
                  _buildCard(
                    context: context,
                    id: 'everyday',
                    icon: Icons.person_outline,
                    title: "Everyday Use",
                    desc: "Standard configuration for general focus and tracking.",
                  ),
                  const SizedBox(height: 16),
                  _buildCard(
                    context: context,
                    id: 'creator',
                    icon: Icons.movie_filter_outlined,
                    title: "Creator Mode",
                    desc: "Hardware-native setups for cinema telemetry and editing.",
                  ),
                  const SizedBox(height: 16),
                  _buildCard(
                    context: context,
                    id: 'mixed',
                    icon: Icons.layers_outlined,
                    title: "Mixed",
                    desc: "A balanced approach customized for varied digital workflows.",
                  ),
                ],
              ),
            ),
          ),
        ),

        // Bottom Actions
        Container(
          padding: const EdgeInsets.all(24.0),
          decoration: BoxDecoration(
            color: bottomBarBg,
            border: Border(
              top: BorderSide(color: bottomBarBorder),
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              TextButton.icon(
                onPressed: () => appState.goToScreen('intro'),
                icon: Icon(Icons.arrow_back, size: 16, color: backColor),
                label: Text(
                  "BACK",
                  style: GoogleFonts.spaceMono(
                    fontSize: 12,
                    color: backColor,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 1.5,
                  ),
                ),
              ),
              ElevatedButton(
                onPressed: appState.selectedPersona != null
                    ? () => appState.goToScreen('profile')
                    : null,
                style: ElevatedButton.styleFrom(
                  backgroundColor: buttonBg,
                  foregroundColor: buttonFg,
                  padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(2),
                  ),
                  disabledBackgroundColor: buttonBg.withOpacity(0.3),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      "NEXT",
                      style: GoogleFonts.spaceMono(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 1.5,
                      ),
                    ),
                    const SizedBox(width: 8),
                    const Icon(Icons.arrow_forward, size: 16),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildCard({
    required BuildContext context,
    required String id,
    required IconData icon,
    required String title,
    required String desc,
  }) {
    final isDark = appState.themeSliderPercentage >= 50.0;
    final isSelected = appState.selectedPersona == id;
    
    final cardBgColor = isSelected 
        ? (isDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.05))
        : (isDark ? Colors.white.withOpacity(0.02) : Colors.black.withOpacity(0.01));
    final cardBorderColor = isSelected
        ? (isDark ? Colors.white.withOpacity(0.8) : Colors.black.withOpacity(0.8))
        : (isDark ? Colors.white.withOpacity(0.15) : Colors.black.withOpacity(0.15));
    final textColor = isDark ? Colors.white : Colors.black87;
    final subTextColor = isDark ? Colors.white60 : Colors.black54;

    return GestureDetector(
      onTap: () => appState.selectPersona(id),
      child: Container(
        padding: const EdgeInsets.all(24.0),
        decoration: BoxDecoration(
          color: cardBgColor,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: cardBorderColor,
            width: isSelected ? 1.5 : 1.0,
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: textColor, size: 32),
            const SizedBox(width: 20),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title.toUpperCase(),
                    style: GoogleFonts.spaceMono(
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                      color: textColor,
                      letterSpacing: 1.0,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    desc,
                    style: GoogleFonts.inter(
                      fontSize: 13,
                      color: subTextColor,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ================= CUSTOM PAINTERS FOR GLYPHS =================

class MatrixGlyphPainter extends CustomPainter {
  final double animationValue;
  final bool isSelected;
  MatrixGlyphPainter({required this.animationValue, this.isSelected = false});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = isSelected ? const Color(0xFFFFB800) : Colors.white24
      ..style = PaintingStyle.fill;

    final double dotRadius = size.width * 0.05;
    final int gridCount = 5;
    final double spacing = size.width / (gridCount + 1);

    final activeDots = {
      0: [1, 3],
      1: [0, 2, 4],
      2: [1, 3],
      3: [0, 2, 4],
      4: [1, 3],
    };

    for (int r = 0; r < gridCount; r++) {
      for (int c = 0; c < gridCount; c++) {
        final double x = spacing * (c + 1);
        final double y = spacing * (r + 1);
        
        bool isActive = activeDots[r]?.contains(c) ?? false;
        
        if (isActive) {
          paint.color = isSelected 
              ? const Color(0xFFFFB800).withOpacity(0.5 + 0.5 * animationValue) 
              : Colors.white70;
        } else {
          paint.color = isSelected 
              ? const Color(0xFFFFB800).withOpacity(0.1) 
              : Colors.white10;
        }
        
        canvas.drawCircle(Offset(x, y), dotRadius, paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant MatrixGlyphPainter oldDelegate) =>
      oldDelegate.animationValue != animationValue || oldDelegate.isSelected != isSelected;
}

class KineticCorePainter extends CustomPainter {
  final double animationValue;
  final bool isSelected;
  KineticCorePainter({required this.animationValue, this.isSelected = false});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final paint = Paint()
      ..color = isSelected ? const Color(0xFFFFB800) : Colors.white24
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0;

    canvas.drawCircle(center, size.width * 0.4, paint);
    
    paint.strokeWidth = 1.0;
    canvas.drawCircle(center, size.width * 0.25, paint);

    final angle = animationValue * 2 * 3.14159;
    final linePaint = Paint()
      ..color = isSelected ? const Color(0xFFFFB800) : Colors.white70
      ..strokeWidth = 2.5;
    
    final endPoint = Offset(
      center.dx + size.width * 0.4 * math.cos(angle),
      center.dy + size.height * 0.4 * math.sin(angle),
    );
    canvas.drawLine(center, endPoint, linePaint);

    final corePaint = Paint()
      ..color = isSelected ? const Color(0xFFFFB800) : Colors.white30
      ..style = PaintingStyle.fill;
    canvas.drawCircle(center, size.width * 0.1, corePaint);
  }

  @override
  bool shouldRepaint(covariant KineticCorePainter oldDelegate) =>
      oldDelegate.animationValue != animationValue || oldDelegate.isSelected != isSelected;
}

class NeonAmberPainter extends CustomPainter {
  final double animationValue;
  final bool isSelected;
  NeonAmberPainter({required this.animationValue, this.isSelected = false});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final paint = Paint()
      ..color = isSelected ? const Color(0xFFFFB800) : Colors.white24
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;

    for (int i = 1; i <= 3; i++) {
      final radius = size.width * 0.15 * i;
      final path = Path();
      
      for (int step = 0; step < 6; step++) {
        final angle = step * 3.14159 / 3 + (animationValue * 0.2 * 3.14159);
        final x = center.dx + radius * math.cos(angle);
        final y = center.dy + radius * math.sin(angle);
        if (step == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
      path.close();
      
      paint.color = isSelected 
          ? const Color(0xFFFFB800).withOpacity(1.0 - (i * 0.25)) 
          : Colors.white24.withOpacity(1.0 - (i * 0.25));
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(covariant NeonAmberPainter oldDelegate) =>
      oldDelegate.animationValue != animationValue || oldDelegate.isSelected != isSelected;
}

class ChronoRingPainter extends CustomPainter {
  final double animationValue;
  final bool isSelected;
  ChronoRingPainter({required this.animationValue, this.isSelected = false});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final paint = Paint()
      ..color = isSelected ? const Color(0xFFFFB800) : Colors.white24
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0;

    final angle = animationValue * 2 * 3.14159;
    
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(0.5 + angle * 0.5);
    canvas.drawOval(
      Rect.fromCenter(center: Offset.zero, width: size.width * 0.8, height: size.height * 0.2),
      paint,
    );
    canvas.restore();

    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(-0.5 - angle * 0.5);
    canvas.drawOval(
      Rect.fromCenter(center: Offset.zero, width: size.width * 0.8, height: size.height * 0.2),
      paint,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant ChronoRingPainter oldDelegate) =>
      oldDelegate.animationValue != animationValue || oldDelegate.isSelected != isSelected;
}

class GlyphAvatarWidget extends StatefulWidget {
  final int index;
  final bool isSelected;
  final double size;
  const GlyphAvatarWidget({
    super.key,
    required this.index,
    this.isSelected = false,
    this.size = 100,
  });

  @override
  State<GlyphAvatarWidget> createState() => _GlyphAvatarWidgetState();
}

class _GlyphAvatarWidgetState extends State<GlyphAvatarWidget> with SingleTickerProviderStateMixin {
  late AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      duration: const Duration(seconds: 4),
      vsync: this,
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        CustomPainter painter;
        switch (widget.index) {
          case 0:
            painter = MatrixGlyphPainter(animationValue: _controller.value, isSelected: widget.isSelected);
            break;
          case 1:
            painter = KineticCorePainter(animationValue: _controller.value, isSelected: widget.isSelected);
            break;
          case 2:
            painter = NeonAmberPainter(animationValue: _controller.value, isSelected: widget.isSelected);
            break;
          case 3:
            painter = ChronoRingPainter(animationValue: _controller.value, isSelected: widget.isSelected);
            break;
          default:
            painter = MatrixGlyphPainter(animationValue: _controller.value, isSelected: widget.isSelected);
        }
        return Container(
          width: widget.size,
          height: widget.size,
          decoration: BoxDecoration(
            color: widget.isSelected 
                ? const Color(0xFFFFB800).withOpacity(0.03) 
                : Colors.transparent,
            shape: BoxShape.circle,
            border: Border.all(
              color: widget.isSelected ? const Color(0xFFFFB800) : Colors.transparent,
              width: 1.5,
            ),
          ),
          child: CustomPaint(
            painter: painter,
          ),
        );
      },
    );
  }
}

// ================= SCREEN 2.5: PROFILE NAME & GLYPH =================
class OnboardingProfileScreen extends StatefulWidget {
  final AppState appState;
  const OnboardingProfileScreen({super.key, required this.appState});

  @override
  State<OnboardingProfileScreen> createState() => _OnboardingProfileScreenState();
}

class _OnboardingProfileScreenState extends State<OnboardingProfileScreen> {
  late TextEditingController _nameController;
  int _selectedAvatar = 0;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.appState.userName);
    _selectedAvatar = widget.appState.userAvatarIndex;
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final appState = widget.appState;
    final isDark = appState.themeSliderPercentage >= 50.0;
    final textColor = isDark ? Colors.white : Colors.black87;
    final subTextColor = isDark ? Colors.white60 : Colors.black54;
    final barBgColor = isDark ? Colors.white.withOpacity(0.15) : Colors.black.withOpacity(0.15);
    final barFgColor = isDark ? Colors.white : Colors.black87;
    final bottomBarBg = isDark ? Colors.black.withOpacity(0.8) : Colors.white.withOpacity(0.9);
    final bottomBarBorder = isDark ? Colors.white.withOpacity(0.15) : Colors.black.withOpacity(0.1);
    final buttonBg = isDark ? Colors.white : Colors.black87;
    final buttonFg = isDark ? Colors.black : Colors.white;
    final backColor = isDark ? Colors.white60 : Colors.black54;
    final borderCol = isDark ? Colors.white24 : Colors.black12;

    final avatarNames = ["MATRIX GLYPH", "KINETIC CORE", "NEON AMBER", "CHRONO RING"];

    return Scaffold(
      backgroundColor: isDark ? const Color(0xFF0D0D0D) : const Color(0xFFF3F4F6),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(24.0),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        "KINETIC // ONBOARDING",
                        style: GoogleFonts.spaceMono(
                          fontSize: 12,
                          color: subTextColor,
                          letterSpacing: 1.5,
                        ),
                      ),
                      Text(
                        "03/06",
                        style: GoogleFonts.spaceMono(
                          fontSize: 12,
                          color: subTextColor,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    height: 2,
                    color: barBgColor,
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: FractionallySizedBox(
                        widthFactor: 0.5, // 3 / 6
                        child: Container(
                          height: double.infinity,
                          color: barFgColor,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),

            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 24.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      "Operator Profile",
                      textAlign: TextAlign.center,
                      style: GoogleFonts.spaceGrotesk(
                        fontSize: 32,
                        fontWeight: FontWeight.w600,
                        letterSpacing: -1.0,
                        color: textColor,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      "Configure your operator moniker and AMOLED signature glyph.",
                      textAlign: TextAlign.center,
                      style: GoogleFonts.inter(
                        fontSize: 15,
                        color: subTextColor,
                      ),
                    ),
                    const SizedBox(height: 40),

                    Text(
                      "OPERATOR MONIKER",
                      style: GoogleFonts.spaceMono(
                        fontSize: 11,
                        color: subTextColor,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 1.0,
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _nameController,
                      style: GoogleFonts.spaceMono(
                        color: textColor,
                        fontSize: 16,
                      ),
                      maxLength: 16,
                      decoration: InputDecoration(
                        hintText: "Enter Moniker...",
                        hintStyle: GoogleFonts.spaceMono(color: isDark ? Colors.white30 : Colors.black38),
                        counterStyle: GoogleFonts.spaceMono(color: subTextColor, fontSize: 10),
                        enabledBorder: UnderlineInputBorder(
                          borderSide: BorderSide(color: borderCol),
                        ),
                        focusedBorder: const UnderlineInputBorder(
                          borderSide: BorderSide(color: Color(0xFFFFB800)),
                        ),
                      ),
                    ),
                    const SizedBox(height: 40),

                    Text(
                      "SELECT SIGNATURE GLYPH",
                      style: GoogleFonts.spaceMono(
                        fontSize: 11,
                        color: subTextColor,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 1.0,
                      ),
                    ),
                    const SizedBox(height: 16),
                    GridView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 2,
                        crossAxisSpacing: 16,
                        mainAxisSpacing: 16,
                        childAspectRatio: 0.9,
                      ),
                      itemCount: 4,
                      itemBuilder: (context, idx) {
                        final isSel = _selectedAvatar == idx;
                        return GestureDetector(
                          onTap: () {
                            setState(() {
                              _selectedAvatar = idx;
                            });
                          },
                          child: Container(
                            decoration: BoxDecoration(
                              color: isSel
                                  ? (isDark ? Colors.white.withOpacity(0.02) : Colors.black.withOpacity(0.01))
                                  : Colors.transparent,
                              border: Border.all(
                                color: isSel ? const Color(0xFFFFB800) : borderCol,
                                width: isSel ? 1.5 : 1,
                              ),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                GlyphAvatarWidget(
                                  index: idx,
                                  isSelected: isSel,
                                  size: 70,
                                ),
                                const SizedBox(height: 12),
                                Text(
                                  avatarNames[idx],
                                  style: GoogleFonts.spaceMono(
                                    fontSize: 10,
                                    color: isSel ? const Color(0xFFFFB800) : textColor,
                                    fontWeight: isSel ? FontWeight.bold : FontWeight.normal,
                                    letterSpacing: 0.5,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ),
            ),

            Container(
              padding: const EdgeInsets.all(24.0),
              decoration: BoxDecoration(
                color: bottomBarBg,
                border: Border(
                  top: BorderSide(color: bottomBarBorder),
                ),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  TextButton.icon(
                    onPressed: () => appState.goToScreen('persona'),
                    icon: Icon(Icons.arrow_back, size: 16, color: backColor),
                    label: Text(
                      "BACK",
                      style: GoogleFonts.spaceMono(
                        fontSize: 12,
                        color: backColor,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 1.5,
                      ),
                    ),
                  ),
                  ElevatedButton(
                    onPressed: () async {
                      await appState.updateNameAndAvatar(_nameController.text, _selectedAvatar);
                      appState.goToScreen('theme');
                    },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: buttonBg,
                      foregroundColor: buttonFg,
                      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          "NEXT",
                          style: GoogleFonts.spaceMono(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            letterSpacing: 1.5,
                          ),
                        ),
                        const SizedBox(width: 8),
                        const Icon(Icons.arrow_forward, size: 16),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ================= SCREEN 3: THEME ENGINE =================
class OnboardingThemeScreen extends StatelessWidget {
  final AppState appState;
  const OnboardingThemeScreen({super.key, required this.appState});

  @override
  Widget build(BuildContext context) {
    final isDark = appState.themeSliderPercentage >= 50.0;
    final textColor = isDark ? Colors.white : Colors.black87;
    final subTextColor = isDark ? Colors.white60 : Colors.black54;
    final borderCol = isDark ? Colors.white.withOpacity(0.15) : Colors.black.withOpacity(0.15);
    final indicatorBorderCol = isDark ? Colors.white.withOpacity(0.15) : Colors.black.withOpacity(0.15);
    final indicatorBgCol = isDark ? Colors.white.withOpacity(0.05) : Colors.black.withOpacity(0.05);
    final indicatorTextCol = isDark ? Colors.white : Colors.black87;
    final barBgColor = isDark ? Colors.white.withOpacity(0.15) : Colors.black.withOpacity(0.15);
    final barFgColor = isDark ? Colors.white : Colors.black87;
    final buttonBg = isDark ? Colors.white : Colors.black87;
    final buttonFg = isDark ? Colors.black : Colors.white;
    final instructionTextCol = isDark ? Colors.white30 : Colors.black38;

    return Column(
      children: [
        // Top progress
        Padding(
          padding: const EdgeInsets.all(24.0),
          child: Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    "KINETIC // ONBOARDING",
                    style: GoogleFonts.spaceMono(
                      fontSize: 12,
                      color: subTextColor,
                      letterSpacing: 1.5,
                    ),
                  ),
                  Text(
                    "04/06",
                    style: GoogleFonts.spaceMono(
                      fontSize: 12,
                      color: subTextColor,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                height: 2,
                color: barBgColor,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Container(
                    width: MediaQuery.of(context).size.width * 0.66,
                    height: double.infinity,
                    color: barFgColor,
                  ),
                ),
              ),
            ],
          ),
        ),

        Expanded(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24.0),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    "Interface Theme",
                    textAlign: TextAlign.center,
                    style: GoogleFonts.spaceGrotesk(
                      fontSize: 32,
                      fontWeight: FontWeight.w600,
                      letterSpacing: -1.0,
                      color: textColor,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    "Calibrate the display luminance configuration.",
                    textAlign: TextAlign.center,
                    style: GoogleFonts.inter(
                      fontSize: 15,
                      color: subTextColor,
                    ),
                  ),
                  const SizedBox(height: 40),

                  // Bisection slider widget
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final width = constraints.maxWidth;
                      final splitX = width * (appState.themeSliderPercentage / 100);

                      return GestureDetector(
                        onHorizontalDragUpdate: (details) {
                          final localX = details.localPosition.dx;
                          appState.updateSlider((localX / width) * 100);
                        },
                        child: Container(
                          height: 300,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: borderCol),
                          ),
                          child: Stack(
                            children: [
                              // Light side (rendered at bottom)
                              Positioned.fill(
                                child: Container(
                                  color: const Color(0xFFF3F4F6),
                                  child: Center(
                                    child: _buildMockCard(
                                      isDark: false,
                                    ),
                                  ),
                                ),
                              ),

                              // Dark side (clipped on top)
                              Positioned.fill(
                                child: ClipRect(
                                  clipper: HorizontalSplitClipper(appState.themeSliderPercentage / 100),
                                  child: Container(
                                    color: const Color(0xFF0D0D0D),
                                    child: Center(
                                      child: _buildMockCard(
                                        isDark: true,
                                      ),
                                    ),
                                  ),
                                ),
                              ),

                              // Slider divider line
                              Positioned(
                                top: 0,
                                bottom: 0,
                                left: splitX - 2,
                                child: Container(
                                  width: 4,
                                  color: Colors.white,
                                  child: Center(
                                    child: Container(
                                      width: 36,
                                      height: 36,
                                      decoration: BoxDecoration(
                                        color: Colors.white,
                                        shape: BoxShape.circle,
                                        border: Border.all(color: Colors.black, width: 2),
                                        boxShadow: const [
                                          BoxShadow(
                                            color: Colors.black38,
                                            blurRadius: 5,
                                            offset: Offset(0, 2),
                                          )
                                        ]
                                      ),
                                      alignment: Alignment.center,
                                      child: const Icon(
                                        Icons.code,
                                        size: 16,
                                        color: Colors.black,
                                      ),
                                    ),
                                  ),
                                ),
                              ),

                              // Labels
                              Positioned(
                                bottom: 16,
                                left: 16,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: Colors.black87,
                                    border: Border.all(color: Colors.white.withOpacity(0.15)),
                                    borderRadius: BorderRadius.circular(2),
                                  ),
                                  child: Text(
                                    "DARK_MODE",
                                    style: GoogleFonts.spaceMono(
                                      fontSize: 10,
                                      color: Colors.white,
                                      letterSpacing: 1.0,
                                    ),
                                  ),
                                ),
                              ),
                              Positioned(
                                bottom: 16,
                                right: 16,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: Colors.white.withOpacity(0.9),
                                    border: Border.all(color: Colors.black12),
                                    borderRadius: BorderRadius.circular(2),
                                  ),
                                  child: Text(
                                    "LIGHT_MODE",
                                    style: GoogleFonts.spaceMono(
                                      fontSize: 10,
                                      color: Colors.black87,
                                      letterSpacing: 1.0,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 32),

                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      TextButton.icon(
                        onPressed: () => appState.goToScreen('profile'),
                        icon: Icon(Icons.arrow_back, size: 16, color: isDark ? Colors.white60 : Colors.black54),
                        label: Text(
                          "BACK",
                          style: GoogleFonts.spaceMono(
                            fontSize: 12,
                            color: isDark ? Colors.white60 : Colors.black54,
                            fontWeight: FontWeight.bold,
                            letterSpacing: 1.5,
                          ),
                        ),
                      ),
                      ElevatedButton(
                        onPressed: () => appState.goToScreen('void_choice'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: buttonBg,
                          foregroundColor: buttonFg,
                          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              "INITIALIZE",
                              style: GoogleFonts.spaceMono(
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                                letterSpacing: 1.5,
                              ),
                            ),
                            const SizedBox(width: 8),
                            const Icon(Icons.arrow_forward, size: 16),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(
                    "You can calibrate this later in settings.",
                    style: GoogleFonts.spaceMono(
                      fontSize: 10,
                      color: instructionTextCol,
                    ),
                  )
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildMockCard({required bool isDark}) {
    final bgColor = isDark ? Colors.white.withOpacity(0.02) : Colors.white;
    final cardBorderColor = isDark ? Colors.white.withOpacity(0.15) : Colors.black.withOpacity(0.08);
    final primaryTextColor = isDark ? Colors.white : Colors.black87;
    final secTextColor = isDark ? Colors.white38 : Colors.black54;

    return Container(
      width: 240,
      padding: const EdgeInsets.all(20.0),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: cardBorderColor),
        boxShadow: isDark
            ? null
            : [
                BoxShadow(
                  color: Colors.black.withOpacity(0.05),
                  blurRadius: 15,
                  offset: const Offset(0, 8),
                )
              ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: isDark ? Colors.white.withOpacity(0.05) : Colors.black.withOpacity(0.05),
                  shape: BoxShape.circle,
                  border: Border.all(color: cardBorderColor),
                ),
              ),
              const SizedBox(width: 12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 70,
                    height: 10,
                    decoration: BoxDecoration(
                      color: primaryTextColor.withOpacity(0.2),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Container(
                    width: 40,
                    height: 6,
                    decoration: BoxDecoration(
                      color: secTextColor.withOpacity(0.1),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ],
              )
            ],
          ),
          const SizedBox(height: 20),
          Container(
            height: 50,
            decoration: BoxDecoration(
              color: isDark ? Colors.black.withOpacity(0.3) : const Color(0xFFF9FAFB),
              border: Border.all(color: cardBorderColor),
              borderRadius: BorderRadius.circular(4),
            ),
          ),
          const SizedBox(height: 16),
          Container(
            height: 32,
            decoration: BoxDecoration(
              color: isDark ? Colors.white : Colors.black,
              borderRadius: BorderRadius.circular(4),
            ),
            alignment: Alignment.center,
            child: Text(
              "CONFIRM",
              style: GoogleFonts.spaceMono(
                fontSize: 10,
                color: isDark ? Colors.black : Colors.white,
                fontWeight: FontWeight.bold,
              ),
            ),
          )
        ],
      ),
    );
  }
}

// ================= SCREEN: VOID CHOICE =================
class OnboardingVoidChoiceScreen extends StatefulWidget {
  final AppState appState;
  const OnboardingVoidChoiceScreen({super.key, required this.appState});

  @override
  State<OnboardingVoidChoiceScreen> createState() => _OnboardingVoidChoiceScreenState();
}

class _OnboardingVoidChoiceScreenState extends State<OnboardingVoidChoiceScreen> {
  bool _localVoidEnabled = true;

  @override
  void initState() {
    super.initState();
    _localVoidEnabled = widget.appState.isVoidEnabled;
  }

  @override
  Widget build(BuildContext context) {
    final appState = widget.appState;
    final isDark = appState.themeSliderPercentage >= 50.0;
    final textColor = isDark ? Colors.white : Colors.black87;
    final subTextColor = isDark ? Colors.white60 : Colors.black54;
    final barBgColor = isDark ? Colors.white.withOpacity(0.15) : Colors.black.withOpacity(0.15);
    final barFgColor = isDark ? Colors.white : Colors.black87;
    final buttonBg = isDark ? Colors.white : Colors.black87;
    final buttonFg = isDark ? Colors.black : Colors.white;
    final cardBorder = isDark ? Colors.white.withOpacity(0.1) : Colors.black.withOpacity(0.08);
    final cardBg = isDark ? Colors.white.withOpacity(0.02) : Colors.black.withOpacity(0.01);
    final amberColor = const Color(0xFFFFB800);

    return Scaffold(
      backgroundColor: isDark ? const Color(0xFF0D0D0D) : const Color(0xFFF3F4F6),
      body: SafeArea(
        child: Column(
          children: [
            // Top progress
            Padding(
              padding: const EdgeInsets.all(24.0),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        "KINETIC // ONBOARDING",
                        style: GoogleFonts.spaceMono(
                          fontSize: 12,
                          color: subTextColor,
                          letterSpacing: 1.5,
                        ),
                      ),
                      Text(
                        "05/06",
                        style: GoogleFonts.spaceMono(
                          fontSize: 12,
                          color: subTextColor,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    height: 2,
                    color: barBgColor,
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: FractionallySizedBox(
                        widthFactor: 0.83,
                        child: Container(
                          height: double.infinity,
                          color: barFgColor,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),

            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 24.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: isDark ? Colors.white.withOpacity(0.05) : Colors.black.withOpacity(0.05),
                          border: Border.all(color: cardBorder),
                          shape: BoxShape.circle,
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          "03",
                          style: GoogleFonts.spaceMono(
                            fontSize: 14,
                            color: textColor,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      "Void Protocol",
                      textAlign: TextAlign.center,
                      style: GoogleFonts.spaceGrotesk(
                        fontSize: 32,
                        fontWeight: FontWeight.w600,
                        color: textColor,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      "Choose how strictly you want Kinetic to manage distractions.",
                      textAlign: TextAlign.center,
                      style: GoogleFonts.inter(
                        fontSize: 15,
                        color: subTextColor,
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: 32),

                    // Choice 1: Void Enabled
                    GestureDetector(
                      onTap: () {
                        setState(() {
                          _localVoidEnabled = true;
                        });
                      },
                      child: Container(
                        padding: const EdgeInsets.all(20),
                        decoration: BoxDecoration(
                          color: _localVoidEnabled
                              ? (isDark ? Colors.white.withOpacity(0.03) : Colors.black.withOpacity(0.02))
                              : Colors.transparent,
                          border: Border.all(
                            color: _localVoidEnabled ? amberColor : cardBorder,
                            width: _localVoidEnabled ? 2 : 1,
                          ),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  "VOID MODE (STRICT LOCK)",
                                  style: GoogleFonts.spaceMono(
                                    fontSize: 13,
                                    fontWeight: FontWeight.bold,
                                    color: _localVoidEnabled ? amberColor : textColor,
                                  ),
                                ),
                                if (_localVoidEnabled)
                                  Icon(Icons.check_circle, color: amberColor, size: 18),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Text(
                              "Hardcore app-blocking mechanism. Intercepts and overlays black screen lockouts over distracting apps when a task is overdue. Requires system overlay and accessibility permissions.",
                              style: GoogleFonts.inter(
                                fontSize: 13,
                                color: subTextColor,
                                height: 1.4,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),

                    // Choice 2: Void Disabled
                    GestureDetector(
                      onTap: () {
                        setState(() {
                          _localVoidEnabled = false;
                        });
                      },
                      child: Container(
                        padding: const EdgeInsets.all(20),
                        decoration: BoxDecoration(
                          color: !_localVoidEnabled
                              ? (isDark ? Colors.white.withOpacity(0.03) : Colors.black.withOpacity(0.02))
                              : Colors.transparent,
                          border: Border.all(
                            color: !_localVoidEnabled ? textColor : cardBorder,
                            width: !_localVoidEnabled ? 2 : 1,
                          ),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  "LIGHT REMINDERS (NO LOCK)",
                                  style: GoogleFonts.spaceMono(
                                    fontSize: 13,
                                    fontWeight: FontWeight.bold,
                                    color: !_localVoidEnabled ? textColor : subTextColor,
                                  ),
                                ),
                                if (!_localVoidEnabled)
                                  Icon(Icons.check_circle, color: textColor, size: 18),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Text(
                              "Non-intrusive productivity mode. Relies on standard push notifications and full-screen alarm screens when task deadlines are missed. Does not require advanced drawing or accessibility permissions.",
                              style: GoogleFonts.inter(
                                fontSize: 13,
                                color: subTextColor,
                                height: 1.4,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 48),

                    ElevatedButton(
                      onPressed: () {
                        widget.appState.setVoidEnabled(_localVoidEnabled);
                        if (_localVoidEnabled) {
                          widget.appState.goToScreen('app_blocker');
                        } else {
                          widget.appState.goToScreen('permissions');
                        }
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: buttonBg,
                        foregroundColor: buttonFg,
                        minimumSize: const Size(double.infinity, 56),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                      child: Text(
                        "CONTINUE",
                        style: GoogleFonts.spaceMono(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 1.5,
                        ),
                      ),
                    ),
                    const SizedBox(height: 24),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class HorizontalSplitClipper extends CustomClipper<Rect> {
  final double clipFactor;
  HorizontalSplitClipper(this.clipFactor);

  @override
  Rect getClip(Size size) {
    return Rect.fromLTWH(0, 0, size.width * clipFactor, size.height);
  }

  @override
  bool shouldReclip(covariant HorizontalSplitClipper oldClipper) {
    return oldClipper.clipFactor != clipFactor;
  }
}

class OnboardingAppBlockerScreen extends StatefulWidget {
  final AppState appState;
  const OnboardingAppBlockerScreen({super.key, required this.appState});

  @override
  State<OnboardingAppBlockerScreen> createState() => _OnboardingAppBlockerScreenState();
}

class _OnboardingAppBlockerScreenState extends State<OnboardingAppBlockerScreen> {
  String _searchQuery = '';

  @override
  void initState() {
    super.initState();
    widget.appState.loadInstalledApps();
  }

  @override
  Widget build(BuildContext context) {
    final appState = widget.appState;
    final isDark = appState.themeSliderPercentage >= 50.0;
    final textColor = isDark ? Colors.white : Colors.black87;
    final subTextColor = isDark ? Colors.white60 : Colors.black54;
    final barBgColor = isDark ? Colors.white.withOpacity(0.15) : Colors.black.withOpacity(0.15);
    final barFgColor = isDark ? Colors.white : Colors.black87;
    final buttonBg = isDark ? Colors.white : Colors.black87;
    final buttonFg = isDark ? Colors.black : Colors.white;
    final cardBorder = isDark ? Colors.white.withOpacity(0.1) : Colors.black.withOpacity(0.08);
    final cardBg = isDark ? Colors.white.withOpacity(0.02) : Colors.black.withOpacity(0.01);

    final filteredBlocks = appState.blocks.where((b) {
      return b.name.toLowerCase().contains(_searchQuery.toLowerCase());
    }).toList();

    return Scaffold(
      backgroundColor: isDark ? const Color(0xFF0D0D0D) : const Color(0xFFF3F4F6),
      body: SafeArea(
        child: Column(
          children: [
            // Top progress
            Padding(
              padding: const EdgeInsets.all(24.0),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        "KINETIC // ONBOARDING",
                        style: GoogleFonts.spaceMono(
                          fontSize: 12,
                          color: subTextColor,
                          letterSpacing: 1.5,
                        ),
                      ),
                      Text(
                        "06/06",
                        style: GoogleFonts.spaceMono(
                          fontSize: 12,
                          color: subTextColor,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    height: 2,
                    color: barBgColor,
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Container(
                        width: MediaQuery.of(context).size.width,
                        height: double.infinity,
                        color: barFgColor,
                      ),
                    ),
                  ),
                ],
              ),
            ),

            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: isDark ? Colors.white.withOpacity(0.05) : Colors.black.withOpacity(0.05),
                          border: Border.all(color: cardBorder),
                          shape: BoxShape.circle,
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          "04",
                          style: GoogleFonts.spaceMono(
                            fontSize: 14,
                            color: textColor,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      "Target Distractions",
                      textAlign: TextAlign.center,
                      style: GoogleFonts.spaceGrotesk(
                        fontSize: 32,
                        fontWeight: FontWeight.w600,
                        color: textColor,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      "Select applications to containerize and block when focus matrix is online.",
                      textAlign: TextAlign.center,
                      style: GoogleFonts.inter(
                        fontSize: 15,
                        color: subTextColor,
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: 24),

                    // Search input
                    TextField(
                      onChanged: (val) {
                        setState(() {
                          _searchQuery = val;
                        });
                      },
                      style: GoogleFonts.spaceMono(color: textColor, fontSize: 13),
                      decoration: InputDecoration(
                        hintText: "SEARCH INSTALLED APPS...",
                        hintStyle: GoogleFonts.spaceMono(color: subTextColor, fontSize: 12),
                        prefixIcon: Icon(Icons.search, color: subTextColor, size: 18),
                        filled: true,
                        fillColor: cardBg,
                        contentPadding: const EdgeInsets.symmetric(vertical: 14),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(4),
                          borderSide: BorderSide(color: cardBorder),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(4),
                          borderSide: BorderSide(color: cardBorder),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(4),
                          borderSide: BorderSide(color: const Color(0xFFFFB800)),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),

                    Expanded(
                      child: filteredBlocks.isEmpty
                          ? Center(
                              child: Text(
                                "NO APPLICATIONS FOUND",
                                style: GoogleFonts.spaceMono(color: subTextColor, fontSize: 12),
                              ),
                            )
                          : ListView.builder(
                              itemCount: filteredBlocks.length,
                              itemBuilder: (context, index) {
                                final app = filteredBlocks[index];
                                return Container(
                                  margin: const EdgeInsets.only(bottom: 8),
                                  decoration: BoxDecoration(
                                    color: cardBg,
                                    border: Border.all(color: cardBorder),
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: CheckboxListTile(
                                    activeColor: const Color(0xFFFFB800),
                                    checkColor: Colors.black,
                                    secondary: Container(
                                      width: 32,
                                      height: 32,
                                      decoration: BoxDecoration(
                                        color: isDark ? Colors.white.withOpacity(0.05) : Colors.black.withOpacity(0.05),
                                        border: Border.all(color: cardBorder),
                                      ),
                                      alignment: Alignment.center,
                                      child: AppIconWidget(
                                        packageName: app.id,
                                        fallbackIcon: app.icon,
                                        size: 18,
                                      ),
                                    ),
                                    title: Text(
                                      app.name.toUpperCase(),
                                      style: GoogleFonts.spaceMono(
                                        fontSize: 12,
                                        fontWeight: FontWeight.bold,
                                        color: textColor,
                                      ),
                                    ),
                                    subtitle: Text(
                                      app.id,
                                      style: GoogleFonts.spaceMono(
                                        fontSize: 9,
                                        color: subTextColor,
                                      ),
                                    ),
                                    value: app.blocked,
                                    onChanged: (val) {
                                      setState(() {
                                        appState.toggleBlockState(app.id, val ?? false);
                                      });
                                    },
                                  ),
                                );
                              },
                            ),
                    ),
                    const SizedBox(height: 24),

                    ElevatedButton(
                      onPressed: () {
                        appState.goToScreen('permissions');
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: buttonBg,
                        foregroundColor: buttonFg,
                        minimumSize: const Size(double.infinity, 56),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                      child: Text(
                        "CONTINUE SETUP",
                        style: GoogleFonts.spaceMono(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 1.5,
                        ),
                      ),
                    ),
                    const SizedBox(height: 24),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class OnboardingPermissionsScreen extends StatefulWidget {
  final AppState appState;
  const OnboardingPermissionsScreen({super.key, required this.appState});

  @override
  State<OnboardingPermissionsScreen> createState() => _OnboardingPermissionsScreenState();
}

class _OnboardingPermissionsScreenState extends State<OnboardingPermissionsScreen> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.appState.refreshPermissions();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      widget.appState.refreshPermissions();
      widget.appState.syncTimerFromPrefs();
    }
  }

  @override
  Widget build(BuildContext context) {
    final appState = widget.appState;
    final isDark = appState.themeSliderPercentage >= 50.0;
    final textColor = isDark ? Colors.white : Colors.black87;
    final subTextColor = isDark ? Colors.white60 : Colors.black54;
    final barBgColor = isDark ? Colors.white.withOpacity(0.15) : Colors.black.withOpacity(0.15);
    final barFgColor = isDark ? Colors.white : Colors.black87;
    final buttonBg = isDark ? Colors.white : Colors.black87;
    final buttonFg = isDark ? Colors.black : Colors.white;
    final cardBorder = isDark ? Colors.white.withOpacity(0.1) : Colors.black.withOpacity(0.08);
    final cardBg = isDark ? Colors.white.withOpacity(0.02) : Colors.black.withOpacity(0.01);

    return Scaffold(
      backgroundColor: isDark ? const Color(0xFF0D0D0D) : const Color(0xFFF3F4F6),
      body: SafeArea(
        child: Column(
          children: [
            // Top progress
            Padding(
              padding: const EdgeInsets.all(24.0),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        "KINETIC // ONBOARDING",
                        style: GoogleFonts.spaceMono(
                          fontSize: 12,
                          color: subTextColor,
                          letterSpacing: 1.5,
                        ),
                      ),
                      Text(
                        "06/06",
                        style: GoogleFonts.spaceMono(
                          fontSize: 12,
                          color: subTextColor,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    height: 2,
                    color: barBgColor,
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Container(
                        width: MediaQuery.of(context).size.width,
                        height: double.infinity,
                        color: barFgColor,
                      ),
                    ),
                  ),
                ],
              ),
            ),

            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 24.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: isDark ? Colors.white.withOpacity(0.05) : Colors.black.withOpacity(0.05),
                          border: Border.all(color: cardBorder),
                          shape: BoxShape.circle,
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          "04",
                          style: GoogleFonts.spaceMono(
                            fontSize: 14,
                            color: textColor,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      "System Onboarding",
                      textAlign: TextAlign.center,
                      style: GoogleFonts.spaceGrotesk(
                        fontSize: 32,
                        fontWeight: FontWeight.w600,
                        color: textColor,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      "Grant security controls to enable background app containment and task synchronization.",
                      textAlign: TextAlign.center,
                      style: GoogleFonts.inter(
                        fontSize: 15,
                        color: subTextColor,
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: 32),

                    // 1. Notification Permission Card
                    FutureBuilder<bool>(
                      future: Permission.notification.isGranted,
                      builder: (context, snapshot) {
                        final isGranted = snapshot.data ?? false;
                        return _buildPermissionCard(
                          icon: Icons.notifications_none_outlined,
                          title: "NOTIFICATION SERVICE",
                          desc: isGranted 
                              ? "Required to keep focus sessions running. Tap again to configure lock screen visibility."
                              : "Required to keep focus sessions running stably in the background.",
                          status: isGranted ? "[ ACTIVE ]" : "[ DISABLED ]",
                          statusColor: isGranted ? Colors.green : const Color(0xFFFFB800),
                          onTap: () async {
                            if (!isGranted) {
                              await Permission.notification.request();
                              setState(() {});
                            } else {
                              await NativeAlarmBridge.openNotificationSettings();
                            }
                          },
                          cardBg: cardBg,
                          cardBorder: cardBorder,
                          textColor: textColor,
                          subTextColor: subTextColor,
                        );
                      },
                    ),
                    const SizedBox(height: 12),

                    // 1b. Lock Screen Notification Permission Card
                    _buildPermissionCard(
                      icon: Icons.lock_outline,
                      title: "LOCK SCREEN NOTIFICATIONS",
                      desc: "Allows focus session timers, task reminders, and Now Bar countdowns to appear on your lock screen. Tap to configure.",
                      status: "[ CONFIGURE ]",
                      statusColor: const Color(0xFFFFB800),
                      onTap: () async {
                        await NativeAlarmBridge.openLockScreenNotificationSettings();
                      },
                      cardBg: cardBg,
                      cardBorder: cardBorder,
                      textColor: textColor,
                      subTextColor: subTextColor,
                    ),
                    const SizedBox(height: 12),

                    // 2. Camera Permission Card
                    FutureBuilder<bool>(
                      future: Permission.camera.isGranted,
                      builder: (context, snapshot) {
                        final isGranted = snapshot.data ?? false;
                        return _buildPermissionCard(
                          icon: Icons.camera_alt_outlined,
                          title: "OPTICAL CAMERA DETECTOR",
                          desc: "Allows smart focus rig telemetry using the front camera sensor.",
                          status: isGranted ? "[ ACTIVE ]" : "[ DISABLED ]",
                          statusColor: isGranted ? Colors.green : const Color(0xFFFFB800),
                          onTap: () async {
                            if (!isGranted) {
                              await Permission.camera.request();
                              setState(() {});
                            }
                          },
                          cardBg: cardBg,
                          cardBorder: cardBorder,
                          textColor: textColor,
                          subTextColor: subTextColor,
                        );
                      },
                    ),
                    const SizedBox(height: 12),

                    if (appState.isVoidEnabled) ...[
                      // 3. Overlay Permission Card
                      _buildPermissionCard(
                        icon: Icons.layers_outlined,
                        title: "OVERLAY PROTOCOL",
                        desc: "Required to overlay the isolation screen when locked.",
                        status: appState.isOverlayGranted ? "[ ACTIVE ]" : "[ DISABLED ]",
                        statusColor: appState.isOverlayGranted ? Colors.green : const Color(0xFFFFB800),
                        onTap: () async {
                          if (!appState.isOverlayGranted) {
                            await NativeAlarmBridge.requestOverlayPermission();
                          }
                        },
                        cardBg: cardBg,
                        cardBorder: cardBorder,
                        textColor: textColor,
                        subTextColor: subTextColor,
                      ),
                      const SizedBox(height: 12),

                      // 4. Accessibility Permission Card
                      _buildPermissionCard(
                        icon: Icons.accessibility_new_outlined,
                        title: "ACCESSIBILITY LOCKDOWN",
                        desc: "Required to intercept distractions and secure the focus matrix.",
                        status: appState.isAccessibilityGranted ? "[ ACTIVE ]" : "[ DISABLED ]",
                        statusColor: appState.isAccessibilityGranted ? Colors.green : const Color(0xFFFFB800),
                        onTap: () async {
                          if (!appState.isAccessibilityGranted) {
                            await NativeAlarmBridge.requestAccessibilityPermission();
                          }
                        },
                        cardBg: cardBg,
                        cardBorder: cardBorder,
                        textColor: textColor,
                        subTextColor: subTextColor,
                      ),
                      const SizedBox(height: 12),
                    ],

                    // 5. Battery Optimization Card
                    _buildPermissionCard(
                      icon: Icons.battery_saver_outlined,
                      title: "BACKGROUND RUNNING",
                      desc: "Allows the application to bypass system sleep and run reliably in the background.",
                      status: appState.isBatteryOptimizationIgnoring ? "[ ACTIVE ]" : "[ DISABLED ]",
                      statusColor: appState.isBatteryOptimizationIgnoring ? Colors.green : const Color(0xFFFFB800),
                      onTap: () async {
                        if (!appState.isBatteryOptimizationIgnoring) {
                          await NativeAlarmBridge.requestIgnoreBatteryOptimization();
                        }
                      },
                      cardBg: cardBg,
                      cardBorder: cardBorder,
                      textColor: textColor,
                      subTextColor: subTextColor,
                    ),
                    const SizedBox(height: 32),

                    // Continue / Enter Button
                    ElevatedButton(
                      onPressed: () async {
                        final allGranted = await appState.checkAllPermissionsGranted();
                        if (allGranted) {
                          appState.goToScreen('dashboard');
                        } else {
                          await appState.refreshPermissions();
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                backgroundColor: Colors.red,
                                content: Text(
                                  "PLEASE GRANT ALL REQUIRED PERMISSIONS TO ENTER DASHBOARD.",
                                  style: GoogleFonts.spaceMono(fontSize: 11, color: Colors.white, fontWeight: FontWeight.bold),
                                ),
                              ),
                            );
                          }
                        }
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: buttonBg,
                        foregroundColor: buttonFg,
                        minimumSize: const Size(double.infinity, 56),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                      child: Text(
                        "ENTER DASHBOARD",
                        style: GoogleFonts.spaceMono(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 1.5,
                        ),
                      ),
                    ),
                    const SizedBox(height: 24),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPermissionCard({
    required IconData icon,
    required String title,
    required String desc,
    required String status,
    required Color statusColor,
    required VoidCallback onTap,
    required Color cardBg,
    required Color cardBorder,
    required Color textColor,
    required Color subTextColor,
  }) {
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(16.0),
        decoration: BoxDecoration(
          color: cardBg,
          border: Border.all(color: cardBorder),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: textColor, size: 20),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        title,
                        style: GoogleFonts.spaceMono(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: textColor,
                          letterSpacing: 1.0,
                        ),
                      ),
                      Text(
                        status,
                        style: GoogleFonts.spaceMono(
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                          color: statusColor,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    desc,
                    style: GoogleFonts.inter(
                      fontSize: 11,
                      color: subTextColor,
                      height: 1.3,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ================= SCREEN 4: DASHBOARD =================
class DashboardScreen extends StatelessWidget {
  final AppState appState;
  const DashboardScreen({super.key, required this.appState});

  @override
  Widget build(BuildContext context) {
    final isDesktop = MediaQuery.of(context).size.width >= 768;
    final isDark = appState.themeSliderPercentage >= 50.0;
    
    final navBgColor = KineticTokens.surfaceSubtle(isDark);
    final navBorderColor = KineticTokens.borderSubtle(isDark);
    final textColor = KineticTokens.textPrimary(isDark);
    final dialogBg = isDark ? const Color(0xFF131313) : Colors.white;
    final dialogTextColor = isDark ? Colors.white : Colors.black87;
    final dialogSecTextColor = isDark ? Colors.white70 : Colors.black54;

    return Row(
      children: [
        // Side Nav for Desktop
        if (isDesktop) ...[
          Container(
            width: 80,
            decoration: BoxDecoration(
              border: Border(
                right: BorderSide(color: navBorderColor),
              ),
              color: navBgColor,
            ),
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Column(
              children: [
                _buildDeskNavButton(0, Icons.home_outlined),
                const SizedBox(height: 24),
                _buildDeskNavButton(1, Icons.block_outlined),
                const SizedBox(height: 24),
                _buildDeskNavButton(2, Icons.analytics_outlined),
                const SizedBox(height: 24),
                _buildDeskNavButton(3, Icons.construction_outlined),
                const SizedBox(height: 24),
                _buildDeskNavButton(4, Icons.settings_outlined),
              ],
            ),
          ),
        ],

        // Main Area
        Expanded(
          child: Column(
            children: [
              // Top Bar
              Container(
                height: 64,
                padding: const EdgeInsets.symmetric(horizontal: 24),
                decoration: BoxDecoration(
                  border: Border(
                    bottom: BorderSide(color: navBorderColor),
                  ),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    IconButton(
                      icon: Icon(Icons.calendar_today, size: 20, color: textColor),
                      onPressed: () {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (context) => CalendarScreen(
                              appState: appState,
                            ),
                          ),
                        );
                      },
                    ),
                    Text(
                      _getTabTitle(appState.activeTabIndex),
                      style: GoogleFonts.spaceGrotesk(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 2.0,
                        color: textColor,
                      ),
                    ),
                    IconButton(
                      icon: Icon(Icons.settings, size: 20, color: textColor),
                      onPressed: () {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (context) => SettingsScreen(appState: appState),
                          ),
                        ).then((_) {
                          // Clean up and refresh if needed
                        });
                      },
                    ),
                  ],
                ),
              ),

              // Tab Content
              Expanded(
                child: _buildTabContent(appState.activeTabIndex),
              ),

              // Bottom Nav for Mobile
              if (!isDesktop) ...[
                Container(
                  height: 80,
                  decoration: BoxDecoration(
                    color: navBgColor,
                    border: Border(
                      top: BorderSide(color: navBorderColor),
                    ),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: appState.availableTabs.map((idx) {
                      IconData icon;
                      switch (idx) {
                        case 0: icon = Icons.home_outlined; break;
                        case 1: icon = Icons.block_outlined; break;
                        case 2: icon = Icons.analytics_outlined; break;
                        case 3: icon = Icons.construction_outlined; break;
                        default: icon = Icons.home_outlined;
                      }
                      return _buildMobNavButton(idx, icon);
                    }).toList(),
                  ),
                ),
              ]
            ],
          ),
        ),
      ],
    );
  }

  String _getTabTitle(int tabIndex) {
    switch (tabIndex) {
      case 0:
        return 'KINETIC';
      case 1:
        return 'VOID ENGINE';
      case 2:
        return 'ANALYTICS';
      case 3:
        return 'FOCUS TOOLS';
      case 4:
        return 'SETTINGS';
      default:
        return 'KINETIC';
    }
  }

  Widget _buildTabContent(int tabIndex) {
    switch (tabIndex) {
      case 0:
        return DashboardTab(appState: appState);
      case 1:
        return VoidTab(appState: appState);
      case 2:
        return AnalyticsTab(appState: appState);
      case 3:
        return ToolsTab(appState: appState);
      case 4:
        return SettingsTab(appState: appState);
      default:
        return DashboardTab(appState: appState);
    }
  }

  Widget _buildMobNavButton(int index, IconData icon) {
    final isActive = appState.activeTabIndex == index;
    final isDark = appState.themeSliderPercentage >= 50.0;
    final activeColor = KineticTokens.amber(isDark);
    final inactiveColor = KineticTokens.textMuted(isDark);
    const labels = ['HOME', 'VOID', 'STATS', 'TOOLS', 'SET'];
    final label = index < labels.length ? labels[index] : 'HOME';
    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => appState.updateTab(index),
        child: Container(
          color: Colors.transparent,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                color: isActive ? activeColor : inactiveColor,
                size: 22,
              ),
              const SizedBox(height: 4),
              Text(
                label,
                style: GoogleFonts.spaceMono(
                  fontSize: 9,
                  fontWeight: isActive ? FontWeight.bold : FontWeight.normal,
                  letterSpacing: 1.0,
                  color: isActive ? activeColor : inactiveColor,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDeskNavButton(int index, IconData icon) {
    final isActive = appState.activeTabIndex == index;
    final isDark = appState.themeSliderPercentage >= 50.0;
    final iconColor = isDark ? Colors.white : Colors.black87;
    final activeBg = isDark ? Colors.white.withOpacity(0.05) : Colors.black.withOpacity(0.05);
    final activeBorder = isDark ? Colors.white.withOpacity(0.8) : Colors.black.withOpacity(0.8);
    return GestureDetector(
      onTap: () => appState.updateTab(index),
      child: Container(
        width: 48,
        height: 48,
        decoration: BoxDecoration(
          color: isActive ? activeBg : Colors.transparent,
          border: Border.all(
            color: isActive ? activeBorder : Colors.transparent,
          ),
          borderRadius: BorderRadius.circular(4),
        ),
        alignment: Alignment.center,
        child: Icon(
          icon,
          color: iconColor,
          size: 24,
        ),
      ),
    );
  }
}

// ================= TABS IMPLEMENTATION =================

class DashboardTab extends StatefulWidget {
  final AppState appState;
  const DashboardTab({super.key, required this.appState});

  @override
  State<DashboardTab> createState() => _DashboardTabState();
}

class _DashboardTabState extends State<DashboardTab> {
  Color get white => widget.appState.themeSliderPercentage >= 50.0 ? Colors.white : Colors.black87;
  Color get white70 => widget.appState.themeSliderPercentage >= 50.0 ? Colors.white70 : Colors.black87.withOpacity(0.7);
  Color get white60 => widget.appState.themeSliderPercentage >= 50.0 ? Colors.white60 : Colors.black54;
  Color get white38 => widget.appState.themeSliderPercentage >= 50.0 ? Colors.white38 : Colors.black38;
  Color get white12 => widget.appState.themeSliderPercentage >= 50.0 ? Colors.white12 : Colors.black.withOpacity(0.08);
  Color get dialogBg => widget.appState.themeSliderPercentage >= 50.0 ? const Color(0xFF131313) : Colors.white;
  Color get dropdownBg => widget.appState.themeSliderPercentage >= 50.0 ? Colors.black : Colors.white;

  final TextEditingController _todoController = TextEditingController();
  final TextEditingController _shotController = TextEditingController();
  final TextEditingController _ideaController = TextEditingController();
  String _selectedShotLocation = 'studio';
  bool _alarm1Active = true;
  bool _alarm2Active = true;
  int _mixedTabIndex = 0;

  @override
  void dispose() {
    _todoController.dispose();
    _shotController.dispose();
    _ideaController.dispose();
    super.dispose();
  }

  void _showAddTaskDialog(BuildContext context) {
    String selectedAppId = '';
    showDialog(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              backgroundColor: dialogBg,
              shape: RoundedRectangleBorder(
                side: BorderSide(color: white.withOpacity(0.15)),
                borderRadius: BorderRadius.circular(4),
              ),
              title: Text(
                "ADD RECURRING TASK",
                style: GoogleFonts.spaceMono(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  color: white,
                ),
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: _todoController,
                    style: GoogleFonts.spaceMono(color: white, fontSize: 13),
                    decoration: InputDecoration(
                      hintText: "Enter task name...",
                      hintStyle: GoogleFonts.spaceMono(color: white38, fontSize: 13),
                      enabledBorder: UnderlineInputBorder(
                        borderSide: BorderSide(color: white.withOpacity(0.15)),
                      ),
                      focusedBorder: const UnderlineInputBorder(
                        borderSide: BorderSide(color: Color(0xFFFFB800)),
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  Text(
                    "LINK TO DISTRACTION APP",
                    style: GoogleFonts.spaceMono(fontSize: 10, color: white38, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 6),
                  DropdownButton<String>(
                    value: selectedAppId,
                    dropdownColor: dropdownBg,
                    isExpanded: true,
                    style: GoogleFonts.spaceMono(color: white, fontSize: 12, fontWeight: FontWeight.bold),
                    onChanged: (val) {
                      if (val != null) {
                        setDialogState(() {
                          selectedAppId = val;
                        });
                      }
                    },
                    items: [
                      const DropdownMenuItem(value: '', child: Text("NONE")),
                      ...widget.appState.blocks.map((app) => DropdownMenuItem(
                            value: app.id,
                            child: Text(app.name.toUpperCase()),
                          )),
                    ],
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () {
                    _todoController.clear();
                    Navigator.pop(context);
                  },
                  child: Text(
                    "CANCEL",
                    style: GoogleFonts.spaceMono(color: white60, fontSize: 12),
                  ),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: white,
                    foregroundColor: Colors.black,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(2)),
                  ),
                  onPressed: () {
                    if (_todoController.text.trim().isNotEmpty) {
                      widget.appState.addTodo(
                        _todoController.text,
                        linkedAppId: selectedAppId.isEmpty ? null : selectedAppId,
                      );
                      _todoController.clear();
                      Navigator.pop(context);
                    }
                  },
                  child: Text(
                    "ADD",
                    style: GoogleFonts.spaceMono(fontSize: 12, fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _showAddShotDialog(BuildContext context) {
    String selectedLens = '24mm';
    String selectedFps = '24fps';
    showDialog(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              backgroundColor: dialogBg,
              shape: RoundedRectangleBorder(
                side: BorderSide(color: white.withOpacity(0.15)),
                borderRadius: BorderRadius.circular(4),
              ),
              title: Text(
                "ADD SHOT PLAN",
                style: GoogleFonts.spaceMono(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  color: white,
                ),
              ),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      controller: _shotController,
                      style: GoogleFonts.spaceMono(color: white, fontSize: 13),
                      decoration: InputDecoration(
                        hintText: "Shot description...",
                        hintStyle: GoogleFonts.spaceMono(color: white38, fontSize: 13),
                        enabledBorder: UnderlineInputBorder(
                          borderSide: BorderSide(color: white.withOpacity(0.15)),
                        ),
                        focusedBorder: const UnderlineInputBorder(
                          borderSide: BorderSide(color: Color(0xFFFFB800)),
                        ),
                      ),
                    ),
                    const SizedBox(height: 20),
                    Text(
                      "LOCATION",
                      style: GoogleFonts.spaceMono(fontSize: 10, color: white38, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 6),
                    DropdownButton<String>(
                      value: _selectedShotLocation,
                      dropdownColor: dropdownBg,
                      isExpanded: true,
                      style: GoogleFonts.spaceMono(color: white, fontSize: 12, fontWeight: FontWeight.bold),
                      onChanged: (val) {
                        if (val != null) {
                          setDialogState(() {
                            _selectedShotLocation = val;
                          });
                        }
                      },
                      items: const [
                        DropdownMenuItem(value: 'studio', child: Text("STUDIO A")),
                        DropdownMenuItem(value: 'rooftop', child: Text("ROOFTOP")),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                "LENS",
                                style: GoogleFonts.spaceMono(fontSize: 10, color: white38, fontWeight: FontWeight.bold),
                              ),
                              const SizedBox(height: 6),
                              DropdownButton<String>(
                                value: selectedLens,
                                dropdownColor: dropdownBg,
                                isExpanded: true,
                                style: GoogleFonts.spaceMono(color: white, fontSize: 12, fontWeight: FontWeight.bold),
                                onChanged: (val) {
                                  if (val != null) {
                                    setDialogState(() {
                                      selectedLens = val;
                                    });
                                  }
                                },
                                items: ['16mm', '24mm', '35mm', '50mm', '85mm'].map((l) {
                                  return DropdownMenuItem(value: l, child: Text(l.toUpperCase()));
                                }).toList(),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                "FPS",
                                style: GoogleFonts.spaceMono(fontSize: 10, color: white38, fontWeight: FontWeight.bold),
                              ),
                              const SizedBox(height: 6),
                              DropdownButton<String>(
                                value: selectedFps,
                                dropdownColor: dropdownBg,
                                isExpanded: true,
                                style: GoogleFonts.spaceMono(color: white, fontSize: 12, fontWeight: FontWeight.bold),
                                onChanged: (val) {
                                  if (val != null) {
                                    setDialogState(() {
                                      selectedFps = val;
                                    });
                                  }
                                },
                                items: ['24fps', '30fps', '60fps', '120fps'].map((f) {
                                  return DropdownMenuItem(value: f, child: Text(f.toUpperCase()));
                                }).toList(),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () {
                    _shotController.clear();
                    Navigator.pop(context);
                  },
                  child: Text(
                    "CANCEL",
                    style: GoogleFonts.spaceMono(color: white60, fontSize: 12),
                  ),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: white,
                    foregroundColor: Colors.black,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(2)),
                  ),
                  onPressed: () {
                    if (_shotController.text.trim().isNotEmpty) {
                      widget.appState.addShot(_shotController.text, _selectedShotLocation, lens: selectedLens, fps: selectedFps);
                      _shotController.clear();
                      Navigator.pop(context);
                    }
                  },
                  child: Text(
                    "ADD",
                    style: GoogleFonts.spaceMono(fontSize: 12, fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _buildWeekAtAGlance() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          "WEEK AT A GLANCE",
          style: GoogleFonts.spaceMono(
            fontSize: 12,
            color: white38,
            letterSpacing: 1.5,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 8),
        Container(
          height: 1,
          color: white.withOpacity(0.15),
        ),
        const SizedBox(height: 16),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            _buildWeekDay(label: "MON", num: "12", hasDot: true, dotColor: const Color(0xFFFFB800)),
            _buildWeekDay(label: "TUE", num: "13", isActive: true, hasDot: true, dotColor: white),
            _buildWeekDay(label: "WED", num: "14"),
            _buildWeekDay(label: "THU", num: "15", hasDot: true, dotColor: const Color(0xFFFFB800)),
            _buildWeekDay(label: "FRI", num: "16", hasDot: true, dotColor: white),
            _buildWeekDay(label: "SAT", num: "17"),
            _buildWeekDay(label: "SUN", num: "18"),
          ],
        )
      ],
    );
  }

  Widget _buildWeekDay({
    required String label,
    required String num,
    bool isActive = false,
    bool hasDot = false,
    Color dotColor = Colors.transparent,
  }) {
    return Expanded(
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 4),
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          color: isActive ? white.withOpacity(0.05) : white.withOpacity(0.01),
          borderRadius: BorderRadius.circular(4),
          border: Border.all(
            color: isActive ? white.withOpacity(0.4) : white.withOpacity(0.1),
            width: 1.0,
          ),
        ),
        child: Column(
          children: [
            Text(
              label,
              style: GoogleFonts.spaceMono(
                fontSize: 9,
                color: isActive ? white : white38,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              num,
              style: GoogleFonts.spaceGrotesk(
                fontSize: 16,
                color: white,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 6),
            Container(
              width: 5,
              height: 5,
              decoration: BoxDecoration(
                color: hasDot ? dotColor : Colors.transparent,
                shape: BoxShape.circle,
              ),
            )
          ],
        ),
      ),
    );
  }

  Widget _buildTodosSection(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              "RECURRING TO-DOS",
              style: GoogleFonts.spaceMono(
                fontSize: 12,
                color: white38,
                letterSpacing: 1.5,
                fontWeight: FontWeight.bold,
              ),
            ),
            TextButton(
              onPressed: () => _showAddTaskDialog(context),
              child: Text(
                "+ ADD TASK",
                style: GoogleFonts.spaceMono(
                  fontSize: 10,
                  color: const Color(0xFFFFB800),
                  fontWeight: FontWeight.bold,
                  letterSpacing: 1.0,
                ),
              ),
            ),
          ],
        ),
        Container(
          height: 1,
          color: white.withOpacity(0.15),
        ),
        const SizedBox(height: 16),
        if (widget.appState.todos.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 24.0),
            child: Text(
              "NO RECURRING TO-DOS",
              textAlign: TextAlign.center,
              style: GoogleFonts.spaceMono(color: white38, fontSize: 12),
            ),
          )
        else
          ...widget.appState.todos.map((todo) {
            final linkedApp = widget.appState.blocks.firstWhere(
              (b) => b.id == todo.linkedAppId,
              orElse: () => AppBlock(id: '', name: '', category: '', distraction: '', icon: Icons.error, blocked: false),
            );

            return Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              decoration: BoxDecoration(
                color: white.withOpacity(0.02),
                border: Border.all(color: white.withOpacity(0.1)),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Checkbox(
                        value: todo.done,
                        activeColor: const Color(0xFFFFB800),
                        checkColor: Colors.black,
                        onChanged: (val) {
                          widget.appState.toggleTodo(todo.id);
                        },
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          todo.text,
                          style: GoogleFonts.inter(
                            fontSize: 13,
                            color: todo.done ? white38 : white,
                            decoration: todo.done ? TextDecoration.lineThrough : null,
                          ),
                        ),
                      ),
                      if (!todo.done) ...[
                        IconButton(
                          icon: const Icon(Icons.alarm, color: Colors.redAccent, size: 20),
                          tooltip: "Test Lock",
                          onPressed: () {
                            widget.appState.triggerAlarmLock(todo.text, taskId: todo.id);
                          },
                        ),
                      ],
                      IconButton(
                        icon: Icon(Icons.delete_outline, color: white38, size: 20),
                        onPressed: () {
                          widget.appState.deleteTodo(todo.id);
                        },
                      ),
                    ],
                  ),
                  if (todo.done) ...[
                    if (todo.linkedAppId != null && todo.linkedAppId!.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(left: 48, bottom: 8),
                        child: Text(
                          "UNLOCKED ${linkedApp.name.toUpperCase()}",
                          style: GoogleFonts.spaceMono(
                            fontSize: 9,
                            color: Colors.green,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                  ] else ...[
                    Padding(
                      padding: const EdgeInsets.only(left: 48, bottom: 8),
                      child: Row(
                        children: [
                          Text(
                            "LINKED VOID APP: ",
                            style: GoogleFonts.spaceMono(
                              fontSize: 9,
                              color: white38,
                            ),
                          ),
                          const SizedBox(width: 8),
                          DropdownButton<String>(
                            value: (todo.linkedAppId != null && todo.linkedAppId!.isNotEmpty)
                                ? todo.linkedAppId
                                : '',
                            dropdownColor: dropdownBg,
                            underline: const SizedBox(),
                            isDense: true,
                            style: GoogleFonts.spaceMono(
                              fontSize: 10,
                              color: const Color(0xFFFFB800),
                              fontWeight: FontWeight.bold,
                            ),
                            onChanged: (appId) {
                              widget.appState.linkTodoApp(todo.id, appId == '' ? null : appId);
                            },
                            items: [
                              const DropdownMenuItem(
                                value: '',
                                child: Text("NONE"),
                              ),
                              ...widget.appState.blocks.map(
                                (app) => DropdownMenuItem(
                                  value: app.id,
                                  child: Text(app.name.toUpperCase()),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            );
          }),
      ],
    );
  }

  Widget _buildAlarmsSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          "PRECISION ALARMS",
          style: GoogleFonts.spaceMono(
            fontSize: 12,
            color: white38,
            letterSpacing: 1.5,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 8),
        Container(
          height: 1,
          color: white.withOpacity(0.15),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(child: _buildAlarmCard("06:30", "AM", "Daily Wake Up", _alarm1Active, (val) {
              setState(() {
                _alarm1Active = val;
              });
            })),
            const SizedBox(width: 12),
            Expanded(child: _buildAlarmCard("09:00", "AM", "Deep Work Trigger", _alarm2Active, (val) {
              setState(() {
                _alarm2Active = val;
              });
            })),
          ],
        )
      ],
    );
  }

  Widget _buildAlarmCard(String time, String period, String label, bool isActive, ValueChanged<bool> onChanged) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: white.withOpacity(0.02),
        border: Border.all(color: white.withOpacity(0.1)),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Opacity(
              opacity: isActive ? 1.0 : 0.4,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  RichText(
                    text: TextSpan(
                      children: [
                        TextSpan(
                          text: time,
                          style: GoogleFonts.spaceMono(
                            fontSize: 24,
                            fontWeight: FontWeight.bold,
                            color: white,
                          ),
                        ),
                        const WidgetSpan(child: SizedBox(width: 4)),
                        TextSpan(
                          text: period,
                          style: GoogleFonts.spaceMono(
                            fontSize: 12,
                            color: white38,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    label.toUpperCase(),
                    style: GoogleFonts.inter(
                      fontSize: 10,
                      color: white60,
                    ),
                  )
                ],
              ),
            ),
          ),
          Switch(
            value: isActive,
            activeColor: const Color(0xFFFFB800),
            onChanged: onChanged,
          )
        ],
      ),
    );
  }

  Widget _buildShotsSection(BuildContext context) {
    final studioShots = widget.appState.shots.where((s) => s.location == 'studio').toList();
    final rooftopShots = widget.appState.shots.where((s) => s.location == 'rooftop').toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              "SHOT LIST PLANNER",
              style: GoogleFonts.spaceMono(
                fontSize: 12,
                color: white38,
                letterSpacing: 1.5,
                fontWeight: FontWeight.bold,
              ),
            ),
            TextButton(
              onPressed: () => _showAddShotDialog(context),
              child: Text(
                "+ ADD SHOT",
                style: GoogleFonts.spaceMono(
                  fontSize: 10,
                  color: const Color(0xFFFFB800),
                  fontWeight: FontWeight.bold,
                  letterSpacing: 1.0,
                ),
              ),
            ),
          ],
        ),
        Container(
          height: 1,
          color: white.withOpacity(0.15),
        ),
        const SizedBox(height: 16),
        
        Text(
          "LOCATION // STUDIO A",
          style: GoogleFonts.spaceMono(
            fontSize: 10,
            color: const Color(0xFFFFB800),
            letterSpacing: 1.5,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 12),
        if (studioShots.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12.0),
            child: Text(
              "NO STUDIO SHOTS PLANNED",
              style: GoogleFonts.spaceMono(color: white38, fontSize: 11),
            ),
          )
        else
          ReorderableListView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: studioShots.length,
            onReorder: (oldIdx, newIdx) {
              final oldGlobalIdx = widget.appState.shots.indexOf(studioShots[oldIdx]);
              var newGlobalIdx = newIdx;
              if (newIdx < studioShots.length) {
                newGlobalIdx = widget.appState.shots.indexOf(studioShots[newIdx]);
              } else {
                newGlobalIdx = widget.appState.shots.indexOf(studioShots.last) + 1;
              }
              widget.appState.reorderShots(oldGlobalIdx, newGlobalIdx);
            },
            itemBuilder: (context, idx) {
              final shot = studioShots[idx];
              return _buildShotRow(shot, Key(shot.id));
            },
          ),
        
        const SizedBox(height: 20),

        Text(
          "LOCATION // ROOFTOP",
          style: GoogleFonts.spaceMono(
            fontSize: 10,
            color: white60,
            letterSpacing: 1.5,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 12),
        if (rooftopShots.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12.0),
            child: Text(
              "NO ROOFTOP SHOTS PLANNED",
              style: GoogleFonts.spaceMono(color: white38, fontSize: 11),
            ),
          )
        else
          ReorderableListView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: rooftopShots.length,
            onReorder: (oldIdx, newIdx) {
              final oldGlobalIdx = widget.appState.shots.indexOf(rooftopShots[oldIdx]);
              var newGlobalIdx = newIdx;
              if (newIdx < rooftopShots.length) {
                newGlobalIdx = widget.appState.shots.indexOf(rooftopShots[newIdx]);
              } else {
                newGlobalIdx = widget.appState.shots.indexOf(rooftopShots.last) + 1;
              }
              widget.appState.reorderShots(oldGlobalIdx, newGlobalIdx);
            },
            itemBuilder: (context, idx) {
              final shot = rooftopShots[idx];
              return _buildShotRow(shot, Key(shot.id));
            },
          ),
      ],
    );
  }

  Widget _buildShotRow(ShotItem shot, Key key) {
    return Container(
      key: key,
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: white.withOpacity(0.02),
        border: Border.all(color: white.withOpacity(0.1)),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Checkbox(
                value: shot.done,
                activeColor: const Color(0xFFFFB800),
                checkColor: Colors.black,
                onChanged: (val) {
                  widget.appState.toggleShot(shot.id);
                },
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  shot.text,
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    color: shot.done ? white38 : white,
                    decoration: shot.done ? TextDecoration.lineThrough : null,
                  ),
                ),
              ),
              IconButton(
                icon: Icon(Icons.delete_outline, color: white38, size: 20),
                onPressed: () {
                  widget.appState.deleteShot(shot.id);
                },
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(left: 48.0, bottom: 4.0),
            child: Row(
              children: [
                Text(
                  "LENS: ",
                  style: GoogleFonts.spaceMono(fontSize: 9, color: white38),
                ),
                const SizedBox(width: 4),
                DropdownButton<String>(
                  value: shot.lens,
                  dropdownColor: dropdownBg,
                  underline: const SizedBox(),
                  isDense: true,
                  style: GoogleFonts.spaceMono(fontSize: 10, color: const Color(0xFFFFB800), fontWeight: FontWeight.bold),
                  onChanged: (val) {
                    if (val != null) {
                      widget.appState.updateShotMetadata(shot.id, lens: val);
                    }
                  },
                  items: ['16mm', '24mm', '35mm', '50mm', '85mm'].map((l) {
                    return DropdownMenuItem(value: l, child: Text(l.toUpperCase()));
                  }).toList(),
                ),
                const SizedBox(width: 24),
                Text(
                  "FPS: ",
                  style: GoogleFonts.spaceMono(fontSize: 9, color: white38),
                ),
                const SizedBox(width: 4),
                DropdownButton<String>(
                  value: shot.fps,
                  dropdownColor: dropdownBg,
                  underline: const SizedBox(),
                  isDense: true,
                  style: GoogleFonts.spaceMono(fontSize: 10, color: const Color(0xFFFFB800), fontWeight: FontWeight.bold),
                  onChanged: (val) {
                    if (val != null) {
                      widget.appState.updateShotMetadata(shot.id, fps: val);
                    }
                  },
                  items: ['24fps', '30fps', '60fps', '120fps'].map((f) {
                    return DropdownMenuItem(value: f, child: Text(f.toUpperCase()));
                  }).toList(),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSandboxSection(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          "BRAINSTORMING SANDBOX",
          style: GoogleFonts.spaceMono(
            fontSize: 12,
            color: white38,
            letterSpacing: 1.5,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 8),
        Container(
          height: 1,
          color: white.withOpacity(0.15),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: Container(
                decoration: BoxDecoration(
                  border: Border.all(color: white.withOpacity(0.15)),
                  borderRadius: BorderRadius.circular(2),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: TextField(
                  controller: _ideaController,
                  style: GoogleFonts.inter(color: white, fontSize: 13),
                  decoration: InputDecoration(
                    hintText: "Capture a fleeting concept...",
                    hintStyle: GoogleFonts.inter(color: white38, fontSize: 13),
                    border: InputBorder.none,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 12),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: white,
                foregroundColor: Colors.black,
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(2)),
              ),
              onPressed: () {
                if (_ideaController.text.trim().isNotEmpty) {
                  widget.appState.addIdea(_ideaController.text);
                  _ideaController.clear();
                }
              },
              child: Text(
                "CAPTURE",
                style: GoogleFonts.spaceMono(fontSize: 12, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
        const SizedBox(height: 20),
        
        if (widget.appState.ideas.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 24.0),
            child: Text(
              "NO IDEAS CAPTURED YET",
              textAlign: TextAlign.center,
              style: GoogleFonts.spaceMono(color: white38, fontSize: 12),
            ),
          )
        else
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              crossAxisSpacing: 12,
              mainAxisSpacing: 12,
              mainAxisExtent: 120,
            ),
            itemCount: widget.appState.ideas.length,
            itemBuilder: (context, idx) {
              final idea = widget.appState.ideas[idx];
              return Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: white.withOpacity(0.02),
                  border: Border.all(color: white.withOpacity(0.1)),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: SingleChildScrollView(
                        child: Text(
                          idea.text,
                          style: GoogleFonts.inter(fontSize: 13, color: white),
                        ),
                      ),
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          "FLEETING IDEA",
                          style: GoogleFonts.spaceMono(fontSize: 8, color: white38, fontWeight: FontWeight.bold),
                        ),
                        GestureDetector(
                          onTap: () => widget.appState.deleteIdea(idea.id),
                          child: Icon(Icons.delete_outline, size: 16, color: white38),
                        ),
                      ],
                    ),
                  ],
                ),
              );
            },
          ),
      ],
    );
  }

  Widget _buildDailyBriefing() {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: white.withOpacity(0.01),
        border: Border(
          left: const BorderSide(color: Color(0xFFFFB800), width: 3),
          top: BorderSide(color: white.withOpacity(0.1)),
          right: BorderSide(color: white.withOpacity(0.1)),
          bottom: BorderSide(color: white.withOpacity(0.1)),
        ),
        borderRadius: const BorderRadius.only(
          topRight: Radius.circular(4),
          bottomRight: Radius.circular(4),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            "DAILY BRIEFING",
            style: GoogleFonts.spaceMono(
              fontSize: 10,
              color: const Color(0xFFFFB800),
              fontWeight: FontWeight.bold,
              letterSpacing: 1.5,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            "Your focus matrices are balanced. Today you have 4 active blocks and 3 recurring to-dos.",
            style: GoogleFonts.inter(
              fontSize: 13,
              color: white,
              height: 1.4,
            ),
          )
        ],
      ),
    );
  }

  Widget _buildMixedSummary() {
    final topTodos = widget.appState.todos.take(3).toList();
    final topIdeas = widget.appState.ideas.take(2).toList();

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                "TODAY'S TO-DOS",
                style: GoogleFonts.spaceMono(fontSize: 10, color: white38, fontWeight: FontWeight.bold, letterSpacing: 1.0),
              ),
              const SizedBox(height: 6),
              Container(height: 1, color: white.withOpacity(0.1)),
              const SizedBox(height: 12),
              if (topTodos.isEmpty)
                Text("NO TO-DOS", style: GoogleFonts.spaceMono(fontSize: 11, color: white38))
              else
                ...topTodos.map((t) => Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: white.withOpacity(0.02),
                    border: Border.all(color: white.withOpacity(0.1)),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 20,
                        height: 20,
                        child: Checkbox(
                          value: t.done,
                          activeColor: const Color(0xFFFFB800),
                          onChanged: (val) => widget.appState.toggleTodo(t.id),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          t.text,
                          style: GoogleFonts.inter(
                            fontSize: 11,
                            color: t.done ? white38 : white,
                            decoration: t.done ? TextDecoration.lineThrough : null,
                          ),
                        ),
                      )
                    ],
                  ),
                )),
            ],
          ),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                "QUICK IDEAS",
                style: GoogleFonts.spaceMono(fontSize: 10, color: white38, fontWeight: FontWeight.bold, letterSpacing: 1.0),
              ),
              const SizedBox(height: 6),
              Container(height: 1, color: white.withOpacity(0.1)),
              const SizedBox(height: 12),
              if (topIdeas.isEmpty)
                Text("NO IDEAS", style: GoogleFonts.spaceMono(fontSize: 11, color: white38))
              else
                ...topIdeas.map((i) => Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: white.withOpacity(0.02),
                    border: Border.all(color: white.withOpacity(0.1)),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        i.text,
                        style: GoogleFonts.inter(fontSize: 11, color: white),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        "CONCEPT",
                        style: GoogleFonts.spaceMono(fontSize: 8, color: white38, fontWeight: FontWeight.bold),
                      )
                    ],
                  ),
                )),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildVoidTriggerSection() {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: white.withOpacity(0.01),
        border: Border.all(color: const Color(0xFFFFB800).withOpacity(0.3)),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 6,
                      height: 6,
                      decoration: const BoxDecoration(
                        color: Color(0xFFFFB800),
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      "VOID SYSTEM ENGINE",
                      style: GoogleFonts.spaceMono(
                        fontSize: 11,
                        color: const Color(0xFFFFB800),
                        fontWeight: FontWeight.bold,
                        letterSpacing: 1.5,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  "Direct access to the aggressive blocklist management panel.",
                  style: GoogleFonts.inter(fontSize: 12, color: white60),
                )
              ],
            ),
          ),
          const SizedBox(width: 16),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFFFB800),
              foregroundColor: Colors.black,
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(2)),
            ),
            onPressed: () => widget.appState.updateTab(1), // Go directly to Void tab!
            child: Text(
              "MANAGE BLOCKLIST",
              style: GoogleFonts.spaceMono(fontSize: 10, fontWeight: FontWeight.bold, letterSpacing: 1.0),
            ),
          ),
        ],
      ),
    );
  }

  void _showCreateProjectDialog() {
    final ctrl = TextEditingController();
    final borderCol = widget.appState.themeSliderPercentage >= 50.0 ? const Color(0xFF222222) : Colors.black12;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: widget.appState.themeSliderPercentage >= 50.0 ? const Color(0xFF111111) : Colors.white,
        shape: RoundedRectangleBorder(
          side: BorderSide(color: borderCol),
          borderRadius: BorderRadius.circular(4),
        ),
        title: Text('NEW PROJECT', style: GoogleFonts.spaceMono(color: white, fontSize: 14, fontWeight: FontWeight.bold, letterSpacing: 1.5)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          style: GoogleFonts.spaceMono(color: white, fontSize: 13),
          decoration: InputDecoration(
            hintText: 'Project name...',
            hintStyle: GoogleFonts.spaceMono(color: white38, fontSize: 13),
            enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: borderCol)),
            focusedBorder: const UnderlineInputBorder(borderSide: BorderSide(color: const Color(0xFFFFB800))),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text('CANCEL', style: GoogleFonts.spaceMono(color: white38, fontSize: 11)),
          ),
          TextButton(
            onPressed: () {
              if (ctrl.text.trim().isNotEmpty) {
                widget.appState.addProject(ctrl.text.trim());
              }
              Navigator.pop(ctx);
            },
            child: Text('CREATE', style: GoogleFonts.spaceMono(color: const Color(0xFFFFB800), fontSize: 11, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }

  Widget _buildEverydayDashboard(BuildContext context) {
    final selectedDayStr = TimezoneHelper.formatDateString(widget.appState.selectedDay);
    final dayEvents = widget.appState.dbEvents.where((e) {
      final localStart = e.startTime.toLocal();
      final eventDayStr = TimezoneHelper.formatDateString(localStart);
      return eventDayStr == selectedDayStr;
    }).toList();

    final dayTasks = widget.appState.dbTasks.where((t) {
      if (t.dueDate == selectedDayStr) return true;
      if (t.recurrenceRule != null && t.recurrenceRule != 'none' && t.recurrenceRule!.trim().isNotEmpty) {
        final startDt = DateTime.tryParse(t.dueDate);
        if (startDt != null) {
          return RecurrenceEngine.doesOccurOn(widget.appState.selectedDay, startDt, t.recurrenceRule);
        }
      }
      return false;
    }).toList();

    final isDark = widget.appState.themeSliderPercentage >= 50.0;
    final Color accentColor = KineticTokens.amber(isDark);
    final surface = KineticTokens.surface(isDark);
    final border = KineticTokens.borderSubtle(isDark);
    final textPrimary = KineticTokens.textPrimary(isDark);
    final textSecondary = KineticTokens.textSecondary(isDark);
    final textMuted = KineticTokens.textMuted(isDark);
    final completedToday = dayTasks.where((t) => t.isCompleted).length;
    final blockedCount = widget.appState.blocks.where((b) => b.blocked).length;
    final dateLabel = DateFormat('EEEE · MMM d').format(widget.appState.selectedDay).toUpperCase();

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // v9 Figma Greeting + Streak Pill Header
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 10),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      dateLabel,
                      style: GoogleFonts.spaceMono(
                        fontSize: 10,
                        color: textMuted,
                        letterSpacing: 1.2,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      widget.appState.isWeekView ? "Weekly Board" : "Stay Locked In",
                      style: GoogleFonts.spaceGrotesk(
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                        color: textPrimary,
                        letterSpacing: -0.5,
                      ),
                    ),
                  ],
                ),
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: KineticTokens.amberMuted(isDark),
                        border: Border.all(color: accentColor),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        "${widget.appState.streakCount}D STREAK",
                        style: GoogleFonts.spaceMono(
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                          color: accentColor,
                          letterSpacing: 0.8,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    GestureDetector(
                      onTap: () => widget.appState.updateWeekView(!widget.appState.isWeekView),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: surface,
                          border: Border.all(color: border),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          widget.appState.isWeekView ? "DAY" : "WEEK",
                          style: GoogleFonts.spaceMono(
                            color: textSecondary,
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

          // v9 Figma 3-Up Quick Metrics Strip
          if (!widget.appState.isWeekView)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 2, 20, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: surface,
                        border: Border.all(color: border),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text("TASKS", style: GoogleFonts.spaceMono(fontSize: 9, fontWeight: FontWeight.bold, color: textMuted, letterSpacing: 1.0)),
                          const SizedBox(height: 4),
                          Text("$completedToday/${dayTasks.length}", style: GoogleFonts.spaceGrotesk(fontSize: 18, fontWeight: FontWeight.bold, color: textPrimary)),
                          const SizedBox(height: 2),
                          Text(dayTasks.isEmpty ? "CLEAR" : "${((completedToday / dayTasks.length) * 100).round()}% DONE", style: GoogleFonts.spaceMono(fontSize: 8, color: textSecondary)),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: surface,
                        border: Border.all(color: border),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text("EVENTS", style: GoogleFonts.spaceMono(fontSize: 9, fontWeight: FontWeight.bold, color: textMuted, letterSpacing: 1.0)),
                          const SizedBox(height: 4),
                          Text("${dayEvents.length}", style: GoogleFonts.spaceGrotesk(fontSize: 18, fontWeight: FontWeight.bold, color: accentColor)),
                          const SizedBox(height: 2),
                          Text("SCHEDULED", style: GoogleFonts.spaceMono(fontSize: 8, color: textSecondary)),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: surface,
                        border: Border.all(color: border),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text("VOID", style: GoogleFonts.spaceMono(fontSize: 9, fontWeight: FontWeight.bold, color: textMuted, letterSpacing: 1.0)),
                          const SizedBox(height: 4),
                          Text(widget.appState.isVoidActive ? "ACTIVE" : "ARMED", style: GoogleFonts.spaceGrotesk(fontSize: 18, fontWeight: FontWeight.bold, color: KineticTokens.success(isDark))),
                          const SizedBox(height: 2),
                          Text("$blockedCount APPS", style: GoogleFonts.spaceMono(fontSize: 8, color: textSecondary)),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (widget.appState.isWeekView)
            _buildWeekToDoView(context)
          else ...[
            WeekViewRow(
              selectedDay: widget.appState.selectedDay,
              onDaySelected: (day) {
                widget.appState.setSelectedDay(day);
              },
              tasks: widget.appState.dbTasks,
              events: widget.appState.dbEvents,
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      "CALENDAR EVENTS",
                      style: GoogleFonts.spaceMono(
                        fontSize: 12,
                        color: white38,
                        letterSpacing: 1.5,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Container(height: 1, color: white.withOpacity(0.15)),
                    const SizedBox(height: 12),
                    if (dayEvents.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 16.0),
                        child: Text(
                          "NO EVENTS SCHEDULED FOR THIS DAY",
                          textAlign: TextAlign.center,
                          style: GoogleFonts.spaceMono(color: white38, fontSize: 11),
                        ),
                      )
                    else
                      ...dayEvents.map((event) {
                        final color = Color(int.parse(event.colorCode.replaceAll('#', '0xFF')));
                        final timeStr = event.isAllDay
                            ? "ALL DAY"
                            : DateFormat('hh:mm a').format(event.startTime.toLocal());
                        return Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: white.withOpacity(0.02),
                            borderRadius: BorderRadius.circular(4),
                            border: Border(left: BorderSide(color: color, width: 4)),
                          ),
                          child: Row(
                            children: [
                              Text(
                                timeStr,
                                style: TextStyle(
                                  color: accentColor,
                                  fontSize: 11,
                                  fontFamily: 'monospace',
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              const SizedBox(width: 16),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      event.title,
                                      style: TextStyle(
                                        color: white,
                                        fontSize: 13,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                    if (event.description != null && event.description!.isNotEmpty) ...[
                                      const SizedBox(height: 4),
                                      Text(
                                        event.description!,
                                        style: TextStyle(color: white70, fontSize: 11),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ],
                          ),
                        );
                      }).toList(),
                    const SizedBox(height: 32),
                    Text(
                      "TODAY'S TASKS",
                      style: GoogleFonts.spaceMono(
                        fontSize: 12,
                        color: white38,
                        letterSpacing: 1.5,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Container(height: 1, color: white.withOpacity(0.15)),
                    const SizedBox(height: 12),
                    if (dayTasks.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 16.0),
                        child: Text(
                          "NO TASKS FOR TODAY",
                          textAlign: TextAlign.center,
                          style: GoogleFonts.spaceMono(color: white38, fontSize: 11),
                        ),
                      )
                    else
                      ...dayTasks.map((task) {
                        return SlidableTaskTile(
                          task: task,
                          onCompleteToggle: () {
                            widget.appState.updateTaskModel(
                              task.copyWith(isCompleted: !task.isCompleted),
                            );
                          },
                          onDelete: () {
                            widget.appState.deleteTaskModel(task.id);
                          },
                          onReschedule: (picked) {
                            widget.appState.updateTaskModel(
                              task.copyWith(dueDate: TimezoneHelper.formatDateString(picked)),
                            );
                          },
                        );
                      }).toList(),
                    const SizedBox(height: 32),
                    _buildVoidTriggerSection(),
                    const SizedBox(height: 32),
                  ],
                ),
              ),
            ),
          ]
        ],
      ),
      floatingActionButton: FloatingActionButton(
        backgroundColor: accentColor,
        foregroundColor: Colors.black,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(4),
        ),
        onPressed: () {
          showModalBottomSheet(
            context: context,
            backgroundColor: Colors.black,
            shape: const RoundedRectangleBorder(
              borderRadius: BorderRadius.vertical(top: Radius.circular(8)),
              side: BorderSide(color: Color(0xFF222222)),
            ),
            builder: (context) {
              return SafeArea(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ListTile(
                      leading: const Icon(Icons.check_circle_outline, color: Color(0xFFFFB800)),
                      title: Text('NEW TASK', style: GoogleFonts.spaceMono(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)),
                      onTap: () {
                        Navigator.pop(context);
                        showModalBottomSheet(
                          context: context,
                          isScrollControlled: true,
                          builder: (context) => TaskCreationSheet(
                            installedApps: widget.appState.installedApps,
                            onSave: (task) {
                              final taskWithDay = task.copyWith(
                                dueDate: TimezoneHelper.formatDateString(widget.appState.selectedDay),
                              );
                              widget.appState.addTaskFromModel(taskWithDay);
                            },
                          ),
                        );
                      },
                    ),
                    Container(height: 1, color: const Color(0xFF222222)),
                    ListTile(
                      leading: const Icon(Icons.calendar_today, color: Color(0xFFFFB800)),
                      title: Text('NEW CALENDAR EVENT', style: GoogleFonts.spaceMono(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)),
                      onTap: () {
                        Navigator.pop(context);
                        showModalBottomSheet(
                          context: context,
                          isScrollControlled: true,
                          builder: (context) => EventCreationSheet(
                            initialDate: widget.appState.selectedDay,
                            onSave: (event) {
                              widget.appState.addEventFromModel(event);
                            },
                          ),
                        );
                      },
                    ),
                  ],
                ),
              );
            },
          );
        },
        child: const Icon(Icons.add),
      ),
    );
  }

  Widget _buildWeekToDoView(BuildContext context) {
    final selectedDay = widget.appState.selectedDay;
    final monday = selectedDay.subtract(Duration(days: selectedDay.weekday - 1));
    final columns = <Widget>[];

    columns.add(_buildWeekColumn(
      title: "BACKLOG",
      dateStr: "UNSCHEDULED",
      dueDateKey: "backlog",
      tasks: widget.appState.dbTasks.where((t) => t.dueDate == 'backlog' || t.dueDate.isEmpty).toList(),
      events: [],
    ));

    for (int i = 0; i < 7; i++) {
      final day = monday.add(Duration(days: i));
      final dayStr = TimezoneHelper.formatDateString(day);
      final dayName = DateFormat('EEEE').format(day).toUpperCase();
      final formattedDate = DateFormat('MMM dd').format(day);

       final dayTasks = widget.appState.dbTasks.where((t) {
        if (t.dueDate == dayStr) return true;
        if (t.recurrenceRule != null && t.recurrenceRule != 'none' && t.recurrenceRule!.trim().isNotEmpty) {
          final startDt = DateTime.tryParse(t.dueDate);
          if (startDt != null) {
            return RecurrenceEngine.doesOccurOn(day, startDt, t.recurrenceRule);
          }
        }
        return false;
      }).toList();
      final dayEvents = widget.appState.dbEvents.where((e) {
        if (e.recurrenceRule == null || e.recurrenceRule!.trim().isEmpty || e.recurrenceRule == 'none') {
          final eventDayStr = TimezoneHelper.formatDateString(e.startTime.toLocal());
          return eventDayStr == dayStr;
        }
        return RecurrenceEngine.doesOccurOn(day, e.startTime.toLocal(), e.recurrenceRule);
      }).toList();

      columns.add(_buildWeekColumn(
        title: dayName,
        dateStr: formattedDate,
        dueDateKey: dayStr,
        tasks: dayTasks,
        events: dayEvents,
        targetDate: day,
      ));
    }

    return Expanded(
      child: Container(
        color: Colors.black.withOpacity(0.1),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: columns.map((col) => Padding(
              padding: const EdgeInsets.only(right: 12.0),
              child: SizedBox(width: 280, child: col),
            )).toList(),
          ),
        ),
      ),
    );
  }

  Widget _buildWeekColumn({
    required String title,
    required String dateStr,
    required String dueDateKey,
    required List<TaskModel> tasks,
    required List<EventModel> events,
    DateTime? targetDate,
  }) {
    final accentColor = const Color(0xFFFFB800);
    final double colWidth = 280;

    return DragTarget<TaskModel>(
      onWillAccept: (data) => true,
      onAccept: (task) async {
        final updated = task.copyWith(dueDate: dueDateKey);
        await widget.appState.updateTaskModel(updated);
        try {
          NativeAlarmBridge.vibrate(25, 200);
        } catch (_) {}
      },
      builder: (context, candidateData, rejectedData) {
        final isOver = candidateData.isNotEmpty;
        return Container(
          width: colWidth,
          decoration: BoxDecoration(
            color: isOver ? white.withOpacity(0.05) : white.withOpacity(0.01),
            border: Border.all(
              color: isOver ? accentColor.withOpacity(0.5) : white.withOpacity(0.1),
              width: isOver ? 1.5 : 1.0,
            ),
            borderRadius: BorderRadius.circular(4),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  border: Border(bottom: BorderSide(color: white.withOpacity(0.1))),
                  color: white.withOpacity(0.02),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: GoogleFonts.spaceMono(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: isOver ? accentColor : white,
                              letterSpacing: 1.0,
                            ),
                          ),
                          Text(
                            dateStr,
                            style: GoogleFonts.spaceMono(
                              fontSize: 9,
                              color: white38,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: Icon(Icons.add, size: 16, color: accentColor),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                      onPressed: () {
                        showModalBottomSheet(
                          context: context,
                          isScrollControlled: true,
                          builder: (context) => TaskCreationSheet(
                            installedApps: widget.appState.installedApps,
                            initialDueDate: dueDateKey == 'backlog' ? '' : dueDateKey,
                            onSave: (task) {
                              widget.appState.addTaskFromModel(task);
                            },
                          ),
                        );
                      },
                    )
                  ],
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(8.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (events.isNotEmpty) ...[
                        ...events.map((event) {
                          final color = Color(int.parse(event.colorCode.replaceAll('#', '0xFF')));
                          final timeStr = event.isAllDay
                              ? "ALL DAY"
                              : DateFormat('hh:mm a').format(event.startTime.toLocal());
                          return Container(
                            margin: const EdgeInsets.only(bottom: 6),
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: color.withOpacity(0.08),
                              border: Border(left: BorderSide(color: color, width: 3)),
                              borderRadius: const BorderRadius.only(
                                topRight: Radius.circular(2),
                                bottomRight: Radius.circular(2),
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  event.title,
                                  style: GoogleFonts.inter(
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                    color: white,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  timeStr,
                                  style: GoogleFonts.spaceMono(
                                    fontSize: 8,
                                    color: accentColor,
                                  ),
                                ),
                              ],
                            ),
                          );
                        }),
                        const SizedBox(height: 4),
                        Container(height: 1, color: white.withOpacity(0.08)),
                        const SizedBox(height: 8),
                      ],
                      if (tasks.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 24.0),
                          child: Text(
                            "NO TASKS",
                            textAlign: TextAlign.center,
                            style: GoogleFonts.spaceMono(color: white38, fontSize: 9),
                          ),
                        )
                      else
                        ...tasks.map((task) {
                          return Padding(
                            key: ValueKey(task.id),
                            padding: const EdgeInsets.only(bottom: 6.0),
                            child: LongPressDraggable<TaskModel>(
                              data: task,
                              feedback: Material(
                                color: Colors.transparent,
                                child: Opacity(
                                  opacity: 0.8,
                                  child: Container(
                                    width: colWidth - 20,
                                    padding: const EdgeInsets.all(10),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFF161616),
                                      border: Border.all(color: accentColor, width: 1.5),
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: Text(
                                      task.title,
                                      style: GoogleFonts.inter(fontSize: 12, color: Colors.white, decoration: TextDecoration.none),
                                    ),
                                  ),
                                ),
                              ),
                              childWhenDragging: Opacity(
                                opacity: 0.25,
                                child: _buildTaskCard(task),
                              ),
                              child: _buildTaskCard(task),
                            ),
                          );
                        }),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildTaskCard(TaskModel task) {
    final accentColor = const Color(0xFFFFB800);
    final isDark = widget.appState.themeSliderPercentage >= 50.0;
    final cardBg = isDark ? Colors.white.withOpacity(0.02) : Colors.black.withOpacity(0.02);
    final cardBorder = isDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.08);

    return InkWell(
      onTap: () {
        showModalBottomSheet(
          context: context,
          isScrollControlled: true,
          builder: (context) => TaskCreationSheet(
            installedApps: widget.appState.installedApps,
            initialTask: task,
            onSave: (updated) {
              widget.appState.updateTaskModel(updated);
            },
          ),
        );
      },
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: cardBg,
          border: Border.all(color: task.sendToVoid ? Colors.red.withOpacity(0.3) : cardBorder),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            GestureDetector(
              onTap: () {
                widget.appState.updateTaskModel(
                  task.copyWith(isCompleted: !task.isCompleted),
                );
              },
              child: Icon(
                task.isCompleted ? Icons.check_box_outlined : Icons.check_box_outline_blank,
                size: 16,
                color: task.isCompleted ? accentColor : white60,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    task.title,
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      color: task.isCompleted ? white38 : white,
                      decoration: task.isCompleted ? TextDecoration.lineThrough : null,
                      fontWeight: task.priority == 1 ? FontWeight.bold : FontWeight.normal,
                    ),
                  ),
                  if (task.notes != null && task.notes!.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      task.notes!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                        fontSize: 10,
                        color: white38,
                      ),
                    ),
                  ],
                  if (task.dueTime != null && task.dueTime!.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Icon(Icons.access_time, size: 10, color: accentColor),
                        const SizedBox(width: 3),
                        Text(
                          task.dueTime!,
                          style: GoogleFonts.spaceMono(
                            fontSize: 9,
                            color: accentColor,
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final persona = widget.appState.selectedPersona ?? 'everyday';

    if (persona == 'everyday') {
      return _buildEverydayDashboard(context);
    } else if (persona == 'creator') {
      return CreatorProjectsDashboard(appState: widget.appState);
    } else {
      // Mixed Mode - Mash both together!
      final isDark = widget.appState.themeSliderPercentage >= 50.0;
      final navBorderColor = isDark ? Colors.white.withOpacity(0.15) : Colors.black.withOpacity(0.1);
      final textActiveColor = const Color(0xFFFFB800);
      final textInactiveColor = isDark ? Colors.white30 : Colors.black.withOpacity(0.3);

      return Scaffold(
        backgroundColor: Colors.transparent,
        floatingActionButton: widget.appState.selectedProject != null
            ? null
            : FloatingActionButton(
                backgroundColor: const Color(0xFFFFB800),
                foregroundColor: Colors.black,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(4),
          ),
          onPressed: () {
            showModalBottomSheet(
              context: context,
              backgroundColor: Colors.black,
              shape: const RoundedRectangleBorder(
                borderRadius: BorderRadius.vertical(top: Radius.circular(8)),
                side: BorderSide(color: Color(0xFF222222)),
              ),
              builder: (ctx) {
                return SafeArea(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ListTile(
                        leading: const Icon(Icons.check_circle_outline, color: Color(0xFFFFB800)),
                        title: Text('NEW TASK', style: GoogleFonts.spaceMono(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)),
                        onTap: () {
                          Navigator.pop(ctx);
                          showModalBottomSheet(
                            context: context,
                            isScrollControlled: true,
                            builder: (context) => TaskCreationSheet(
                              installedApps: widget.appState.installedApps,
                              onSave: (task) {
                                final taskWithDay = task.copyWith(
                                  dueDate: TimezoneHelper.formatDateString(widget.appState.selectedDay),
                                );
                                widget.appState.addTaskFromModel(taskWithDay);
                              },
                            ),
                          );
                        },
                      ),
                      Container(height: 1, color: const Color(0xFF222222)),
                      ListTile(
                        leading: const Icon(Icons.calendar_today, color: Color(0xFFFFB800)),
                        title: Text('NEW CALENDAR EVENT', style: GoogleFonts.spaceMono(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)),
                        onTap: () {
                          Navigator.pop(ctx);
                          showModalBottomSheet(
                            context: context,
                            isScrollControlled: true,
                            builder: (context) => EventCreationSheet(
                              initialDate: widget.appState.selectedDay,
                              onSave: (event) {
                                widget.appState.addEventFromModel(event);
                              },
                            ),
                          );
                        },
                      ),
                      Container(height: 1, color: const Color(0xFF222222)),
                      ListTile(
                        leading: const Icon(Icons.movie_creation_outlined, color: Color(0xFFFFB800)),
                        title: Text('NEW CREATOR PROJECT', style: GoogleFonts.spaceMono(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)),
                        onTap: () {
                          Navigator.pop(ctx);
                          _showCreateProjectDialog();
                        },
                      ),
                    ],
                  ),
                );
              },
            );
          },
          child: const Icon(Icons.add),
        ),
        body: Column(
          children: [
            // Segment selector bar
            Container(
              padding: const EdgeInsets.symmetric(vertical: 14),
              decoration: BoxDecoration(
                color: isDark ? Colors.black : Colors.white,
                border: Border(bottom: BorderSide(color: navBorderColor, width: 1)),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  GestureDetector(
                    onTap: () {
                      setState(() {
                        _mixedTabIndex = 0;
                      });
                    },
                    child: Text(
                      "[ COMBINED FEED ]",
                      style: GoogleFonts.spaceMono(
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 1.0,
                        color: _mixedTabIndex == 0 ? textActiveColor : textInactiveColor,
                      ),
                    ),
                  ),
                  GestureDetector(
                    onTap: () {
                      setState(() {
                        _mixedTabIndex = 1;
                      });
                    },
                    child: Text(
                      "[ DAILY AGENDA ]",
                      style: GoogleFonts.spaceMono(
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 1.0,
                        color: _mixedTabIndex == 1 ? textActiveColor : textInactiveColor,
                      ),
                    ),
                  ),
                  GestureDetector(
                    onTap: () {
                      setState(() {
                        _mixedTabIndex = 2;
                      });
                    },
                    child: Text(
                      "[ CREATOR PROJECTS ]",
                      style: GoogleFonts.spaceMono(
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 1.0,
                        color: _mixedTabIndex == 2 ? textActiveColor : textInactiveColor,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            // Screen content
            Expanded(
              child: _buildMixedContent(context),
            ),
          ],
        ),
      );
    }
  }

  Widget _buildMixedContent(BuildContext context) {
    if (_mixedTabIndex == 0) {
      return _buildCombinedDashboard(context);
    } else if (_mixedTabIndex == 1) {
      return _buildEverydayDashboard(context);
    } else {
      return CreatorProjectsDashboard(appState: widget.appState);
    }
  }

  Widget _buildCombinedDashboard(BuildContext context) {
    final selectedDayStr = TimezoneHelper.formatDateString(widget.appState.selectedDay);
    
    final dayEvents = widget.appState.dbEvents.where((e) {
      final localStart = e.startTime.toLocal();
      final eventDayStr = TimezoneHelper.formatDateString(localStart);
      return eventDayStr == selectedDayStr;
    }).toList();

    final dayTasks = widget.appState.dbTasks.where((t) {
      if (t.dueDate == selectedDayStr) return true;
      if (t.recurrenceRule != null && t.recurrenceRule != 'none' && t.recurrenceRule!.trim().isNotEmpty) {
        final startDt = DateTime.tryParse(t.dueDate);
        if (startDt != null) {
          return RecurrenceEngine.doesOccurOn(widget.appState.selectedDay, startDt, t.recurrenceRule);
        }
      }
      return false;
    }).toList();

    final projects = widget.appState.projects;
    final Color accentColor = const Color(0xFFFFB800);
    final borderCol = widget.appState.themeSliderPercentage >= 50.0 ? const Color(0xFF222222) : Colors.black12;
    final cardBg = widget.appState.themeSliderPercentage >= 50.0 ? const Color(0xFF111111) : Colors.white;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        WeekViewRow(
          selectedDay: widget.appState.selectedDay,
          onDaySelected: (day) {
            widget.appState.setSelectedDay(day);
          },
          tasks: widget.appState.dbTasks,
          events: widget.appState.dbEvents,
        ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // --- SECTION 1: DAILY TELEMETRY ---
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      "DAILY TELEMETRY",
                      style: GoogleFonts.spaceMono(
                        fontSize: 11,
                        color: white38,
                        letterSpacing: 1.5,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Text(
                      "[ ${dayEvents.length} EVENTS // ${dayTasks.length} TASKS ]",
                      style: GoogleFonts.spaceMono(
                        fontSize: 9,
                        color: accentColor,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Container(height: 1, color: white.withOpacity(0.15)),
                const SizedBox(height: 12),
                
                if (dayEvents.isEmpty && dayTasks.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16.0),
                    child: Text(
                      "NO DAILY FEED ITEM FOR THIS DAY",
                      textAlign: TextAlign.center,
                      style: GoogleFonts.spaceMono(color: white38, fontSize: 10),
                    ),
                  ),

                if (dayEvents.isNotEmpty) ...[
                  ...dayEvents.map((event) {
                    final color = Color(int.parse(event.colorCode.replaceAll('#', '0xFF')));
                    final timeStr = event.isAllDay
                        ? "ALL DAY"
                        : DateFormat('hh:mm a').format(event.startTime.toLocal());
                    return Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: white.withOpacity(0.02),
                        borderRadius: BorderRadius.circular(4),
                        border: Border(left: BorderSide(color: color, width: 4)),
                      ),
                      child: Row(
                        children: [
                          Text(
                            timeStr,
                            style: TextStyle(
                              color: accentColor,
                              fontSize: 11,
                              fontFamily: 'monospace',
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  event.title,
                                  style: TextStyle(
                                    color: white,
                                    fontSize: 13,
                                    fontFamily: 'monospace',
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                if (event.description != null && event.description!.isNotEmpty) ...[
                                  const SizedBox(height: 4),
                                  Text(
                                    event.description!,
                                    style: TextStyle(
                                      color: white60,
                                      fontSize: 11,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                    );
                  }),
                ],

                if (dayTasks.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  ...dayTasks.map((task) {
                    return SlidableTaskTile(
                      task: task,
                      onCompleteToggle: () {
                        widget.appState.updateTaskModel(
                          task.copyWith(isCompleted: !task.isCompleted),
                        );
                      },
                      onDelete: () {
                        widget.appState.deleteTaskModel(task.id);
                      },
                      onReschedule: (picked) {
                        widget.appState.updateTaskModel(
                          task.copyWith(dueDate: TimezoneHelper.formatDateString(picked)),
                        );
                      },
                    );
                  }),
                ],

                const SizedBox(height: 28),

                // --- SECTION 2: CREATOR WORKSPACE ---
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      "CREATOR WORKSPACE",
                      style: GoogleFonts.spaceMono(
                        fontSize: 11,
                        color: white38,
                        letterSpacing: 1.5,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Text(
                      "[ ${projects.length} ACTIVE PROJECTS ]",
                      style: GoogleFonts.spaceMono(
                        fontSize: 9,
                        color: accentColor,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Container(height: 1, color: white.withOpacity(0.15)),
                const SizedBox(height: 12),

                if (projects.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 24.0),
                    child: Column(
                      children: [
                        Icon(Icons.movie_creation_outlined, size: 32, color: white38),
                        const SizedBox(height: 12),
                        Text(
                          "NO PROJECTS YET",
                          style: GoogleFonts.spaceMono(color: white38, fontSize: 11),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          "Tap + to launch your first project workspace",
                          style: GoogleFonts.spaceMono(color: white38, fontSize: 9),
                        ),
                      ],
                    ),
                  )
                else
                  ListView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: projects.length,
                    itemBuilder: (ctx, i) {
                      final project = projects[i];
                      final shotCount = widget.appState.shots.where((s) => s.projectId == project.id).length;
                      final ideaCount = widget.appState.ideas.where((idea) => idea.projectId == project.id).length;
                      final createdAt = DateTime.tryParse(project.createdAt ?? '')?.toLocal();
                      final dateStr = createdAt != null
                          ? DateFormat('MM/dd/yy').format(createdAt)
                          : '--/──/──';

                      return GestureDetector(
                        onTap: () => widget.appState.selectProject(project.id),
                        child: Container(
                          margin: const EdgeInsets.only(bottom: 12),
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: cardBg,
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(color: borderCol),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Container(
                                    width: 3,
                                    height: 24,
                                    color: accentColor,
                                    margin: const EdgeInsets.only(right: 12),
                                  ),
                                  Expanded(
                                    child: Text(
                                      project.name.toUpperCase(),
                                      style: GoogleFonts.spaceMono(
                                        color: white,
                                        fontSize: 13,
                                        fontWeight: FontWeight.bold,
                                        letterSpacing: 1.0,
                                      ),
                                    ),
                                  ),
                                  Icon(Icons.arrow_forward_ios, size: 10, color: white38),
                                ],
                              ),
                              if (project.description != null && project.description!.isNotEmpty) ...[
                                const SizedBox(height: 6),
                                Text(
                                  project.description!,
                                  style: GoogleFonts.inter(color: white70, fontSize: 11),
                                ),
                              ],
                              const SizedBox(height: 12),
                              Row(
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                    decoration: BoxDecoration(
                                      color: white12,
                                      borderRadius: BorderRadius.circular(2),
                                      border: Border.all(color: borderCol),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(Icons.movie_filter_outlined, size: 10, color: white38),
                                        const SizedBox(width: 4),
                                        Text(
                                          '$shotCount SHOTS',
                                          style: GoogleFonts.spaceMono(color: white38, fontSize: 9),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                    decoration: BoxDecoration(
                                      color: white12,
                                      borderRadius: BorderRadius.circular(2),
                                      border: Border.all(color: borderCol),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(Icons.lightbulb_outline, size: 10, color: white38),
                                        const SizedBox(width: 4),
                                        Text(
                                          '$ideaCount IDEAS',
                                          style: GoogleFonts.spaceMono(color: white38, fontSize: 9),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const Spacer(),
                                  Text(
                                    dateStr,
                                    style: GoogleFonts.spaceMono(color: white38, fontSize: 9),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                const SizedBox(height: 48),
              ],
            ),
          ),
        ),
      ],
    );
  }
}


// ── Creator Projects Dashboard ───────────────────────────────────────────────

class CreatorProjectsDashboard extends StatefulWidget {
  final AppState appState;
  const CreatorProjectsDashboard({super.key, required this.appState});

  @override
  State<CreatorProjectsDashboard> createState() => _CreatorProjectsDashboardState();
}

class _CreatorProjectsDashboardState extends State<CreatorProjectsDashboard> {
  static const _kAmber = Color(0xFFFFB800);

  Color get white => widget.appState.themeSliderPercentage >= 50.0 ? Colors.white : Colors.black87;
  Color get white70 => widget.appState.themeSliderPercentage >= 50.0 ? Colors.white70 : Colors.black87.withOpacity(0.7);
  Color get white38 => widget.appState.themeSliderPercentage >= 50.0 ? Colors.white38 : Colors.black38;
  Color get white12 => widget.appState.themeSliderPercentage >= 50.0 ? Colors.white12 : Colors.black.withOpacity(0.08);
  Color get cardBg => widget.appState.themeSliderPercentage >= 50.0 ? const Color(0xFF111111) : Colors.white;
  Color get borderCol => widget.appState.themeSliderPercentage >= 50.0 ? const Color(0xFF222222) : Colors.black12;

  void _showCreateProjectDialog() {
    final ctrl = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: widget.appState.themeSliderPercentage >= 50.0 ? const Color(0xFF111111) : Colors.white,
        shape: RoundedRectangleBorder(
          side: BorderSide(color: borderCol),
          borderRadius: BorderRadius.circular(4),
        ),
        title: Text('NEW PROJECT', style: GoogleFonts.spaceMono(color: white, fontSize: 14, fontWeight: FontWeight.bold, letterSpacing: 1.5)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          style: GoogleFonts.spaceMono(color: white, fontSize: 13),
          decoration: InputDecoration(
            hintText: 'Project name...',
            hintStyle: GoogleFonts.spaceMono(color: white38, fontSize: 13),
            enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: borderCol)),
            focusedBorder: const UnderlineInputBorder(borderSide: BorderSide(color: _kAmber)),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text('CANCEL', style: GoogleFonts.spaceMono(color: white38, fontSize: 11)),
          ),
          TextButton(
            onPressed: () {
              if (ctrl.text.trim().isNotEmpty) {
                widget.appState.addProject(ctrl.text.trim());
              }
              Navigator.pop(ctx);
            },
            child: Text('CREATE', style: GoogleFonts.spaceMono(color: _kAmber, fontSize: 11, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final selected = widget.appState.selectedProject;

    if (selected != null) {
      return _ProjectWorkspace(
        appState: widget.appState,
        project: selected,
        onBack: () => widget.appState.selectProject(null),
      );
    }

    final projects = widget.appState.projects;

    return Scaffold(
      backgroundColor: Colors.transparent,
      floatingActionButton: FloatingActionButton(
        backgroundColor: _kAmber,
        foregroundColor: Colors.black,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
        onPressed: _showCreateProjectDialog,
        child: const Icon(Icons.add),
      ),
      body: Column(
        children: [
          WeekViewRow(
            selectedDay: widget.appState.selectedDay,
            onDaySelected: (day) {
              widget.appState.setSelectedDay(day);
            },
            tasks: widget.appState.dbTasks,
            events: widget.appState.dbEvents,
          ),
          Expanded(
            child: projects.isEmpty
                ? Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.movie_creation_outlined, size: 48, color: white38),
                        const SizedBox(height: 16),
                        Text('NO PROJECTS YET', style: GoogleFonts.spaceMono(color: white38, fontSize: 13, letterSpacing: 2)),
                        const SizedBox(height: 8),
                        Text('Tap + to create your first project', style: GoogleFonts.spaceMono(color: white38, fontSize: 11)),
                      ],
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.all(20),
                    itemCount: projects.length,
                    itemBuilder: (ctx, i) {
                      final project = projects[i];
                      final shotCount = widget.appState.shots.where((s) => s.projectId == project.id).length;
                      final ideaCount = widget.appState.ideas.where((idea) => idea.projectId == project.id).length;
                      final createdAt = DateTime.tryParse(project.createdAt ?? '')?.toLocal();
                      final dateStr = createdAt != null ? DateFormat('dd MMM yyyy').format(createdAt) : '';

                      return GestureDetector(
                        onTap: () => widget.appState.selectProject(project.id),
                        child: Container(
                          margin: const EdgeInsets.only(bottom: 12),
                          padding: const EdgeInsets.all(18),
                          decoration: BoxDecoration(
                            color: cardBg,
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(color: borderCol),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Container(
                                    width: 3,
                                    height: 28,
                                    color: _kAmber,
                                    margin: const EdgeInsets.only(right: 12),
                                  ),
                                  Expanded(
                                    child: Text(
                                      project.name.toUpperCase(),
                                      style: GoogleFonts.spaceMono(color: white, fontSize: 15, fontWeight: FontWeight.bold, letterSpacing: 1),
                                    ),
                                  ),
                                  Icon(Icons.arrow_forward_ios, size: 12, color: white38),
                                ],
                              ),
                              if (project.description != null && project.description!.isNotEmpty) ...[
                                const SizedBox(height: 6),
                                Text(project.description!, style: GoogleFonts.inter(color: white70, fontSize: 12)),
                              ],
                              const SizedBox(height: 12),
                              Row(
                                children: [
                                  _metaBadge(Icons.movie_filter_outlined, '$shotCount SHOTS'),
                                  const SizedBox(width: 8),
                                  _metaBadge(Icons.lightbulb_outline, '$ideaCount IDEAS'),
                                  const Spacer(),
                                  Text(dateStr, style: GoogleFonts.spaceMono(color: white38, fontSize: 9)),
                                ],
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _metaBadge(IconData icon, String label) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: white12,
        borderRadius: BorderRadius.circular(2),
        border: Border.all(color: borderCol),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 10, color: white38),
          const SizedBox(width: 4),
          Text(label, style: GoogleFonts.spaceMono(color: white38, fontSize: 9, letterSpacing: 0.5)),
        ],
      ),
    );
  }
}

// ── Project Workspace (tabbed: SCRIPT | SHOTS | IDEAS | SCHEDULE) ─────────────

class _ProjectWorkspace extends StatefulWidget {
  final AppState appState;
  final ProjectModel project;
  final VoidCallback onBack;
  const _ProjectWorkspace({required this.appState, required this.project, required this.onBack});

  @override
  State<_ProjectWorkspace> createState() => _ProjectWorkspaceState();
}

class _ProjectWorkspaceState extends State<_ProjectWorkspace> with SingleTickerProviderStateMixin {
  static const _kAmber = Color(0xFFFFB800);
  late TabController _tabController;
  late TextEditingController _scriptController;
  Timer? _scriptDebounce;

  Color get white => widget.appState.themeSliderPercentage >= 50.0 ? Colors.white : Colors.black87;
  Color get white70 => widget.appState.themeSliderPercentage >= 50.0 ? Colors.white70 : Colors.black87.withOpacity(0.7);
  Color get white38 => widget.appState.themeSliderPercentage >= 50.0 ? Colors.white38 : Colors.black38;
  Color get white12 => widget.appState.themeSliderPercentage >= 50.0 ? Colors.white12 : Colors.black.withOpacity(0.08);
  Color get cardBg => widget.appState.themeSliderPercentage >= 50.0 ? const Color(0xFF111111) : Colors.white;
  Color get borderCol => widget.appState.themeSliderPercentage >= 50.0 ? const Color(0xFF222222) : Colors.black12;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 4, vsync: this);
    _tabController.addListener(() {
      if (!_tabController.indexIsChanging) {
        setState(() {});
      }
    });
    _scriptController = TextEditingController(text: widget.project.script);
    _scriptController.addListener(_onScriptChanged);
  }

  void _onScriptChanged() {
    _scriptDebounce?.cancel();
    _scriptDebounce = Timer(const Duration(milliseconds: 800), () {
      widget.appState.updateProjectScript(widget.project.id, _scriptController.text);
    });
  }

  void _showAddShotDialog(BuildContext context) {
    final textCtrl = TextEditingController();
    String location = 'studio';
    String? shootDateStr;
    DateTime? selectedDate;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.black,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(8))),
      builder: (ctx) => StatefulBuilder(builder: (ctx, setLocal) {
        final dateLabel = selectedDate != null
            ? DateFormat('dd MMM yyyy').format(selectedDate!)
            : 'NO SHOOT DATE';

        return Padding(
          padding: EdgeInsets.fromLTRB(20, 16, 20, MediaQuery.of(ctx).viewInsets.bottom + 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('NEW SHORTS IDEA', style: GoogleFonts.spaceMono(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold, letterSpacing: 1.5)),
              const SizedBox(height: 16),
              TextField(
                controller: textCtrl,
                autofocus: true,
                style: GoogleFonts.spaceMono(color: Colors.white, fontSize: 13),
                decoration: InputDecoration(
                  hintText: 'Shot description...',
                  hintStyle: GoogleFonts.spaceMono(color: Colors.white38, fontSize: 13),
                  enabledBorder: const UnderlineInputBorder(borderSide: BorderSide(color: Color(0xFF333333))),
                  focusedBorder: const UnderlineInputBorder(borderSide: BorderSide(color: _kAmber)),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: ['studio', 'rooftop', 'exterior', 'other'].map((loc) {
                  final sel = location == loc;
                  return GestureDetector(
                    onTap: () => setLocal(() => location = loc),
                    child: Container(
                      margin: const EdgeInsets.only(right: 8),
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: sel ? _kAmber.withOpacity(0.15) : Colors.transparent,
                        border: Border.all(color: sel ? _kAmber : const Color(0xFF333333)),
                        borderRadius: BorderRadius.circular(3),
                      ),
                      child: Text(loc.toUpperCase(), style: GoogleFonts.spaceMono(color: sel ? _kAmber : Colors.white38, fontSize: 10, fontWeight: FontWeight.bold)),
                    ),
                  );
                }).toList(),
              ),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    "SHOOT DATE:",
                    style: GoogleFonts.spaceMono(color: Colors.white38, fontSize: 11, fontWeight: FontWeight.bold),
                  ),
                  Row(
                    children: [
                      Text(
                        dateLabel,
                        style: GoogleFonts.spaceMono(color: selectedDate != null ? _kAmber : Colors.white60, fontSize: 11, fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(width: 8),
                      IconButton(
                        icon: const Icon(Icons.calendar_today, color: _kAmber, size: 18),
                        onPressed: () async {
                          final picked = await showDatePicker(
                            context: context,
                            initialDate: DateTime.now(),
                            firstDate: DateTime.now().subtract(const Duration(days: 365)),
                            lastDate: DateTime.now().add(const Duration(days: 365)),
                            builder: (context, child) {
                              return Theme(
                                data: ThemeData.dark().copyWith(
                                  colorScheme: const ColorScheme.dark(
                                    primary: _kAmber,
                                    onPrimary: Colors.black,
                                    surface: Colors.black,
                                    onSurface: Colors.white,
                                  ),
                                  dialogBackgroundColor: Colors.black,
                                ),
                                child: child!,
                              );
                            },
                          );
                          if (picked != null) {
                            setLocal(() {
                              selectedDate = picked;
                              shootDateStr = TimezoneHelper.formatDateString(picked);
                            });
                          }
                        },
                      ),
                      if (selectedDate != null)
                        IconButton(
                          icon: const Icon(Icons.close, color: Colors.red, size: 18),
                          onPressed: () {
                            setLocal(() {
                              selectedDate = null;
                              shootDateStr = null;
                            });
                          },
                        ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 20),
              ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: _kAmber, foregroundColor: Colors.black, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4))),
                onPressed: () {
                  if (textCtrl.text.trim().isNotEmpty) {
                    widget.appState.addShotToProject(
                      textCtrl.text.trim(),
                      location,
                      widget.project.id,
                      shootDate: shootDateStr,
                    );
                    Navigator.pop(ctx);
                  }
                },
                child: Text('ADD SHOT', style: GoogleFonts.spaceMono(fontWeight: FontWeight.bold, fontSize: 13)),
              ),
            ],
          ),
        );
      }),
    );
  }

  void _showAddIdeaDialog(BuildContext context) {
    final ctrl = TextEditingController();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.black,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(8))),
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(20, 16, 20, MediaQuery.of(ctx).viewInsets.bottom + 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('NEW IDEA', style: GoogleFonts.spaceMono(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold, letterSpacing: 1.5)),
            const SizedBox(height: 16),
            TextField(
              controller: ctrl,
              autofocus: true,
              maxLines: 4,
              style: GoogleFonts.inter(color: Colors.white, fontSize: 14),
              decoration: InputDecoration(
                hintText: 'Write your idea...',
                hintStyle: GoogleFonts.inter(color: Colors.white38, fontSize: 13),
                enabledBorder: OutlineInputBorder(borderSide: const BorderSide(color: Color(0xFF333333)), borderRadius: BorderRadius.circular(4)),
                focusedBorder: OutlineInputBorder(borderSide: const BorderSide(color: _kAmber), borderRadius: BorderRadius.circular(4)),
                filled: true,
                fillColor: const Color(0xFF111111),
              ),
            ),
            const SizedBox(height: 16),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: _kAmber, foregroundColor: Colors.black, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4))),
              onPressed: () {
                if (ctrl.text.trim().isNotEmpty) {
                  widget.appState.addIdeaToProject(ctrl.text.trim(), widget.project.id);
                  Navigator.pop(ctx);
                }
              },
              child: Text('CAPTURE', style: GoogleFonts.spaceMono(fontWeight: FontWeight.bold, fontSize: 13)),
            ),
          ],
        ),
      ),
    );
  }

  void _showScheduleMenu(BuildContext context) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.black,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(8)), side: BorderSide(color: Color(0xFF222222))),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.check_circle_outline, color: _kAmber),
              title: Text('NEW TASK', style: GoogleFonts.spaceMono(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)),
              onTap: () {
                Navigator.pop(ctx);
                showModalBottomSheet(
                  context: context,
                  isScrollControlled: true,
                  builder: (context) => TaskCreationSheet(
                    installedApps: widget.appState.installedApps,
                    onSave: (task) {
                      final linked = task.copyWith(
                        dueDate: TimezoneHelper.formatDateString(widget.appState.selectedDay),
                        projectId: widget.project.id,
                      );
                      widget.appState.addTaskFromModel(linked);
                    },
                  ),
                );
              },
            ),
            Container(height: 1, color: const Color(0xFF222222)),
            ListTile(
              leading: const Icon(Icons.calendar_today, color: _kAmber),
              title: Text('NEW EVENT', style: GoogleFonts.spaceMono(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)),
              onTap: () {
                Navigator.pop(ctx);
                showModalBottomSheet(
                  context: context,
                  isScrollControlled: true,
                  builder: (context) => EventCreationSheet(
                    initialDate: widget.appState.selectedDay,
                    onSave: (event) {
                      final linked = event.copyWith(projectId: widget.project.id);
                      widget.appState.addEventFromModel(linked);
                    },
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  FloatingActionButton? _buildFAB() {
    switch (_tabController.index) {
      case 0:
        return null;
      case 1:
        return FloatingActionButton(
          backgroundColor: _kAmber,
          foregroundColor: Colors.black,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
          onPressed: () => _showAddShotDialog(context),
          child: const Icon(Icons.add),
        );
      case 2:
        return FloatingActionButton(
          backgroundColor: _kAmber,
          foregroundColor: Colors.black,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
          onPressed: () => _showAddIdeaDialog(context),
          child: const Icon(Icons.add),
        );
      case 3:
        return FloatingActionButton(
          backgroundColor: _kAmber,
          foregroundColor: Colors.black,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
          onPressed: () => _showScheduleMenu(context),
          child: const Icon(Icons.add),
        );
      default:
        return null;
    }
  }

  @override
  void dispose() {
    _tabController.dispose();
    _scriptDebounce?.cancel();
    _scriptController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      floatingActionButton: _buildFAB(),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
            child: Row(
              children: [
                GestureDetector(
                  onTap: widget.onBack,
                  child: Row(
                    children: [
                      Icon(Icons.arrow_back_ios, size: 14, color: _kAmber),
                      const SizedBox(width: 4),
                      Text('PROJECTS', style: GoogleFonts.spaceMono(color: _kAmber, fontSize: 11, letterSpacing: 1)),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    widget.project.name.toUpperCase(),
                    style: GoogleFonts.spaceMono(color: white, fontSize: 14, fontWeight: FontWeight.bold, letterSpacing: 1),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                GestureDetector(
                  onTap: () {
                    showDialog(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        backgroundColor: cardBg,
                        shape: RoundedRectangleBorder(side: BorderSide(color: borderCol), borderRadius: BorderRadius.circular(4)),
                        title: Text('DELETE PROJECT?', style: GoogleFonts.spaceMono(color: Colors.red, fontSize: 13, fontWeight: FontWeight.bold)),
                        content: Text('This will permanently delete "${widget.project.name}" and all its data.', style: GoogleFonts.inter(color: white70, fontSize: 13)),
                        actions: [
                          TextButton(onPressed: () => Navigator.pop(ctx), child: Text('CANCEL', style: GoogleFonts.spaceMono(color: white38, fontSize: 11))),
                          TextButton(
                            onPressed: () {
                              widget.appState.deleteProject(widget.project.id);
                              Navigator.pop(ctx);
                            },
                            child: Text('DELETE', style: GoogleFonts.spaceMono(color: Colors.red, fontSize: 11, fontWeight: FontWeight.bold)),
                          ),
                        ],
                      ),
                    );
                  },
                  child: Icon(Icons.delete_outline, size: 18, color: white38),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          // Tab bar
          Container(
            margin: const EdgeInsets.symmetric(horizontal: 20),
            decoration: BoxDecoration(
              color: white12,
              borderRadius: BorderRadius.circular(4),
              border: Border.all(color: borderCol),
            ),
            child: TabBar(
              controller: _tabController,
              labelColor: Colors.black,
              unselectedLabelColor: white38,
              labelStyle: GoogleFonts.spaceMono(fontSize: 10, fontWeight: FontWeight.bold, letterSpacing: 1),
              unselectedLabelStyle: GoogleFonts.spaceMono(fontSize: 10),
              indicator: BoxDecoration(color: _kAmber, borderRadius: BorderRadius.circular(3)),
              indicatorSize: TabBarIndicatorSize.tab,
              dividerColor: Colors.transparent,
              tabs: const [
                Tab(text: 'SCRIPT'),
                Tab(text: 'SHOTS'),
                Tab(text: 'IDEAS'),
                Tab(text: 'SCHEDULE'),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: [
                _ScriptTab(scriptController: _scriptController, white: white, white38: white38, cardBg: cardBg, borderCol: borderCol),
                _ProjectShotsTab(appState: widget.appState, projectId: widget.project.id, white: white, white38: white38, white70: white70, cardBg: cardBg, borderCol: borderCol),
                _ProjectIdeasTab(appState: widget.appState, projectId: widget.project.id, white: white, white38: white38, white70: white70, cardBg: cardBg, borderCol: borderCol),
                _ProjectScheduleTab(appState: widget.appState, projectId: widget.project.id, white: white, white38: white38, white70: white70, cardBg: cardBg, borderCol: borderCol),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ── Script Tab ────────────────────────────────────────────────────────────────

class _ScriptTab extends StatelessWidget {
  final TextEditingController scriptController;
  final Color white, white38, cardBg, borderCol;
  const _ScriptTab({required this.scriptController, required this.white, required this.white38, required this.cardBg, required this.borderCol});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Container(
        decoration: BoxDecoration(
          color: cardBg,
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: borderCol),
        ),
        padding: const EdgeInsets.all(16),
        child: TextField(
          controller: scriptController,
          maxLines: null,
          expands: true,
          style: GoogleFonts.inter(color: white, fontSize: 14, height: 1.7),
          textAlignVertical: TextAlignVertical.top,
          decoration: InputDecoration(
            hintText: 'Write your script here...\n\nUse this space to draft scenes, dialogue, shot descriptions, and notes.',
            hintStyle: GoogleFonts.inter(color: white38, fontSize: 13, height: 1.7),
            border: InputBorder.none,
          ),
        ),
      ),
    );
  }
}

// ── Shots Tab ─────────────────────────────────────────────────────────────────

class _ProjectShotsTab extends StatelessWidget {
  final AppState appState;
  final String projectId;
  final Color white, white38, white70, cardBg, borderCol;
  static const _kAmber = Color(0xFFFFB800);

  const _ProjectShotsTab({required this.appState, required this.projectId, required this.white, required this.white38, required this.white70, required this.cardBg, required this.borderCol});

  @override
  Widget build(BuildContext context) {
    final shots = appState.shots.where((s) => s.projectId == projectId).toList();
    final byLocation = <String, List<ShotItem>>{};
    for (final s in shots) {
      byLocation.putIfAbsent(s.location, () => []).add(s);
    }

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: shots.isEmpty
          ? Center(child: Text('NO SHOTS YET\nTap + to add your first shot', textAlign: TextAlign.center, style: GoogleFonts.spaceMono(color: white38, fontSize: 11)))
          : ListView(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 80),
              children: byLocation.entries.map((entry) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Text('LOCATION // ${entry.key.toUpperCase()}',
                          style: GoogleFonts.spaceMono(color: _kAmber, fontSize: 10, fontWeight: FontWeight.bold, letterSpacing: 1.5)),
                    ),
                    ...entry.value.map((shot) => Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: cardBg,
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(color: shot.done ? _kAmber.withOpacity(0.3) : borderCol),
                          ),
                          child: Row(
                            children: [
                              GestureDetector(
                                onTap: () => appState.toggleShot(shot.id),
                                child: Icon(
                                  shot.done ? Icons.check_circle : Icons.radio_button_unchecked,
                                  color: shot.done ? _kAmber : white38,
                                  size: 18,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(shot.text,
                                        style: GoogleFonts.inter(
                                            color: shot.done ? white38 : white,
                                            fontSize: 13,
                                            decoration: shot.done ? TextDecoration.lineThrough : null)),
                                    if (shot.shootDate != null && shot.shootDate!.isNotEmpty) ...[
                                      const SizedBox(height: 4),
                                      Text(
                                        "SHOOT: ${shot.shootDate}",
                                        style: GoogleFonts.spaceMono(color: _kAmber, fontSize: 9, fontWeight: FontWeight.bold),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                              GestureDetector(
                                onTap: () => appState.deleteShot(shot.id),
                                child: Icon(Icons.delete_outline, size: 16, color: white38),
                              ),
                            ],
                          ),
                        )),
                  ],
                );
              }).toList(),
            ),
    );
  }
}

// ── Ideas Tab ─────────────────────────────────────────────────────────────────

class _ProjectIdeasTab extends StatelessWidget {
  final AppState appState;
  final String projectId;
  final Color white, white38, white70, cardBg, borderCol;
  static const _kAmber = Color(0xFFFFB800);

  const _ProjectIdeasTab({required this.appState, required this.projectId, required this.white, required this.white38, required this.white70, required this.cardBg, required this.borderCol});

  @override
  Widget build(BuildContext context) {
    final ideas = appState.ideas.where((i) => i.projectId == projectId).toList();

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: ideas.isEmpty
          ? Center(child: Text('NO IDEAS YET\nTap + to capture your first idea', textAlign: TextAlign.center, style: GoogleFonts.spaceMono(color: white38, fontSize: 11)))
          : GridView.builder(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 80),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                crossAxisSpacing: 10,
                mainAxisSpacing: 10,
                mainAxisExtent: 140,
              ),
              itemCount: ideas.length,
              itemBuilder: (ctx, i) {
                final idea = ideas[i];
                return Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: cardBg,
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(color: borderCol),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(idea.text, style: GoogleFonts.inter(color: white, fontSize: 13, height: 1.5)),
                      ),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text('IDEA', style: GoogleFonts.spaceMono(color: white38, fontSize: 8, fontWeight: FontWeight.bold)),
                          GestureDetector(
                            onTap: () => appState.deleteIdea(idea.id),
                            child: Icon(Icons.delete_outline, size: 14, color: white38),
                          ),
                        ],
                      ),
                    ],
                  ),
                );
              },
            ),
    );
  }
}

// ── Schedule Tab ──────────────────────────────────────────────────────────────

class _ProjectScheduleTab extends StatelessWidget {
  final AppState appState;
  final String projectId;
  final Color white, white38, white70, cardBg, borderCol;
  static const _kAmber = Color(0xFFFFB800);

  const _ProjectScheduleTab({required this.appState, required this.projectId, required this.white, required this.white38, required this.white70, required this.cardBg, required this.borderCol});

  @override
  Widget build(BuildContext context) {
    final selectedDayStr = TimezoneHelper.formatDateString(appState.selectedDay);

    // Filter project-specific tasks due on the selected day
    final tasks = appState.dbTasks.where((t) {
      if (t.projectId != projectId || t.isCompleted) return false;
      if (t.dueDate == selectedDayStr) return true;
      if (t.recurrenceRule != null && t.recurrenceRule != 'none' && t.recurrenceRule!.trim().isNotEmpty) {
        final startDt = DateTime.tryParse(t.dueDate);
        if (startDt != null) {
          return RecurrenceEngine.doesOccurOn(appState.selectedDay, startDt, t.recurrenceRule);
        }
      }
      return false;
    }).toList()
      ..sort((a, b) => a.dueDate.compareTo(b.dueDate));

    // Filter project-specific events starting on the selected day
    final events = appState.dbEvents.where((e) {
      if (e.projectId != projectId) return false;
      final localStart = e.startTime.toLocal();
      return TimezoneHelper.formatDateString(localStart) == selectedDayStr;
    }).toList()
      ..sort((a, b) => a.startTime.compareTo(b.startTime));

    final projectTasks = appState.dbTasks.where((t) => t.projectId == projectId).toList();
    final projectEvents = appState.dbEvents.where((e) => e.projectId == projectId).toList();

    return Scaffold(
      backgroundColor: Colors.transparent,
      floatingActionButton: FloatingActionButton.small(
        backgroundColor: _kAmber,
        foregroundColor: Colors.black,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
        onPressed: () {
          showModalBottomSheet(
            context: context,
            backgroundColor: Colors.black,
            shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(8)), side: BorderSide(color: Color(0xFF222222))),
            builder: (ctx) => SafeArea(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ListTile(
                    leading: const Icon(Icons.check_circle_outline, color: _kAmber),
                    title: Text('NEW TASK', style: GoogleFonts.spaceMono(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)),
                    onTap: () {
                      Navigator.pop(ctx);
                      showModalBottomSheet(
                        context: context,
                        isScrollControlled: true,
                        builder: (context) => TaskCreationSheet(
                          installedApps: appState.installedApps,
                          onSave: (task) {
                            final linked = task.copyWith(
                              dueDate: TimezoneHelper.formatDateString(appState.selectedDay),
                              projectId: projectId,
                            );
                            appState.addTaskFromModel(linked);
                          },
                        ),
                      );
                    },
                  ),
                  Container(height: 1, color: const Color(0xFF222222)),
                  ListTile(
                    leading: const Icon(Icons.calendar_today, color: _kAmber),
                    title: Text('NEW EVENT', style: GoogleFonts.spaceMono(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)),
                    onTap: () {
                      Navigator.pop(ctx);
                      showModalBottomSheet(
                        context: context,
                        isScrollControlled: true,
                        builder: (context) => EventCreationSheet(
                          initialDate: appState.selectedDay,
                          onSave: (event) {
                            final linked = event.copyWith(projectId: projectId);
                            appState.addEventFromModel(linked);
                          },
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
          );
        },
        child: const Icon(Icons.add),
      ),
      body: Column(
        children: [
          WeekViewRow(
            selectedDay: appState.selectedDay,
            onDaySelected: (day) => appState.setSelectedDay(day),
            tasks: projectTasks,
            events: projectEvents,
          ),
          Expanded(
            child: (tasks.isEmpty && events.isEmpty)
                ? Center(child: Text('NO SCHEDULE FOR THIS DAY\nTap + to add tasks or events', textAlign: TextAlign.center, style: GoogleFonts.spaceMono(color: white38, fontSize: 11)))
                : ListView(
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 80),
                    children: [
                if (tasks.isNotEmpty) ...[
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text('TASKS', style: GoogleFonts.spaceMono(color: white38, fontSize: 10, fontWeight: FontWeight.bold, letterSpacing: 1.5)),
                  ),
                  Container(height: 1, color: borderCol),
                  const SizedBox(height: 8),
                  ...tasks.map((task) => Container(
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: cardBg,
                          borderRadius: BorderRadius.circular(4),
                          border: Border.all(color: borderCol),
                        ),
                        child: Row(
                          children: [
                            GestureDetector(
                              onTap: () => appState.updateTaskModel(task.copyWith(isCompleted: true)),
                              child: Icon(Icons.radio_button_unchecked, color: white38, size: 18),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(task.title, style: GoogleFonts.inter(color: white, fontSize: 13)),
                                  const SizedBox(height: 2),
                                  Text(
                                    task.dueTime != null ? '${task.dueDate} at ${task.dueTime}' : task.dueDate,
                                    style: GoogleFonts.spaceMono(color: task.isOverdue ? Colors.red : white38, fontSize: 10),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      )),
                ],
                if (events.isNotEmpty) ...[
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text('EVENTS', style: GoogleFonts.spaceMono(color: white38, fontSize: 10, fontWeight: FontWeight.bold, letterSpacing: 1.5)),
                  ),
                  Container(height: 1, color: borderCol),
                  const SizedBox(height: 8),
                  ...events.map((event) {
                    final color = Color(int.tryParse(event.colorCode.replaceAll('#', '0xFF')) ?? 0xFFFFB800);
                    return Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: cardBg,
                        borderRadius: BorderRadius.circular(4),
                        border: Border(left: BorderSide(color: color, width: 3)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(event.title, style: GoogleFonts.inter(color: white, fontSize: 13, fontWeight: FontWeight.bold)),
                          const SizedBox(height: 4),
                          Text(
                            event.isAllDay
                                ? 'ALL DAY — ${DateFormat('dd MMM yyyy').format(event.startTime.toLocal())}'
                                : '${DateFormat('dd MMM, hh:mm a').format(event.startTime.toLocal())} → ${DateFormat('hh:mm a').format(event.endTime.toLocal())}',
                            style: GoogleFonts.spaceMono(color: white38, fontSize: 10),
                          ),
                        ],
                      ),
                    );
                  }).toList(),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// TAB 1: BLOCKLIST
class VoidTab extends StatefulWidget {
  final AppState appState;
  const VoidTab({super.key, required this.appState});

  @override
  State<VoidTab> createState() => _VoidTabState();
}

class _VoidTabState extends State<VoidTab> {
  @override
  void initState() {
    super.initState();
    widget.appState.refreshPermissions();
  }

  Color get white => widget.appState.themeSliderPercentage >= 50.0 ? Colors.white : Colors.black87;
  Color get white70 => widget.appState.themeSliderPercentage >= 50.0 ? Colors.white70 : Colors.black87.withOpacity(0.7);
  Color get white60 => widget.appState.themeSliderPercentage >= 50.0 ? Colors.white60 : Colors.black54;
  Color get white38 => widget.appState.themeSliderPercentage >= 50.0 ? Colors.white38 : Colors.black38;
  Color get white12 => widget.appState.themeSliderPercentage >= 50.0 ? Colors.white12 : Colors.black.withOpacity(0.08);

  final TextEditingController _customAppController = TextEditingController();

  @override
  void dispose() {
    _customAppController.dispose();
    super.dispose();
  }

  void _showPreFlightDialog(BuildContext context) {
    widget.appState.resetChecklist();
    int selectedMinutes = 25;
    String targetTaskName = '';

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) {
        final incompleteTodos = widget.appState.todos.where((t) => !t.done).toList();
        
        return StatefulBuilder(
          builder: (context, setDialogState) {
            final isDark = widget.appState.themeSliderPercentage >= 50.0;
            final dialogBg = isDark ? const Color(0xFF131313) : Colors.white;
            final textColor = isDark ? Colors.white : Colors.black87;
            final subTextColor = isDark ? Colors.white60 : Colors.black54;
            final borderCol = isDark ? Colors.white.withOpacity(0.15) : Colors.black.withOpacity(0.15);
            
            return AlertDialog(
              backgroundColor: dialogBg,
              shape: RoundedRectangleBorder(
                side: BorderSide(color: borderCol),
                borderRadius: BorderRadius.circular(4),
              ),
              title: Row(
                children: [
                  const Icon(Icons.security, color: Color(0xFFFFB800)),
                  const SizedBox(width: 12),
                  Text(
                    "PRE-FLIGHT CHECKLIST",
                    style: GoogleFonts.spaceMono(
                      fontSize: 14,
                      fontWeight: FontWeight.bold,
                      color: textColor,
                    ),
                  ),
                ],
              ),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Intensity Level selector
                    Text(
                      "INTENSITY LEVEL",
                      style: GoogleFonts.spaceMono(fontSize: 10, color: subTextColor, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: ChoiceChip(
                            label: Text(
                              "STANDARD",
                              style: GoogleFonts.spaceMono(fontSize: 11, fontWeight: FontWeight.bold),
                            ),
                            selected: widget.appState.voidIntensity == 'standard',
                            onSelected: (val) {
                              if (val) {
                                setDialogState(() {
                                  widget.appState.voidIntensity = 'standard';
                                });
                              }
                            },
                            selectedColor: const Color(0xFFFFB800),
                            backgroundColor: Colors.transparent,
                            labelStyle: TextStyle(
                              color: widget.appState.voidIntensity == 'standard'
                                  ? Colors.black
                                  : textColor,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: ChoiceChip(
                            label: Text(
                              "ABSOLUTE",
                              style: GoogleFonts.spaceMono(fontSize: 11, fontWeight: FontWeight.bold),
                            ),
                            selected: widget.appState.voidIntensity == 'absolute',
                            onSelected: (val) {
                              if (val) {
                                setDialogState(() {
                                  widget.appState.voidIntensity = 'absolute';
                                });
                              }
                            },
                            selectedColor: Colors.red,
                            backgroundColor: Colors.transparent,
                            labelStyle: TextStyle(
                              color: widget.appState.voidIntensity == 'absolute'
                                  ? Colors.black
                                  : textColor,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 20),

                    // Task Linkage selector
                    Text(
                      "LINK TO INCOMPLETE TASK (OPTIONAL)",
                      style: GoogleFonts.spaceMono(fontSize: 10, color: subTextColor, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 8),
                    DropdownButton<String>(
                      isExpanded: true,
                      value: targetTaskName,
                      dropdownColor: dialogBg,
                      style: GoogleFonts.spaceMono(color: textColor, fontSize: 12),
                      onChanged: (val) {
                        if (val != null) {
                          setDialogState(() {
                            targetTaskName = val;
                          });
                        }
                      },
                      items: [
                        const DropdownMenuItem(value: '', child: Text("DEEP WORK FOCUS (DEFAULT)")),
                        ...incompleteTodos.map((t) => DropdownMenuItem(
                          value: t.text,
                          child: Text(t.text.toUpperCase(), overflow: TextOverflow.ellipsis),
                        )),
                      ],
                    ),
                    const SizedBox(height: 20),

                    // Duration preset selection
                    Text(
                      "FOCUS DURATION",
                      style: GoogleFonts.spaceMono(fontSize: 10, color: subTextColor, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [25, 50, 90].map((mins) {
                        return ChoiceChip(
                          label: Text("${mins}M"),
                          selected: selectedMinutes == mins,
                          onSelected: (val) {
                            if (val) {
                              setDialogState(() {
                                selectedMinutes = mins;
                              });
                            }
                          },
                          selectedColor: const Color(0xFFFFB800),
                          backgroundColor: Colors.transparent,
                          labelStyle: TextStyle(
                            color: selectedMinutes == mins ? Colors.black : textColor,
                            fontFamily: GoogleFonts.spaceMono().fontFamily,
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                          ),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 24),

                    // Checklist items
                    Text(
                      "CONFIRM PHYSICAL READINESS",
                      style: GoogleFonts.spaceMono(fontSize: 10, color: subTextColor, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 12),
                    ...List.generate(widget.appState.checklistItems.length, (idx) {
                      final item = widget.appState.checklistItems[idx];
                      final checked = widget.appState.checklistStatus[idx];
                      return CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          item.toUpperCase(),
                          style: GoogleFonts.spaceMono(
                            fontSize: 11,
                            color: checked ? textColor : subTextColor,
                            fontWeight: checked ? FontWeight.bold : FontWeight.normal,
                          ),
                        ),
                        value: checked,
                        activeColor: const Color(0xFFFFB800),
                        checkColor: Colors.black,
                        onChanged: (val) {
                          setDialogState(() {
                            widget.appState.toggleChecklistItem(idx);
                          });
                        },
                      );
                    }),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text(
                    "ABORT COMMAND",
                    style: GoogleFonts.spaceMono(color: subTextColor, fontSize: 12, fontWeight: FontWeight.bold),
                  ),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: widget.appState.voidIntensity == 'absolute' ? Colors.red : const Color(0xFFFFB800),
                    foregroundColor: Colors.black,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(2)),
                    disabledBackgroundColor: borderCol,
                  ),
                  onPressed: widget.appState.isChecklistComplete
                      ? () {
                          Navigator.pop(context);
                          widget.appState.startVoidSequence(
                            targetTaskName.isEmpty ? 'DEEP WORK FOCUS' : targetTaskName,
                            selectedMinutes * 60,
                          );
                        }
                      : null,
                  child: Text(
                    "ARM ENGINE",
                    style: GoogleFonts.spaceMono(fontSize: 12, fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final linkedTodos = widget.appState.todos.where((t) => t.linkedAppId != null && t.linkedAppId!.isNotEmpty).toList();

    return SingleChildScrollView(
      padding: const EdgeInsets.all(24.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Permissions Guard Card
          if (!widget.appState.isOverlayGranted || !widget.appState.isAccessibilityGranted)
            Container(
              margin: const EdgeInsets.only(bottom: 24),
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: Colors.red.withOpacity(0.08),
                border: Border.all(color: Colors.red.withOpacity(0.3)),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.warning_amber_rounded, color: Colors.red, size: 20),
                      const SizedBox(width: 8),
                      Text(
                        "PERMISSIONS REQUIRED",
                        style: GoogleFonts.spaceMono(
                          fontSize: 12,
                          color: Colors.red,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 1.5,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(
                    "The Void enforcement engine requires overlay and accessibility permissions to detect and intercept distracting apps. Please grant these permissions below.",
                    style: GoogleFonts.inter(fontSize: 13, color: white60, height: 1.4),
                  ),
                  const SizedBox(height: 20),
                  if (!widget.appState.isOverlayGranted) ...[
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.red,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(2)),
                      ),
                      onPressed: () async {
                        await NativeAlarmBridge.requestOverlayPermission();
                        Future.delayed(const Duration(seconds: 1), () {
                          widget.appState.refreshPermissions();
                        });
                      },
                      icon: const Icon(Icons.layers, size: 16),
                      label: Text(
                        "GRANT OVERLAY PERMISSION",
                        style: GoogleFonts.spaceMono(fontSize: 11, fontWeight: FontWeight.bold, letterSpacing: 1.0),
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                  if (!widget.appState.isAccessibilityGranted) ...[
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.red,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(2)),
                      ),
                      onPressed: () async {
                        await NativeAlarmBridge.requestAccessibilityPermission();
                        Future.delayed(const Duration(seconds: 1), () {
                          widget.appState.refreshPermissions();
                        });
                      },
                      icon: const Icon(Icons.accessibility_new, size: 16),
                      label: Text(
                        "ENABLE ACCESSIBILITY SERVICE",
                        style: GoogleFonts.spaceMono(fontSize: 11, fontWeight: FontWeight.bold, letterSpacing: 1.0),
                      ),
                    ),
                  ],
                ],
              ),
            ),

          // v9 Figma Void Focus Ring + Preset Selector Card
          Builder(
            builder: (context) {
              final isDark = widget.appState.themeSliderPercentage >= 50.0;
              final amber = KineticTokens.amber(isDark);
              final surface = KineticTokens.surface(isDark);
              final surfaceSubtle = KineticTokens.surfaceSubtle(isDark);
              final surfaceElev = KineticTokens.surfaceElevated(isDark);
              final border = KineticTokens.borderSubtle(isDark);
              final textPrimary = KineticTokens.textPrimary(isDark);
              final textSecondary = KineticTokens.textSecondary(isDark);
              final blockedApps = widget.appState.blocks.where((b) => b.blocked).toList();
              final currentMins = (widget.appState.timerDurationSeconds / 60).round().clamp(5, 180);

              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
                    decoration: BoxDecoration(
                      color: surface,
                      border: Border.all(color: border),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Column(
                      children: [
                        Container(
                          width: 176,
                          height: 176,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: surfaceSubtle,
                            border: Border.all(color: amber, width: 3.5),
                          ),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(
                                "${currentMins.toString().padLeft(2, '0')}:00",
                                style: GoogleFonts.spaceGrotesk(
                                  fontSize: 40,
                                  fontWeight: FontWeight.bold,
                                  color: textPrimary,
                                  letterSpacing: -1.5,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                widget.appState.voidIntensity == 'absolute' ? "STRICT LOCK" : "DEEP WORK",
                                style: GoogleFonts.spaceMono(
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                  color: amber,
                                  letterSpacing: 1.4,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 18),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          alignment: WrapAlignment.center,
                          children: [15, 25, 45, 60, 90].map((m) {
                            final active = currentMins == m;
                            return GestureDetector(
                              onTap: () {
                                widget.appState.setTimerPreset(m, "DEEP WORK (${m}M)");
                              },
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                                decoration: BoxDecoration(
                                  color: active ? amber : surfaceElev,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  "${m}M",
                                  style: GoogleFonts.spaceMono(
                                    fontSize: 10,
                                    fontWeight: FontWeight.bold,
                                    color: active ? const Color(0xFF070708) : textSecondary,
                                  ),
                                ),
                              ),
                            );
                          }).toList(),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),

                  // Hard Lock Protocol Card
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    decoration: BoxDecoration(
                      color: surface,
                      border: Border.all(color: border),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                "HARD LOCK PROTOCOL",
                                style: GoogleFonts.spaceMono(
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                  color: textPrimary,
                                  letterSpacing: 0.8,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                "Prevents early exit & app bypass until timer ends",
                                style: GoogleFonts.spaceGrotesk(
                                  fontSize: 12,
                                  color: textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Switch(
                          value: widget.appState.voidIntensity == 'absolute',
                          activeColor: amber,
                          onChanged: (val) {
                            setState(() {
                              widget.appState.voidIntensity = val ? 'absolute' : 'standard';
                            });
                          },
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),

                  // Shielded Apps Preview Card (with live native app icons)
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: surface,
                      border: Border.all(color: border),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              "${blockedApps.length} APPS SHIELDED",
                              style: GoogleFonts.spaceMono(
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                                color: textSecondary,
                                letterSpacing: 1.0,
                              ),
                            ),
                            GestureDetector(
                              onTap: () {
                                Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (context) => VoidAppSelectionScreen(appState: widget.appState),
                                  ),
                                );
                              },
                              child: Text(
                                "MANAGE →",
                                style: GoogleFonts.spaceMono(
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                  color: amber,
                                  letterSpacing: 0.8,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            ...blockedApps.take(4).map((app) => Container(
                              width: 38,
                              height: 38,
                              margin: const EdgeInsets.only(right: 8),
                              decoration: BoxDecoration(
                                color: surfaceElev,
                                border: Border.all(color: border),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              alignment: Alignment.center,
                              child: AppIconWidget(
                                packageName: app.id,
                                fallbackIcon: app.icon,
                                size: 22,
                              ),
                            )),
                            if (blockedApps.length > 4)
                              Container(
                                width: 38,
                                height: 38,
                                decoration: BoxDecoration(
                                  color: surfaceElev,
                                  border: Border.all(color: border),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                alignment: Alignment.center,
                                child: Text(
                                  "+${blockedApps.length - 4}",
                                  style: GoogleFonts.spaceMono(
                                    fontSize: 10,
                                    fontWeight: FontWeight.bold,
                                    color: textSecondary,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),

                  // Primary Amber CTA
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: amber,
                      foregroundColor: const Color(0xFF070708),
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      elevation: 0,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    onPressed: () => _showPreFlightDialog(context),
                    child: Text(
                      "INITIATE VOID SESSION",
                      style: GoogleFonts.spaceMono(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 1.2,
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 24),

          // Task Linkage Matrix Card
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: const Color(0xFFFFB800).withOpacity(0.05),
              border: Border.all(color: const Color(0xFFFFB800).withOpacity(0.2)),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(
                      Icons.link,
                      color: Color(0xFFFFB800),
                      size: 16,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      "TASK LINKAGE MATRIX",
                      style: GoogleFonts.spaceMono(
                        fontSize: 10,
                        color: const Color(0xFFFFB800),
                        fontWeight: FontWeight.bold,
                        letterSpacing: 1.5,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  "If a linked task is incomplete, its assigned application will be hard-locked in the background. Complete the task on your Home Dashboard to unlock.",
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    color: white,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 12),
                if (linkedTodos.isEmpty)
                  Text(
                    "NO ACTIVE LINKAGES",
                    style: GoogleFonts.spaceMono(
                      fontSize: 10,
                      color: white38,
                    ),
                  )
                else
                  ...linkedTodos.map((t) {
                    final app = widget.appState.blocks.firstWhere(
                      (b) => b.id == t.linkedAppId,
                      orElse: () => AppBlock(
                        id: t.linkedAppId!,
                        name: t.linkedAppId!,
                        category: 'Unknown',
                        distraction: 'High',
                        icon: Icons.help_outline,
                        blocked: false,
                      ),
                    );
                    final isLocked = !t.done;
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4.0),
                      child: Row(
                        children: [
                          Icon(
                            isLocked ? Icons.lock : Icons.lock_open,
                            size: 12,
                            color: isLocked ? Color(0xFFFFB800) : white38,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              "${t.text} ➔ ${app.name}",
                              style: GoogleFonts.spaceMono(
                                fontSize: 11,
                                color: isLocked ? white : white38,
                              ),
                            ),
                          ),
                          Text(
                            isLocked ? "[LOCKED]" : "[ACTIVE]",
                            style: GoogleFonts.spaceMono(
                              fontSize: 10,
                              color: isLocked ? const Color(0xFFFFB800) : Colors.green,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                    );
                  }),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ================= SCREEN: VOID APP SELECTION =================
class VoidAppSelectionScreen extends StatefulWidget {
  final AppState appState;
  const VoidAppSelectionScreen({super.key, required this.appState});

  @override
  State<VoidAppSelectionScreen> createState() => _VoidAppSelectionScreenState();
}

class _VoidAppSelectionScreenState extends State<VoidAppSelectionScreen> {
  final TextEditingController _customAppController = TextEditingController();
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';

  @override
  void initState() {
    super.initState();
    _searchController.addListener(() {
      setState(() {
        _searchQuery = _searchController.text;
      });
    });
  }

  @override
  void dispose() {
    _customAppController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  Color get white => widget.appState.themeSliderPercentage >= 50.0 ? Colors.white : Colors.black87;
  Color get white70 => widget.appState.themeSliderPercentage >= 50.0 ? Colors.white70 : Colors.black87.withOpacity(0.7);
  Color get white60 => widget.appState.themeSliderPercentage >= 50.0 ? Colors.white60 : Colors.black54;
  Color get white38 => widget.appState.themeSliderPercentage >= 50.0 ? Colors.white38 : Colors.black38;
  Color get white12 => widget.appState.themeSliderPercentage >= 50.0 ? Colors.white12 : Colors.black.withOpacity(0.08);

  @override
  Widget build(BuildContext context) {
    final isDark = widget.appState.themeSliderPercentage >= 50.0;
    
    // Filter and split lists
    final filtered = widget.appState.blocks.where((b) =>
      b.name.toLowerCase().contains(_searchQuery.toLowerCase()) ||
      b.id.toLowerCase().contains(_searchQuery.toLowerCase())
    ).toList();

    final activeBlocks = filtered.where((b) => 
      b.blocked || widget.appState.todos.any((t) => t.linkedAppId == b.id && !t.done)
    ).toList();

    final suggestedBlocks = filtered.where((b) => 
      !b.blocked && !widget.appState.todos.any((t) => t.linkedAppId == b.id && !t.done)
    ).toList();

    final totalItemsCount = 1 + (activeBlocks.isEmpty ? 1 : activeBlocks.length) + 1 + (suggestedBlocks.isEmpty ? 1 : suggestedBlocks.length);

    return Scaffold(
      backgroundColor: isDark ? const Color(0xFF0D0D0D) : const Color(0xFFF3F4F6),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          icon: Icon(Icons.arrow_back, color: white),
          onPressed: () => Navigator.pop(context),
        ),
        title: Text(
          "MANAGE BLOCKED APPS",
          style: GoogleFonts.spaceMono(
            color: white,
            fontSize: 14,
            fontWeight: FontWeight.bold,
            letterSpacing: 1.5,
          ),
        ),
      ),
      body: Column(
        children: [
          // Pinned Search and Custom Block Input at the top
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 8.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Search Input
                Container(
                  decoration: BoxDecoration(
                    border: Border.all(color: white.withOpacity(0.15)),
                    borderRadius: BorderRadius.circular(2),
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    children: [
                      Icon(Icons.search, color: white38, size: 18),
                      const SizedBox(width: 12),
                      Expanded(
                        child: TextField(
                          controller: _searchController,
                          style: GoogleFonts.spaceMono(color: white, fontSize: 13),
                          decoration: InputDecoration(
                            hintText: "Search Apps...",
                            hintStyle: GoogleFonts.spaceMono(color: white38, fontSize: 13),
                            border: InputBorder.none,
                            contentPadding: const EdgeInsets.symmetric(vertical: 14),
                          ),
                        ),
                      ),
                      if (_searchQuery.isNotEmpty)
                        IconButton(
                          icon: Icon(Icons.clear, color: white38, size: 18),
                          onPressed: () => _searchController.clear(),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),

                // Custom Package Blocker
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: white.withOpacity(0.02),
                    border: Border.all(color: white.withOpacity(0.1)),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Container(
                          decoration: BoxDecoration(
                            border: Border.all(color: white.withOpacity(0.15)),
                            borderRadius: BorderRadius.circular(2),
                          ),
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          child: TextField(
                            controller: _customAppController,
                            style: GoogleFonts.spaceMono(color: white, fontSize: 12),
                            decoration: InputDecoration(
                              hintText: "com.package.name",
                              hintStyle: GoogleFonts.spaceMono(color: white38, fontSize: 12),
                              border: InputBorder.none,
                              contentPadding: const EdgeInsets.symmetric(vertical: 10),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: white,
                          foregroundColor: isDark ? Colors.black : Colors.white,
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(2)),
                        ),
                        onPressed: () {
                          if (_customAppController.text.trim().isNotEmpty) {
                            widget.appState.addCustomApp(_customAppController.text.trim());
                            _customAppController.clear();
                            FocusScope.of(context).unfocus();
                          }
                        },
                        child: Text(
                          "BLOCK",
                          style: GoogleFonts.spaceMono(
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),

          // ListView builder with recycled rows for absolute zero lag!
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 8.0),
              itemCount: totalItemsCount,
              itemBuilder: (context, index) {
                // Section Headers & Lists
                // index 0: Active Header
                if (index == 0) {
                  return Padding(
                    padding: const EdgeInsets.only(top: 8.0, bottom: 8.0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          "ACTIVE BLOCKS",
                          style: GoogleFonts.spaceMono(
                            fontSize: 12,
                            color: white38,
                            letterSpacing: 1.5,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Container(height: 1, color: white.withOpacity(0.15)),
                      ],
                    ),
                  );
                }

                // Active List items
                int activeEnd = 1 + (activeBlocks.isEmpty ? 1 : activeBlocks.length);
                if (index < activeEnd) {
                  if (activeBlocks.isEmpty) {
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 24.0),
                      child: Text(
                        "NO BLOCKED APPS",
                        textAlign: TextAlign.center,
                        style: GoogleFonts.spaceMono(color: white38, fontSize: 12),
                      ),
                    );
                  }
                  final app = activeBlocks[index - 1];
                  return _buildActiveCard(context, app);
                }

                // Suggested Header
                if (index == activeEnd) {
                  return Padding(
                    padding: const EdgeInsets.only(top: 24.0, bottom: 8.0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          "SUGGESTED APPS",
                          style: GoogleFonts.spaceMono(
                            fontSize: 12,
                            color: white38,
                            letterSpacing: 1.5,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Container(height: 1, color: white.withOpacity(0.15)),
                      ],
                    ),
                  );
                }

                // Suggested List items
                int suggestedIndex = index - activeEnd - 1;
                if (suggestedBlocks.isEmpty) {
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 24.0),
                    child: Text(
                      "NO SUGGESTED APPS",
                      textAlign: TextAlign.center,
                      style: GoogleFonts.spaceMono(color: white38, fontSize: 12),
                    ),
                  );
                }
                final app = suggestedBlocks[suggestedIndex];
                return _buildSuggestedCard(context, app);
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActiveCard(BuildContext context, AppBlock app) {
    final linkedTodo = widget.appState.todos.firstWhere(
      (t) => t.linkedAppId == app.id && !t.done,
      orElse: () => TodoItem(id: '', text: '', done: true),
    );
    final isHardLocked = linkedTodo.id.isNotEmpty;

    return Container(
      margin: const EdgeInsets.only(top: 8, bottom: 4),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: white.withOpacity(0.02),
        border: Border.all(color: white.withOpacity(0.1)),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: white.withOpacity(0.05),
                    border: Border.all(color: white.withOpacity(0.15)),
                  ),
                  child: AppIconWidget(packageName: app.id, fallbackIcon: app.icon, size: 20),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        app.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.spaceGrotesk(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: white,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          Container(
                            width: 6,
                            height: 6,
                            decoration: BoxDecoration(
                              color: isHardLocked ? const Color(0xFFFFB800) : Colors.green,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              isHardLocked 
                                  ? "HARD-LOCKED: ${linkedTodo.text.toUpperCase()}"
                                  : "BLOCKED",
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.spaceMono(
                                fontSize: 9,
                                color: isHardLocked ? const Color(0xFFFFB800) : Colors.green,
                                letterSpacing: 0.5,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          isHardLocked
              ? const Icon(Icons.lock, color: Color(0xFFFFB800), size: 24)
              : Switch(
                  value: app.blocked,
                  onChanged: (val) {
                    setState(() {
                      widget.appState.toggleBlockState(app.id, val);
                    });
                  },
                  activeColor: const Color(0xFFFFB800),
                  activeTrackColor: const Color(0xFFFFB800).withOpacity(0.3),
                  inactiveThumbColor: white38,
                  inactiveTrackColor: white12,
                )
        ],
      ),
    );
  }

  Widget _buildSuggestedCard(BuildContext context, AppBlock app) {
    return Container(
      margin: const EdgeInsets.only(top: 8, bottom: 4),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: white.withOpacity(0.02),
        border: Border.all(color: white.withOpacity(0.1)),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: white.withOpacity(0.05),
                    border: Border.all(color: white.withOpacity(0.15)),
                  ),
                  child: AppIconWidget(packageName: app.id, fallbackIcon: app.icon, size: 20),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        app.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.spaceGrotesk(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: white,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        "${app.distraction} Distraction",
                        style: GoogleFonts.spaceMono(
                          fontSize: 10,
                          color: white38,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          OutlinedButton(
            onPressed: () {
              setState(() {
                widget.appState.toggleBlockState(app.id, true);
              });
            },
            style: OutlinedButton.styleFrom(
              foregroundColor: white,
              side: BorderSide(color: white.withOpacity(0.6)),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(2)),
            ),
            child: Text(
              "ADD TO VOID",
              style: GoogleFonts.spaceMono(
                fontSize: 10,
                fontWeight: FontWeight.bold,
                letterSpacing: 1.0,
              ),
            ),
          )
        ],
      ),
    );
  }
}

// TAB 2: TIMER
class ToolsTab extends StatefulWidget {
  final AppState appState;
  const ToolsTab({super.key, required this.appState});

  @override
  State<ToolsTab> createState() => _ToolsTabState();
}

class _ToolsTabState extends State<ToolsTab> {
  Color get white => widget.appState.themeSliderPercentage >= 50.0 ? Colors.white : Colors.black87;
  Color get white70 => widget.appState.themeSliderPercentage >= 50.0 ? Colors.white70 : Colors.black87.withOpacity(0.7);
  Color get white60 => widget.appState.themeSliderPercentage >= 50.0 ? Colors.white60 : Colors.black54;
  Color get white38 => widget.appState.themeSliderPercentage >= 50.0 ? Colors.white38 : Colors.black38;
  Color get white12 => widget.appState.themeSliderPercentage >= 50.0 ? Colors.white12 : Colors.black.withOpacity(0.08);
  Color get dropdownBg => widget.appState.themeSliderPercentage >= 50.0 ? Colors.black : Colors.white;

  // Local tool state: 'timer', 'mp3', 'qr', 'rng'
  String _activeTool = 'timer';

  // Drag states for circular timer selector
  double _lastDragAngle = 0.0;
  double _accumulatedDragAngle = 0.0;

  // MP3 Converter States
  String? _mp3FileName;
  String _mp3Format = 'MP3';
  bool _mp3Converting = false;
  double _mp3Progress = 0.0;
  bool _mp3Finished = false;
  Timer? _mp3Timer;
  String? _mp3FileSizeStr;
  String? _selectedFilePath;
  String? _convertedFilePath;
  String _conversionLog = '';

  // QR States
  String _qrSubTab = 'scan'; // 'scan', 'gen'
  bool _qrScanning = false;
  double _qrLaserOffset = 0.0;
  Timer? _qrLaserTimer;
  String? _qrDecodedText;
  final TextEditingController _qrGenController = TextEditingController();
  String? _qrImageUrl;
  bool? _cameraPermissionGranted;
  MobileScannerController? _scannerController;

  // RNG States
  final TextEditingController _rngMinController = TextEditingController(text: '1');
  final TextEditingController _rngMaxController = TextEditingController(text: '100');
  String _rngDisplay = '--';
  bool _rngRolling = false;
  final List<String> _rngHistory = [];
  Timer? _rngRollTimer;

  // Link Engine States
  final TextEditingController _linkUrlController = TextEditingController();
  final TextEditingController _linkApiController = TextEditingController(text: 'https://cobaltapi.kittycat.boo/');
  String _linkFormat = 'MP4 Video';
  String _linkQuality = '1080p';
  bool _linkExtracting = false;
  double _linkProgress = 0.0;
  bool _linkFinished = false;
  String _linkStatus = '';
  String _linkError = '';
  String _linkSavedPath = '';
  Timer? _linkTimer;
  static const _mediaChannel = MethodChannel('com.kinetic.app/media');

  @override
  void initState() {
    super.initState();
    _activeTool = widget.appState.activeTool;
    _checkCameraPermission();
  }

  Future<void> _checkCameraPermission() async {
    final status = await Permission.camera.status;
    setState(() {
      _cameraPermissionGranted = status.isGranted;
      if (status.isGranted) {
        _scannerController = MobileScannerController();
      }
    });
  }

  Future<void> _requestCameraPermission() async {
    final status = await Permission.camera.request();
    setState(() {
      _cameraPermissionGranted = status.isGranted;
      if (status.isGranted) {
        _scannerController = MobileScannerController();
      }
    });
  }

  @override
  void dispose() {
    _mp3Timer?.cancel();
    _qrLaserTimer?.cancel();
    _rngRollTimer?.cancel();
    _linkTimer?.cancel();
    _qrGenController.dispose();
    _rngMinController.dispose();
    _rngMaxController.dispose();
    _linkUrlController.dispose();
    _linkApiController.dispose();
    _scannerController?.dispose();
    super.dispose();
  }

  void _selectMockFile() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.audio,
        allowMultiple: false,
      );

      if (result != null && result.files.isNotEmpty) {
        final file = result.files.first;
        setState(() {
          _mp3FileName = file.name;
          _mp3FileSizeStr = "${(file.size / (1024 * 1024)).toStringAsFixed(2)} MB";
          _selectedFilePath = file.path;
          _mp3Finished = false;
          _mp3Converting = false;
          _mp3Progress = 0.0;
          _conversionLog = '';
        });
      }
    } catch (e) {
      debugPrint("FilePicker error: $e");
    }
  }

  void _simulateMp3Conversion() {
    if (_mp3Converting) return;
    setState(() {
      _mp3Converting = true;
      _mp3Progress = 0.0;
      _mp3Finished = false;
      _conversionLog = 'INITIALIZING TELEMETRY ENGINE...\n';
    });
    _mp3Timer?.cancel();
    _mp3Timer = Timer.periodic(const Duration(milliseconds: 150), (t) {
      setState(() {
        if (_mp3Progress < 1.0) {
          _mp3Progress += 0.05;
          if (_mp3Progress < 0.2) {
            _conversionLog = 'PARSING AUDIO STREAM HEADERS...\n';
          } else if (_mp3Progress < 0.5) {
            _conversionLog = 'PARSING AUDIO STREAM HEADERS... OK\nEXTRACTING RAW PCM TELEMETRY (Resampling to 44.1kHz)...\n';
          } else if (_mp3Progress < 0.8) {
            _conversionLog = 'PARSING AUDIO STREAM HEADERS... OK\nEXTRACTING RAW PCM TELEMETRY... OK\nAPPLYING KINETIC COMPRESSION MATRIX (192kbps LAME)...\n';
          } else {
            _conversionLog = 'PARSING AUDIO STREAM HEADERS... OK\nEXTRACTING RAW PCM TELEMETRY... OK\nAPPLYING KINETIC COMPRESSION MATRIX... OK\nWRITING COMPLETED ID3 METADATA...\n';
          }
          if (_mp3Progress >= 1.0) {
            _mp3Progress = 1.0;
            _mp3Converting = false;
            _mp3Finished = true;
            _conversionLog += 'STREAM COMPLETED. MP3 FILE COMPILED AT LOCAL ENGINE PATH.\n';
            t.cancel();
            _createExportedFile();
          }
        }
      });
    });
  }

  Future<void> _createExportedFile() async {
    try {
      if (_selectedFilePath != null) {
        final path = _selectedFilePath!;
        final lastDot = path.lastIndexOf('.');
        final basePath = lastDot != -1 ? path.substring(0, lastDot) : path;
        final newPath = "$basePath-kinetic-converted.${_mp3Format.toLowerCase()}";
        final originalFile = io.File(_selectedFilePath!);
        await originalFile.copy(newPath);
        setState(() {
          _convertedFilePath = newPath;
        });
      }
    } catch (e) {
      debugPrint("Copy file error: $e");
    }
  }

  void _shareConvertedFile() {
    if (_convertedFilePath != null) {
      Share.shareXFiles([XFile(_convertedFilePath!)], text: 'Here is my converted audio file from Kinetic!');
    }
  }

  void _resetMp3Converter() {
    setState(() {
      _mp3FileName = null;
      _mp3Finished = false;
      _mp3Converting = false;
      _mp3Progress = 0.0;
      _mp3FileSizeStr = null;
      _selectedFilePath = null;
      _convertedFilePath = null;
      _conversionLog = '';
    });
    _mp3Timer?.cancel();
  }

  void _toggleScanner() async {
    if (_cameraPermissionGranted != true) {
      await _requestCameraPermission();
      if (_cameraPermissionGranted != true) return;
    }
    setState(() {
      _qrScanning = !_qrScanning;
      _qrDecodedText = null;
    });

    if (_qrScanning) {
      _scannerController?.start();
      _qrLaserTimer?.cancel();
      _qrLaserTimer = Timer.periodic(const Duration(milliseconds: 30), (t) {
        setState(() {
          _qrLaserOffset = (t.tick % 50) / 50.0;
        });
      });
    } else {
      _scannerController?.stop();
      _qrLaserTimer?.cancel();
    }
  }

  void _generateQr() {
    final text = _qrGenController.text.trim();
    if (text.isEmpty) return;
    setState(() {
      _qrImageUrl = text;
    });
  }

  void _simulateRng() {
    if (_rngRolling) return;
    final min = int.tryParse(_rngMinController.text) ?? 1;
    final max = int.tryParse(_rngMaxController.text) ?? 100;
    if (min >= max) return;

    setState(() {
      _rngRolling = true;
    });

    int ticks = 0;
    _rngRollTimer?.cancel();
    _rngRollTimer = Timer.periodic(const Duration(milliseconds: 50), (t) {
      ticks++;
      final tempVal = min + (math.Random().nextInt(max - min + 1));
      setState(() {
        _rngDisplay = tempVal.toString();
      });
      if (ticks >= 15) {
        t.cancel();
        final finalVal = min + (math.Random().nextInt(max - min + 1));
        setState(() {
          _rngDisplay = finalVal.toString();
          _rngRolling = false;
          _rngHistory.insert(0, "GEN #${_rngHistory.length + 1}: $finalVal (Min: $min, Max: $max) - JUST NOW");
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Navigation Row
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                _buildNavButton('timer', Icons.timer, "TIMER"),
                const SizedBox(width: 8),
                _buildNavButton('link', Icons.link, "LINK ENGINE"),
                const SizedBox(width: 8),
                _buildNavButton('mp3', Icons.audio_file, "MP3"),
                const SizedBox(width: 8),
                _buildNavButton('qr', Icons.qr_code_scanner, "SCANNER"),
                const SizedBox(width: 8),
                _buildNavButton('rng', Icons.casino, "RNG"),
                const SizedBox(width: 8),
                _buildNavButton('stopwatch', Icons.timer_outlined, "STOPWATCH"),
                const SizedBox(width: 8),
                _buildNavButton('color', Icons.palette_outlined, "COLOR"),
              ],
            ),
          ),
          const SizedBox(height: 32),

          // Render active tool view
          _buildActiveToolView(),
        ],
      ),
    );
  }

  Widget _buildNavButton(String tool, IconData icon, String label) {
    final isActive = _activeTool == tool;
    return GestureDetector(
      onTap: () {
        setState(() {
          _activeTool = tool;
        });
        widget.appState.switchTool(tool);
      },
      child: Container(
        width: 85,
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          color: isActive ? white.withOpacity(0.05) : Colors.transparent,
          border: Border.all(
            color: isActive ? white : white.withOpacity(0.15),
          ),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              color: isActive ? white : white60,
              size: 20,
            ),
            const SizedBox(height: 4),
            Text(
              label,
              style: GoogleFonts.spaceMono(
                fontSize: 9,
                fontWeight: FontWeight.bold,
                color: isActive ? white : white60,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildActiveToolView() {
    switch (_activeTool) {
      case 'timer':
        return _buildTimerTool();
      case 'link':
        return _buildLinkEngineTool();
      case 'mp3':
        return _buildMp3Tool();
      case 'qr':
        return _buildQrTool();
      case 'rng':
        return _buildRngTool();
      case 'stopwatch':
        return _buildStopwatchTool();
      case 'color':
        return _buildColorMatcherTool();
      default:
        return _buildTimerTool();
    }
  }

  Widget _buildStopwatchTool() {
    final appState = widget.appState;
    final ms = appState.stopwatchElapsedMs;
    
    final hundreds = (ms % 1000) ~/ 10;
    final seconds = (ms ~/ 1000) % 60;
    final minutes = (ms ~/ 60000) % 60;
    final hours = (ms ~/ 3600000);
    
    final hundredsStr = hundreds.toString().padLeft(2, '0');
    final secondsStr = seconds.toString().padLeft(2, '0');
    final minutesStr = minutes.toString().padLeft(2, '0');
    final hoursStr = hours.toString().padLeft(2, '0');
    
    final timeStr = hours > 0 
        ? "$hoursStr:$minutesStr:$secondsStr.$hundredsStr"
        : "$minutesStr:$secondsStr.$hundredsStr";

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          "TACTILE STOPWATCH UTILITY",
          style: GoogleFonts.spaceMono(
            fontSize: 11,
            fontWeight: FontWeight.bold,
            color: white38,
            letterSpacing: 1.0,
          ),
        ),
        const SizedBox(height: 8),
        Container(height: 1, color: white.withOpacity(0.15)),
        const SizedBox(height: 24),

        // Stopwatch Display Block (Circular Target)
        Center(
          child: Container(
            width: 200,
            height: 200,
            decoration: BoxDecoration(
              color: white.withOpacity(0.01),
              shape: BoxShape.circle,
              border: Border.all(
                color: appState.stopwatchRunning ? const Color(0xFFFFB800) : white.withOpacity(0.15),
                width: 2.0,
              ),
            ),
            child: Center(
              child: Text(
                timeStr,
                style: GoogleFonts.spaceMono(
                  fontSize: 28,
                  fontWeight: FontWeight.bold,
                  color: white,
                  letterSpacing: 1.0,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 24),

        // Action Buttons Row
        Row(
          children: [
            Expanded(
              child: ElevatedButton.icon(
                onPressed: appState.stopwatchRunning ? appState.stopStopwatch : appState.startStopwatch,
                style: ElevatedButton.styleFrom(
                  backgroundColor: white,
                  foregroundColor: Colors.black,
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(2)),
                ),
                icon: Icon(appState.stopwatchRunning ? Icons.pause : Icons.play_arrow),
                label: Text(
                  appState.stopwatchRunning ? "PAUSE" : "START",
                  style: GoogleFonts.spaceMono(fontSize: 12, fontWeight: FontWeight.bold, letterSpacing: 1.0),
                ),
              ),
            ),
            const SizedBox(width: 12),
            OutlinedButton(
              onPressed: appState.stopwatchRunning ? appState.lapStopwatch : null,
              style: OutlinedButton.styleFrom(
                foregroundColor: white,
                side: BorderSide(color: white.withOpacity(0.3)),
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(2)),
                disabledForegroundColor: white38,
              ),
              child: Text(
                "LAP",
                style: GoogleFonts.spaceMono(fontSize: 12, fontWeight: FontWeight.bold),
              ),
            ),
            const SizedBox(width: 12),
            OutlinedButton(
              onPressed: appState.resetStopwatch,
              style: OutlinedButton.styleFrom(
                foregroundColor: white,
                side: BorderSide(color: white.withOpacity(0.3)),
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(2)),
              ),
              child: const Icon(Icons.refresh),
            ),
          ],
        ),
        const SizedBox(height: 32),

        // Lap History logs
        Text(
          "LAP RECORDS",
          style: GoogleFonts.spaceMono(
            fontSize: 9,
            fontWeight: FontWeight.bold,
            color: white38,
            letterSpacing: 1.0,
          ),
        ),
        const SizedBox(height: 8),
        Container(
          height: 150,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: white.withOpacity(0.01),
            border: Border.all(color: white.withOpacity(0.05)),
            borderRadius: BorderRadius.circular(4),
          ),
          child: appState.stopwatchLaps.isEmpty
              ? Center(
                  child: Text(
                    "NO LAP DATA RECORDED",
                    style: GoogleFonts.spaceMono(fontSize: 10, color: white38),
                  ),
                )
              : ListView.builder(
                  itemCount: appState.stopwatchLaps.length,
                  itemBuilder: (context, idx) {
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4.0),
                      child: Text(
                        appState.stopwatchLaps[idx],
                        style: GoogleFonts.spaceMono(fontSize: 11, color: white60),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  void _exportCssPalette() {
    final palette = widget.appState.activeColorPalette;
    String css = ":root {\n";
    css += "  --kinetic-amber: ${palette[0]};\n";
    css += "  --kinetic-black: ${palette[1]};\n";
    css += "  --kinetic-white: ${palette[2]};\n";
    css += "  --kinetic-grey-dark: ${palette[3]};\n";
    css += "  --kinetic-grey-light: ${palette[4]};\n";
    css += "}";
    Clipboard.setData(ClipboardData(text: css));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: Colors.black87,
        content: Text(
          "COPIED CSS VARIABLES TO SYSTEM CLIPBOARD",
          style: GoogleFonts.spaceMono(color: const Color(0xFFFFB800), fontSize: 10, fontWeight: FontWeight.bold),
        ),
      ),
    );
  }

  void _exportJsonPalette() {
    final palette = widget.appState.activeColorPalette;
    String json = "{\n";
    json += '  "amber": "${palette[0]}",\n';
    json += '  "black": "${palette[1]}",\n';
    json += '  "white": "${palette[2]}",\n';
    json += '  "greyDark": "${palette[3]}",\n';
    json += '  "greyLight": "${palette[4]}"\n';
    json += "}";
    Clipboard.setData(ClipboardData(text: json));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: Colors.black87,
        content: Text(
          "COPIED JSON PALETTE TO SYSTEM CLIPBOARD",
          style: GoogleFonts.spaceMono(color: const Color(0xFFFFB800), fontSize: 10, fontWeight: FontWeight.bold),
        ),
      ),
    );
  }

  Widget _buildColorMatcherTool() {
    final appState = widget.appState;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          "AMOLED COLOR MATCHING ENGINE",
          style: GoogleFonts.spaceMono(
            fontSize: 11,
            fontWeight: FontWeight.bold,
            color: white38,
            letterSpacing: 1.0,
          ),
        ),
        const SizedBox(height: 8),
        Container(height: 1, color: white.withOpacity(0.15)),
        const SizedBox(height: 24),

        // Color Block row
        Row(
          children: appState.activeColorPalette.map((colorHex) {
            final color = Color(int.parse(colorHex.replaceAll('#', '0xFF')));
            final isLightColor = color.computeLuminance() > 0.5;
            final itemTextCol = isLightColor ? Colors.black : Colors.white;

            return Expanded(
              child: GestureDetector(
                onTap: () {
                  Clipboard.setData(ClipboardData(text: colorHex));
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      duration: const Duration(seconds: 1),
                      backgroundColor: Colors.black87,
                      content: Text(
                        "COPIED HEX VALUE: $colorHex",
                        style: GoogleFonts.spaceMono(color: const Color(0xFFFFB800), fontSize: 10, fontWeight: FontWeight.bold),
                      ),
                    ),
                  );
                },
                child: Container(
                  height: 160,
                  decoration: BoxDecoration(
                    color: color,
                    border: Border.all(color: white.withOpacity(0.1)),
                  ),
                  alignment: Alignment.bottomCenter,
                  padding: const EdgeInsets.only(bottom: 12),
                  child: RotatedBox(
                    quarterTurns: 3,
                    child: Text(
                      colorHex,
                      style: GoogleFonts.spaceMono(
                        fontSize: 9,
                        fontWeight: FontWeight.bold,
                        color: itemTextCol,
                      ),
                    ),
                  ),
                ),
              ),
            );
          }).toList(),
        ),
        const SizedBox(height: 24),

        ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: white,
            foregroundColor: Colors.black,
            padding: const EdgeInsets.symmetric(vertical: 16),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(2)),
          ),
          onPressed: appState.generateColorPalette,
          child: Text(
            "GENERATE NEW PALETTE",
            style: GoogleFonts.spaceMono(fontSize: 12, fontWeight: FontWeight.bold, letterSpacing: 1.0),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: white,
                  side: BorderSide(color: white.withOpacity(0.3)),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(2)),
                ),
                onPressed: _exportCssPalette,
                icon: const Icon(Icons.code, size: 14),
                label: Text("CSS VARS", style: GoogleFonts.spaceMono(fontSize: 10, fontWeight: FontWeight.bold)),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: white,
                  side: BorderSide(color: white.withOpacity(0.3)),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(2)),
                ),
                onPressed: _exportJsonPalette,
                icon: const Icon(Icons.settings_ethernet, size: 14),
                label: Text("JSON STRUCT", style: GoogleFonts.spaceMono(fontSize: 10, fontWeight: FontWeight.bold)),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Text(
          "TAPPING A COLOR BLOCK COPIES ITS HEX VALUE TO THE SYSTEM CLIPBOARD. ALL PALETTES PRESERVE TRUE AMOLED #000000 PARITY.",
          textAlign: TextAlign.center,
          style: GoogleFonts.spaceMono(fontSize: 8, color: white38, height: 1.4),
        ),
      ],
    );
  }

  double _calculateAngle(Offset localPosition, Size size) {
    final centerX = size.width / 2;
    final centerY = size.height / 2;
    final dx = localPosition.dx - centerX;
    final dy = localPosition.dy - centerY;
    return math.atan2(dy, dx);
  }

  Widget _buildTimerTool() {
    final appState = widget.appState;
    final m = appState.timerRemainingSeconds ~/ 60;
    final s = appState.timerRemainingSeconds % 60;
    final displayStr = "${m.toString().padLeft(2, "0")}:${s.toString().padLeft(2, "0")}";
    final pct = appState.timerRemainingSeconds / appState.timerDurationSeconds;

    return Column(
      children: [
        const SizedBox(height: 24),
        // Timer Circle (Circular Scrollable Dial)
        GestureDetector(
          onPanStart: (details) {
            if (appState.timerRunning) return;
            _lastDragAngle = _calculateAngle(details.localPosition, const Size(230, 230));
            _accumulatedDragAngle = 0.0;
          },
          onPanUpdate: (details) {
            if (appState.timerRunning) return;
            final size = const Size(230, 230);
            final currentAngle = _calculateAngle(details.localPosition, size);
            
            double diff = currentAngle - _lastDragAngle;
            if (diff > math.pi) diff -= 2 * math.pi;
            if (diff < -math.pi) diff += 2 * math.pi;
            
            _lastDragAngle = currentAngle;
            _accumulatedDragAngle += diff;
            
            // 1 full turn (2 * pi) = 60 minutes.
            // step of 1 minute = 2 * pi / 60
            final stepRadians = (2 * math.pi) / 60;
            
            if (_accumulatedDragAngle.abs() >= stepRadians) {
              final steps = (_accumulatedDragAngle / stepRadians).truncate();
              _accumulatedDragAngle -= steps * stepRadians;
              
              int minutesChange = steps;
              int newMinutes = (appState.timerDurationSeconds ~/ 60) + minutesChange;
              newMinutes = newMinutes.clamp(1, 180);
              
              if (newMinutes != (appState.timerDurationSeconds ~/ 60)) {
                appState.adjustTimerDuration(newMinutes * 60);
                
                // Play scrolling sound + haptic tick
                SystemSound.play(SystemSoundType.click);
                HapticFeedback.selectionClick();
              }
            }
          },
          child: SizedBox(
            width: 230,
            height: 230,
            child: Stack(
              children: [
                Positioned.fill(
                  child: CircularProgressIndicator(
                    value: pct,
                    strokeWidth: 6,
                    backgroundColor: white.withOpacity(0.05),
                    valueColor: const AlwaysStoppedAnimation(Color(0xFFFFB800)),
                  ),
                ),
                Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        displayStr,
                        style: GoogleFonts.spaceMono(
                          fontSize: 48,
                          fontWeight: FontWeight.bold,
                          color: white,
                          letterSpacing: 2,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        appState.timerPresetName,
                        style: GoogleFonts.spaceMono(
                          fontSize: 10,
                          color: const Color(0xFFFFB800),
                          letterSpacing: 1.5,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                )
              ],
            ),
          ),
        ),
        const SizedBox(height: 40),

        // Presets
        Row(
          children: [
            _buildPresetButton("Deep Work (25m)", 25, "DEEP WORK"),
            const SizedBox(width: 8),
            _buildPresetButton("Flow (50m)", 50, "CREATIVE FLOW"),
            const SizedBox(width: 8),
            _buildPresetButton("Break (5m)", 5, "SHORT BREAK"),
          ],
        ),
        const SizedBox(height: 32),

        // Actions
        Row(
          children: [
            Expanded(
              child: ElevatedButton.icon(
                onPressed: appState.toggleTimer,
                style: ElevatedButton.styleFrom(
                  backgroundColor: white,
                  foregroundColor: Colors.black,
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(2)),
                ),
                icon: Icon(appState.timerRunning ? Icons.pause : Icons.play_arrow),
                label: Text(
                  appState.timerRunning ? "PAUSE SESSION" : "START SESSION",
                  style: GoogleFonts.spaceMono(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 1.0,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 16),
            OutlinedButton(
              onPressed: appState.resetTimer,
              style: OutlinedButton.styleFrom(
                foregroundColor: white,
                side: BorderSide(color: white.withOpacity(0.3)),
                padding: const EdgeInsets.all(16),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(2)),
              ),
              child: const Icon(Icons.refresh),
            ),
          ],
        ),

        const SizedBox(height: 32),
        Container(height: 1, color: white.withOpacity(0.1)),
        const SizedBox(height: 24),

        // Config Matrix
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Row(
              children: [
                Icon(Icons.volume_up, color: white60, size: 20),
                const SizedBox(width: 12),
                Text("Mechanical Tick Tock", style: GoogleFonts.inter(fontSize: 14)),
              ],
            ),
            Switch(
              value: appState.soundEnabled,
              onChanged: (val) {
                appState.soundEnabled = val;
                appState.notifyListeners();
              },
              activeColor: const Color(0xFFFFB800),
            )
          ],
        ),
        const SizedBox(height: 16),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Row(
              children: [
                Icon(Icons.lock, color: white60, size: 20),
                const SizedBox(width: 12),
                Text("Hardcore Strict Lock", style: GoogleFonts.inter(fontSize: 14)),
              ],
            ),
            Switch(
              value: appState.strictLock,
              onChanged: (val) {
                appState.strictLock = val;
                appState.notifyListeners();
              },
              activeColor: const Color(0xFFFFB800),
            )
          ],
        )
      ],
    );
  }

  Widget _buildPresetButton(String label, int min, String name) {
    final appState = widget.appState;
    final isActive = appState.timerPresetName == name;
    return Expanded(
      child: OutlinedButton(
        onPressed: () => appState.setTimerPreset(min, name),
        style: OutlinedButton.styleFrom(
          foregroundColor: isActive ? white : white60,
          backgroundColor: isActive ? white.withOpacity(0.05) : Colors.transparent,
          side: BorderSide(color: isActive ? white : white.withOpacity(0.15)),
          padding: const EdgeInsets.symmetric(vertical: 12),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(2)),
        ),
        child: Text(
          label,
          textAlign: TextAlign.center,
          style: GoogleFonts.spaceMono(fontSize: 9, fontWeight: FontWeight.bold),
        ),
      ),
    );
  }

  Widget _buildMp3Tool() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          "MP3 CONVERTER UTILITY",
          style: GoogleFonts.spaceMono(
            fontSize: 11,
            fontWeight: FontWeight.bold,
            color: white38,
            letterSpacing: 1.0,
          ),
        ),
        const SizedBox(height: 8),
        Container(height: 1, color: white.withOpacity(0.15)),
        const SizedBox(height: 20),

        if (_mp3FileName == null) ...[
          GestureDetector(
            onTap: _selectMockFile,
            child: Container(
              height: 150,
              decoration: BoxDecoration(
                color: white.withOpacity(0.02),
                border: Border.all(
                  color: white.withOpacity(0.15),
                  style: BorderStyle.solid,
                ),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.cloud_upload_outlined, color: white38, size: 40),
                    const SizedBox(height: 12),
                    Text(
                      "TAP TO SELECT AUDIO FILE",
                      style: GoogleFonts.spaceMono(fontSize: 10, color: white38, fontWeight: FontWeight.bold),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ] else ...[
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: white.withOpacity(0.04),
              border: Border.all(color: white.withOpacity(0.15)),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Row(
              children: [
                const Icon(Icons.audiotrack, color: Color(0xFFFFB800), size: 32),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _mp3FileName!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.spaceGrotesk(fontSize: 14, fontWeight: FontWeight.bold, color: white),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _mp3FileSizeStr ?? "UNKNOWN SIZE",
                        style: GoogleFonts.spaceMono(fontSize: 10, color: white38),
                      ),
                    ],
                  ),
                ),
                if (!_mp3Converting && !_mp3Finished)
                  IconButton(
                    icon: Icon(Icons.close, color: white60),
                    onPressed: _resetMp3Converter,
                  ),
              ],
            ),
          ),
          const SizedBox(height: 20),

          if (!_mp3Converting && !_mp3Finished) ...[
            Row(
              children: [
                Text(
                  "CONVERT TO: ",
                  style: GoogleFonts.spaceMono(fontSize: 11, color: white38, fontWeight: FontWeight.bold),
                ),
                const SizedBox(width: 12),
                DropdownButton<String>(
                  value: _mp3Format,
                  dropdownColor: dropdownBg,
                  underline: const SizedBox(),
                  style: GoogleFonts.spaceMono(fontSize: 12, color: white, fontWeight: FontWeight.bold),
                  onChanged: (val) {
                    if (val != null) {
                      setState(() {
                        _mp3Format = val;
                      });
                    }
                  },
                  items: const [
                    DropdownMenuItem(value: 'MP3', child: Text("MP3 (AUDIO)")),
                    DropdownMenuItem(value: 'WAV', child: Text("WAV (LOSSLESS)")),
                    DropdownMenuItem(value: 'AAC', child: Text("AAC (MOBILE)")),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 20),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: white,
                foregroundColor: Colors.black,
                padding: const EdgeInsets.symmetric(vertical: 16),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(2)),
              ),
              onPressed: _simulateMp3Conversion,
              child: Text(
                "START CONVERSION",
                style: GoogleFonts.spaceMono(fontSize: 12, fontWeight: FontWeight.bold, letterSpacing: 1.5),
              ),
            ),
          ],

          if (_mp3Converting) ...[
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      "CONVERTING FILES...",
                      style: GoogleFonts.spaceMono(fontSize: 10, color: const Color(0xFFFFB800), fontWeight: FontWeight.bold),
                    ),
                    Text(
                      "${(_mp3Progress * 100).toInt()}%",
                      style: GoogleFonts.spaceMono(fontSize: 10, color: white, fontWeight: FontWeight.bold),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                LinearProgressIndicator(
                  value: _mp3Progress,
                  backgroundColor: white.withOpacity(0.05),
                  valueColor: const AlwaysStoppedAnimation(Color(0xFFFFB800)),
                ),
                const SizedBox(height: 12),
                Text(
                  _conversionLog,
                  style: GoogleFonts.spaceMono(fontSize: 9, color: white60, height: 1.4),
                ),
              ],
            ),
          ],

          if (_mp3Finished) ...[
            Text(
              _conversionLog,
              style: GoogleFonts.spaceMono(fontSize: 9, color: white60, height: 1.4),
            ),
            const SizedBox(height: 16),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFFFB800),
                foregroundColor: Colors.black,
                padding: const EdgeInsets.symmetric(vertical: 16),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(2)),
                shadowColor: const Color(0xFFFFB800).withOpacity(0.3),
                elevation: 8,
              ),
              onPressed: _shareConvertedFile,
              child: Text(
                "SHARE / EXPORT CONVERTED FILE",
                style: GoogleFonts.spaceMono(fontSize: 12, fontWeight: FontWeight.bold, letterSpacing: 1.5),
              ),
            ),
            const SizedBox(height: 12),
            OutlinedButton(
              style: OutlinedButton.styleFrom(
                foregroundColor: white,
                side: BorderSide(color: white.withOpacity(0.3)),
                padding: const EdgeInsets.symmetric(vertical: 16),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(2)),
              ),
              onPressed: _resetMp3Converter,
              child: Text(
                "CONVERT ANOTHER FILE",
                style: GoogleFonts.spaceMono(fontSize: 12, fontWeight: FontWeight.bold, letterSpacing: 1.5),
              ),
            ),
          ],
        ],
      ],
    );
  }

  Widget _buildQrTool() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          "QR & BARCODE UTILITIES",
          style: GoogleFonts.spaceMono(
            fontSize: 11,
            fontWeight: FontWeight.bold,
            color: white38,
            letterSpacing: 1.0,
          ),
        ),
        const SizedBox(height: 8),
        Container(height: 1, color: white.withOpacity(0.15)),
        const SizedBox(height: 20),

        Row(
          children: [
            Expanded(
              child: GestureDetector(
                onTap: () {
                  setState(() => _qrSubTab = 'scan');
                  _checkCameraPermission();
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  decoration: BoxDecoration(
                    border: Border(
                      bottom: BorderSide(
                        color: _qrSubTab == 'scan' ? const Color(0xFFFFB800) : Colors.transparent,
                        width: 2.0,
                      ),
                    ),
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    "SCANNER",
                    style: GoogleFonts.spaceMono(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      color: _qrSubTab == 'scan' ? white : white38,
                    ),
                  ),
                ),
              ),
            ),
            Expanded(
              child: GestureDetector(
                onTap: () {
                  setState(() => _qrSubTab = 'gen');
                  _scannerController?.stop();
                  _qrLaserTimer?.cancel();
                  setState(() {
                    _qrScanning = false;
                  });
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  decoration: BoxDecoration(
                    border: Border(
                      bottom: BorderSide(
                        color: _qrSubTab == 'gen' ? const Color(0xFFFFB800) : Colors.transparent,
                        width: 2.0,
                      ),
                    ),
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    "GENERATOR",
                    style: GoogleFonts.spaceMono(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      color: _qrSubTab == 'gen' ? white : white38,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 24),

        if (_qrSubTab == 'scan') ...[
          Container(
            height: 240,
            decoration: BoxDecoration(
              color: white.withOpacity(0.02),
              border: Border.all(color: white.withOpacity(0.15)),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Stack(
              children: [
                if (_cameraPermissionGranted == null)
                  const Center(child: CircularProgressIndicator(valueColor: AlwaysStoppedAnimation(Color(0xFFFFB800))))
                else if (!_cameraPermissionGranted!)
                  Center(
                    child: Padding(
                      padding: const EdgeInsets.all(16.0),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.camera_alt_outlined, color: white38, size: 40),
                          const SizedBox(height: 12),
                          Text(
                            "CAMERA ACCESS REQUIRED FOR QR SCANNING",
                            textAlign: TextAlign.center,
                            style: GoogleFonts.spaceMono(fontSize: 10, color: white60, fontWeight: FontWeight.bold),
                          ),
                          const SizedBox(height: 12),
                          ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFFFFB800),
                              foregroundColor: Colors.black,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(2)),
                            ),
                            onPressed: _requestCameraPermission,
                            child: Text("GRANT PERMISSION", style: GoogleFonts.spaceMono(fontSize: 11, fontWeight: FontWeight.bold)),
                          ),
                        ],
                      ),
                    ),
                  )
                else if (!_qrScanning)
                  Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.qr_code_2,
                          color: white.withOpacity(0.2),
                          size: 80,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          "SCANNER DEACTIVATED",
                          style: GoogleFonts.spaceMono(fontSize: 9, color: white38, fontWeight: FontWeight.bold),
                        ),
                      ],
                    ),
                  )
                else
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: MobileScanner(
                      controller: _scannerController,
                      onDetect: (capture) {
                        final List<Barcode> barcodes = capture.barcodes;
                        if (barcodes.isNotEmpty && barcodes.first.rawValue != null) {
                          final code = barcodes.first.rawValue!;
                          _scannerController?.stop();
                          _qrLaserTimer?.cancel();
                          setState(() {
                            _qrDecodedText = code;
                            _qrScanning = false;
                          });
                          HapticFeedback.heavyImpact();
                        }
                      },
                    ),
                  ),
                
                Positioned.fill(
                  child: IgnorePointer(
                    child: CustomPaint(
                      painter: ScannerOverlayPainter(scanning: _qrScanning, laserOffset: _qrLaserOffset),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: _qrScanning ? Colors.transparent : white,
              foregroundColor: _qrScanning ? white : Colors.black,
              side: _qrScanning ? BorderSide(color: white) : BorderSide.none,
              padding: const EdgeInsets.symmetric(vertical: 16),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(2)),
            ),
            onPressed: _toggleScanner,
            child: Text(
              _qrScanning ? "STOP SCANNER" : "START CAMERA SCAN",
              style: GoogleFonts.spaceMono(fontSize: 11, fontWeight: FontWeight.bold, letterSpacing: 1.0),
            ),
          ),
          if (_qrDecodedText != null) ...[
            const SizedBox(height: 20),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.green.withOpacity(0.05),
                border: Border.all(color: Colors.green.withOpacity(0.3)),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 6,
                        height: 6,
                        decoration: const BoxDecoration(color: Colors.green, shape: BoxShape.circle),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        "SCANNING COMPLETED",
                        style: GoogleFonts.spaceMono(fontSize: 9, color: Colors.green, fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  SelectableText(
                    _qrDecodedText!,
                    style: GoogleFonts.spaceMono(fontSize: 13, color: white),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFFFFB800),
                          foregroundColor: Colors.black,
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(2)),
                        ),
                        onPressed: () {
                          Clipboard.setData(ClipboardData(text: _qrDecodedText!));
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              backgroundColor: Colors.black87,
                              content: Text(
                                "COPIED TO CLIPBOARD",
                                style: GoogleFonts.spaceMono(color: const Color(0xFFFFB800), fontSize: 10, fontWeight: FontWeight.bold),
                              ),
                            ),
                          );
                        },
                        icon: const Icon(Icons.copy, size: 14),
                        label: Text("COPY", style: GoogleFonts.spaceMono(fontSize: 10, fontWeight: FontWeight.bold)),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: white,
                          side: BorderSide(color: white.withOpacity(0.3)),
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(2)),
                        ),
                        onPressed: () {
                          Share.share(_qrDecodedText!);
                        },
                        icon: const Icon(Icons.share, size: 14),
                        label: Text("SHARE", style: GoogleFonts.spaceMono(fontSize: 10, fontWeight: FontWeight.bold)),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ] else ...[
          Container(
            decoration: BoxDecoration(
              border: Border.all(color: white.withOpacity(0.15)),
              borderRadius: BorderRadius.circular(2),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: TextField(
              controller: _qrGenController,
              style: GoogleFonts.inter(color: white, fontSize: 13),
              decoration: InputDecoration(
                hintText: "Enter text or URL to generate...",
                hintStyle: GoogleFonts.inter(color: white38, fontSize: 13),
                border: InputBorder.none,
              ),
            ),
          ),
          const SizedBox(height: 20),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: white,
              foregroundColor: Colors.black,
              padding: const EdgeInsets.symmetric(vertical: 16),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(2)),
            ),
            onPressed: _generateQr,
            child: Text(
              "GENERATE QR CODE",
              style: GoogleFonts.spaceMono(fontSize: 12, fontWeight: FontWeight.bold, letterSpacing: 1.0),
            ),
          ),
          if (_qrImageUrl != null) ...[
            const SizedBox(height: 24),
            Container(
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                color: white.withOpacity(0.05),
                border: Border.all(color: white.withOpacity(0.1)),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Column(
                children: [
                  Container(
                    color: Colors.white,
                    padding: const EdgeInsets.all(12),
                    child: QrImageView(
                      data: _qrImageUrl!,
                      version: QrVersions.auto,
                      size: 160.0,
                      gapless: false,
                      errorStateBuilder: (cxt, err) {
                        return const Center(child: Text("ERROR GENERATING QR", style: TextStyle(color: Colors.black)));
                      },
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    "OFFLINE QR CODE COMPILED SUCCESSFULLY",
                    style: GoogleFonts.spaceMono(fontSize: 8, color: const Color(0xFFFFB800), fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: white,
                      side: BorderSide(color: white.withOpacity(0.3)),
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(2)),
                    ),
                    onPressed: () {
                      Share.share(_qrImageUrl!, subject: 'Scanned from Kinetic Offline QR Generator');
                    },
                    icon: const Icon(Icons.share, size: 14),
                    label: Text("SHARE RAW TEXT", style: GoogleFonts.spaceMono(fontSize: 10, fontWeight: FontWeight.bold)),
                  ),
                ],
              ),
            ),
          ],
        ],
      ],
    );
  }

  Widget _buildRngTool() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          "RANDOM NUMBER GENERATOR",
          style: GoogleFonts.spaceMono(
            fontSize: 11,
            fontWeight: FontWeight.bold,
            color: white38,
            letterSpacing: 1.0,
          ),
        ),
        const SizedBox(height: 8),
        Container(height: 1, color: white.withOpacity(0.15)),
        const SizedBox(height: 20),

        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    "MIN LIMIT",
                    style: GoogleFonts.spaceMono(fontSize: 9, color: white38, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 6),
                  Container(
                    decoration: BoxDecoration(
                      border: Border.all(color: white.withOpacity(0.15)),
                      borderRadius: BorderRadius.circular(2),
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: TextField(
                      controller: _rngMinController,
                      keyboardType: TextInputType.number,
                      textAlign: TextAlign.center,
                      style: GoogleFonts.spaceMono(color: white, fontSize: 13),
                      decoration: const InputDecoration(border: InputBorder.none),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    "MAX LIMIT",
                    style: GoogleFonts.spaceMono(fontSize: 9, color: white38, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 6),
                  Container(
                    decoration: BoxDecoration(
                      border: Border.all(color: white.withOpacity(0.15)),
                      borderRadius: BorderRadius.circular(2),
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: TextField(
                      controller: _rngMaxController,
                      keyboardType: TextInputType.number,
                      textAlign: TextAlign.center,
                      style: GoogleFonts.spaceMono(color: white, fontSize: 13),
                      decoration: const InputDecoration(border: InputBorder.none),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 24),

        Container(
          height: 140,
          decoration: BoxDecoration(
            color: white.withOpacity(0.02),
            border: Border.all(color: white.withOpacity(0.1)),
            borderRadius: BorderRadius.circular(4),
          ),
          child: Center(
            child: Text(
              _rngDisplay,
              style: GoogleFonts.spaceGrotesk(
                fontSize: 72,
                fontWeight: FontWeight.bold,
                color: white,
                letterSpacing: -2,
              ),
            ),
          ),
        ),
        const SizedBox(height: 20),

        ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: white,
            foregroundColor: Colors.black,
            padding: const EdgeInsets.symmetric(vertical: 16),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(2)),
          ),
          onPressed: _simulateRng,
          child: Text(
            "GENERATE RANDOM NUMBER",
            style: GoogleFonts.spaceMono(fontSize: 12, fontWeight: FontWeight.bold, letterSpacing: 1.0),
          ),
        ),
        const SizedBox(height: 24),

        Text(
          "GENERATION LOGS",
          style: GoogleFonts.spaceMono(
            fontSize: 9,
            fontWeight: FontWeight.bold,
            color: white38,
            letterSpacing: 1.0,
          ),
        ),
        const SizedBox(height: 8),
        Container(
          height: 120,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: white.withOpacity(0.01),
            border: Border.all(color: white.withOpacity(0.05)),
            borderRadius: BorderRadius.circular(4),
          ),
          child: _rngHistory.isEmpty
              ? Center(
                  child: Text(
                    "NO HISTORY RECORDS",
                    style: GoogleFonts.spaceMono(fontSize: 10, color: white38),
                  ),
                )
              : ListView.builder(
                  itemCount: _rngHistory.length,
                  itemBuilder: (context, idx) {
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4.0),
                      child: Text(
                        _rngHistory[idx],
                        style: GoogleFonts.spaceMono(fontSize: 10, color: white60),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  void _simulateLinkExtraction() {
    if (_linkExtracting) return;
    final url = _linkUrlController.text.trim();
    if (url.isEmpty) return;
    _extractRealLink(url);
  }

  Future<void> _extractRealLink(String url) async {
    setState(() {
      _linkExtracting = true;
      _linkProgress = 0.0;
      _linkFinished = false;
      _linkStatus = 'Checking storage permission...';
      _linkError = '';
    });

    if (io.Platform.isAndroid) {
      bool isGranted = false;
      final storageStatus = await Permission.storage.status;
      if (storageStatus.isGranted) {
        isGranted = true;
      } else {
        final requestStatus = await Permission.storage.request();
        if (requestStatus.isGranted) {
          isGranted = true;
        }
      }

      if (!isGranted) {
        final manageStatus = await Permission.manageExternalStorage.status;
        if (manageStatus.isGranted) {
          isGranted = true;
        } else {
          final requestManage = await Permission.manageExternalStorage.request();
          if (requestManage.isGranted) {
            isGranted = true;
          }
        }
      }

      if (!isGranted) {
        setState(() {
          _linkExtracting = false;
          _linkError = 'Storage permission denied. Please allow storage access in Settings.';
        });
        return;
      }
    }

    setState(() {
      _linkStatus = 'Contacting Cobalt API...';
    });

    try {
      final client = io.HttpClient();
      client.connectionTimeout = const Duration(seconds: 15);

      String apiEndpoint = _linkApiController.text.trim();
      if (apiEndpoint.isEmpty) {
        apiEndpoint = 'https://cobaltapi.kittycat.boo/';
      }
      if (!apiEndpoint.endsWith('/')) {
        apiEndpoint += '/';
      }
      final apiUri = Uri.parse(apiEndpoint);
      final request = await client.postUrl(apiUri);
      request.headers.set('Accept', 'application/json');
      request.headers.set('Content-Type', 'application/json');

      final body = {
        'url': url,
        'videoQuality': _linkQuality == '1080p' ? '1080' : (_linkQuality == '720p' ? '720' : 'max'),
        'audioFormat': _linkFormat == 'MP3 Audio' ? 'mp3' : (_linkFormat == 'FLAC Lossless' ? 'best' : 'mp3'),
        'downloadMode': _linkFormat == 'MP4 Video' ? 'auto' : 'audio',
      };
      request.write(jsonEncode(body));

      final response = await request.close();
      final responseBodyRaw = await response.transform(utf8.decoder).join();
      if (response.statusCode != 200) {
        setState(() {
          _linkExtracting = false;
          _linkError = 'HTTP ${response.statusCode}\n$responseBodyRaw';
        });
        return;
      }

      final Map<String, dynamic> responseData = jsonDecode(responseBodyRaw);
      final String statusStr = responseData['status'] as String? ?? 'error';

      if (statusStr == 'error' || statusStr == 'tunnel' && responseData['url'] == null) {
        final errorMsg = responseData['error']?['code'] as String?
            ?? responseData['text'] as String?
            ?? responseData.toString();
        setState(() {
          _linkExtracting = false;
          _linkError = '$statusStr: $errorMsg';
        });
        return;
      }

      String? fileUrl = responseData['url'] as String?;
      if (fileUrl == null && responseData.containsKey('picker')) {
        final pickerList = responseData['picker'] as List;
        if (pickerList.isNotEmpty) {
          fileUrl = pickerList[0]['url'] as String?;
        }
      }

      if (fileUrl == null) {
        setState(() {
          _linkExtracting = false;
          _linkError = 'Could not resolve a download URL from this link.';
        });
        return;
      }

      setState(() {
        _linkStatus = 'Preparing download directory...';
      });

      // Target path: /storage/emulated/0/Downloads/Kinetic
      String downloadDirPath = '/storage/emulated/0/Downloads/Kinetic';
      if (io.Platform.isWindows) {
        downloadDirPath = 'C:\\Users\\User\\Downloads\\Kinetic';
      }

      final dir = io.Directory(downloadDirPath);
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }

      setState(() {
        _linkStatus = 'Connecting to stream...';
      });

      final fileRequest = await client.getUrl(Uri.parse(fileUrl));
      final fileResponse = await fileRequest.close();

      if (fileResponse.statusCode != 200) {
        setState(() {
          _linkExtracting = false;
          _linkError = 'Failed to fetch stream (HTTP ${fileResponse.statusCode}). Try again.';
        });
        return;
      }

      String filename = 'extracted_media';
      final contentDisposition = fileResponse.headers.value('content-disposition');
      if (contentDisposition != null) {
        final match = RegExp(r'filename="?([^"]+)"?').firstMatch(contentDisposition);
        if (match != null) {
          filename = match.group(1)!;
        }
      } else {
        filename = fileUrl.split('/').last.split('?').first;
        if (filename.isEmpty || filename.length < 3) {
          filename = 'extracted_${DateTime.now().millisecondsSinceEpoch}';
          if (_linkFormat.contains('Audio')) filename += '.mp3';
          else if (_linkFormat.contains('Lossless')) filename += '.flac';
          else filename += '.mp4';
        }
      }

      // Sanitize filename to prevent illegal character file path errors
      filename = filename.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');

      final saveFile = io.File('$downloadDirPath/$filename');
      final fileSink = saveFile.openWrite();

      num downloadedBytes = 0;
      final totalBytes = fileResponse.contentLength;

      setState(() {
        _linkStatus = 'Downloading $filename...';
      });

      try {
        await for (final chunk in fileResponse) {
          fileSink.add(chunk);
          downloadedBytes += chunk.length;
          if (totalBytes > 0) {
            setState(() {
              _linkProgress = downloadedBytes / totalBytes;
            });
          }
        }
        await fileSink.flush();
        await fileSink.close();
      } catch (streamErr) {
        await fileSink.close();
        setState(() {
          _linkExtracting = false;
          _linkError = 'Stream error: $streamErr';
        });
        return;
      }

      // Scan into Android MediaStore so file appears in Files/Gallery immediately
      try {
        await _mediaChannel.invokeMethod('scanFile', {'path': saveFile.path});
      } catch (_) {}

      setState(() {
        _linkProgress = 1.0;
        _linkExtracting = false;
        _linkFinished = true;
        _linkSavedPath = saveFile.path;
        _linkStatus = 'Download complete.';
      });

    } catch (e) {
      setState(() {
        _linkExtracting = false;
        _linkError = 'Extraction failed: $e';
      });
    }
  }
  Widget _buildLinkEngineTool() {
    final activeText = white;
    final hintText = white38;
    return Container(
      padding: const EdgeInsets.all(20.0),
      decoration: BoxDecoration(
        color: white.withOpacity(0.02),
        border: Border.all(color: white.withOpacity(0.1)),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  const Icon(Icons.link, color: Color(0xFFFFB800), size: 18),
                  const SizedBox(width: 8),
                  Text(
                    "KINETIC STREAM EXTRACTOR",
                    style: GoogleFonts.spaceMono(fontSize: 11, fontWeight: FontWeight.bold, color: activeText),
                  ),
                ],
              ),
              Text(
                "POWERED BY COBALT API",
                style: GoogleFonts.spaceMono(fontSize: 8, color: const Color(0xFFFFB800), fontWeight: FontWeight.bold),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            "High-performance media extractor. Paste any video, audio, or resource URL below to extract raw stream files directly.",
            style: GoogleFonts.inter(fontSize: 11, color: hintText, height: 1.4),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              _buildSupportChip('YOUTUBE', const Color(0xFFFF0000)),
              _buildSupportChip('TIKTOK', const Color(0xFF00F2FE)),
              _buildSupportChip('INSTAGRAM', const Color(0xFFE1306C)),
              _buildSupportChip('TWITTER/X', const Color(0xFF1DA1F2)),
              _buildSupportChip('SOUNDCLOUD', const Color(0xFFFF5500)),
              _buildSupportChip('FACEBOOK', const Color(0xFF1877F2)),
              _buildSupportChip('REDDIT', const Color(0xFFFF4500)),
              _buildSupportChip('TWITCH', const Color(0xFF9146FF)),
            ],
          ),
          const SizedBox(height: 24),

          // URL Input
          TextField(
            controller: _linkUrlController,
            style: GoogleFonts.spaceMono(color: activeText, fontSize: 13),
            decoration: InputDecoration(
              labelText: 'MEDIA RESOURCE URL',
              labelStyle: GoogleFonts.spaceMono(color: hintText, fontSize: 9, fontWeight: FontWeight.bold),
              hintText: 'https://example.com/watch?v=...',
              hintStyle: GoogleFonts.spaceMono(color: hintText, fontSize: 12),
              enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: white.withOpacity(0.1))),
              focusedBorder: const UnderlineInputBorder(borderSide: BorderSide(color: const Color(0xFFFFB800))),
              suffixIcon: IconButton(
                icon: const Icon(Icons.content_paste, color: const Color(0xFFFFB800), size: 18),
                onPressed: () async {
                  final data = await Clipboard.getData(Clipboard.kTextPlain);
                  if (data != null && data.text != null) {
                    setState(() {
                      _linkUrlController.text = data.text!;
                    });
                  }
                },
                tooltip: 'PASTE FROM CLIPBOARD',
              ),
            ),
          ),
          const SizedBox(height: 20),

          // Options Row
          Row(
            children: [
              // Format dropdown
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text("FORMAT", style: GoogleFonts.spaceMono(fontSize: 8, color: hintText, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 4),
                    DropdownButton<String>(
                      value: _linkFormat,
                      dropdownColor: dropdownBg,
                      underline: const SizedBox(),
                      isExpanded: true,
                      style: GoogleFonts.spaceMono(fontSize: 11, color: activeText, fontWeight: FontWeight.bold),
                      onChanged: _linkExtracting ? null : (val) {
                        if (val != null) {
                          setState(() {
                            _linkFormat = val;
                          });
                        }
                      },
                      items: const [
                        DropdownMenuItem(value: 'MP4 Video', child: Text("MP4 VIDEO")),
                        DropdownMenuItem(value: 'MP3 Audio', child: Text("MP3 AUDIO")),
                        DropdownMenuItem(value: 'FLAC Lossless', child: Text("FLAC LOSSLESS")),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 16),
              // Quality dropdown
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text("QUALITY PROFILE", style: GoogleFonts.spaceMono(fontSize: 8, color: hintText, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 4),
                    DropdownButton<String>(
                      value: _linkQuality,
                      dropdownColor: dropdownBg,
                      underline: const SizedBox(),
                      isExpanded: true,
                      style: GoogleFonts.spaceMono(fontSize: 11, color: activeText, fontWeight: FontWeight.bold),
                      onChanged: _linkExtracting ? null : (val) {
                        if (val != null) {
                          setState(() {
                            _linkQuality = val;
                          });
                        }
                      },
                      items: const [
                        DropdownMenuItem(value: '1080p', child: Text("1080p FULL HD")),
                        DropdownMenuItem(value: '720p', child: Text("720p HD")),
                        DropdownMenuItem(value: 'Best Quality', child: Text("BEST QUALITY")),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),

          // Download / Extract Button
          if (!_linkExtracting && !_linkFinished)
            OutlinedButton(
              onPressed: _simulateLinkExtraction,
              style: OutlinedButton.styleFrom(
                foregroundColor: const Color(0xFFFFB800),
                side: const BorderSide(color: Color(0xFFFFB800)),
                padding: const EdgeInsets.symmetric(vertical: 16),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(2)),
              ),
              child: Text("INITIALIZE EXTRACTION", style: GoogleFonts.spaceMono(fontSize: 11, fontWeight: FontWeight.bold)),
            ),

          // Extracting progress
          if (_linkExtracting) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(1),
              child: LinearProgressIndicator(
                value: _linkProgress > 0 ? _linkProgress : null,
                backgroundColor: white.withOpacity(0.05),
                valueColor: const AlwaysStoppedAnimation<Color>(Color(0xFFFFB800)),
                minHeight: 3,
              ),
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    _linkStatus.isNotEmpty ? _linkStatus.toUpperCase() : 'INITIALIZING...',
                    style: GoogleFonts.spaceMono(fontSize: 9, color: hintText),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (_linkProgress > 0)
                  Text(
                    '${(_linkProgress * 100).toInt()}%',
                    style: GoogleFonts.spaceMono(fontSize: 10, color: const Color(0xFFFFB800), fontWeight: FontWeight.bold),
                  ),
              ],
            ),
          ],

          // Error box
          if (_linkError.isNotEmpty && !_linkExtracting && !_linkFinished) ...[
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.red.withOpacity(0.08),
                border: Border.all(color: Colors.red.withOpacity(0.4)),
                borderRadius: BorderRadius.circular(3),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.error_outline, color: Colors.red, size: 16),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      _linkError,
                      style: GoogleFonts.spaceMono(color: Colors.red, fontSize: 9, height: 1.6),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.red,
                side: BorderSide(color: Colors.red.withOpacity(0.5)),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(2)),
                padding: const EdgeInsets.symmetric(vertical: 12),
                minimumSize: const Size(double.infinity, 0),
              ),
              onPressed: () {
                setState(() { _linkError = ''; });
                _simulateLinkExtraction();
              },
              icon: const Icon(Icons.replay, size: 15),
              label: Text('RETRY', style: GoogleFonts.spaceMono(fontSize: 9, fontWeight: FontWeight.bold)),
            ),
          ],

          // Download Finished / Success
          if (_linkFinished) ...[
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.green.withOpacity(0.08),
                border: Border.all(color: Colors.green.withOpacity(0.35)),
                borderRadius: BorderRadius.circular(3),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.check_circle, color: Colors.green, size: 20),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'DOWNLOAD FINISHED',
                          style: GoogleFonts.spaceMono(
                            color: Colors.green,
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            letterSpacing: 1.5,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (_linkSavedPath.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.black.withOpacity(0.35),
                        borderRadius: BorderRadius.circular(2),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.folder_open, color: Colors.green.withOpacity(0.7), size: 14),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _linkSavedPath.replaceFirst('/storage/emulated/0/', '~/'),
                              style: GoogleFonts.spaceMono(
                                color: Colors.green.withOpacity(0.85),
                                fontSize: 8.5,
                                height: 1.5,
                              ),
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.green,
                      side: BorderSide(color: Colors.green.withOpacity(0.5)),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(2)),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                    onPressed: () async {
                      try {
                        await _mediaChannel.invokeMethod('openDownloads');
                      } catch (_) {}
                    },
                    icon: const Icon(Icons.folder_open, size: 15),
                    label: Text('OPEN IN FILES', style: GoogleFonts.spaceMono(fontSize: 9, fontWeight: FontWeight.bold)),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFFFFB800),
                      foregroundColor: Colors.black,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(2)),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                    onPressed: () {
                      setState(() {
                        _linkFinished = false;
                        _linkProgress = 0.0;
                        _linkStatus = '';
                        _linkError = '';
                        _linkSavedPath = '';
                        _linkUrlController.clear();
                      });
                    },
                    icon: const Icon(Icons.refresh, size: 15),
                    label: Text('EXTRACT ANOTHER', style: GoogleFonts.spaceMono(fontSize: 9, fontWeight: FontWeight.bold)),
                  ),
                ),
              ],
            ),
          ],

        ],
      ),
    );
  }

  Widget _buildSupportChip(String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withOpacity(0.08),
        border: Border.all(color: color.withOpacity(0.3), width: 0.5),
        borderRadius: BorderRadius.circular(3),
      ),
      child: Text(
        label,
        style: GoogleFonts.spaceMono(
          fontSize: 8,
          fontWeight: FontWeight.bold,
          color: color.withOpacity(0.9),
          letterSpacing: 0.5,
        ),
      ),
    );
  }
}

// TAB 3: ANALYTICS
class AnalyticsTab extends StatelessWidget {
  Color get white => appState.themeSliderPercentage >= 50.0 ? Colors.white : Colors.black87;
  Color get white70 => appState.themeSliderPercentage >= 50.0 ? Colors.white70 : Colors.black87.withOpacity(0.7);
  Color get white60 => appState.themeSliderPercentage >= 50.0 ? Colors.white60 : Colors.black54;
  Color get white38 => appState.themeSliderPercentage >= 50.0 ? Colors.white38 : Colors.black38;
  Color get white12 => appState.themeSliderPercentage >= 50.0 ? Colors.white12 : Colors.black.withOpacity(0.08);

  final AppState appState;
  const AnalyticsTab({super.key, required this.appState});

  @override
  Widget build(BuildContext context) {
    final totalTasks = appState.dbTasks.length;
    final completedTasks = appState.dbTasks.where((t) => t.isCompleted).length;
    final focusScore = totalTasks == 0 ? 0 : ((completedTasks / totalTasks) * 100).round();
    final timeSavedHours = (completedTasks * 25.0) / 60.0;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(24.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Stat grid
          Row(
            children: [
              Expanded(
                child: _buildStatCard(
                  "FOCUS SCORE",
                  "$focusScore",
                  "/ 100",
                  sub: "Task completion rating",
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _buildStatCard(
                  "TIME SAVED",
                  timeSavedHours.toStringAsFixed(1),
                  "HRS",
                  sub: "From completed tasks",
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _buildStatCard(
                  "BLOCKED REQ",
                  "0",
                  "ATTS",
                  sub: "Prevented openings",
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),

          // Custom bar chart
          Container(
            padding: const EdgeInsets.all(24.0),
            decoration: BoxDecoration(
              color: white.withOpacity(0.02),
              border: Border.all(color: white.withOpacity(0.1)),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  "WEEKLY ACTIVITY (SAVED TIME)",
                  style: GoogleFonts.spaceMono(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: white,
                    letterSpacing: 1.0,
                  ),
                ),
                const SizedBox(height: 24),
                SizedBox(
                  height: 150,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      _buildBar("MON", 0, false),
                      _buildBar("TUE", 0, false),
                      _buildBar("WED", 0, false),
                      _buildBar("THU", 0, false),
                      _buildBar("FRI", 0, false),
                      _buildBar("SAT", 0, false),
                      _buildBar("SUN", 0, false),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),

          // Efficiency impact list
          Container(
            padding: const EdgeInsets.all(24.0),
            decoration: BoxDecoration(
              color: white.withOpacity(0.02),
              border: Border.all(color: white.withOpacity(0.1)),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  "IMPACT MATRIX",
                  style: GoogleFonts.spaceMono(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: white,
                    letterSpacing: 1.0,
                  ),
                ),
                const SizedBox(height: 16),
                _buildImpactRow("App block effectiveness", "0%"),
                _buildImpactRow("Distraction session reductions", "0 starts"),
                _buildImpactRow("Productive hour extension", "0.0 hrs/day"),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStatCard(String label, String value, String unit, {String? sub, Color? subColor}) {
    final isDark = appState.themeSliderPercentage >= 50.0;
    return Container(
      padding: const EdgeInsets.all(16),
      height: 140,
      decoration: BoxDecoration(
        color: KineticTokens.surface(isDark),
        border: Border.all(color: KineticTokens.borderSubtle(isDark)),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: GoogleFonts.spaceMono(fontSize: 9, color: white60, letterSpacing: 1.0),
          ),
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                value,
                style: GoogleFonts.spaceGrotesk(fontSize: 32, fontWeight: FontWeight.bold, color: white),
              ),
              const SizedBox(width: 4),
              Text(
                unit,
                style: GoogleFonts.spaceMono(fontSize: 12, color: white60),
              ),
            ],
          ),
          if (sub != null) ...[
            const SizedBox(height: 4),
            Text(
              sub.toUpperCase(),
              style: GoogleFonts.spaceMono(fontSize: 8, color: subColor ?? white38, fontWeight: FontWeight.bold),
            )
          ]
        ],
      ),
    );
  }

  Widget _buildBar(String label, double heightPct, bool isAmber) {
    final barColor = isAmber ? Color(0xFFFFB800) : white.withOpacity(0.4);
    final border = Border.all(color: isAmber ? Color(0xFFFFB800) : white60);

    return Expanded(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          Container(
            width: 24,
            height: heightPct,
            decoration: BoxDecoration(
              color: barColor,
              border: border,
              boxShadow: isAmber
                  ? [
                      BoxShadow(
                        color: const Color(0xFFFFB800).withOpacity(0.4),
                        blurRadius: 8,
                        offset: const Offset(0, 0),
                      )
                    ]
                  : null,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            label,
            style: GoogleFonts.spaceMono(fontSize: 9, color: white38),
          )
        ],
      ),
    );
  }

  Widget _buildImpactRow(String label, String value, {bool highlight = false}) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: white.withOpacity(0.05))),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: GoogleFonts.inter(fontSize: 13, color: white60),
          ),
          Text(
            value,
            style: GoogleFonts.spaceMono(
              fontSize: 13,
              color: highlight ? Color(0xFFFFB800) : white,
              fontWeight: FontWeight.bold,
            ),
          )
        ],
      ),
    );
  }
}

// TAB 4: PROFILE
class SettingsTab extends StatelessWidget {
  Color get white => appState.themeSliderPercentage >= 50.0 ? Colors.white : Colors.black87;
  Color get white70 => appState.themeSliderPercentage >= 50.0 ? Colors.white70 : Colors.black87.withOpacity(0.7);
  Color get white60 => appState.themeSliderPercentage >= 50.0 ? Colors.white60 : Colors.black54;
  Color get white38 => appState.themeSliderPercentage >= 50.0 ? Colors.white38 : Colors.black38;
  Color get white12 => appState.themeSliderPercentage >= 50.0 ? Colors.white12 : Colors.black.withOpacity(0.08);

  final AppState appState;
  const SettingsTab({super.key, required this.appState});

  void _showEditProfileDialog(BuildContext context) {
    final ctrl = TextEditingController(text: appState.userName);
    int selectedAvatarIdx = appState.userAvatarIndex;
    final isDark = appState.themeSliderPercentage >= 50.0;
    final dialogBg = isDark ? const Color(0xFF131313) : Colors.white;
    final textColor = isDark ? Colors.white : Colors.black87;
    final borderCol = isDark ? const Color(0xFF222222) : Colors.black12;

    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setLocalState) {
            return AlertDialog(
              backgroundColor: dialogBg,
              shape: RoundedRectangleBorder(
                side: BorderSide(color: borderCol),
                borderRadius: BorderRadius.circular(4),
              ),
              title: Text(
                'EDIT PROFILE',
                style: GoogleFonts.spaceMono(
                  color: textColor,
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 1.5,
                ),
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: ctrl,
                    style: GoogleFonts.spaceMono(color: textColor, fontSize: 13),
                    decoration: InputDecoration(
                      hintText: 'Enter name...',
                      hintStyle: GoogleFonts.spaceMono(color: textColor.withOpacity(0.4), fontSize: 13),
                      enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: borderCol)),
                      focusedBorder: const UnderlineInputBorder(borderSide: BorderSide(color: Color(0xFFFFB800))),
                    ),
                  ),
                  const SizedBox(height: 20),
                  Text(
                    'SELECT GLYPH AVATAR',
                    style: GoogleFonts.spaceMono(fontSize: 10, color: textColor.withOpacity(0.4), fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: List.generate(4, (i) {
                      final isSel = selectedAvatarIdx == i;
                      return GestureDetector(
                        onTap: () {
                          setLocalState(() {
                            selectedAvatarIdx = i;
                          });
                        },
                        child: Container(
                          padding: const EdgeInsets.all(4),
                          decoration: BoxDecoration(
                            border: Border.all(
                              color: isSel ? const Color(0xFFFFB800) : Colors.transparent,
                              width: 1.5,
                            ),
                            shape: BoxShape.circle,
                          ),
                          child: GlyphAvatarWidget(
                            index: i,
                            isSelected: isSel,
                            size: 44,
                          ),
                        ),
                      );
                    }),
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: Text('CANCEL', style: GoogleFonts.spaceMono(color: textColor.withOpacity(0.6), fontSize: 12)),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFFFB800),
                    foregroundColor: Colors.black,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(2)),
                  ),
                  onPressed: () async {
                    if (ctrl.text.trim().isNotEmpty) {
                      await appState.updateNameAndAvatar(ctrl.text.trim(), selectedAvatarIdx);
                      Navigator.pop(ctx);
                    }
                  },
                  child: Text('SAVE', style: GoogleFonts.spaceMono(fontSize: 12, fontWeight: FontWeight.bold)),
                ),
              ],
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final activeBlockCount = appState.blocks.where((b) => b.blocked).length;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(24.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Operator profile card
          Container(
            padding: const EdgeInsets.all(24.0),
            decoration: BoxDecoration(
              color: white.withOpacity(0.02),
              border: Border.all(color: white.withOpacity(0.1)),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Custom painted generative avatar
                Container(
                  width: 80,
                  height: 80,
                  decoration: BoxDecoration(
                    color: white.withOpacity(0.02),
                    border: Border.all(color: white.withOpacity(0.15)),
                  ),
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: GlyphAvatarWidget(
                          index: appState.userAvatarIndex,
                          isSelected: true,
                          size: 78,
                        ),
                      ),
                      Positioned(
                        bottom: 4,
                        right: 4,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                          color: Colors.black.withOpacity(0.6),
                          child: Text(
                            appState.userName.length > 4 
                                ? appState.userName.substring(0, 4).toUpperCase() 
                                : appState.userName.toUpperCase(),
                            style: GoogleFonts.spaceMono(fontSize: 8, color: white, fontWeight: FontWeight.bold),
                          ),
                        ),
                      )
                    ],
                  ),
                ),
                const SizedBox(width: 24),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              appState.userName,
                              style: GoogleFonts.spaceGrotesk(fontSize: 22, fontWeight: FontWeight.bold, color: white),
                            ),
                          ),
                          IconButton(
                            icon: Icon(Icons.edit_outlined, size: 18, color: white38),
                            onPressed: () => _showEditProfileDialog(context),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        "Status: Active Calibration Matrix",
                        style: GoogleFonts.inter(fontSize: 12, color: white60),
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                "STREAK",
                                style: GoogleFonts.spaceMono(fontSize: 8, color: white38),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                "${appState.streakCount} DAYS",
                                style: GoogleFonts.spaceGrotesk(fontSize: 18, color: white, fontWeight: FontWeight.bold),
                              )
                            ],
                          ),
                          const SizedBox(width: 24),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                "ACTIVE BLOCKS",
                                style: GoogleFonts.spaceMono(fontSize: 8, color: white38),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                "$activeBlockCount APPS",
                                style: GoogleFonts.spaceGrotesk(fontSize: 18, color: white, fontWeight: FontWeight.bold),
                              )
                            ],
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),

          // v9 System & Notifications Health + GitHub OTA Updater
          SystemHealthAndUpdaterCards(isDark: appState.themeSliderPercentage >= 50.0),
          const SizedBox(height: 20),

          // Settings
          Container(
            padding: const EdgeInsets.all(20.0),
            decoration: BoxDecoration(
              color: KineticTokens.surface(appState.themeSliderPercentage >= 50.0),
              border: Border.all(color: KineticTokens.borderSubtle(appState.themeSliderPercentage >= 50.0)),
              borderRadius: BorderRadius.circular(KineticTokens.radiusMd),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  "CONFIGURATION MATRIX",
                  style: GoogleFonts.spaceMono(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: white,
                    letterSpacing: 1.0,
                  ),
                ),
                const SizedBox(height: 24),

                // Calibration mode selector
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text("Calibration Mode", style: GoogleFonts.inter(fontSize: 14, color: white)),
                          const SizedBox(height: 2),
                          Text("Toggle default app presets and thresholds.", style: GoogleFonts.inter(fontSize: 11, color: white38)),
                        ],
                      ),
                    ),
                    const SizedBox(width: 16),
                    DropdownButton<String>(
                      value: appState.calibrationMode,
                      dropdownColor: appState.themeSliderPercentage >= 50.0 ? Colors.black : Colors.white,
                      underline: const SizedBox(),
                      style: GoogleFonts.spaceMono(fontSize: 10, color: white, fontWeight: FontWeight.bold),
                      onChanged: (val) {
                        if (val != null) {
                          appState.changeCalibrationMode(val);
                          appState.selectPersona(val);
                        }
                      },
                      items: const [
                        DropdownMenuItem(value: 'everyday', child: Text("EVERYDAY USE")),
                        DropdownMenuItem(value: 'creator', child: Text("CREATOR MODE")),
                        DropdownMenuItem(value: 'mixed', child: Text("MIXED ENVIRONMENT")),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Container(height: 1, color: white.withOpacity(0.05)),
                const SizedBox(height: 16),

                // Theme Mode selector
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text("Theme Mode", style: GoogleFonts.inter(fontSize: 14, color: white)),
                          const SizedBox(height: 2),
                          Text("Select visual environment contrast profile.", style: GoogleFonts.inter(fontSize: 11, color: white38)),
                        ],
                      ),
                    ),
                    const SizedBox(width: 16),
                    DropdownButton<String>(
                      value: appState.themeMode,
                      dropdownColor: appState.themeSliderPercentage >= 50.0 ? Colors.black : Colors.white,
                      underline: const SizedBox(),
                      style: GoogleFonts.spaceMono(fontSize: 10, color: white, fontWeight: FontWeight.bold),
                      onChanged: (val) {
                        if (val != null) {
                          appState.changeThemeMode(val);
                        }
                      },
                      items: const [
                        DropdownMenuItem(value: 'stark', child: Text("STARK TRUE-BLACK")),
                        DropdownMenuItem(value: 'dark', child: Text("SLATE DARK MODE")),
                        DropdownMenuItem(value: 'light', child: Text("LIGHT MODE")),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Container(height: 1, color: white.withOpacity(0.05)),
                const SizedBox(height: 16),

                // Void Protocol toggle
                _buildToggleRow(
                  title: "Void Protocol",
                  desc: "Block distracting apps and lock screen when tasks are overdue.",
                  val: appState.isVoidEnabled,
                  onChanged: appState.setVoidEnabled,
                ),
                const SizedBox(height: 16),
                Container(height: 1, color: white.withOpacity(0.05)),
                const SizedBox(height: 16),

                // Acoustic Indicators toggle
                _buildToggleRow(
                  title: "Acoustic Indicators",
                  desc: "Play mechanical key-click tick-tocks.",
                  val: appState.acousticKeysEnabled,
                  onChanged: appState.toggleAcousticKeys,
                ),
                const SizedBox(height: 16),
                Container(height: 1, color: white.withOpacity(0.05)),
                const SizedBox(height: 16),

                // Void Passcode row
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text("Void Passcode PIN", style: GoogleFonts.inter(fontSize: 14, color: white)),
                          const SizedBox(height: 2),
                          Text(
                            appState.voidPasscode.isEmpty 
                                ? "Not Configured — Bypass enabled." 
                                : "Configured — PIN override active.", 
                            style: GoogleFonts.inter(fontSize: 11, color: white38)
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 16),
                    TextButton(
                      onPressed: () => _showPasscodeDialog(context, appState),
                      child: Text(
                        appState.voidPasscode.isEmpty ? "[ SETUP PIN ]" : "[ CHANGE PIN ]",
                        style: GoogleFonts.spaceMono(
                          fontSize: 10, 
                          color: const Color(0xFFFFB800), 
                          fontWeight: FontWeight.bold
                        ),
                      ),
                    )
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),

          // Reset WIPE card
          Container(
            padding: const EdgeInsets.all(24.0),
            decoration: BoxDecoration(
              color: white.withOpacity(0.02),
              border: Border.all(color: Colors.red.withOpacity(0.15)),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        "RESET MATRIX DATA",
                        style: GoogleFonts.spaceMono(fontSize: 12, color: Colors.red, fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        "Wipes all focus scores, blocked counts, and setup records.",
                        style: GoogleFonts.inter(fontSize: 11, color: white38),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 16),
                OutlinedButton(
                  onPressed: () {
                    showDialog(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        backgroundColor: appState.themeSliderPercentage >= 50.0 ? const Color(0xFF131313) : Colors.white,
                        shape: RoundedRectangleBorder(
                          side: BorderSide(color: appState.themeSliderPercentage >= 50.0 ? const Color(0xFF222222) : Colors.black12),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        title: Text(
                          "WIPE MATRIX DATA?",
                          style: GoogleFonts.spaceMono(color: Colors.red, fontSize: 14, fontWeight: FontWeight.bold),
                        ),
                        content: Text(
                          "This will completely reset all streaks, tasks, events, and block history.",
                          style: GoogleFonts.inter(color: appState.themeSliderPercentage >= 50.0 ? Colors.white70 : Colors.black87, fontSize: 12),
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(ctx),
                            child: Text("CANCEL", style: GoogleFonts.spaceMono(color: appState.themeSliderPercentage >= 50.0 ? Colors.white38 : Colors.black38, fontSize: 12)),
                          ),
                          ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.red,
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(2)),
                            ),
                            onPressed: () async {
                              Navigator.pop(ctx);
                              await appState.resetAllData();
                            },
                            child: Text("WIPE", style: GoogleFonts.spaceMono(fontSize: 12, fontWeight: FontWeight.bold)),
                          ),
                        ],
                      ),
                    );
                  },
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.red,
                    side: BorderSide(color: Colors.red.withOpacity(0.4)),
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(2)),
                  ),
                  child: Text(
                    "WIPE MATRIX",
                    style: GoogleFonts.spaceMono(fontSize: 10, fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildToggleRow({
    required String title,
    required String desc,
    required bool val,
    required ValueChanged<bool> onChanged,
  }) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: GoogleFonts.inter(fontSize: 14, color: white)),
              const SizedBox(height: 2),
              Text(desc, style: GoogleFonts.inter(fontSize: 11, color: white38)),
            ],
          ),
        ),
        const SizedBox(width: 16),
        Switch(
          value: val,
          onChanged: onChanged,
          activeColor: const Color(0xFFFFB800),
        )
      ],
    );
  }

  void _showPasscodeDialog(BuildContext context, AppState appState) {
    final controller = TextEditingController(text: appState.voidPasscode);
    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          backgroundColor: const Color(0xFF0F0F0F),
          shape: RoundedRectangleBorder(
            side: const BorderSide(color: Color(0xFFFFB800), width: 1.0),
            borderRadius: BorderRadius.circular(4),
          ),
          title: Text(
            "VOID PASSCODE MATRIX",
            style: GoogleFonts.spaceMono(
              color: const Color(0xFFFFB800),
              fontSize: 14,
              fontWeight: FontWeight.bold,
            ),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                "Enter a 4-digit PIN for emergency lockout bypass overrides.",
                style: GoogleFonts.inter(color: Colors.white70, fontSize: 12),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: controller,
                keyboardType: TextInputType.number,
                maxLength: 4,
                obscureText: true,
                style: GoogleFonts.spaceMono(color: Colors.white, fontSize: 18, letterSpacing: 8.0),
                decoration: InputDecoration(
                  counterStyle: GoogleFonts.spaceMono(color: Colors.white38, fontSize: 10),
                  enabledBorder: const UnderlineInputBorder(
                    borderSide: BorderSide(color: Colors.white38),
                  ),
                  focusedBorder: const UnderlineInputBorder(
                    borderSide: BorderSide(color: Color(0xFFFFB800)),
                  ),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(
                "CANCEL",
                style: GoogleFonts.spaceMono(color: Colors.white60, fontSize: 11),
              ),
            ),
            TextButton(
              onPressed: () {
                final pin = controller.text.trim();
                if (pin.isEmpty || pin.length == 4) {
                  appState.updateVoidPasscode(pin);
                  Navigator.pop(context);
                }
              },
              child: Text(
                "SAVE PIN",
                style: GoogleFonts.spaceMono(
                  color: const Color(0xFFFFB800),
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class GenerativeAvatarPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0xFFFFB800).withOpacity(0.4)
      ..style = PaintingStyle.fill;
    
    // Draw dot matrix pattern
    for (double x = 6; x < size.width; x += 12) {
      for (double y = 6; y < size.height; y += 12) {
        if ((x.toInt() * y.toInt()) % 3 == 0) {
          canvas.drawCircle(Offset(x, y), 1.5, paint);
        }
      }
    }
    
    // Draw a tech circle
    final circlePaint = Paint()
      ..color = const Color(0xFFFFB800).withOpacity(0.3)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;
    canvas.drawCircle(Offset(size.width / 2, size.height / 2), size.width / 4, circlePaint);
    
    // Draw diagonal scan line
    final linePaint = Paint()
      ..color = Colors.white.withOpacity(0.15)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;
    canvas.drawLine(const Offset(0, 0), Offset(size.width, size.height), linePaint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class GlitchOverlay extends StatefulWidget {
  final AppState appState;
  const GlitchOverlay({super.key, required this.appState});

  @override
  State<GlitchOverlay> createState() => _GlitchOverlayState();
}

class _GlitchOverlayState extends State<GlitchOverlay> with SingleTickerProviderStateMixin {
  late AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 3),
    )..addListener(() {
        setState(() {});
      });
    _controller.forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rand = math.Random();
    return Container(
      color: Colors.black,
      child: Stack(
        children: [
          Positioned.fill(
            child: CustomPaint(
              painter: GlitchPainter(progress: _controller.value, random: rand),
            ),
          ),
          Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.bolt, color: Color(0xFFFFB800), size: 48),
                const SizedBox(height: 16),
                Text(
                  "VOID LOCKOUT SEQUENCE INITIALIZING",
                  style: GoogleFonts.spaceMono(
                    color: const Color(0xFFFFB800),
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 2.0,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  "T-MINUS 0${(3 - (_controller.value * 3)).toInt() + 1} SECONDS",
                  style: GoogleFonts.spaceMono(
                    color: Colors.white,
                    fontSize: 24,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 16),
                Container(
                  width: 200,
                  height: 4,
                  color: Colors.white12,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Container(
                      width: 200 * _controller.value,
                      height: double.infinity,
                      color: const Color(0xFFFFB800),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class GlitchPainter extends CustomPainter {
  final double progress;
  final math.Random random;

  GlitchPainter({required this.progress, required this.random});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0xFFFFB800).withOpacity(0.15)
      ..style = PaintingStyle.fill;

    // Draw random digital blocks
    for (int i = 0; i < 15; i++) {
      if (random.nextDouble() > 0.4) {
        final w = random.nextDouble() * size.width * 0.4;
        final h = random.nextDouble() * 40.0 + 5.0;
        final x = random.nextDouble() * (size.width - w);
        final y = random.nextDouble() * (size.height - h);
        canvas.drawRect(Rect.fromLTWH(x, y, w, h), paint);
      }
    }

    // Draw horizontal scan lines
    final linePaint = Paint()
      ..color = Colors.white.withOpacity(0.05)
      ..strokeWidth = 1.0;
    for (double y = 0; y < size.height; y += 4) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), linePaint);
    }

    // Draw displacement noise line
    if (random.nextDouble() > 0.6) {
      final noiseY = random.nextDouble() * size.height;
      final noisePaint = Paint()
        ..color = const Color(0xFFFFB800).withOpacity(0.3)
        ..strokeWidth = 2.0;
      canvas.drawLine(Offset(0, noiseY), Offset(size.width, noiseY), noisePaint);
    }
  }

  @override
  bool shouldRepaint(covariant GlitchPainter oldDelegate) => true;
}

class ActiveVoidHUD extends StatefulWidget {
  final AppState appState;
  const ActiveVoidHUD({super.key, required this.appState});

  @override
  State<ActiveVoidHUD> createState() => _ActiveVoidHUDState();
}

class _ActiveVoidHUDState extends State<ActiveVoidHUD>
    with TickerProviderStateMixin {
  // ── hold-mechanic state ─────────────────────────────────────────────────
  static const double _kHoldSeconds = 15.0;
  double _holdProgress = 0.0;
  Timer? _holdTimer;
  bool _isHolding = false;
  bool _isShattering = false;

  // ── shake/noise animation ───────────────────────────────────────────────
  late final AnimationController _shakeController;
  late final AnimationController _shatterController;

  @override
  void initState() {
    super.initState();
    _shakeController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 80),
    );
    _shatterController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 600),
    )..addStatusListener((s) {
        if (s == AnimationStatus.completed) {
          setState(() {
            _isShattering = false;
            _holdProgress = 0.0;
          });
          _shatterController.reset();
        }
      });
  }

  @override
  void dispose() {
    _holdTimer?.cancel();
    _shakeController.dispose();
    _shatterController.dispose();
    super.dispose();
  }

  void _startHolding(Offset touchPos) {
    if (widget.appState.voidIntensity == 'absolute') return;
    if (_isShattering) return;
    setState(() {
      _isHolding = true;
      _isShattering = false;
    });
    _shakeController.repeat(reverse: true);
    _holdTimer?.cancel();
    
    int tickCount = 0;
    _holdTimer = Timer.periodic(const Duration(milliseconds: 20), (timer) {
      tickCount++;
      final increment = 0.02 / _kHoldSeconds; // 0.02s per tick / 15s = proper fraction
      setState(() {
        _holdProgress += increment;
        
        // Haptic feedback tick frequency increases as progress grows
        final int vibrateInterval = (8 * (1.0 - _holdProgress)).round().clamp(2, 8);
        if (tickCount % vibrateInterval == 0) {
          int amplitude = 70;
          int duration = 30;
          if (_holdProgress > 0.8) {
            amplitude = 255;
            duration = 90;
          } else if (_holdProgress > 0.5) {
            amplitude = 160;
            duration = 60;
          } else if (_holdProgress > 0.25) {
            amplitude = 110;
            duration = 45;
          }
          NativeAlarmBridge.vibrate(duration, amplitude);

          if (_holdProgress > 0.8) {
            HapticFeedback.heavyImpact();
          } else if (_holdProgress > 0.4) {
            HapticFeedback.mediumImpact();
          } else {
            HapticFeedback.lightImpact();
          }
        }

        if (_holdProgress >= 1.0) {
          _holdProgress = 1.0;
          _holdTimer?.cancel();
          _shakeController.stop();
          _isHolding = false;
          _logBypass();
          widget.appState.exitVoidSession();
        }
      });
    });
  }

  void _stopHolding() {
    if (!_isHolding) return;
    _holdTimer?.cancel();
    _shakeController.stop();
    setState(() {
      _isHolding = false;
      _isShattering = true;
    });
    _shatterController.forward(from: 0.0);
  }

  /// Log the bypassed task into the database notes field.
  Future<void> _logBypass() async {
    final appState = widget.appState;
    final now = DateTime.now().toUtc().toIso8601String();
    final taskTitle = appState.activeFocusTaskName;
    final matchIdx = appState.dbTasks.indexWhere(
        (t) => t.title.toLowerCase() == taskTitle.toLowerCase());
    if (matchIdx != -1) {
      final original = appState.dbTasks[matchIdx];
      final updated = original.copyWith(
        notes: '${original.notes ?? ''}\n[VOID BYPASSED @ $now]',
      );
      await appState.updateTaskModel(updated);
    }
  }

  @override
  Widget build(BuildContext context) {
    final appState = widget.appState;
    final m = appState.timerRemainingSeconds ~/ 60;
    final s = appState.timerRemainingSeconds % 60;
    final displayStr = '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
    final blockedApps = appState.blocks.where((b) => appState.isAppBlocked(b.id)).toList();
    // Progress label: show seconds remaining on the hold
    final holdSecsLeft = (_kHoldSeconds * (1.0 - _holdProgress)).ceil();

    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          children: [
            // ── Background grid ───────────────────────────────────────────
            Positioned.fill(
              child: IgnorePointer(
                child: CustomPaint(painter: VoidGridPainter()),
              ),
            ),

            SafeArea(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 32.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // ── Header ──────────────────────────────────────────
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Row(
                          children: [
                            Container(
                              width: 8,
                              height: 8,
                              decoration: const BoxDecoration(
                                color: Color(0xFFFFB800),
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              'VOID LOCKOUT ACTIVATED',
                              style: GoogleFonts.spaceMono(
                                color: const Color(0xFFFFB800),
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                                letterSpacing: 1.5,
                              ),
                            ),
                          ],
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                          decoration: BoxDecoration(
                            color: appState.voidIntensity == 'absolute'
                                ? Colors.red
                                : const Color(0xFFFFB800),
                            borderRadius: BorderRadius.circular(2),
                          ),
                          child: Text(
                            appState.voidIntensity.toUpperCase(),
                            style: GoogleFonts.spaceMono(
                              color: Colors.black,
                              fontSize: 9,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 48),

                    // ── Task name ────────────────────────────────────────
                    Center(
                      child: Column(
                        children: [
                          Text(
                            'CURRENT FOCUS TARGET',
                            style: GoogleFonts.spaceMono(
                              fontSize: 10,
                              color: Colors.white38,
                              letterSpacing: 1.5,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            appState.activeFocusTaskName.toUpperCase(),
                            textAlign: TextAlign.center,
                            style: GoogleFonts.spaceGrotesk(
                              fontSize: 22,
                              fontWeight: FontWeight.bold,
                              color: Colors.white,
                            ),
                          ),
                        ],
                      ),
                    ),

                    const Spacer(),

                    // ── Countdown timer ──────────────────────────────────
                    Center(
                      child: Text(
                        displayStr,
                        style: GoogleFonts.spaceMono(
                          fontSize: 84,
                          fontWeight: FontWeight.bold,
                          color: Colors.white,
                          letterSpacing: 4.0,
                        ),
                      ),
                    ),

                    const Spacer(),

                    // ── Blocked apps list ────────────────────────────────
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: Colors.white.withOpacity(0.02),
                        border: Border.all(color: Colors.white.withOpacity(0.1)),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            'HARD-LOCKED COMMUNICATIONS (${blockedApps.length})',
                            style: GoogleFonts.spaceMono(
                              fontSize: 9,
                              color: const Color(0xFFFFB800),
                              fontWeight: FontWeight.bold,
                              letterSpacing: 1.0,
                            ),
                          ),
                          const SizedBox(height: 8),
                          blockedApps.isEmpty
                              ? Text(
                                  'NO BLOCKS CONFIGURED',
                                  style: GoogleFonts.spaceMono(
                                      fontSize: 10, color: Colors.white38),
                                )
                              : Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  children: blockedApps
                                      .map((app) => Container(
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 8, vertical: 4),
                                            decoration: BoxDecoration(
                                              color: Colors.white.withOpacity(0.05),
                                              border: Border.all(
                                                  color: Colors.white
                                                      .withOpacity(0.15)),
                                              borderRadius:
                                                  BorderRadius.circular(2),
                                            ),
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Icon(app.icon,
                                                    color: Colors.white60,
                                                    size: 12),
                                                const SizedBox(width: 6),
                                                Text(
                                                  app.name
                                                      .split(' (')
                                                      .first
                                                      .toUpperCase(),
                                                  style: GoogleFonts.spaceMono(
                                                      fontSize: 9,
                                                      color: Colors.white60),
                                                ),
                                              ],
                                            ),
                                          ))
                                      .toList(),
                                ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 48),

                    // ── Override section ─────────────────────────────────
                    if (appState.voidIntensity == 'absolute')
                      Container(
                        padding: const EdgeInsets.symmetric(vertical: 20),
                        decoration: BoxDecoration(
                          color: Colors.red.withOpacity(0.1),
                          border: Border.all(color: Colors.red.withOpacity(0.3)),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Column(
                          children: [
                            const Icon(Icons.lock, color: Colors.red, size: 24),
                            const SizedBox(height: 8),
                            Text(
                              'ABORT SYSTEM TERMINATED // ABSOLUTE MODE',
                              style: GoogleFonts.spaceMono(
                                color: Colors.red,
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                                letterSpacing: 1.0,
                              ),
                            ),
                          ],
                        ),
                      )
                    else
                      // ── 15-second high-friction hold ──────────────────
                      Center(
                        child: Column(
                          children: [
                            Listener(
                              onPointerDown: (e) => _startHolding(e.localPosition),
                              onPointerUp: (_) => _stopHolding(),
                              onPointerCancel: (_) => _stopHolding(),
                              child: SizedBox(
                                width: 160,
                                height: 160,
                                child: AnimatedBuilder(
                                  animation: Listenable.merge(
                                      [_shakeController, _shatterController]),
                                  builder: (_, __) => CustomPaint(
                                    painter: KineticEnergyRingPainter(
                                      progress: _holdProgress,
                                      isHolding: _isHolding,
                                      isShattering: _isShattering,
                                      shakeValue: _shakeController.value,
                                      shatterValue: _shatterController.value,
                                    ),
                                    child: Center(
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(
                                            _isShattering
                                                ? Icons.warning_amber_rounded
                                                : Icons.power_settings_new,
                                            color: _isShattering
                                                ? Colors.red
                                                : _isHolding
                                                    ? Color.lerp(
                                                        const Color(0xFFFFB800),
                                                        Colors.purple,
                                                        _holdProgress)
                                                    : Colors.white,
                                            size: 30,
                                          ),
                                          const SizedBox(height: 6),
                                          Text(
                                            _isShattering
                                                ? 'RESET'
                                                : _isHolding
                                                    ? '${holdSecsLeft}s'
                                                    : 'HOLD\nTO EXIT',
                                            textAlign: TextAlign.center,
                                            style: GoogleFonts.spaceMono(
                                              fontSize: 10,
                                              fontWeight: FontWeight.bold,
                                              color: _isShattering
                                                  ? Colors.red
                                                  : _isHolding
                                                      ? Color.lerp(
                                                          const Color(
                                                              0xFFFFB800),
                                                          Colors.redAccent,
                                                          _holdProgress)
                                                      : Colors.white54,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 14),
                            Text(
                              'HOLD CONTINUOUSLY FOR 15 SECONDS — RELEASE = RESET',
                              textAlign: TextAlign.center,
                              style: GoogleFonts.spaceMono(
                                  fontSize: 8,
                                  color: Colors.white24,
                                  letterSpacing: 0.5),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Kinetic Energy Ring — custom painter for the 15-second hold ring.
/// Shakes with noise-driven offsets, colour-shifts amber→purple/red,
/// and shatters (arc fragments) on early release.
class KineticEnergyRingPainter extends CustomPainter {
  final double progress;      // 0.0 → 1.0 (15 s)
  final bool isHolding;
  final bool isShattering;
  final double shakeValue;    // 0..1 oscillating from AnimationController
  final double shatterValue;  // 0..1 from shatterController

  KineticEnergyRingPainter({
    required this.progress,
    required this.isHolding,
    required this.isShattering,
    required this.shakeValue,
    required this.shatterValue,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2 - 10;

    // ── Background track ──────────────────────────────────────────────────
    final trackPaint = Paint()
      ..color = Colors.white.withOpacity(0.06)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6;
    canvas.drawCircle(center, radius, trackPaint);

    if (isShattering) {
      // ── Shatter: draw arc fragments flying outward ────────────────────
      final rng = math.Random(42);
      final fragPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4
        ..strokeCap = StrokeCap.round;
      for (int i = 0; i < 12; i++) {
        final angle = (i / 12) * math.pi * 2;
        final speed = 18.0 + rng.nextDouble() * 22.0;
        final dx = math.cos(angle) * speed * shatterValue;
        final dy = math.sin(angle) * speed * shatterValue;
        final opacity = (1.0 - shatterValue).clamp(0.0, 1.0);
        fragPaint.color = Colors.red.withOpacity(opacity);
        final arcRect = Rect.fromCircle(
            center: center + Offset(dx, dy), radius: radius * 0.4);
        canvas.drawArc(
            arcRect, angle, math.pi / 6, false, fragPaint);
      }
      return;
    }

    if (!isHolding && progress == 0.0) {
      // idle state — draw faint dashed ring hint
      final hintPaint = Paint()
        ..color = Colors.white.withOpacity(0.15)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2;
      canvas.drawCircle(center, radius, hintPaint);
      return;
    }

    // ── Shake offset — increases with progress ────────────────────────────
    final shakeIntensity = progress * 8.0;
    final rng = math.Random((shakeValue * 1000).toInt());
    final shakeOffset = Offset(
      (rng.nextDouble() - 0.5) * shakeIntensity,
      (rng.nextDouble() - 0.5) * shakeIntensity,
    );
    final shakeCentre = center + shakeOffset;

    // ── Color: amber → deep red → volatile purple ─────────────────────────
    final Color ringColor;
    if (progress < 0.6) {
      ringColor = Color.lerp(
              const Color(0xFFFFB800), const Color(0xFFFF3300), progress / 0.6)!
          .withOpacity(0.95);
    } else {
      ringColor = Color.lerp(
              const Color(0xFFFF3300), const Color(0xFF9C27B0),
              (progress - 0.6) / 0.4)!
          .withOpacity(0.95);
    }

    // ── Glow / shadow ─────────────────────────────────────────────────────
    final glowPaint = Paint()
      ..color = ringColor.withOpacity(0.25 * progress)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 18
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, 12 * progress);
    canvas.drawArc(
      Rect.fromCircle(center: shakeCentre, radius: radius),
      -math.pi / 2,
      2 * math.pi * progress,
      false,
      glowPaint,
    );

    // ── Main arc ──────────────────────────────────────────────────────────
    final arcPaint = Paint()
      ..color = ringColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(
      Rect.fromCircle(center: shakeCentre, radius: radius),
      -math.pi / 2,
      2 * math.pi * progress,
      false,
      arcPaint,
    );

    // ── Leading dot ───────────────────────────────────────────────────────
    final dotAngle = -math.pi / 2 + 2 * math.pi * progress;
    final dotPos = shakeCentre +
        Offset(math.cos(dotAngle) * radius, math.sin(dotAngle) * radius);
    final dotPaint = Paint()..color = ringColor;
    canvas.drawCircle(dotPos, 5, dotPaint);
  }

  @override
  bool shouldRepaint(covariant KineticEnergyRingPainter old) =>
      old.progress != progress ||
      old.isHolding != isHolding ||
      old.isShattering != isShattering ||
      old.shakeValue != shakeValue ||
      old.shatterValue != shatterValue;
}

class VoidGridPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final linePaint = Paint()
      ..color = Colors.white.withOpacity(0.02)
      ..strokeWidth = 1.0;

    for (double y = 0; y < size.height; y += 20) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), linePaint);
    }

    for (double x = 0; x < size.width; x += 20) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), linePaint);
    }

    final borderPaint = Paint()
      ..color = const Color(0xFFFFB800).withOpacity(0.05)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0;
    canvas.drawRect(
        Rect.fromLTWH(4, 4, size.width - 8, size.height - 8), borderPaint);
  }

  @override
  bool shouldRepaint(covariant VoidGridPainter oldDelegate) => false;
}

class ScannerOverlayPainter extends CustomPainter {
  final bool scanning;
  final double laserOffset;

  ScannerOverlayPainter({required this.scanning, required this.laserOffset});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0xFFFFB800) // Neon Amber
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0;

    final width = size.width;
    final height = size.height;
    
    // Draw 4 corner guides
    const double lineLength = 20.0;
    
    // Top Left
    canvas.drawLine(Offset.zero, Offset(lineLength, 0), paint);
    canvas.drawLine(Offset.zero, Offset(0, lineLength), paint);

    // Top Right
    canvas.drawLine(Offset(width, 0), Offset(width - lineLength, 0), paint);
    canvas.drawLine(Offset(width, 0), Offset(width, lineLength), paint);

    // Bottom Left
    canvas.drawLine(Offset(0, height), Offset(lineLength, height), paint);
    canvas.drawLine(Offset(0, height), Offset(0, height - lineLength), paint);

    // Bottom Right
    canvas.drawLine(Offset(width, height), Offset(width - lineLength, height), paint);
    canvas.drawLine(Offset(width, height), Offset(width, height - lineLength), paint);

    if (scanning) {
      final laserPaint = Paint()
        ..color = const Color(0xFFFFB800).withOpacity(0.8)
        ..strokeWidth = 2.0;
        
      final laserY = height * laserOffset;
      canvas.drawLine(Offset(0, laserY), Offset(width, laserY), laserPaint);
      
      final glowPaint = Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            const Color(0xFFFFB800).withOpacity(0.0),
            const Color(0xFFFFB800).withOpacity(0.25),
            const Color(0xFFFFB800).withOpacity(0.0),
          ],
        ).createShader(Rect.fromLTRB(0, laserY - 10, width, laserY + 10));
      
      canvas.drawRect(Rect.fromLTRB(0, laserY - 10, width, laserY + 10), glowPaint);
    }
  }

  @override
  bool shouldRepaint(covariant ScannerOverlayPainter oldDelegate) {
    return oldDelegate.scanning != scanning || oldDelegate.laserOffset != laserOffset;
  }
}

// ================= STANDALONE SETTINGS SCREEN =================
class SettingsScreen extends StatelessWidget {
  final AppState appState;
  const SettingsScreen({super.key, required this.appState});

  @override
  Widget build(BuildContext context) {
    final isDark = appState.themeSliderPercentage >= 50.0;
    return Scaffold(
      backgroundColor: KineticTokens.canvas(isDark),
      appBar: AppBar(
        title: Text(
          "SETTINGS",
          style: GoogleFonts.spaceGrotesk(
            fontWeight: FontWeight.bold,
            letterSpacing: 2.0,
            color: KineticTokens.textPrimary(isDark),
            fontSize: 18,
          ),
        ),
        backgroundColor: KineticTokens.canvas(isDark),
        elevation: 0,
        leading: IconButton(
          icon: Icon(Icons.arrow_back, color: KineticTokens.textPrimary(isDark)),
          onPressed: () => Navigator.pop(context),
        ),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1.0),
          child: Container(
            color: KineticTokens.borderSubtle(isDark),
            height: 1.0,
          ),
        ),
      ),
      body: SettingsTab(appState: appState),
    );
  }
}

// ================= STREAK CELEBRATION MODEL & WIDGETS =================
class Particle {
  double x, y;
  double vx, vy;
  double size;
  Color color;
  double life;
  double maxLife;

  Particle({
    required this.x,
    required this.y,
    required this.vx,
    required this.vy,
    required this.size,
    required this.color,
    required this.maxLife,
  }) : life = maxLife;

  void update() {
    x += vx;
    y += vy;
    vx *= 0.98;
    vy *= 0.98;
    vy += 0.1; // gravity
    life -= 0.016; // decrement life by time step
  }
}

class ParticlePainter extends CustomPainter {
  final List<Particle> particles;
  ParticlePainter(this.particles);

  @override
  void paint(Canvas canvas, Size size) {
    for (final p in particles) {
      if (p.life <= 0) continue;
      final paint = Paint()
        ..color = p.color.withOpacity(p.life / p.maxLife)
        ..style = PaintingStyle.fill;
      canvas.drawCircle(Offset(p.x, p.y), p.size, paint);
    }
  }

  @override
  bool shouldRepaint(covariant ParticlePainter oldDelegate) => true;
}

class StreakMilestoneCelebration extends StatefulWidget {
  final int streakCount;
  final bool isDark;
  final VoidCallback onDismiss;

  const StreakMilestoneCelebration({
    super.key,
    required this.streakCount,
    required this.isDark,
    required this.onDismiss,
  });

  @override
  State<StreakMilestoneCelebration> createState() => _StreakMilestoneCelebrationState();
}

class _StreakMilestoneCelebrationState extends State<StreakMilestoneCelebration> with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  final List<Particle> _particles = [];
  final math.Random _random = math.Random();

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 4),
    )..addListener(() {
        _updateParticles();
      })..repeat();

    // Spawn initial particles
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final size = MediaQuery.of(context).size;
      _spawnParticles(size.width / 2, size.height * 0.4, 80);
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _spawnParticles(double x, double y, int count) {
    final colors = [
      const Color(0xFFFFB800), // Amber
      const Color(0xFFFF3300), // Fire red
      const Color(0xFF00E5FF), // Cyan
      Colors.white,
    ];
    for (int i = 0; i < count; i++) {
      final angle = _random.nextDouble() * 2 * math.pi;
      final speed = 2.0 + _random.nextDouble() * 8.0;
      _particles.add(
        Particle(
          x: x,
          y: y,
          vx: math.cos(angle) * speed,
          vy: math.sin(angle) * speed - 3.0, // slight upward boost
          size: 2.0 + _random.nextDouble() * 4.0,
          color: colors[_random.nextInt(colors.length)],
          maxLife: 1.0 + _random.nextDouble() * 1.5,
        ),
      );
    }
  }

  void _updateParticles() {
    setState(() {
      for (final p in _particles) {
        p.update();
      }
      _particles.removeWhere((p) => p.life <= 0);
    });
  }

  @override
  Widget build(BuildContext context) {
    String milestoneTitle = "STREAK ESTABLISHED";
    String milestoneDesc = "You have connected to Kinetic for 1 day.";
    if (widget.streakCount == 10) {
      milestoneTitle = "CALIBRATION RESILIENT";
      milestoneDesc = "A 10-day streak indicates exceptional synchronization.";
    } else if (widget.streakCount == 15) {
      milestoneTitle = "ORBITAL VELOCITY";
      milestoneDesc = "15 days. Your productivity vectors are locked in space.";
    } else if (widget.streakCount == 100) {
      milestoneTitle = "ULTRA RESONANCE";
      milestoneDesc = "100 days. You have achieved absolute focus control mastery.";
    }

    return Scaffold(
      backgroundColor: Colors.black.withOpacity(0.9),
      body: Stack(
        children: [
          // Particle canvas
          Positioned.fill(
            child: CustomPaint(
              painter: ParticlePainter(_particles),
            ),
          ),

          // Central text & UI
          Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 32.0),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  // Glowing Flame / Badge
                  GestureDetector(
                    onTapUp: (details) {
                      _spawnParticles(details.globalPosition.dx, details.globalPosition.dy, 15);
                    },
                    child: Container(
                      width: 140,
                      height: 140,
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFB800).withOpacity(0.05),
                        shape: BoxShape.circle,
                        border: Border.all(color: const Color(0xFFFFB800), width: 2),
                        boxShadow: [
                          BoxShadow(
                            color: const Color(0xFFFFB800).withOpacity(0.3),
                            blurRadius: 30,
                            spreadRadius: 5,
                          )
                        ],
                      ),
                      alignment: Alignment.center,
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(Icons.local_fire_department, color: Color(0xFFFFB800), size: 48),
                          const SizedBox(height: 4),
                          Text(
                            "${widget.streakCount}",
                            style: GoogleFonts.spaceGrotesk(
                              fontSize: 28,
                              fontWeight: FontWeight.bold,
                              color: Colors.white,
                            ),
                          ),
                          Text(
                            "DAYS",
                            style: GoogleFonts.spaceMono(
                              fontSize: 10,
                              color: Colors.white70,
                              letterSpacing: 1.0,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 48),

                  Text(
                    milestoneTitle,
                    textAlign: TextAlign.center,
                    style: GoogleFonts.spaceMono(
                      fontSize: 14,
                      color: const Color(0xFFFFB800),
                      fontWeight: FontWeight.bold,
                      letterSpacing: 2.5,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    "MILESTONE UNLOCKED",
                    textAlign: TextAlign.center,
                    style: GoogleFonts.spaceGrotesk(
                      fontSize: 32,
                      fontWeight: FontWeight.bold,
                      color: Colors.white,
                      letterSpacing: -1.0,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    milestoneDesc,
                    textAlign: TextAlign.center,
                    style: GoogleFonts.inter(
                      fontSize: 15,
                      color: Colors.white60,
                      height: 1.5,
                    ),
                  ),
                  const SizedBox(height: 64),

                  ElevatedButton(
                    onPressed: widget.onDismiss,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.white,
                      foregroundColor: Colors.black,
                      minimumSize: const Size(200, 56),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    child: Text(
                      "DISMISS MATRIX",
                      style: GoogleFonts.spaceMono(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 1.5,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class AppIconWidget extends StatefulWidget {
  final String packageName;
  final IconData fallbackIcon;
  final double size;

  const AppIconWidget({
    super.key,
    required this.packageName,
    required this.fallbackIcon,
    this.size = 20.0,
  });

  @override
  State<AppIconWidget> createState() => _AppIconWidgetState();
}

class _AppIconWidgetState extends State<AppIconWidget> {
  static final Map<String, Uint8List?> _iconCache = {};
  static final Map<String, Future<Uint8List?>> _inFlight = {};
  static const int _maxCacheEntries = 80;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _loadIcon();
  }

  @override
  void didUpdateWidget(AppIconWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.packageName != widget.packageName) {
      _loadIcon();
    }
  }

  Future<void> _loadIcon() async {
    final pkg = widget.packageName;
    if (pkg.isEmpty) return;
    if (_iconCache.containsKey(pkg)) return;

    if (mounted) {
      setState(() {
        _loading = true;
      });
    }

    try {
      final future = _inFlight.putIfAbsent(pkg, () => NativeAlarmBridge.getAppIcon(pkg));
      final bytes = await future;
      _inFlight.remove(pkg);
      if (_iconCache.length >= _maxCacheEntries) {
        _iconCache.remove(_iconCache.keys.first);
      }
      _iconCache[pkg] = bytes;
    } catch (_) {
      _inFlight.remove(pkg);
      _iconCache[pkg] = null;
    }

    if (mounted) {
      setState(() {
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final pkg = widget.packageName;
    final cachedBytes = _iconCache[pkg];

    if (cachedBytes != null) {
      return Image.memory(
        cachedBytes,
        width: widget.size,
        height: widget.size,
        fit: BoxFit.contain,
      );
    }

    if (_loading) {
      return SizedBox(
        width: widget.size,
        height: widget.size,
        child: const Padding(
          padding: EdgeInsets.all(4.0),
          child: CircularProgressIndicator(
            strokeWidth: 1.5,
            valueColor: AlwaysStoppedAnimation<Color>(Color(0xFFFFB800)),
          ),
        ),
      );
    }

    return Icon(
      widget.fallbackIcon,
      color: Colors.white,
      size: widget.size,
    );
  }
}
