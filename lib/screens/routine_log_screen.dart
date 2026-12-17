import 'package:flutter/material.dart';
import '../l10n/l10n.dart';
import '../l10n/coahos_copy.dart';

import '../models/workout.dart';
import '../services/routine_log.dart';
import '../state/fit_state.dart';
import '../theme/app_colors.dart';
import 'routine_progress_screen.dart';

String _number(num value) => value == value.round() ? value.round().toString() : value.toString();
String _date(BuildContext context, DateTime day) => MaterialLocalizations.of(context).formatFullDate(day);
String _time(int seconds) => seconds >= 60 && seconds % 60 == 0 ? '${seconds ~/ 60} min' : '$seconds sec';

String _planned(RoutineLogTarget target) {
  final p = target.plan;
  return [
    if (p.sec != null) _time(p.sec!)
    else if (p.repsLabel != null) '${p.repsLabel} reps'
    else t.coahosCopy(CoahosCopy.needsValues),
    if (p.weightKg != null) '${_number(p.weightKg!)} kg' else 'Load open',
    if (p.km != null) '${_number(p.km!)} km',
    if (p.executionMode == ExecutionMode.each && target.timedSide == null) 'Each side',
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
  if (target.timedSide != null) t.coahosCopy(target.timedSide == 'left' ? CoahosCopy.leftSideLabel : CoahosCopy.rightSideLabel),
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

// Copy historical targets and actuals into a new editable date-only draft.
bool _canDuplicate(LoggedSession session) => session.routineLog != null &&
    session.routineId != null && fit.routineById(session.routineId!) != null;

Future<void> _duplicateSavedLog(BuildContext context, LoggedSession session) async {
  if (!_canDuplicate(session)) return;
  final today = DateUtils.dateOnly(DateTime.now());
  final day = await showDatePicker(context: context, initialDate: today,
    firstDate: DateTime(1900), lastDate: today);
  if (day == null || !context.mounted) return;
  final result = await Navigator.of(context).push<LoggedSession>(MaterialPageRoute(
    fullscreenDialog: true,
    builder: (_) => _LogEditor(routineId: session.routineId!,
      templateName: session.routineLog!.templateName,
      targets: _savedTargets(session), day: day, copyFrom: session),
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
          FilledButton(key: const ValueKey('routine-log-confirm'),
            onPressed: () => Navigator.pop(dialog, true), child: Text(action)),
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
                    if (_canDuplicate(session))
                      IconButton(
                        key: ValueKey('duplicate-log-${session.date.toIso8601String()}'),
                        tooltip: t.coahosCopy(CoahosCopy.duplicateLog),
                        onPressed: () => _duplicateSavedLog(context, session),
                        icon: const Icon(Icons.copy_rounded),
                      )
                    else const Icon(Icons.chevron_right, size: 20),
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

String _sectionTitle(RoutineLogSection section) =>
    section.title ?? t.coahosCopy(CoahosCopy.outsideSection);

class _SectionAccordion extends StatelessWidget {
  const _SectionAccordion({required this.section, required this.expanded,
    required this.onToggle, required this.subtitle, required this.children,
    required this.keyPrefix});
  final RoutineLogSection section;
  final bool expanded;
  final VoidCallback onToggle;
  final String subtitle, keyPrefix;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: _Panel(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      ListTile(
        key: ValueKey('$keyPrefix-section-${section.startSequence}'),
        onTap: onToggle,
        title: Text(_sectionTitle(section), style: TextStyle(
          fontSize: 17, fontWeight: FontWeight.w800, color: context.gc.accent)),
        subtitle: Text(subtitle, style: TextStyle(fontSize: 12, color: context.gc.textSecondary)),
        trailing: Icon(expanded ? Icons.expand_less : Icons.expand_more),
      ),
      if (expanded) ...[
        Divider(height: 1, color: context.gc.border),
        Padding(padding: const EdgeInsets.fromLTRB(10, 10, 10, 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children)),
      ],
    ])),
  );
}

/// Controllers are owned by the editor, so hiding a section, filtering, or
/// recycling a sliver child cannot discard the user's draft measurements.
class _SectionMetricDraft {
  _SectionMetricDraft(RoutineSectionMetrics? saved)
    : avg = TextEditingController(text: saved?.avgBpm?.toString() ?? ''),
      max = TextEditingController(text: saved?.maxBpm?.toString() ?? ''),
      calories = TextEditingController(text: saved?.caloriesKcal == null ? '' : _number(saved!.caloriesKcal!));

  final TextEditingController avg, max, calories;
  bool get hasValues => [avg, max, calories].any((c) => c.text.trim().isNotEmpty);
  RoutineSectionMetrics read() => RoutineSectionMetrics.fromInputs(avg.text, max.text, calories.text);

  void dispose() {
    avg.dispose(); max.dispose(); calories.dispose();
  }
}

class _SectionMetricsEditor extends StatelessWidget {
  const _SectionMetricsEditor({required this.section, required this.draft, required this.onChanged});
  final RoutineLogSection section;
  final _SectionMetricDraft draft;
  final VoidCallback onChanged;

  Widget _field(String id, CoahosCopy label, TextEditingController controller, {bool decimal = false}) =>
    TextField(
      key: ValueKey('routine-log-metric-$id-${section.startSequence}'),
      controller: controller, onChanged: (_) => onChanged(),
      keyboardType: TextInputType.numberWithOptions(decimal: decimal),
      textInputAction: decimal ? TextInputAction.done : TextInputAction.next,
      decoration: InputDecoration(labelText: t.coahosCopy(label), hintText: '—',
        border: const OutlineInputBorder(), isDense: true),
    );

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(2, 10, 2, 2),
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Divider(height: 18, color: context.gc.border),
      Text(t.coahosCopy(CoahosCopy.sectionMetrics),
        style: TextStyle(fontWeight: FontWeight.w800, color: context.gc.text)),
      const SizedBox(height: 4),
      Text(t.coahosCopy(CoahosCopy.sectionMetricsHint),
        style: TextStyle(fontSize: 12, color: context.gc.textSecondary)),
      const SizedBox(height: 12),
      Row(children: [
        Expanded(child: _field('avg', CoahosCopy.sectionAvgBpm, draft.avg)),
        const SizedBox(width: 8),
        Expanded(child: _field('max', CoahosCopy.sectionMaxBpm, draft.max)),
      ]),
      const SizedBox(height: 10),
      _field('calories', CoahosCopy.sectionCalories, draft.calories, decimal: true),
    ]),
  );
}

