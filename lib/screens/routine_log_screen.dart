import 'package:flutter/material.dart';
import '../l10n/l10n.dart';
import '../l10n/coahos_copy.dart';

import '../models/workout.dart';
import '../services/routine_log.dart';
import '../state/fit_state.dart';
import '../theme/app_colors.dart';
import '../services/next_routine_plan.dart';
import 'next_routine_review.dart';
import 'routine_progress_screen.dart';

String _number(num value) => value == value.round() ? value.round().toString() : value.toString();
String _date(BuildContext context, DateTime day) => MaterialLocalizations.of(context).formatFullDate(day);
String _time(int seconds) => seconds >= 60 && seconds % 60 == 0 ? '${seconds ~/ 60} min' : '$seconds sec';

String _planned(RoutineLogTarget target) {
  final p = target.plan;
  return [
    if (p.sec != null) _time(p.sec!)
    else if (p.repsLabel != null) '${p.repsLabel} reps'
    else 'Target not specified',
    if (p.weightKg != null) '${_number(p.weightKg!)} kg' else 'Load open',
    if (p.km != null) '${_number(p.km!)} km',
    if (p.executionMode == ExecutionMode.each) 'Each side',
    if (p.executionMode == ExecutionMode.pair) 'Pair',
    if (p.equipment?.isNotEmpty == true) p.equipment!,
  ].join(' · ');
}

String _actual(LoggedSet set) => [
  if (set.sec != null && set.reps == 0) _time(set.sec!)
  else if (set.sided) 'L ${set.left} / R ${set.right} reps'
  else '${set.reps} reps',
  '${_number(set.weight)} kg',
  if (set.km != null) '${_number(set.km!)} km',
  if (set.executionMode == ExecutionMode.pair) 'Pair',
  if (set.rpe != null) 'RPE ${_number(set.rpe!)}',
].join(' · ');

String _location(RoutineLogTarget target) => [
  target.section ?? 'Outside section',
  if (target.groupId != null) target.groupTitle?.isNotEmpty == true ? target.groupTitle! : 'Repeat group',
  if (target.round != null) 'Round ${target.round}/${target.rounds}',
  if (target.plan.kind == SetKind.warmup) 'Warm-up',
  'Set ${target.setNumber}',
].join(' · ');

Future<void> openRoutineLogEditor(BuildContext context, Routine routine, {DateTime? day}) async {
  List<RoutineLogTarget> targets;
  try {
    targets = routineLogTargets(routine, exerciseById: fit.exerciseById,
      modeOf: fit.modeOf, setCount: (slot) => fit.routineSets(routine, slot));
  } on StateError catch (error) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(error.message)));
    return;
  }
  if (targets.isEmpty) return;
  final result = await Navigator.of(context).push<LoggedSession>(MaterialPageRoute(
    fullscreenDialog: true,
    builder: (_) => _LogEditor(routineId: routine.id, templateName: fit.routineTitle(routine),
      targets: targets, day: day ?? DateTime.now()),
  ));
  if (result != null && context.mounted) fit.openWorkout(result);
}

List<RoutineLogTarget> _savedTargets(LoggedSession session) => [
  for (final ex in session.exercises)
    for (final set in ex.sets)
      if (set.logTarget != null) set.logTarget!,
  for (final miss in session.routineLog?.missed ?? const <RoutineLogMiss>[]) miss.target,
]..sort((a, b) => a.sequence.compareTo(b.sequence));

Map<int, LoggedSet> _savedActuals(LoggedSession session) => {
  for (final ex in session.exercises)
    for (final set in ex.sets)
      if (set.logTarget != null) set.logTarget!.sequence: set,
};

Future<void> _editSavedLog(BuildContext context, LoggedSession session) async {
  final details = session.routineLog;
  if (details == null || session.routineId == null) return;
  final result = await Navigator.of(context).push<LoggedSession>(MaterialPageRoute(
    fullscreenDialog: true,
    builder: (_) => _LogEditor(
      routineId: session.routineId!, templateName: details.templateName,
      targets: _savedTargets(session), day: details.day, original: session,
    ),
  ));
  if (result != null && context.mounted) fit.openWorkout(result);
}

Future<bool> _confirm(BuildContext context, String title, String detail, String action) async =>
    await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(title), content: Text(detail),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(t.cancel)),
          FilledButton(onPressed: () => Navigator.pop(dialog, true), child: Text(action)),
        ],
      ),
    ) ?? false;

Future<void> _pickRoutine(BuildContext context, {DateTime? day}) async {
  final routines = fit.activeRoutines.where((r) => r.exerciseIds.isNotEmpty).toList();
  if (routines.isEmpty) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(t.coahosCopy(CoahosCopy.createARoutineWithExercisesFirst))));
    return;
  }
  final routine = await showDialog<Routine>(
    context: context,
    builder: (dialog) => SimpleDialog(
      title: Text(t.coahosCopy(CoahosCopy.chooseAWorkoutTemplate)),
      children: [
        for (final routine in routines)
          SimpleDialogOption(
            onPressed: () => Navigator.pop(dialog, routine),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(children: [
                const Icon(Icons.fitness_center, size: 20), const SizedBox(width: 14),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(fit.routineTitle(routine), style: const TextStyle(fontWeight: FontWeight.w700)),
                  Text('${routine.exerciseIds.length} movements · ${routine.exerciseGroups.length} repeat groups',
                    style: const TextStyle(fontSize: 12)),
                ])),
                const Icon(Icons.chevron_right, size: 18),
              ]),
            ),
          ),
      ],
    ),
  );
  if (routine != null && context.mounted) await openRoutineLogEditor(context, routine, day: day);
}

