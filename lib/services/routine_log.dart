import '../models/exercise.dart';
import '../models/workout.dart';

/// Expand the saved routine, not workout history or automatic progression.
/// A section is display-only, and a repeat group expands round-major.
/// Missing prescriptions remain blank rather than becoming invented actuals.
List<RoutineLogTarget> routineLogTargets(
  Routine routine, {
  required Exercise? Function(String id) exerciseById,
  required String Function(String id) modeOf,
  required int Function(String slot) setCount,
}) {
  final out = <RoutineLogTarget>[];
  final groups = <String, RoutineExerciseGroup>{
    for (final group in routine.exerciseGroups)
      for (final slot in group.exerciseSlots) slot: group,
  };
  final seen = <String>{};

  void add(String slot, PlannedSet plan, int setNumber, {RoutineExerciseGroup? group, int? round}) {
    final id = slotExercise(slot);
    final exercise = exerciseById(id);
    if (exercise == null) throw StateError('Missing exercise: $id');
    final mode = modeOf(id);
    // Explicit prescription wins; legacy automatic targets use catalog mode.
    final timed = plan.sec != null || (plan.reps == null && mode.isNotEmpty);
    final sides = timed && plan.executionMode == ExecutionMode.each
      ? <String?>['left', 'right'] : <String?>[null];
    for (final side in sides) {
      out.add(RoutineLogTarget(
      sequence: out.length,
      slot: slot,
      exerciseId: id,
      exerciseName: exercise.name,
      primary: exercise.primary,
      setNumber: setNumber,
      plan: plan,
      section: routine.sections[slot],
      groupId: group?.id,
      groupTitle: group?.title,
      round: round,
      rounds: group?.rounds,
      timed: timed,
      timedSide: side,
      cardio: mode == 'cardio',
      exerciseNote: routine.exerciseNotes[slot] ?? '',
      ));
    }
  }

  for (final slot in routine.exerciseIds) {
    final group = groups[slot];
    if (group == null) {
      final plans = routine.plan[slot] ?? const <PlannedSet>[];
      if (plans.isEmpty) {
        for (var n = 1; n <= setCount(slot).clamp(1, 100); n++) {
          add(slot, const PlannedSet(), n);
        }
      } else {
        for (final (i, plan) in plans.indexed) {
          add(slot, plan, i + 1);
        }
      }
      continue;
    }
    if (!seen.add(group.id)) continue;
    final members = routine.exerciseIds.where(group.exerciseSlots.contains).toList();
    for (var round = 1; round <= group.rounds; round++) {
      for (final member in members) {
        final plans = routine.plan[member] ?? const <PlannedSet>[];
        var n = 0;
        if (round == 1) {
          for (final warm in plans.where((p) => p.kind == SetKind.warmup)) {
            add(member, warm, ++n, group: group, round: round);
          }
        }
        final working = plans.where((p) => p.kind != SetKind.warmup).firstOrNull;
        add(member, working ?? const PlannedSet(), ++n, group: group, round: round);
      }
    }
  }
  return List.unmodifiable(out);
}

/// A named section is identified by its name in the historical snapshot,
/// not by the current routine. Unsectioned movements share their own section.
class RoutineLogSection {
  RoutineLogSection(this.title, Iterable<RoutineLogTarget> targets)
      : targets = List.unmodifiable(targets);

  final String? title;
  final List<RoutineLogTarget> targets;
  int get startSequence => targets.first.sequence;
}

List<RoutineLogSection> routineLogSections(Iterable<RoutineLogTarget> targets) {
  final groups = <String?, List<RoutineLogTarget>>{};
  final ordered = targets.toList()..sort((a, b) => a.sequence.compareTo(b.sequence));
  for (final target in ordered) {
    groups.putIfAbsent(target.section, () => []).add(target);
  }
  return List.unmodifiable([
    for (final entry in groups.entries) RoutineLogSection(entry.key, entry.value),
  ]);
}

/// A completed set requires an explicitly provided actual. Zero reps can be
/// recorded (e.g. a failed attempt), but absent values never become completed.
LoggedSet? routineLogActual(
  RoutineLogTarget target, {
  int? reps,
  int? right,
  int? seconds,
  double? weightKg,
  double? km,
  double? rpe,
  String note = '',
}) {
  final each = !target.timed && target.plan.executionMode == ExecutionMode.each;
  if (weightKg == null || !weightKg.isFinite || weightKg < 0 || weightKg > 1000) return null;
  if (target.timed) {
    if (seconds == null || seconds < 1 || seconds > 86400) return null;
  } else {
    if (reps == null || reps < 0 || reps > 999) return null;
    if (each && (right == null || right < 0 || right > 999)) return null;
  }
  if (km != null && (!km.isFinite || km < 0 || km > 1000)) return null;
  if (rpe != null && (!rpe.isFinite || rpe < 1 || rpe > 10)) return null;
  final mainReps = target.timed ? 0 : (each && right! < reps! ? right! : reps!);
  return LoggedSet(
    mainReps, weightKg,
    kind: target.plan.kind,
    left: each ? reps : null,
    right: each ? right : null,
    sec: target.timed ? seconds : null,
    km: target.cardio ? km : null,
    equipment: target.plan.equipment,
    executionMode: target.timed ? ExecutionMode.normal : target.plan.executionMode,
    rpe: rpe,
    note: note.trim(),
    logTarget: target,
  );
}