class _SectionMetricsSummary extends StatelessWidget {
  const _SectionMetricsSummary({required this.metrics});
  final RoutineSectionMetrics? metrics;

  @override
  Widget build(BuildContext context) {
    final data = metrics;
    if (data == null || data.isEmpty) return Padding(
      padding: const EdgeInsets.fromLTRB(2, 8, 2, 2),
      child: Text(t.coahosCopy(CoahosCopy.sectionMetricsNotRecorded),
        style: TextStyle(fontSize: 12, color: context.gc.textSecondary)),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 8, 2, 2),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Divider(height: 16, color: context.gc.border),
        _StatStrip(values: [
          (t.coahosCopy(CoahosCopy.sectionAvgBpm), data.avgBpm?.toString() ?? '—'),
          (t.coahosCopy(CoahosCopy.sectionMaxBpm), data.maxBpm?.toString() ?? '—'),
          (t.coahosCopy(CoahosCopy.sectionCalories),
            data.caloriesKcal == null ? '—' : _number(data.caloriesKcal!)),
        ]),
      ]),
    );
  }
}

class _LogEditor extends StatefulWidget {
  const _LogEditor({required this.routineId, required this.templateName, required this.targets,
    required this.day, this.original, this.copyFrom});
  final String routineId, templateName;
  final List<RoutineLogTarget> targets;
  final DateTime day;
  final LoggedSession? original, copyFrom;
  @override
  State<_LogEditor> createState() => _LogEditorState();
}

