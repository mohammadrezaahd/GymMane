import 'dart:convert';

import '../models/workout.dart';

class NextPlanRow {
  const NextPlanRow(this.slot, this.index, this.name, this.section, this.rounds,
    this.timed, this.plan, this.actuals);
  final String slot, name;
  final int index;
  final String? section;
  final int? rounds;
  final bool timed;
  final PlannedSet plan;
  final List<LoggedSet> actuals;
  LoggedSet? get lastActual => actuals.lastOrNull;
}

/// A proposed update to the single routine, applied together with the log.
/// Capture the template at review time and reject stale edits on save.
/// Historical set snapshots remain independent and immutable.
class NextRoutinePlan {
  const NextRoutinePlan(this.routineId, this.baseline, this.changes);
  final String routineId, baseline;
  final Map<String, List<PlannedSet>> changes;
  bool matches(Routine routine) => routine.id == routineId && jsonEncode(routine.toJson()) == baseline;
}

class NextPlanDraft {
  NextPlanDraft(Routine routine, LoggedSession session, {
    required String Function(String) exerciseName,
    required String Function(String) modeOf,
    required int Function(String) setCount,
    bool seedFromLog = false,
    LoggedSession? previousLog,
  }) : routineId = routine.id, baseline = jsonEncode(routine.toJson()) {
    final actuals = <String, List<LoggedSet>>{};
    for (final ex in session.exercises) {
      for (final set in ex.sets) {
        final t = set.logTarget;
        if (t != null) (actuals[t.slot] ??= []).add(set);
      }
    }
    final groups = {for (final g in routine.exerciseGroups) for (final slot in g.exerciseSlots) slot: g};
    for (final slot in routine.exerciseIds) {
      final group = groups[slot];
      final plans = List<PlannedSet>.of(routine.plan[slot] ?? const []);
      if (plans.isEmpty) plans.addAll(List.generate(group == null ? setCount(slot).clamp(1, 100) : 1, (_) => const PlannedSet()));
      if (group != null && !plans.any((p) => p.kind != SetKind.warmup)) plans.add(const PlannedSet());
      _plans[slot] = plans;
      final working = plans.indexWhere((p) => p.kind != SetKind.warmup);
      var warmups = 0;
      for (var i = 0; i < plans.length; i++) {
        final p = plans[i];
        if (group != null && p.kind != SetKind.warmup && i != working) continue;
        final warm = p.kind == SetKind.warmup;
        if (warm) warmups++;
        final logged = [
          for (final actual in actuals[slot] ?? const <LoggedSet>[])
            if (group == null
                ? actual.logTarget!.groupId == null && actual.logTarget!.setNumber == i + 1
                : actual.logTarget!.groupId == group.id &&
                  (warm ? actual.kind == SetKind.warmup && actual.logTarget!.setNumber == warmups
                    : actual.kind != SetKind.warmup)) actual,
        ];
        rows.add(NextPlanRow(slot, i, exerciseName(slotExercise(slot)), routine.sections[slot],
          group == null || warm ? null : group.rounds,
          p.sec != null || p.reps == null && modeOf(slotExercise(slot)).isNotEmpty, p, logged));
      }
    }
    if (seedFromLog) {
      final previous = <int, LoggedSet>{
        for (final exercise in previousLog?.exercises ?? const <LoggedExercise>[])
          for (final actual in exercise.sets)
            if (actual.logTarget != null) actual.logTarget!.sequence: actual,
      };
      for (final row in rows) {
        // Group rows share a single prescription across rounds. Use the last
        // performed compatible round. Old or changed slots are not guessed.
        final compatible = row.actuals.where((actual) {
          final target = actual.logTarget!;
          return target.exerciseId == slotExercise(row.slot) &&
            target.plan.kind == row.plan.kind &&
            target.plan.executionMode == row.plan.executionMode &&
            target.plan.equipment == row.plan.equipment &&
            target.timed == row.timed;
        }).toList()
          ..sort((a, b) => a.logTarget!.sequence.compareTo(b.logTarget!.sequence));
        var actual = compatible.lastOrNull;
        if (row.timed && row.plan.executionMode == ExecutionMode.each &&
            compatible.any((set) => set.logTarget!.timedSide != null)) {
          // A single shared per-side prescription can only be seeded from
          // a completed pair, using the shorter confirmed side.
          actual = null;
          for (final right in compatible.reversed) {
            final rt = right.logTarget!;
            if (rt.timedSide != 'right') continue;
            final left = compatible.where((set) =>
              set.logTarget!.timedSide == 'left' &&
              set.logTarget!.sequence == rt.sequence - 1 &&
              set.logTarget!.round == rt.round).firstOrNull;
            if (left == null) continue;
            actual = (left.sec ?? 0) <= (right.sec ?? 0) ? left : right;
            break;
          }
        }
        if (actual == null) continue;
        final before = previous[actual.logTarget!.sequence];
        // Editing notes or duration on a saved log must not undo the owner's
        // separately selected next-session values for an unchanged set.
        if (before != null && before.reps == actual.reps &&
            before.left == actual.left && before.right == actual.right &&
            before.weight == actual.weight && before.sec == actual.sec &&
            before.km == actual.km) continue;
        // A failed zero-rep attempt remains in history, not a prescription.
        // For each-side sets LoggedSet.reps is the lesser of the two sides.
        if (row.timed ? (actual.sec ?? 0) <= 0 : actual.reps <= 0) continue;
        set(row, PlannedSet(
          reps: row.timed ? null : actual.reps,
          sec: row.timed ? actual.sec : null,
          weightKg: actual.weight,
          km: actual.km ?? row.plan.km,
          equipment: row.plan.equipment,
          executionMode: row.plan.executionMode,
          kind: row.plan.kind,
        ));
      }
    }
  }

  final String routineId, baseline;
  final List<NextPlanRow> rows = [];
  final Map<String, List<PlannedSet>> _plans = {};
  final Set<String> _changed = {};
  PlannedSet value(NextPlanRow row) => _plans[row.slot]![row.index];
  bool changed(NextPlanRow row) => jsonEncode(value(row).toJson()) != jsonEncode(row.plan.toJson());
  int get changedCount => rows.where(changed).length;

  void set(NextPlanRow row, PlannedSet plan) {
    _plans[row.slot]![row.index] = plan;
    if (rows.any((r) => r.slot == row.slot && changed(r))) {
      _changed.add(row.slot);
    } else {
      _changed.remove(row.slot);
    }
  }

  NextRoutinePlan result({bool keepAll = false}) => NextRoutinePlan(routineId, baseline,
    keepAll ? const {} : {for (final slot in _changed) slot: List.unmodifiable(_plans[slot]!)});
}