String _filterLabel(String value) => switch (value) {
  'All dates' => t.coahosCopy(CoahosCopy.allDates),
  'This month' => t.momentsThisMonth,
  'Last 30 days' => t.radarTitle,
  'All workouts' => t.coahosCopy(CoahosCopy.allWorkouts),
  'Routine logs' => t.coahosCopy(CoahosCopy.routineLogs),
  'All' => t.daysAll,
  'Completed' => t.coahosCopy(CoahosCopy.completed),
  'Skipped' => t.coahosCopy(CoahosCopy.skipped),
  'Pending' => t.coahosCopy(CoahosCopy.pending),
  'Unlogged' => t.coahosCopy(CoahosCopy.unlogged),
  _ => value,
};

class WorkoutLogsScreen extends StatefulWidget {
  const WorkoutLogsScreen({super.key});
  @override
  State<WorkoutLogsScreen> createState() => _WorkoutLogsScreenState();
}

class _WorkoutLogsScreenState extends State<WorkoutLogsScreen> {
  String _query = '';
  String _range = 'All dates';
  String _type = 'All workouts';

  bool _matches(LoggedSession session) {
    if (_type == 'Routine logs' && session.routineLog == null) return false;
    final now = DateTime.now();
    if (_range == 'This month' && (session.day.year != now.year || session.day.month != now.month)) return false;
    if (_range == 'Last 30 days' && session.day.isBefore(DateTime(now.year, now.month, now.day - 29))) return false;
    final query = _query.trim().toLowerCase();
    return query.isEmpty || fit.sessionHeading(session).toLowerCase().contains(query) ||
      session.exercises.any((ex) => ex.name.toLowerCase().contains(query));
  }

  @override
  Widget build(BuildContext context) {
    final gc = context.gc;
    final sessions = fit.sessions.where(_matches).toList()..sort((a, b) => b.date.compareTo(a.date));
    return SafeArea(child: Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(18, 12, 18, 12),
        child: Row(children: [
          IconButton(tooltip: 'Back', onPressed: fit.popRoute, icon: const Icon(Icons.arrow_back)),
          const SizedBox(width: 4),
          Expanded(child: Text(t.coahosCopy(CoahosCopy.workoutLogs), style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: gc.text))),
          FilledButton.icon(onPressed: () => _pickRoutine(context), icon: const Icon(Icons.add, size: 19), label: Text(t.coahosCopy(CoahosCopy.logWorkout))),
        ]),
      ),
      Expanded(child: Center(child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1050),
          child: ListView.builder(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 32),
            itemCount: sessions.length + 1,
            itemBuilder: (_, index) {
              if (index == 0) return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(t.coahosCopy(CoahosCopy.trainingJournal), style: TextStyle(fontSize: 11, letterSpacing: 1.6, fontWeight: FontWeight.w700, color: gc.accent)),
            const SizedBox(height: 8),
            Text(t.coahosCopy(CoahosCopy.yourTrainingInDetail), style: TextStyle(fontSize: 29, fontWeight: FontWeight.w800, color: gc.text)),
            const SizedBox(height: 6),
            Text(t.coahosCopy(CoahosCopy.recordARoutineForTodayOrAPast),
              style: TextStyle(color: gc.textSecondary, height: 1.5)),
            const SizedBox(height: 20),
            _StatStrip(values: [
              ('Workouts', '${sessions.length}'),
              ('Working sets', '${sessions.fold<int>(0, (n, s) => n + s.setCount)}'),
              ('Volume', fit.volumeLabel(sessions.fold<double>(0, (n, s) => n + s.volume))),
            ]),
            const SizedBox(height: 14),
            OutlinedButton.icon(onPressed: fit.sessions.isEmpty ? null : () => showWorkoutProgress(context, fit.sessions),
              icon: const Icon(Icons.show_chart),
              label: Text(t.coahosCopy(CoahosCopy.workoutCharts))),
            const SizedBox(height: 20),
            TextField(
              decoration: InputDecoration(prefixIcon: Icon(Icons.search), hintText: t.coahosCopy(CoahosCopy.searchRoutinesOrExercises), border: OutlineInputBorder()),
              onChanged: (value) => setState(() => _query = value),
            ),
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final value in ['All dates', 'This month', 'Last 30 days'])
                ChoiceChip(label: Text(_filterLabel(value)), selected: _range == value, onSelected: (_) => setState(() => _range = value)),
              for (final value in ['All workouts', 'Routine logs'])
                ChoiceChip(label: Text(_filterLabel(value)), selected: _type == value, onSelected: (_) => setState(() => _type = value)),
            ]),
            const SizedBox(height: 20),
            Text('${sessions.length} WORKOUTS', style: TextStyle(color: gc.textSecondary, fontWeight: FontWeight.w700, letterSpacing: 1, fontSize: 11)),
            const SizedBox(height: 10),
            if (sessions.isEmpty)
              _Panel(child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(children: [
                  Icon(Icons.event_note_outlined, size: 42, color: gc.accent),
                  const SizedBox(height: 12),
                  Text(t.coahosCopy(CoahosCopy.noWorkoutsFound), style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 8),
                  Text(fit.sessions.isEmpty ? 'Log your first completed workout from a routine template.' : 'Try a different search or date filter.',
                    textAlign: TextAlign.center, style: TextStyle(color: gc.textSecondary)),
                  const SizedBox(height: 14),
                  FilledButton.icon(onPressed: () => _pickRoutine(context), icon: const Icon(Icons.add), label: Text(t.logTitle)),
                ]),
              )),
              ]);
              final session = sessions[index - 1];
              return Padding(padding: const EdgeInsets.only(bottom: 10), child: _Panel(child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: () => fit.openWorkout(session),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Container(
                      width: 52, padding: const EdgeInsets.symmetric(vertical: 9),
                      decoration: BoxDecoration(color: gc.bgRaised2, borderRadius: BorderRadius.circular(12)),
                      child: Column(children: [
                        Text(t.monthShort(session.day.month).toUpperCase(),
                          style: TextStyle(fontSize: 10, color: gc.accent, fontWeight: FontWeight.w700)),
                        Text('${session.day.day}', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                      ]),
                    ),
                    const SizedBox(width: 14),
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(fit.sessionHeading(session), style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: gc.text)),
                      const SizedBox(height: 4),
                      Text(_date(context, session.day), style: TextStyle(color: gc.textSecondary, fontSize: 12)),
                      const SizedBox(height: 8),
                      Wrap(spacing: 14, runSpacing: 6, children: [
                        Text('${session.setCount} working sets'),
                        if (session.volume > 0) Text(fit.volumeLabel(session.volume)),
                        if (session.durationSec > 0) Text('${session.durationSec ~/ 60} min'),
                        if (session.routineLog != null) Text(t.coahosCopy(CoahosCopy.routineLog), style: TextStyle(color: gc.accent)),
                      ]),
                      if (session.exercises.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text(session.exercises.map((e) => e.name).toSet().take(4).join(' · '),
                          maxLines: 2, overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12, color: gc.textSecondary)),
                      ],
                    ])),
                    const Icon(Icons.chevron_right, size: 20),
                  ]),
                ),
              )));
            },
          ),
        ))),
    ]));
  }
}