class _LogEditorState extends State<_LogEditor> {
  late DateTime _day = DateTime(widget.day.year, widget.day.month, widget.day.day);
  LoggedSession? get _source => widget.original ?? widget.copyFrom;
  late final Map<int, LoggedSet> _actuals = _source == null
      ? prefillRoutineLog(widget.targets) : _savedActuals(_source!);
  String get _readyLabel => widget.original == null
      ? t.coahosCopy(CoahosCopy.readyToSave) : _filterLabel('Completed');
  late final Set<int> _skipped = {
    for (final m in _source?.routineLog?.missed ?? const <RoutineLogMiss>[])
      if (m.skipped) m.target.sequence,
  };
  late final TextEditingController _minutes = TextEditingController(
    text: (_source?.durationSec ?? 0) > 0 && (widget.copyFrom == null ||
      _source?.routineLog?.timing == null) ? '${_source!.durationSec ~/ 60}' : '');
  late final TextEditingController _note = TextEditingController(text: _source?.routineLog?.note ?? '');
  late final _sections = routineLogSections(widget.targets);
  late final Set<int> _expanded = {if (_sections.length == 1) _sections.first.startSequence};
  late final Map<int, _SectionMetricDraft> _metrics = {
    for (final section in _sections)
      section.startSequence: _SectionMetricDraft(widget.original?.sectionMetrics[section.startSequence]),
  };
  String _query = '';
  String _filter = 'All';
  int? _section;
  bool _dirty = false;
  bool _saving = false;
  String? _error;

  int get _pending => widget.targets.length - _actuals.length - _skipped.length;

  List<RoutineLogTarget> get _visible => widget.targets.where((target) {
    if (_section != null && !_sections.firstWhere((s) => s.startSequence == _section).targets.contains(target)) return false;
    if (_filter == 'Completed' && !_actuals.containsKey(target.sequence)) return false;
    if (_filter == 'Skipped' && !_skipped.contains(target.sequence)) return false;
    if (_filter == 'Pending' && (_actuals.containsKey(target.sequence) || _skipped.contains(target.sequence))) return false;
    return target.exerciseName.toLowerCase().contains(_query.trim().toLowerCase());
  }).toList();

  @override
  void dispose() {
    _minutes.dispose(); _note.dispose();
    for (final draft in _metrics.values) { draft.dispose(); }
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

  void _skip(RoutineLogTarget target) => _update(() {
    _actuals.remove(target.sequence); _skipped.add(target.sequence);
  });

  void _reset(RoutineLogTarget target) => _update(() {
    _actuals.remove(target.sequence); _skipped.remove(target.sequence);
  });

  void _restoreValues(RoutineLogTarget target) {
    final value = actualFromRoutineTarget(target);
    if (value == null) {
      _edit(target);
    } else {
      _update(() { _actuals[target.sequence] = value; _skipped.remove(target.sequence); });
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    FocusScope.of(context).unfocus();
    final metrics = <int, RoutineSectionMetrics>{};
    for (final section in _sections) {
      try {
        final data = _metrics[section.startSequence]!.read();
        if (!data.isEmpty) metrics[section.startSequence] = data;
      } on FormatException {
        _showMetricsError(section);
        return;
      } on ArgumentError {
        _showMetricsError(section);
        return;
      }
    }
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
    if (_pending > 0) {
      if (!await _confirm(context, t.coahosCopy(CoahosCopy.savePartialLog),
        '${_actuals.length} ${t.coahosCopy(CoahosCopy.readyToSave)} · ${_skipped.length} ${_filterLabel('Skipped')} · $_pending ${_filterLabel('Unlogged')}',
        t.coahosCopy(CoahosCopy.saveLog))) return;
    } else if (widget.original == null && !await _confirm(context,
        t.coahosCopy(CoahosCopy.saveWorkoutLog), t.coahosCopy(CoahosCopy.confirmPrefilledLog),
        t.coahosCopy(CoahosCopy.saveLog))) return;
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
        sectionMetrics: metrics,
      );
      if (!fit.saveStructuredWorkout(entry, replacing: widget.original)) {
        setState(() { _saving = false; _error = 'The log could not be saved. Reopen it and try again.'; });
        return;
      }
      _dirty = false;
      if (mounted) Navigator.of(context).pop(entry);
    } on ArgumentError catch (error) {
      setState(() { _saving = false; _error = error.message.toString(); });
    }
  }

  void _showMetricsError(RoutineLogSection section) {
    setState(() {
      _query = '';
      _filter = 'All';
      _section = null;
      _expanded.add(section.startSequence);
      _error = '${_sectionTitle(section)}: ${t.coahosCopy(CoahosCopy.invalidSectionMetrics)}';
    });
  }

