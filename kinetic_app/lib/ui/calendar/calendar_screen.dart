import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import '../../main.dart';
import 'month_view.dart';
import 'agenda_view.dart';
import 'event_creation_sheet.dart';

class CalendarScreen extends StatefulWidget {
  final AppState appState;

  const CalendarScreen({
    Key? key,
    required this.appState,
  }) : super(key: key);

  @override
  State<CalendarScreen> createState() => _CalendarScreenState();
}

class _CalendarScreenState extends State<CalendarScreen> with SingleTickerProviderStateMixin {
  late TabController _tabController;
  late DateTime _selectedDay;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _selectedDay = DateTime.now();

    _tabController.addListener(() {
      if (!_tabController.indexIsChanging) {
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Widget _buildDayAgenda(bool isDark, Color accentColor) {
    final dayStr = DateFormat('yyyy-MM-dd').format(_selectedDay);
    final dayTasks = widget.appState.dbTasks.where((t) => t.dueDate == dayStr).toList();
    final dayEvents = widget.appState.dbEvents.where((e) {
      final localStart = e.startTime.toLocal();
      return localStart.year == _selectedDay.year &&
          localStart.month == _selectedDay.month &&
          localStart.day == _selectedDay.day;
    }).toList();

    final Color textColor = isDark ? Colors.white : Colors.black;
    final Color subTextColor = isDark ? const Color(0xFF666666) : const Color(0xFF888888);

    if (dayTasks.isEmpty && dayEvents.isEmpty) {
      return Center(
        child: Text(
          "NO TELEMETRY RECORDED FOR THIS DAY",
          style: GoogleFonts.spaceMono(
            color: subTextColor,
            fontSize: 10,
            fontWeight: FontWeight.bold,
          ),
        ),
      );
    }

    return ListView(
      padding: const EdgeInsets.only(left: 16, right: 16, top: 8, bottom: 80), // extra padding for bottom pill
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 8.0),
          child: Text(
            "DAILY AGENDA — ${DateFormat('yyyy-MM-dd').format(_selectedDay)}",
            style: GoogleFonts.spaceMono(
              color: subTextColor,
              fontSize: 9,
              fontWeight: FontWeight.bold,
              letterSpacing: 1.5,
            ),
          ),
        ),
        ...dayEvents.map((event) {
          final timeStr = "${DateFormat('hh:mm a').format(event.startTime.toLocal())} - ${DateFormat('hh:mm a').format(event.endTime.toLocal())}";
          final color = Color(int.parse(event.colorCode.replaceAll('#', '0xFF')));
          return Container(
            margin: const EdgeInsets.symmetric(vertical: 4),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF070707) : const Color(0xFFF9F9F9),
              border: Border.all(color: isDark ? const Color(0xFF131313) : const Color(0xFFE5E5E5)),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Row(
              children: [
                Container(
                  width: 4,
                  height: 36,
                  decoration: BoxDecoration(
                    color: color,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        event.title,
                        style: GoogleFonts.spaceMono(
                          color: textColor,
                          fontSize: 13,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        timeStr,
                        style: GoogleFonts.spaceMono(
                          color: subTextColor,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        }).toList(),
        ...dayTasks.map((task) {
          return Container(
            margin: const EdgeInsets.symmetric(vertical: 4),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF070707) : const Color(0xFFF9F9F9),
              border: Border.all(color: isDark ? const Color(0xFF131313) : const Color(0xFFE5E5E5)),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Row(
              children: [
                Icon(
                  task.isCompleted ? Icons.check_circle : Icons.circle_outlined,
                  color: task.isCompleted ? const Color(0xFFFFB800) : subTextColor,
                  size: 20,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        task.title,
                        style: GoogleFonts.spaceMono(
                          color: textColor,
                          fontSize: 13,
                          decoration: task.isCompleted ? TextDecoration.lineThrough : null,
                        ),
                      ),
                      if (task.notes != null && task.notes!.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          task.notes!,
                          style: GoogleFonts.spaceMono(
                            color: subTextColor,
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
        }).toList(),
      ],
    );
  }

  Widget _buildAddEventFloatingBar(BuildContext context, bool isDark) {
    final dateLabel = DateFormat('MMM d').format(_selectedDay);
    return GestureDetector(
      onTap: () {
        showModalBottomSheet(
          context: context,
          isScrollControlled: true,
          backgroundColor: Colors.transparent,
          builder: (context) => EventCreationSheet(
            initialDate: _selectedDay,
            onSave: (event) {
              widget.appState.addEventFromModel(event);
            },
          ),
        );
      },
      child: Container(
        height: 52,
        padding: const EdgeInsets.symmetric(horizontal: 24),
        decoration: BoxDecoration(
          color: const Color(0xFF262626),
          borderRadius: BorderRadius.circular(26),
          border: Border.all(color: const Color(0xFF383838), width: 1),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(0.4),
              blurRadius: 8,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              "Add on $dateLabel",
              style: GoogleFonts.spaceMono(
                color: Colors.white,
                fontSize: 13,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(width: 56),
            const Icon(
              Icons.add,
              color: Colors.white,
              size: 20,
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bool isDark = Theme.of(context).brightness == Brightness.dark;
    final Color textColor = isDark ? Colors.white : Colors.black;
    final Color accentColor = const Color(0xFFFFB800); // Neon Amber

    return AnimatedBuilder(
      animation: widget.appState,
      builder: (context, _) {
        return Scaffold(
          backgroundColor: isDark ? Colors.black : Colors.white,
          appBar: AppBar(
            backgroundColor: isDark ? Colors.black : Colors.white,
            elevation: 0,
            leading: IconButton(
              icon: Icon(Icons.arrow_back, color: textColor),
              onPressed: () => Navigator.pop(context),
            ),
            title: Text(
              "KINETIC CALENDAR",
              style: GoogleFonts.spaceMono(
                color: textColor,
                fontSize: 16,
                fontWeight: FontWeight.bold,
              ),
            ),
            bottom: TabBar(
              controller: _tabController,
              indicatorColor: accentColor,
              labelColor: accentColor,
              unselectedLabelColor: isDark ? const Color(0xFF666666) : const Color(0xFF888888),
              labelStyle: GoogleFonts.spaceMono(fontWeight: FontWeight.bold),
              tabs: const [
                Tab(text: "MONTH GRID"),
                Tab(text: "AGENDA VIEW"),
              ],
            ),
          ),
          floatingActionButton: _tabController.index == 0
              ? _buildAddEventFloatingBar(context, isDark)
              : null,
          floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
          body: TabBarView(
            controller: _tabController,
            children: [
              // Month view grid and daily agenda beneath it
              Column(
                children: [
                  MonthViewGrid(
                    tasks: widget.appState.dbTasks,
                    events: widget.appState.dbEvents,
                    selectedDay: _selectedDay,
                    onDaySelected: (day) {
                      setState(() {
                        _selectedDay = day;
                      });
                    },
                  ),
                  const SizedBox(height: 12),
                  Container(
                    height: 1,
                    color: isDark ? const Color(0xFF131313) : const Color(0xFFE5E5E5),
                  ),
                  Expanded(
                    child: _buildDayAgenda(isDark, accentColor),
                  ),
                ],
              ),
              
              // Agenda view list
              SingleChildScrollView(
                child: AgendaViewList(
                  tasks: widget.appState.dbTasks,
                  events: widget.appState.dbEvents,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