class _Panel extends StatelessWidget {
  const _Panel({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(color: context.gc.bgRaised, borderRadius: BorderRadius.circular(15),
      border: Border.all(color: context.gc.border)),
    child: child,
  );
}

class _StatStrip extends StatelessWidget {
  const _StatStrip({required this.values});
  final List<(String, String)> values;
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, constraints) {
    final gc = context.gc;
    final columns = constraints.maxWidth < 440 ? 2 : values.length;
    final width = (constraints.maxWidth - 10 * (columns - 1)) / columns;
    return Wrap(spacing: 10, runSpacing: 10, children: [
      for (final (label, value) in values)
        SizedBox(width: width, child: _Panel(child: Padding(
          padding: const EdgeInsets.all(13),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: TextStyle(fontSize: 12, color: gc.textSecondary)),
            const SizedBox(height: 6),
            Text(value, style: TextStyle(fontSize: 23, color: gc.text, fontWeight: FontWeight.w800)),
          ]),
        ))),
    ]);
  });
}

class _LogEditor extends StatefulWidget {
  const _LogEditor({required this.routineId, required this.templateName, required this.targets,
    required this.day, this.original});
  final String routineId, templateName;
  final List<RoutineLogTarget> targets;
  final DateTime day;
  final LoggedSession? original;
  @override
  State<_LogEditor> createState() => _LogEditorState();
}

class _LogEditorState extends State<_LogEditor> {
  late DateTime _day = DateTime(widget.day.year, widget.day.month, widget.day.day);
  late final Map<int, LoggedSet> _actuals = widget.original == null ? {} : _savedActuals(widget.original!);
  late final Set<int> _skipped = {
    for (final m in widget.original?.routineLog?.missed ?? const <RoutineLogMiss>[])
      if (m.skipped) m.target.sequence,
  };
  late final TextEditingController _minutes = TextEditingController(
    text: (widget.original?.durationSec ?? 0) > 0 ? '${widget.original!.durationSec ~/ 60}' : '');
  late final TextEditingController _note = TextEditingController(text: widget.original?.routineLog?.note ?? '');
  String _query = '';
  String _filter = 'All';
  String? _section;
  bool _dirty = false;
  bool _saving = false;
  String? _error;

  int get _pending => widget.targets.length - _actuals.length - _skipped.length;

  List<RoutineLogTarget> get _visible => widget.targets.where((target) {
    if (_section != null && (target.section ?? 'Outside section') != _section) return false;
    if (_filter == 'Completed' && !_actuals.containsKey(target.sequence)) return false;
    if (_filter == 'Skipped' && !_skipped.contains(target.sequence)) return false;
    if (_filter == 'Pending' && (_actuals.containsKey(target.sequence) || _skipped.contains(target.sequence))) return false;
    return target.exerciseName.toLowerCase().contains(_query.trim().toLowerCase());
  }).toList();

  @override
  void dispose() {
    _minutes.dispose(); _note.dispose();
    super.dispose();
  }

  void _update(VoidCallback action) => setState(() {
    action(); _dirty = true; _error = null;
  });