  Widget _row(RoutineLogTarget target) {
    final gc = context.gc;
    final actual = _actuals[target.sequence];
    final skipped = _skipped.contains(target.sequence);
    final state = actual != null ? _readyLabel : skipped ? _filterLabel('Skipped') :
        t.coahosCopy(CoahosCopy.needsValues);
    final tint = actual != null ? gc.sage : skipped ? gc.textSecondary : gc.warn;
    final values = actual != null ? _actual(actual) :
        skipped ? _filterLabel('Skipped') : _planned(target);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: _Panel(child: ListTile(
        key: ValueKey('routine-log-set-${target.sequence}'),
        dense: true,
        contentPadding: const EdgeInsetsDirectional.fromSTEB(12, 4, 4, 4),
        leading: Icon(actual != null ? Icons.check_circle_outline :
            skipped ? Icons.remove_circle_outline : Icons.edit_note, color: tint),
        title: Text(target.exerciseName, style: const TextStyle(fontWeight: FontWeight.w800)),
        subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(_location(target), style: TextStyle(fontSize: 11, color: gc.textSecondary)),
          const SizedBox(height: 4),
          Text(values, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700,
            color: skipped ? gc.textSecondary : gc.text)),
          if (actual == null) Text(state, style: TextStyle(color: tint, fontSize: 11)),
          if (actual?.note.isNotEmpty == true) Text(actual!.note),
          if (target.exerciseNote.isNotEmpty) Text(target.exerciseNote,
            style: TextStyle(fontSize: 11, color: gc.textSecondary)),
        ]),
        onTap: () => _edit(target),
        trailing: PopupMenuButton<String>(
          tooltip: t.coahosCopy(CoahosCopy.setOptions),
          onSelected: (action) {
            switch (action) {
              case 'edit': _edit(target);
              case 'skip': _skip(target);
              case 'unlogged': _reset(target);
              case 'restore': _restoreValues(target);
            }
          },
          itemBuilder: (_) => [
            PopupMenuItem(value: 'edit', child: Text(t.coahosCopy(CoahosCopy.editSetValues))),
            if (!skipped) PopupMenuItem(value: 'skip', child: Text(t.skip2)),
            if (actual != null || skipped)
              PopupMenuItem(value: 'unlogged', child: Text(_filterLabel('Unlogged'))),
            if (actual == null) PopupMenuItem(value: 'restore',
              child: Text(t.coahosCopy(CoahosCopy.restoreSetValues))),
          ],
        ),
      )),
    );
  }

  @override
  Widget build(BuildContext context) {
    final gc = context.gc;
    final visible = _visible;
    final total = widget.targets.length;
    final visibleIds = visible.map((t) => t.sequence).toSet();
    final visibleSections = _sections.where((s) =>
      s.targets.any((t) => visibleIds.contains(t.sequence))).toList();
    final allExpanded = visibleSections.isNotEmpty &&
      visibleSections.every((s) => _expanded.contains(s.startSequence));
    final progress = total == 0 ? 0.0 : (_actuals.length + _skipped.length) / total;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) { if (!didPop) _close(); },
      child: Scaffold(
        backgroundColor: gc.bg,
        appBar: AppBar(
          title: Text(widget.copyFrom != null ? t.coahosCopy(CoahosCopy.duplicateLog) : widget.original == null ? 'Log workout' : t.coahosCopy(CoahosCopy.editWorkoutLog), style: const TextStyle(fontWeight: FontWeight.w800)),
          leading: IconButton(tooltip: 'Close', onPressed: _close, icon: const Icon(Icons.close)),
          actions: [TextButton(onPressed: _saving ? null : _save, child: Text(t.coahosCopy(CoahosCopy.saveLog))), const SizedBox(width: 10)],
        ),
        body: SafeArea(top: false, child: Center(child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1060),
          child: Column(children: [
            Expanded(child: CustomScrollView(
              key: const ValueKey('routine-log-scroll'),
              slivers: [
                SliverToBoxAdapter(child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 10, 18, 12),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Text(widget.templateName, style: TextStyle(fontSize: 29, fontWeight: FontWeight.w800, color: gc.text)),
                    const SizedBox(height: 4),
                    Text(t.coahosCopy(widget.copyFrom != null ? CoahosCopy.duplicateLogHint : widget.original == null
                      ? CoahosCopy.quickLogHint : CoahosCopy.editLogHint), style: TextStyle(color: gc.textSecondary)),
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
                    Wrap(spacing: 12, runSpacing: 4, children: [
                      Text('${_actuals.length}/$total $_readyLabel', style: TextStyle(color: gc.sage, fontWeight: FontWeight.w700)),
                      if (_pending > 0) Text('$_pending ${t.coahosCopy(CoahosCopy.needsValues)}',
                        style: TextStyle(color: gc.warn, fontWeight: FontWeight.w600)),
                      if (_skipped.isNotEmpty) Text('${_skipped.length} ${_filterLabel('Skipped')}',
                        style: TextStyle(color: gc.textSecondary)),
                    ]),
                    const SizedBox(height: 12),
                    LinearProgressIndicator(value: progress, color: gc.accent, backgroundColor: gc.bgRaised2, minHeight: 5),
                    const SizedBox(height: 20),
                    TextField(onChanged: (value) => setState(() => _query = value),
                      decoration: InputDecoration(prefixIcon: Icon(Icons.search), hintText: t.coahosCopy(CoahosCopy.findExercise), border: OutlineInputBorder())),
                    const SizedBox(height: 10),
                    Wrap(spacing: 8, runSpacing: 6, children: [
                      for (final state in ['All', 'Pending', 'Completed', 'Skipped'])
                        ChoiceChip(label: Text(state == 'Completed' ? _readyLabel :
                          state == 'Pending' ? t.coahosCopy(CoahosCopy.needsValues) : _filterLabel(state)),
                          selected: _filter == state, onSelected: (_) => setState(() => _filter = state)),
                    ]),
                    const SizedBox(height: 10),
                    if (_sections.length > 1)
                      Wrap(spacing: 8, runSpacing: 6, children: [
                        ChoiceChip(label: Text(t.coahosCopy(CoahosCopy.allSections)), selected: _section == null,
                          onSelected: (_) => setState(() => _section = null)),
                        for (final section in _sections)
                          ChoiceChip(label: Text(_sectionTitle(section)), selected: _section == section.startSequence,
                            onSelected: (_) => setState(() {
                              _section = section.startSequence;
                              _expanded.add(section.startSequence);
                            })),
                      ]),
                    Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, children: [
                      Text('${visible.length} sets', style: TextStyle(color: gc.textSecondary, fontSize: 12)),
                      if (visibleSections.isNotEmpty)
                        TextButton(onPressed: () => setState(() {
                          if (allExpanded) {
                            _expanded.removeAll(visibleSections.map((s) => s.startSequence));
                          } else {
                            _expanded.addAll(visibleSections.map((s) => s.startSequence));
                          }
                        }), child: Text(t.coahosCopy(allExpanded ? CoahosCopy.collapseAllSections : CoahosCopy.expandAllSections))),
                    ]),
                    if (visible.isEmpty) Padding(padding: const EdgeInsets.all(24),
                      child: Text(t.coahosCopy(CoahosCopy.noSetsMatchTheseFilters), textAlign: TextAlign.center, style: TextStyle(color: gc.textSecondary))),
                  ]),
                )),
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
                  sliver: SliverList.builder(itemCount: visibleSections.length, itemBuilder: (_, i) {
                    final section = visibleSections[i];
                    final id = section.startSequence;
                    final isExpanded = _expanded.contains(id);
                    final completed = section.targets.where((t) => _actuals.containsKey(t.sequence)).length;
                    final rows = section.targets.where((t) => visibleIds.contains(t.sequence)).toList();
                    return _SectionAccordion(
                      section: section, keyPrefix: 'routine-log', expanded: isExpanded,
                      subtitle: '$completed/${section.targets.length} $_readyLabel'
                        '${_metrics[id]!.hasValues ? " · ${t.coahosCopy(CoahosCopy.sectionMetricsRecorded)}" : ""}',
                      onToggle: () => setState(() {
                        if (!_expanded.remove(id)) _expanded.add(id);
                      }),
                      children: [
                        if (isExpanded) ...[
                          for (final target in rows) _row(target),
                          _SectionMetricsEditor(section: section, draft: _metrics[id]!,
                            onChanged: () => _update(() {})),
                        ],
                      ],
                    );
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
                Text('${_actuals.length} $_readyLabel · ${_skipped.length} ${_filterLabel('Skipped')} · $_pending ${_filterLabel('Unlogged')}',
                  style: TextStyle(color: gc.textSecondary, fontSize: 12)),
                const SizedBox(height: 8),
                FilledButton.icon(key: const ValueKey('routine-log-save'),
                  onPressed: _saving ? null : _save, icon: const Icon(Icons.save_outlined),
                  label: Text(_saving ? t.coahosCopy(CoahosCopy.saving) : t.coahosCopy(CoahosCopy.saveWorkoutLog))),
              ]),
            ),
          ]),
        ))),
      ),
    );
  }
}