/// Only explicit, unambiguous prescriptions can be copied into actuals.
/// Rep ranges and automatic loads must be entered rather than guessed.
LoggedSet? actualFromRoutineTarget(RoutineLogTarget target) {
  final p = target.plan;
  if (p.repsMax != null && p.repsMax != p.reps) return null;
  return routineLogActual(target, reps: p.reps, right: p.reps,
    seconds: p.sec, weightKg: p.weightKg, km: p.km);
}

/// Initial editable values for a NEW manual log. These are draft values only:
/// the user explicitly saves them. Existing logs are never filled again.
/// A range, open load or open duration needs a real value from the user.
Map<int, LoggedSet> prefillRoutineLog(Iterable<RoutineLogTarget> targets) => {
  for (final target in targets)
    if (actualFromRoutineTarget(target) case final value?) target.sequence: value,
};

/// Build one native session, keeping only confirmed sets in exercises.
/// Skipped/unlogged targets are visible in the historical snapshot but have
/// no effect on workload, records or statistics.
LoggedSession buildRoutineLog({
  required String routineId,
  required String templateName,
  required DateTime day,
  required List<RoutineLogTarget> targets,
  required Map<int, LoggedSet> actuals,
  required Set<int> skipped,
  int minutes = 0,
  String note = '',
  DateTime? previousAnchor,
  RoutineRunTiming? timing,
  Map<int, RoutineSectionMetrics> sectionMetrics = const {},
}) {
  final date = DateTime(day.year, day.month, day.day);
  final now = DateTime.now();
  if (date.isAfter(DateTime(now.year, now.month, now.day))) throw ArgumentError('Future workout date');
  if (minutes < 0 || minutes > 1440) throw ArgumentError('Invalid duration');
  if (actuals.isEmpty) throw ArgumentError('Confirm at least one set');
  final ids = targets.map((t) => t.sequence).toSet();
  if (ids.length != targets.length ||
      actuals.keys.any((id) => !ids.contains(id) || skipped.contains(id)) ||
      skipped.any((id) => !ids.contains(id))) throw ArgumentError('Invalid target selection');
  if (timing != null && timing.movements.any((m) => !ids.contains(m.sequence))) {
    throw ArgumentError('Timing does not belong to this workout');
  }
  final sectionIds = routineLogSections(targets).map((section) => section.startSequence).toSet();
  if (sectionMetrics.keys.any((id) => !sectionIds.contains(id))) {
    throw ArgumentError('Metrics do not belong to this workout section');
  }
  final logged = <LoggedExercise>[];
  final misses = <RoutineLogMiss>[];
  RoutineLogTarget? previous;
  for (final target in targets) {
    final actual = actuals[target.sequence];
    if (actual == null) {
      misses.add(RoutineLogMiss(target, skipped: skipped.contains(target.sequence)));
      continue;
    }
    if (!identical(actual.logTarget, target)) throw ArgumentError('Actual belongs to another target');
    if (previous != null && previous.slot == target.slot &&
        previous.round == target.round && logged.isNotEmpty) {
      logged.last.sets.add(actual);
    } else {
      logged.add(LoggedExercise(target.exerciseId, target.exerciseName, target.primary, [actual]));
    }
    previous = target;
  }
  // The registration clock is only an internal sort anchor. It is not a
  // claim about the time of the historical workout. Preserve it on same-day edits.
  final anchor = previousAnchor != null && previousAnchor.year == date.year &&
      previousAnchor.month == date.month && previousAnchor.day == date.day
      ? previousAnchor
      : DateTime(date.year, date.month, date.day, now.hour, now.minute, now.second, now.millisecond, now.microsecond);
  return LoggedSession(
    timing == null ? anchor : DateTime.fromMillisecondsSinceEpoch(timing.endMs),
    timing == null ? minutes * 60 : timing.totalMs ~/ 1000, logged,
    routineId: routineId,
    name: templateName,
    sectionMetrics: {for (final entry in sectionMetrics.entries)
      if (!entry.value.isEmpty) entry.key: entry.value},
    routineLog: RoutineLogDetails(day: date, templateName: templateName, note: note.trim(), missed: misses, timing: timing),
  );
}