  Future<void> _close() async {
    if (_saving) return;
    if (_dirty && !await _confirm(context, 'Discard unsaved log?', 'Your saved workouts will not change.', 'Discard')) return;
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _pickDate() async {
    final today = DateUtils.dateOnly(DateTime.now());
    final chosen = await showDatePicker(context: context, initialDate: _day.isAfter(today) ? today : _day,
      firstDate: DateTime(1900), lastDate: today);
    if (chosen != null && mounted) _update(() => _day = chosen);
  }

  Future<void> _edit(RoutineLogTarget target) async {
    final actual = await showDialog<LoggedSet>(
      context: context, builder: (_) => _ActualDialog(target: target, existing: _actuals[target.sequence]),
    );
    if (actual == null || !mounted) return;
    _update(() { _actuals[target.sequence] = actual; _skipped.remove(target.sequence); });
  }

  void _useTarget(RoutineLogTarget target) {
    final actual = actualFromRoutineTarget(target);
    if (actual != null) _update(() { _actuals[target.sequence] = actual; _skipped.remove(target.sequence); });
  }

  void _skip(RoutineLogTarget target) => _update(() {
    _actuals.remove(target.sequence); _skipped.add(target.sequence);
  });

  void _reset(RoutineLogTarget target) => _update(() {
    _actuals.remove(target.sequence); _skipped.remove(target.sequence);
  });

  Future<void> _confirmVisible() async {
    final candidates = _visible.where((t) => !_actuals.containsKey(t.sequence) && !_skipped.contains(t.sequence))
      .map((t) => (t, actualFromRoutineTarget(t))).where((pair) => pair.$2 != null).toList();
    if (candidates.isEmpty) return;
    if (!await _confirm(context, 'Confirm planned values?',
      'Mark ${candidates.length} currently visible, pending sets as performed exactly as planned? Only use this for sets you actually completed. Open or ranged targets stay pending.', 'Confirm sets')) return;
    if (mounted) _update(() {
      for (final (target, actual) in candidates) {
        _actuals[target.sequence] = actual!;
      }
    });
  }

  Future<void> _save() async {
    if (_saving) return;
    final text = _minutes.text.trim();
    final minutes = text.isEmpty ? 0 : int.tryParse(text);
    if (minutes == null || minutes < 0 || minutes > 1440) {
      setState(() => _error = 'Duration must be between 0 and 1440 minutes.');
      return;
    }
    if (_actuals.isEmpty) {
      setState(() => _error = 'Record at least one completed set before saving.');
      return;
    }
    if (_pending > 0 && !await _confirm(context, 'Save partial workout?',
        '$_pending pending sets will be saved as unlogged, not completed. ${_skipped.length} explicitly skipped sets will remain skipped.', 'Save partial')) return;
    if (!mounted) return;
    final duplicate = widget.original == null && fit.sessions.any((s) => s.routineId == widget.routineId && DateUtils.isSameDay(s.day, _day));
    if (duplicate && !await _confirm(context, 'Another workout on this date',
      'A log for this routine already exists on the selected date. Save a separate workout?', 'Save separately')) return;
    if (!mounted) return;
    setState(() => _saving = true);
    try {
      final entry = buildRoutineLog(
        routineId: widget.routineId, templateName: widget.templateName, day: _day,
        targets: widget.targets, actuals: _actuals, skipped: _skipped, minutes: minutes, note: _note.text,
        previousAnchor: widget.original?.date,
        timing: widget.original?.routineLog?.timing,
      );
      NextRoutinePlan? nextPlan;
      // Editing historical logs must never modify the next workout.
      if (widget.original == null && DateUtils.isSameDay(_day, DateTime.now())) {
        nextPlan = await reviewNextRoutine(context, entry);
        if (!mounted) return;
        if (nextPlan == null) { setState(() => _saving = false); return; }
      }
      if (!fit.saveStructuredWorkout(entry, replacing: widget.original, nextPlan: nextPlan)) {
        setState(() { _saving = false; _error = 'The log could not be saved. Reopen it and try again.'; });
        return;
      }
      _dirty = false;
      if (mounted) Navigator.of(context).pop(entry);
    } on ArgumentError catch (error) {
      setState(() { _saving = false; _error = error.message.toString(); });
    }
  }

  Widget _row(RoutineLogTarget target) {
    final gc = context.gc;
    final actual = _actuals[target.sequence];
    final skipped = _skipped.contains(target.sequence);
    final state = actual != null ? 'Completed' : skipped ? 'Skipped' : 'Pending';
    final tint = actual != null ? gc.sage : skipped ? gc.warn : gc.textSecondary;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: _Panel(child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(width: 30, child: Text('${target.sequence + 1}', style: TextStyle(color: gc.textSecondary, fontWeight: FontWeight.w700))),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(target.exerciseName, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: gc.text)),
              const SizedBox(height: 3),
              Text(_location(target), style: TextStyle(fontSize: 11, color: gc.textSecondary)),
            ])),
            const SizedBox(width: 8),
            Text(_filterLabel(state), style: TextStyle(color: tint, fontSize: 12, fontWeight: FontWeight.w700)),
          ]),
          const SizedBox(height: 10),
          _comparison(context, target, actual),
          if (target.exerciseNote.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6),
            child: Text(target.exerciseNote, style: TextStyle(fontSize: 12, color: gc.textSecondary))),
          if (actual?.note.isNotEmpty == true) Padding(padding: const EdgeInsets.only(top: 6),
            child: Text(actual!.note, style: TextStyle(fontSize: 12, color: gc.textSecondary))),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 5, children: [
            if (actual == null && !skipped && actualFromRoutineTarget(target) != null)
              FilledButton.tonalIcon(onPressed: () => _useTarget(target), icon: const Icon(Icons.check, size: 17), label: Text(t.coahosCopy(CoahosCopy.useTarget))),
            OutlinedButton.icon(onPressed: () => _edit(target), icon: const Icon(Icons.edit_outlined, size: 16),
              label: Text(actual == null ? t.coahosCopy(CoahosCopy.enterActual) : t.coahosCopy(CoahosCopy.editActual))),
            if (actual == null && !skipped) TextButton(onPressed: () => _skip(target), child: Text(t.skip2)),
            if (actual != null || skipped) TextButton(onPressed: () => _reset(target), child: Text(t.coahosCopy(CoahosCopy.reset))),
          ]),
        ]),
      )),
    );
  }

  @override
  Widget build(BuildContext context) {
    final gc = context.gc;
    final visible = _visible;
    final total = widget.targets.length;
    final sections = widget.targets.map((t) => t.section ?? 'Outside section').toSet().toList();
    final progress = total == 0 ? 0.0 : (_actuals.length + _skipped.length) / total;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) { if (!didPop) _close(); },
      child: Scaffold(
        backgroundColor: gc.bg,
        appBar: AppBar(
          title: Text(widget.original == null ? 'Log workout' : t.coahosCopy(CoahosCopy.editWorkoutLog), style: const TextStyle(fontWeight: FontWeight.w800)),
          leading: IconButton(tooltip: 'Close', onPressed: _close, icon: const Icon(Icons.close)),
          actions: [TextButton(onPressed: _saving ? null : _save, child: Text(t.coahosCopy(CoahosCopy.saveLog))), const SizedBox(width: 10)],
        ),
        body: SafeArea(top: false, child: Center(child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1060),
          child: Column(children: [
            Expanded(child: CustomScrollView(
              slivers: [
                SliverToBoxAdapter(child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 10, 18, 12),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Text(widget.templateName, style: TextStyle(fontSize: 29, fontWeight: FontWeight.w800, color: gc.text)),
                    const SizedBox(height: 4),
                    Text(t.coahosCopy(CoahosCopy.recordWhatYouActuallyDidYourRoutineRemains), style: TextStyle(color: gc.textSecondary)),
                    const SizedBox(height: 16),
                    _Panel(child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        Wrap(spacing: 12, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
                          OutlinedButton.icon(onPressed: widget.original?.routineLog?.timing != null ? null : _pickDate, icon: const Icon(Icons.calendar_today_outlined, size: 17),
                            label: Text(_date(context, _day))),
                          SizedBox(width: 175, child: TextField(
                            controller: _minutes, readOnly: widget.original?.routineLog?.timing != null, onChanged: (_) => _update(() {}),
                            keyboardType: TextInputType.number,
                            decoration: InputDecoration(labelText: widget.original?.routineLog?.timing != null ? t.coahosCopy(CoahosCopy.measuredDuration) : t.coahosCopy(CoahosCopy.durationMin), hintText: t.checkInSkip, border: const OutlineInputBorder()),
                          )),
                        ]),
                        const SizedBox(height: 12),
                        TextField(controller: _note, onChanged: (_) => _update(() {}), maxLines: 2,
                          decoration: InputDecoration(labelText: t.coahosCopy(CoahosCopy.workoutNotesOptional), hintText: t.coahosCopy(CoahosCopy.howDidTheWorkoutGo), border: OutlineInputBorder())),
                      ]),
                    )),
                    const SizedBox(height: 14),
                    _StatStrip(values: [
                      ('Completed', '${_actuals.length} / $total'),
                      ('Pending', '$_pending'),
                      ('Skipped', '${_skipped.length}'),
                    ]),
                    const SizedBox(height: 12),
                    LinearProgressIndicator(value: progress, color: gc.accent, backgroundColor: gc.bgRaised2, minHeight: 5),
                    const SizedBox(height: 20),
                    TextField(onChanged: (value) => setState(() => _query = value),
                      decoration: InputDecoration(prefixIcon: Icon(Icons.search), hintText: t.coahosCopy(CoahosCopy.findExercise), border: OutlineInputBorder())),
                    const SizedBox(height: 10),
                    Wrap(spacing: 8, runSpacing: 6, children: [
                      for (final state in ['All', 'Pending', 'Completed', 'Skipped'])
                        ChoiceChip(label: Text(_filterLabel(state)), selected: _filter == state, onSelected: (_) => setState(() => _filter = state)),
                    ]),
                    const SizedBox(height: 10),
                    Wrap(spacing: 8, runSpacing: 6, children: [
                      ChoiceChip(label: Text(t.coahosCopy(CoahosCopy.allSections)), selected: _section == null, onSelected: (_) => setState(() => _section = null)),
                      for (final section in sections)
                        ChoiceChip(label: Text(section), selected: _section == section, onSelected: (_) => setState(() => _section = section)),
                    ]),
                    const SizedBox(height: 10),
                    Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, children: [
                      Text('${visible.length} visible sets', style: TextStyle(color: gc.textSecondary, fontSize: 12)),
                      TextButton.icon(
                        onPressed: visible.any((t) => !_actuals.containsKey(t.sequence) && !_skipped.contains(t.sequence) && actualFromRoutineTarget(t) != null)
                          ? _confirmVisible : null,
                        icon: const Icon(Icons.done_all, size: 18), label: Text(t.coahosCopy(CoahosCopy.confirmVisibleTargets)),
                      ),
                    ]),
                    if (visible.isEmpty) Padding(padding: const EdgeInsets.all(24),
                      child: Text(t.coahosCopy(CoahosCopy.noSetsMatchTheseFilters), textAlign: TextAlign.center, style: TextStyle(color: gc.textSecondary))),
                  ]),
                )),
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
                  sliver: SliverList.builder(itemCount: visible.length, itemBuilder: (_, i) {
                    final target = visible[i];
                    final previous = i == 0 ? null : visible[i - 1];
                    final newSection = previous == null || previous.section != target.section;
                    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      if (newSection) Padding(padding: const EdgeInsets.fromLTRB(2, 14, 2, 8),
                        child: Text(target.section ?? 'Outside section', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: gc.accent))),
                      _row(target),
                    ]);
                  }),
                ),
              ],
            )),
            Container(
              padding: const EdgeInsets.fromLTRB(18, 10, 18, 14),
              decoration: BoxDecoration(color: gc.bgRaised, border: Border(top: BorderSide(color: gc.border))),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (_error != null) Padding(padding: const EdgeInsets.only(bottom: 8),
                  child: Text(_error!, style: TextStyle(color: gc.danger))),
                Text('${_actuals.length} confirmed · ${_skipped.length} skipped · $_pending unlogged',
                  style: TextStyle(color: gc.textSecondary, fontSize: 12)),
                const SizedBox(height: 8),
                FilledButton.icon(onPressed: _saving ? null : _save, icon: const Icon(Icons.save_outlined),
                  label: Text(_saving ? t.coahosCopy(CoahosCopy.saving) : t.coahosCopy(CoahosCopy.saveWorkoutLog))),
              ]),
            ),
          ]),
        ))),
      ),
    );
  }
}