Widget _loggedValues(BuildContext context, LoggedSet set) => Text(
  _actual(set),
  style: TextStyle(color: context.gc.text,
    fontSize: 15, fontWeight: FontWeight.w700),
);

class _ActualDialog extends StatefulWidget {
  const _ActualDialog({required this.target, this.existing});
  final RoutineLogTarget target;
  final LoggedSet? existing;
  @override
  State<_ActualDialog> createState() => _ActualDialogState();
}

class _ActualDialogState extends State<_ActualDialog> {
  bool get _each => !widget.target.timed && widget.target.plan.executionMode == ExecutionMode.each;
  late final _reps = TextEditingController(text: (widget.existing?.left ?? widget.existing?.reps ??
      widget.target.plan.reps)?.toString() ?? '');
  late final _right = TextEditingController(text: (widget.existing?.right ??
      widget.target.plan.reps)?.toString() ?? '');
  late final _seconds = TextEditingController(text: (widget.existing?.sec ??
      widget.target.plan.sec)?.toString() ?? '');
  late final _weight = TextEditingController(text: (widget.existing?.weight ??
      widget.target.plan.weightKg)?.toString() ?? '');
  late final _km = TextEditingController(text: (widget.existing == null
      ? widget.target.plan.km : widget.existing!.km)?.toString() ?? '');
  late final _rpe = TextEditingController(text: widget.existing?.rpe?.toString() ?? '');
  late final _note = TextEditingController(text: widget.existing?.note ?? '');
  String? _error;

