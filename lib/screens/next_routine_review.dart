import 'package:flutter/material.dart';
import '../l10n/l10n.dart';
import '../l10n/coahos_copy.dart';
import '../models/workout.dart';
import '../services/next_routine_plan.dart';
import '../state/fit_state.dart';

String _num(num? n) => n == null ? '' : n == n.round() ? n.round().toString() : n.toString();
String _target(PlannedSet p, bool timed) => [
  if (timed) p.sec == null ? t.coahosCopy(CoahosCopy.openTime) : '${p.sec} sec'
  else p.repsLabel == null ? t.coahosCopy(CoahosCopy.openReps) : '${p.repsLabel} reps',
  p.weightKg == null ? t.coahosCopy(CoahosCopy.openLoad) : '${_num(p.weightKg)} kg',
  if (p.executionMode == ExecutionMode.each) t.coahosCopy(CoahosCopy.eachSideTarget),
  if (p.executionMode == ExecutionMode.pair) t.coahosCopy(CoahosCopy.perImplementTarget),
].join(' · ');
Future<NextRoutinePlan?> reviewNextRoutine(BuildContext context, LoggedSession session) async {
  final id = session.routineId;
  final routine = id == null ? null : fit.routineById(id);
  if (routine == null) return null;
  final draft = NextPlanDraft(routine, session,
    exerciseName: (id) => fit.exerciseById(id)?.name ?? id,
    modeOf: fit.modeOf, setCount: (slot) => fit.routineSets(routine, slot), seedFromLog: true);
  return Navigator.of(context).push<NextRoutinePlan>(MaterialPageRoute(
    fullscreenDialog: true, builder: (_) => _NextRoutineReview(draft: draft, name: fit.routineTitle(routine))));
}

class _NextRoutineReview extends StatefulWidget {
  const _NextRoutineReview({required this.draft, required this.name});
  final NextPlanDraft draft;
  final String name;
  @override
  State<_NextRoutineReview> createState() => _NextRoutineReviewState();
}

class _NextRoutineReviewState extends State<_NextRoutineReview> {
  NextPlanDraft get draft => widget.draft;

  Future<void> _edit(NextPlanRow row) async {
    final next = await showDialog<PlannedSet>(
      context: context, builder: (_) => _NextTargetEditor(row: row, current: draft.value(row)));
    if (next != null && mounted) setState(() => draft.set(row, next));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(t.coahosCopy(CoahosCopy.planNextWorkout))),
    body: SafeArea(child: Column(children: [
      Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(widget.name, style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 6),
        Text(t.coahosCopy(CoahosCopy.nextWorkoutSinglePlanHint)),
      ])),
      Expanded(child: ListView.builder(padding: const EdgeInsets.symmetric(horizontal: 12),
        itemCount: draft.rows.length, itemBuilder: (_, i) {
          final row = draft.rows[i];
          final changed = draft.changed(row);
          return Card(child: ListTile(
            title: Text(row.name, maxLines: 2, overflow: TextOverflow.ellipsis),
            subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text([if (row.section != null) row.section!, row.rounds == null ? 'Set ${row.index + 1}' : 'All ${row.rounds} rounds'].join(' · ')),
              Text(_target(draft.value(row), row.timed),
                style: TextStyle(fontWeight: changed ? FontWeight.bold : FontWeight.normal,
                  color: changed ? Theme.of(context).colorScheme.primary : null)),
            ]),
            trailing: IconButton(tooltip: t.coahosCopy(CoahosCopy.editSetValues), icon: const Icon(Icons.edit_outlined),
              onPressed: () => _edit(row)),
            onTap: () => _edit(row),
          ));
        })),
      Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        FilledButton(onPressed: () => Navigator.pop(context, draft.result()),
          child: Text(t.coahosCopy(CoahosCopy.saveAndUpdateRoutine))),
      ])),
    ])),
  );
}

class _NextTargetEditor extends StatefulWidget {
  const _NextTargetEditor({required this.row, required this.current});
  final NextPlanRow row;
  final PlannedSet current;
  @override
  State<_NextTargetEditor> createState() => _NextTargetEditorState();
}

class _NextTargetEditorState extends State<_NextTargetEditor> {
  late final _reps = TextEditingController(text: widget.row.timed ? _num(widget.current.sec) : widget.current.repsLabel ?? '');
  late final _kg = TextEditingController(text: _num(widget.current.weightKg));
  String? _error;
  @override
  void dispose() { _reps.dispose(); _kg.dispose(); super.dispose(); }

  void _save() {
    final raw = _reps.text.trim();
    final pieces = raw.split('-');
    final first = raw.isEmpty ? null : int.tryParse(pieces.first.trim());
    final max = pieces.length == 2 ? int.tryParse(pieces.last.trim()) : null;
    final kgText = _kg.text.trim().replaceAll(',', '.');
    final kg = kgText.isEmpty ? null : double.tryParse(kgText);
    final timed = widget.row.timed;
    if (raw.isNotEmpty && (first == null || first < 1 || first > (timed ? 86400 : 999) ||
          pieces.length > (timed ? 1 : 2) ||
          pieces.length == 2 && (max == null || max < first || max > 999)) ||
        kgText.isNotEmpty && (kg == null || !kg.isFinite || kg < 0 || kg > 1000)) {
      setState(() => _error = t.coahosCopy(CoahosCopy.invalidNextTarget));
      return;
    }
    final old = widget.current;
    Navigator.pop(context, PlannedSet(reps: timed ? null : first, repsMax: timed ? null : max,
      sec: timed ? first : null, weightKg: kg, km: old.km, equipment: old.equipment,
      executionMode: old.executionMode, kind: old.kind));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.row.name),
    content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
      TextField(controller: _reps, keyboardType: TextInputType.text,
        decoration: InputDecoration(labelText: widget.row.timed ? t.coahosCopy(CoahosCopy.secondsLabel) : t.coahosCopy(CoahosCopy.repsOrRange), hintText: t.coahosCopy(CoahosCopy.needsValues))),
      const SizedBox(height: 10),
      TextField(controller: _kg, keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: InputDecoration(labelText: t.coahosCopy(CoahosCopy.loadKg), hintText: t.coahosCopy(CoahosCopy.needsValues))),
      if (_error != null) Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
    ])),
    actions: [TextButton(onPressed: () => Navigator.pop(context), child: Text(t.coahosCopy(CoahosCopy.cancelAction))),
      FilledButton(onPressed: _save, child: Text(t.coahosCopy(CoahosCopy.apply)))],
  );
}