Widget _comparison(BuildContext context, RoutineLogTarget target, LoggedSet? actual) {
  final gc = context.gc;
  Widget cell(String label, String value, Color color) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Text(label.toUpperCase(), style: TextStyle(color: gc.textSecondary, fontWeight: FontWeight.w700, fontSize: 10, letterSpacing: .7)),
    const SizedBox(height: 4),
    Text(value, style: TextStyle(color: color, fontWeight: FontWeight.w600, fontSize: 13, height: 1.4)),
  ]);
  return Container(
    decoration: BoxDecoration(color: gc.bg, borderRadius: BorderRadius.circular(10)),
    padding: const EdgeInsets.all(10),
    child: LayoutBuilder(builder: (_, constraints) {
      final planned = cell('Planned', _planned(target), gc.textSecondary);
      final performed = cell('Actual', actual == null ? '—' : _actual(actual), actual == null ? gc.textSecondary : gc.text);
      return constraints.maxWidth < 320
        ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [planned, const SizedBox(height: 9), performed])
        : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: planned), const SizedBox(width: 16), Expanded(child: performed),
          ]);
    }),
  );
}

class _ActualDialog extends StatefulWidget {
  const _ActualDialog({required this.target, this.existing});
  final RoutineLogTarget target;
  final LoggedSet? existing;
  @override
  State<_ActualDialog> createState() => _ActualDialogState();
}