  @override
  void dispose() {
    for (final controller in [_reps, _right, _seconds, _weight, _km, _rpe, _note]) { controller.dispose(); }
    super.dispose();
  }

  Widget _field(String label, TextEditingController controller, {String? hint, bool decimal = false, Key? key}) =>
    TextField(key: key, controller: controller, keyboardType: TextInputType.numberWithOptions(decimal: decimal),
      decoration: InputDecoration(labelText: label, hintText: hint, border: const OutlineInputBorder()));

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
      setState(() => _error = 'Enter valid values: reps 0–999, duration 1–86400 sec, load 0–1000 kg, effort 1–10.');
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
          if (widget.existing == null && target.plan.repsMax != null &&
              target.plan.repsMax != target.plan.reps)
            Padding(padding: const EdgeInsets.only(bottom: 10),
              child: Text(t.coahosCopy(CoahosCopy.reviewRepRange))),
          if (target.timed)
            _field(t.coahosCopy(CoahosCopy.secondsLabel), _seconds, hint: target.plan.sec?.toString())
          else if (_each)
            Row(children: [
              Expanded(child: _field(t.coahosCopy(CoahosCopy.leftReps), _reps)), const SizedBox(width: 8),
              Expanded(child: _field(t.coahosCopy(CoahosCopy.rightReps), _right)),
            ])
          else
            _field(t.coahosCopy(CoahosCopy.repsLabel), _reps, hint: target.plan.repsLabel,
              key: const ValueKey('routine-log-reps')),
          const SizedBox(height: 12),
          _field(target.plan.executionMode == ExecutionMode.pair ? t.coahosCopy(CoahosCopy.kgPerImplement) : t.coahosCopy(CoahosCopy.loadKg), _weight, decimal: true,
            key: const ValueKey('routine-log-weight')),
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
        FilledButton.icon(key: const ValueKey('routine-log-apply'),
          onPressed: _submit, icon: const Icon(Icons.check, size: 18), label: Text(t.coahosCopy(CoahosCopy.apply))),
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
  late Set<int> _expanded = _initialExpanded();

