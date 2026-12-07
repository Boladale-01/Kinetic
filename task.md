# Kinetic App — Task List

## Android Native
- [x] FocusService: PRIORITY_HIGH, CATEGORY_ALARM, app icon (Samsung pill notification)
- [x] FocusService: Ongoing activity Samsung Now Bar integration (usesChronometer + android.ongoingActivityNoti.* extras)
- [x] VoidOverlayService: Distinguish task lockout (no expiry) vs session lockout (timer-based)
- [x] VoidOverlayService: Bypass background activity block via performGlobalAction(GLOBAL_ACTION_HOME) + delayed kickoff
- [x] AlarmReceiver: Activate Void lock when sendToVoid alarm fires; use app icon; Samsung-style push notification with sound
- [x] AlarmReceiver: Trigger fullscreen VoidLockActivity overlay and play looping AlarmService on task overdue
- [x] MainActivity: Pass lock_reason to setActiveVoidLock; pass sendToVoid/blockedPackages through PendingIntent; add battery optimization and vibrate channels
- [x] VoidLockActivity: Added isOverlayVisible companion status tracker to prevent background start blocking from spam-taps
- [x] VoidLockActivity: Added verification sub-menu presenting [ BYPASS FOR 5 MINUTES ] and [ TURN OFF THE VOID ] choices upon correct PIN entry
- [x] Calendar Agenda Widget: Implement scrollable weekly agenda widget with RemoteViewsFactory (`CalendarWidgetProvider` + `CalendarWidgetService`)
- [x] Focus Widget: Fixed RemoteViews layout crash by replacing Space element with standard View element; aligned shared prefs to `kinetic_void_prefs`
- [x] Widget layouts: Replaced all generic <View> elements inside focus_widget_layout, calendar_widget_layout, and calendar_widget_item with FrameLayout, resolving One UI widget placement crashes
- [x] FocusService: Replaced mipmap icon with monochrome vector drawable (`android.R.drawable.ic_lock_idle_alarm`) to support status bar Now Bar rendering

## Flutter/Dart
- [x] Add project_model.dart import to main.dart
- [x] Load projects in initDb
- [x] Add projects list + selectedProjectId + CRUD methods to AppState
- [x] syncVoidLockState: Pass lockReason and taskName to setActiveVoidLock; prevent sync loop from overriding active session locks
- [x] NativeAlarmBridge: Add lockReason, taskName to setActiveVoidLock; add sendToVoid/blockedPackages to scheduleAlarm
- [x] SchedulingEngine: Pass sendToVoid/blockedPackages + alertStyle-based alarm type to scheduleAlarm
- [x] Creator persona: Replace flat view with CreatorProjectsDashboard
- [x] CreatorProjectsDashboard: Projects list + Create Project dialog
- [x] _ProjectWorkspace: Tabbed (SCRIPT | SHOTS | IDEAS | SCHEDULE) with header nav
- [x] _ScriptTab: Auto-saving script editor (debounced 800ms)
- [x] _ProjectShotsTab: Per-project shots grouped by location
- [x] _ProjectIdeasTab: Per-project ideas in a grid view
- [x] _ProjectScheduleTab: Per-project tasks + events with add dialog
- [x] AppState widget sync: Implement `syncWidgets()` to push top tasks and weekly agenda data to shared preferences
- [x] App Blocklist: Searchable onboarding app blocking selector step (`04/05`) with SharedPreferences state persistence
- [x] Memory Reset: Removed all default preset tasks/events/todos/shots/ideas lists
- [x] Onboarding Permissions: Added battery optimization background ignore permission card (`05/05`)
- [x] Analytics: Zeroed down mock data; bound Focus Score and Time Saved to SQLite database tasks completion stats
- [x] Haptics: Integrated hardware vibration calls using Android's Vibrator engine into the hold-to-exit button inside the Flutter app
- [x] Lag Fix: Removed CPU-intensive second-by-second platform notification updates from Flutter timer countdown
- [x] Task Reminders: Added manual Remind Me toggle switch and picker to Task Creation Sheet
- [x] Due Date Fallback: Enabled scheduling of task alarms using dueDateTime if reminderTime is not set
- [x] Onboarding Void Choice: Added `OnboardingVoidChoiceScreen` allowing users to opt in/out of the strict Void protocol during onboarding
- [x] Settings Switch: Added "Void Protocol" toggle switch inside SettingsTab under the configuration matrix
- [x] Date Header Tap & Scroll: Wrapped horizontal week days carousel items in `GestureDetector` to support tap-to-focus and tap-to-scroll
- [x] Zero-Lag Apps List: Refactored `VoidTab` to extract the app selection list to a separate fullscreen `VoidAppSelectionScreen` with a recycled `ListView.builder`
- [x] Background Lockout Bypass: Passed `is_void_lockout` flag to `AlarmService` to launch `VoidLockActivity` as a `fullScreenIntent`, bypassing Android 10+ background activity start blocks
- [x] Agenda Widget Cache Invalidation: Appended dynamic timestamp to `CalendarWidgetProvider` adapter intent URI to force Android to refresh list items instantly on data changes