class _ActualDialogState extends State<_ActualDialog> {
  bool get _each => !widget.target.timed && widget.target.plan.executionMode == ExecutionMode.each;
  late final _reps = TextEditingController(text: (widget.existing?.left ?? widget.existing?.reps)?.toString() ?? '');
  late final _right = TextEditingController(text: widget.existing?.right?.toString() ?? '');
  late final _seconds = TextEditingController(text: widget.existing?.sec?.toString() ?? '');
  late final _weight = TextEditingController(text: widget.existing?.weight.toString() ?? '');
  late final _km = TextEditingController(text: widget.existing?.km?.toString() ?? '');
  late final _rpe = TextEditingController(text: widget.existing?.rpe?.toString() ?? '');
  late final _note = TextEditingController(text: widget.existing?.note ?? '');
  String? _error;

  @override
  void dispose() {
    for (final controller in [_reps, _right, _seconds, _weight, _km, _rpe, _note]) { controller.dispose(); }
    super.dispose();
  }

  Widget _field(String label, TextEditingController controller, {String? hint, bool decimal = false}) =>
    TextField(controller: controller, keyboardType: TextInputType.numberWithOptions(decimal: decimal),
      decoration: InputDecoration(labelText: label, hintText: hint, border: const OutlineInputBorder()));

  void _prefill() {
    final p = widget.target.plan;
    if (p.reps != null && (p.repsMax == null || p.repsMax == p.reps)) {
      _reps.text = '${p.reps}';
      if (_each) _right.text = '${p.reps}';
    }
    if (p.sec != null) _seconds.text = '${p.sec}';
    if (p.weightKg != null) _weight.text = _number(p.weightKg!);
    if (p.km != null) _km.text = _number(p.km!);
  }

  void _submit() {
    final kmText = _km.text.trim();
    final rpeText = _rpe.text.trim();
    final km = double.tryParse(kmText);
    final rpe = double.tryParse(rpeText);
    if ((kmText.isNotEmpty && km == null) || (rpeText.isNotEmpty && rpe == null)) {
      setState(() => _error = 'Enter valid numbers for distance and effort.');
      return;
    }
    final actual = routineLogActual(widget.target,
      reps: int.tryParse(_reps.text.trim()), right: int.tryParse(_right.text.trim()),
      seconds: int.tryParse(_seconds.text.trim()), weightKg: double.tryParse(_weight.text.trim()),
      km: km, rpe: rpe, note: _note.text,
    );
    if (actual == null) {
      setState(() => _error = 'Enter valid actual values: reps 0–999, duration 1–86400 sec, load 0–1000 kg, effort 1–10.');
      return;
    }
    Navigator.of(context).pop(actual);
  }