  Set<int> _initialExpanded() {
    final sections = routineLogSections(_savedTargets(widget.session));
    return {if (sections.length == 1) sections.first.startSequence};
  }

  @override
  void didUpdateWidget(covariant StructuredWorkoutView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session.date != widget.session.date) {
      _expanded = _initialExpanded();
    }
  }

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
    final visibleIds = visible.map((t) => t.sequence).toSet();
    final sections = routineLogSections(targets);
    final visibleSections = sections.where((s) =>
      s.targets.any((t) => visibleIds.contains(t.sequence))).toList();
    final allExpanded = visibleSections.isNotEmpty &&
      visibleSections.every((s) => _expanded.contains(s.startSequence));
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
        child: CustomScrollView(key: const ValueKey('routine-log-detail-scroll'), slivers: [
          SliverToBoxAdapter(child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 4, 18, 12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(fit.sessionHeading(session), style: TextStyle(fontSize: 29, fontWeight: FontWeight.w800, color: gc.text)),
              const SizedBox(height: 5),
              Text(_date(context, details.day), style: TextStyle(color: gc.textSecondary)),
              if (_canDuplicate(session)) ...[
                const SizedBox(height: 12),
                OutlinedButton.icon(key: const ValueKey('duplicate-log-detail'),
                  onPressed: () => _duplicateSavedLog(context, session),
                  icon: const Icon(Icons.copy_rounded),
                  label: Text(t.coahosCopy(CoahosCopy.duplicateLog))),
              ],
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
              if (visibleSections.isNotEmpty)
                Align(alignment: AlignmentDirectional.centerEnd, child: TextButton(
                  onPressed: () => setState(() {
                    if (allExpanded) {
                      _expanded.removeAll(visibleSections.map((s) => s.startSequence));
                    } else {
                      _expanded.addAll(visibleSections.map((s) => s.startSequence));
                    }
                  }), child: Text(t.coahosCopy(allExpanded ? CoahosCopy.collapseAllSections : CoahosCopy.expandAllSections)),
                )),
              if (visible.isEmpty) Padding(padding: EdgeInsets.all(16), child: Text(t.coahosCopy(CoahosCopy.noMatchingSets))),
            ]),
          )),
          SliverPadding(padding: const EdgeInsets.fromLTRB(18, 0, 18, 24),
            sliver: SliverList.builder(itemCount: visibleSections.length, itemBuilder: (_, i) {
              final section = visibleSections[i];
              final id = section.startSequence;
              final isExpanded = _expanded.contains(id);
              final rows = section.targets.where((t) => visibleIds.contains(t.sequence)).toList();
              final completed = section.targets.where((t) => actuals.containsKey(t.sequence)).length;
              final metrics = session.sectionMetrics[id];
              return _SectionAccordion(
                section: section, keyPrefix: 'routine-detail', expanded: isExpanded,
                subtitle: '$completed/${section.targets.length} ${_filterLabel('Completed')}'
                  '${metrics != null && !metrics.isEmpty ? " · ${t.coahosCopy(CoahosCopy.sectionMetricsRecorded)}" : ""}',
                onToggle: () => setState(() {
                  if (!_expanded.remove(id)) _expanded.add(id);
                }),
                children: [
                  if (isExpanded) ...[
                    for (final target in rows)
                      _savedRow(context, target, actuals[target.sequence], skipped, timing),
                    _SectionMetricsSummary(metrics: metrics),
                  ],
                ],
              );
            })),
        ]),
      ))),
    ]));
  }

  Widget _savedRow(BuildContext context, RoutineLogTarget target, LoggedSet? actual,
      Set<int> skipped, RoutineRunTiming? timing) {
    final gc = context.gc;
    return Padding(
      key: ValueKey('routine-detail-set-${target.sequence}'),
      padding: const EdgeInsets.only(bottom: 8),
      child:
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
                  if (actual != null) _loggedValues(context, actual),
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
    );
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