## Task List — UI Overhaul, Recurrence, Link Engine, and Calendar Sync

## Database & Models
- [x] SQLite Version 5 Schema Migration (`db_helper.dart`)
- [x] Update `ShotItem` model with `shootDate` (`shot_model.dart`)
- [x] Create `RecurrenceEngine` helper class (`recurrence_engine.dart`)

## UI PERSONALIZATION & ONBOARDING
- [x] Create `OnboardingProfileScreen` with name input and 4 glyph avatar selector
- [x] Integrate profile screen in onboarding screen router
- [x] Display custom name and glyph avatar in Settings and Dashboard headers

## LAYOUTS & RESPONSIVENESS OVERHAUL
- [x] Convert Settings to a standalone screen pushed via Navigation
- [x] Remove Settings tab from the bottom tab bar and update top bar Settings button action
- [x] Make bottom navigation tabs dynamic based on `isVoidEnabled` toggle
- [x] Fix bottom tab bar tap responsiveness (Expanded + behavior: opaque + transparent Container)

## WEEKTODO WEEKLY DASHBOARD
- [x] Implement `[ DAY VIEW ]` vs `[ WEEK VIEW ]` layout toggle in everyday tab
- [x] Build multi-column WeekToDo dashboard scrollable view (Backlog + Monday-Sunday)
- [x] Implement Drag-and-Drop rescheduling between columns utilizing `LongPressDraggable` and `DragTarget`
- [x] Build dynamic task details editor dialog (`TaskDetailsSheet`) with notes, priority, and reminder settings

## FOCUS TOOLS ADDITIONS
- [x] Implement rebranded **The Link Engine** tool with URL input, Cobalt API POST handler, and decrypted stream launcher
- [x] Build physics-based interactive **Fidget Spinner** tool with gesture velocity, friction, and haptic clicks
- [x] Implement Dashboard **Consistency Matrix** grid querying completed task metrics from SQLite

## NATIVE WIDGETS & CALENDAR SYNC
- [x] Create native `CobaltWidgetProvider.kt` with XML layout and manifest registration
- [x] Add `getLaunchTool` and `pinAppWidget` MethodChannel handlers in `MainActivity.kt` and override `onNewIntent`
- [x] Implement native calendar sync MethodChannel hooks in `MainActivity.kt` using Android `CalendarContract`
- [x] Add dynamic native calendar permission handling and automatic CRUD sync triggers in `AppState`

## DUAL WALKTHROUGH TOURS
- [x] Build Main Dashboard interactive walkthrough overlay (Feed, Telemetry, Tools, Projects, and settings redirection logic)
- [x] Build Settings screen walkthrough overlay (Void toggle, whitelisting, categories, passcode, widget pinning, and calendar sync)

## COMPILATION & VERIFICATION
- [x] Compile debug build and verify layout correctness
- [x] Perform walkthrough verification and document in walkthrough.md

## Completion Status
- **DONE**