  @override
  Widget build(BuildContext context) {
    final target = widget.target;
    final gc = context.gc;
    return AlertDialog(
      title: Text(target.exerciseName),
      content: SizedBox(width: 500, child: SingleChildScrollView(child: Column(
        mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(_location(target), style: TextStyle(color: gc.textSecondary, fontSize: 12)),
          const SizedBox(height: 8),
          Text('Planned: ${_planned(target)}', style: TextStyle(color: gc.accent, fontWeight: FontWeight.w600)),
          Align(alignment: Alignment.centerLeft, child: TextButton.icon(onPressed: _prefill,
            icon: const Icon(Icons.content_copy, size: 15), label: Text(t.coahosCopy(CoahosCopy.fillFromPlan)))),
          if (target.timed)
            _field(t.coahosCopy(CoahosCopy.actualSeconds), _seconds, hint: target.plan.sec?.toString())
          else if (_each)
            Row(children: [
              Expanded(child: _field(t.coahosCopy(CoahosCopy.leftReps), _reps)), const SizedBox(width: 8),
              Expanded(child: _field(t.coahosCopy(CoahosCopy.rightReps), _right)),
            ])
          else
            _field(t.coahosCopy(CoahosCopy.actualReps), _reps, hint: target.plan.repsLabel),
          const SizedBox(height: 12),
          _field(target.plan.executionMode == ExecutionMode.pair ? t.coahosCopy(CoahosCopy.kgPerImplement) : t.coahosCopy(CoahosCopy.actualLoadKg), _weight, decimal: true),
          Align(alignment: Alignment.centerLeft, child: TextButton(
            onPressed: () => _weight.text = '0', child: Text(t.coahosCopy(CoahosCopy.noAddedLoad0Kg)))),
          if (target.cardio) ...[
            _field(t.coahosCopy(CoahosCopy.distanceKmOptional), _km, decimal: true), const SizedBox(height: 12),
          ],
          _field(t.coahosCopy(CoahosCopy.rpe110Optional), _rpe, decimal: true),
          const SizedBox(height: 12),
          TextField(controller: _note, maxLines: 2, decoration: InputDecoration(labelText: t.coahosCopy(CoahosCopy.setNoteOptional), border: OutlineInputBorder())),
          if (_error != null) Padding(padding: const EdgeInsets.only(top: 10),
            child: Text(_error!, style: TextStyle(color: gc.danger))),
        ],
      ))),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(t.cancel)),
        FilledButton.icon(onPressed: _submit, icon: const Icon(Icons.check, size: 18), label: Text(t.coahosCopy(CoahosCopy.confirmActual))),
      ],
    );
  }
}

class StructuredWorkoutView extends StatefulWidget {
  const StructuredWorkoutView({super.key, required this.session});
  final LoggedSession session;
  @override
  State<StructuredWorkoutView> createState() => _StructuredWorkoutViewState();
}

class _StructuredWorkoutViewState extends State<StructuredWorkoutView> {
  String _filter = 'All';
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final details = session.routineLog!;
    final timing = details.timing;
    final targets = _savedTargets(session);
    final actuals = _savedActuals(session);
    final skipped = {for (final m in details.missed) if (m.skipped) m.target.sequence};
    final gc = context.gc;
    final visible = targets.where((target) {
      if (_filter == 'Completed' && !actuals.containsKey(target.sequence)) return false;
      if (_filter == 'Skipped' && !skipped.contains(target.sequence)) return false;
      if (_filter == 'Unlogged' && (actuals.containsKey(target.sequence) || skipped.contains(target.sequence))) return false;
      return target.exerciseName.toLowerCase().contains(_query.trim().toLowerCase());
    }).toList();
    final reps = session.exercises.fold<int>(0, (sum, e) => sum + e.sets.fold<int>(0, (n, s) =>
      n + (s.sided ? s.left! + s.right! : s.reps)));
    return SafeArea(child: Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
        child: Row(children: [
          IconButton(tooltip: 'Back', onPressed: fit.popRoute, icon: const Icon(Icons.arrow_back)),
          Expanded(child: Text(t.coahosCopy(CoahosCopy.workoutDetail), style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800, color: gc.text))),
          OutlinedButton.icon(onPressed: () => _editSavedLog(context, session), icon: const Icon(Icons.edit_outlined, size: 17), label: Text(t.coahosCopy(CoahosCopy.editLog))),
        ]),
      ),
      Expanded(child: Center(child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1000),
        child: CustomScrollView(slivers: [
          SliverToBoxAdapter(child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 4, 18, 12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(fit.sessionHeading(session), style: TextStyle(fontSize: 29, fontWeight: FontWeight.w800, color: gc.text)),
              const SizedBox(height: 5),
              Text(_date(context, details.day), style: TextStyle(color: gc.textSecondary)),
              const SizedBox(height: 18),
              _StatStrip(values: [
                ('Completed sets', '${actuals.length}/${targets.length}'),
                ('Reps recorded', '$reps'),
                ('Volume', fit.volumeLabel(session.volume)),
                ('Duration', timing != null ? _clockLabel(timing.totalMs) : session.durationSec == 0 ? 'Not set' : '${session.durationSec ~/ 60} min'),
              ]),
              const SizedBox(height: 12),
              if (timing != null) ...[
                const SizedBox(height: 8),
                _TimingSummary(timing: timing),
                const SizedBox(height: 12),
              ] else ...[
                Text(t.coahosCopy(CoahosCopy.manualLogMovementAndRestTimesNotRecorded), style: TextStyle(color: gc.textSecondary, fontSize: 12)),
                const SizedBox(height: 8),
              ],
              Text('${skipped.length} skipped · ${details.missed.length - skipped.length} unlogged',
                style: TextStyle(color: gc.textSecondary)),
              if (details.note.isNotEmpty) ...[
                const SizedBox(height: 12),
                _Panel(child: Padding(padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(t.coahosCopy(CoahosCopy.workoutNotes), style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: gc.accent)),
                    const SizedBox(height: 6), Text(details.note),
                  ]))),
              ],
              const SizedBox(height: 20),
              TextField(onChanged: (value) => setState(() => _query = value),
                decoration: InputDecoration(prefixIcon: Icon(Icons.search), hintText: t.coahosCopy(CoahosCopy.searchWorkoutMovements), border: OutlineInputBorder())),
              const SizedBox(height: 10),
              Wrap(spacing: 8, runSpacing: 5, children: [
                for (final value in ['All', 'Completed', 'Skipped', 'Unlogged'])
                  ChoiceChip(label: Text(_filterLabel(value)), selected: _filter == value, onSelected: (_) => setState(() => _filter = value)),
              ]),
              if (visible.isEmpty) Padding(padding: EdgeInsets.all(16), child: Text(t.coahosCopy(CoahosCopy.noMatchingSets))),
            ]),
          )),
          SliverPadding(padding: const EdgeInsets.fromLTRB(18, 0, 18, 24),
            sliver: SliverList.builder(itemCount: visible.length, itemBuilder: (_, i) {
              final target = visible[i];
              final actual = actuals[target.sequence];
              final prev = i == 0 ? null : visible[i - 1];
              return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (prev == null || prev.section != target.section)
                  Padding(padding: const EdgeInsets.fromLTRB(2, 16, 2, 8),
                    child: Text(target.section ?? 'Outside section', style: TextStyle(fontSize: 17, color: gc.accent, fontWeight: FontWeight.w800))),
                _Panel(child: Padding(padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Expanded(child: Text('${target.sequence + 1}. ${target.exerciseName}', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800))),
                    const SizedBox(width: 8),
                    Text(_filterLabel(actual != null ? 'Completed' : skipped.contains(target.sequence) ? 'Skipped' : 'Unlogged'),
                      style: TextStyle(color: actual != null ? gc.sage : gc.textSecondary, fontWeight: FontWeight.w700, fontSize: 12)),
                  ]),
                  const SizedBox(height: 4),
                  Text(_location(target), style: TextStyle(fontSize: 11, color: gc.textSecondary)),
                  const SizedBox(height: 9),
                  _comparison(context, target, actual),
                  if (timing != null && timing.movement(target.sequence) != null) ...[
                    const SizedBox(height: 8),
                    Wrap(spacing: 16, runSpacing: 4, children: [
                      Text('Work  ${_clockLabel(timing.movement(target.sequence)!.durationMs)}', style: TextStyle(fontWeight: FontWeight.w600, color: gc.text)),
                      if (timing.restBefore(target.sequence) != null)
                        Text('Rest before  ${_clockLabel(timing.restBefore(target.sequence)!)}', style: TextStyle(color: gc.textSecondary)),
                    ]),
                  ],
                  if (actual?.note.isNotEmpty == true) Padding(padding: const EdgeInsets.only(top: 8), child: Text(actual!.note)),
                ]))),
                const SizedBox(height: 8),
              ]);
            })),
        ]),
      ))),
    ]));
  }
}


String _clockLabel(int ms) {
  final seconds = ms ~/ 1000;
  final mm = (seconds ~/ 60 % 60).toString().padLeft(2, '0');
  final ss = (seconds % 60).toString().padLeft(2, '0');
  return seconds >= 3600 ? '${seconds ~/ 3600}:$mm:$ss' : '$mm:$ss';
}

class _TimingSummary extends StatelessWidget {
  const _TimingSummary({required this.timing});
  final RoutineRunTiming timing;
  @override
  Widget build(BuildContext context) {
    final gc = context.gc;
    final total = timing.totalMs;
    return _Panel(child: Padding(
      padding: const EdgeInsets.all(14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(timing.demo ? t.coahosCopy(CoahosCopy.demoTimingNotMeasured) : t.coahosCopy(CoahosCopy.sessionTiming),
          style: TextStyle(color: gc.accent, fontSize: 11, letterSpacing: 1.1, fontWeight: FontWeight.w800)),
        const SizedBox(height: 12),
        if (total > 0) ClipRRect(borderRadius: BorderRadius.circular(6), child: SizedBox(height: 10, child: Row(children: [
          if (timing.setupMs > 0) Expanded(flex: timing.setupMs, child: ColoredBox(color: gc.textTertiary)),
          if (timing.workMs > 0) Expanded(flex: timing.workMs, child: ColoredBox(color: gc.sage)),
          if (timing.restMs > 0) Expanded(flex: timing.restMs, child: ColoredBox(color: gc.accent)),
          if (timing.closingMs > 0) Expanded(flex: timing.closingMs, child: ColoredBox(color: gc.textTertiary)),
        ]))),
        const SizedBox(height: 10),
        Wrap(spacing: 18, runSpacing: 8, children: [
          _timeMetric(t.circuitWork, timing.workMs, gc.sage),
          _timeMetric(t.coahosCopy(CoahosCopy.betweenMovements), timing.restMs, gc.accent),
          _timeMetric(t.coahosCopy(CoahosCopy.setup), timing.setupMs, gc.textSecondary),
          _timeMetric(t.coahosCopy(CoahosCopy.closing), timing.closingMs, gc.textSecondary),
          if (timing.pausedMs > 0) _timeMetric(t.coahosCopy(CoahosCopy.pausedTime), timing.pausedMs, gc.warn),
        ]),
        const SizedBox(height: 8),
        Text(t.coahosCopy(CoahosCopy.restIsTheIntervalFromEndToThe),
          style: TextStyle(fontSize: 11, height: 1.4, color: gc.textSecondary)),
      ]),
    ));
  }

  Widget _timeMetric(String name, int ms, Color color) => Row(mainAxisSize: MainAxisSize.min, children: [
    Container(width: 8, height: 8, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
    const SizedBox(width: 6),
    Text('$name  ${_clockLabel(ms)}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
  ]);
}
