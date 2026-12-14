import '../models/exercise.dart';
import '../models/workout.dart';

/// Planned external workload is a transparent proxy, not a physiological
/// estimate. Primary muscles receive full credit and secondary muscles half.
class RoutineMuscleLoad {
  RoutineMuscleLoad({
    required Map<String, double> sets,
    required Map<String, double> volume,
    required this.unquantifiedSets,
    required this.rangeSets,
  }) : sets = Map.unmodifiable(sets), volume = Map.unmodifiable(volume);

  final Map<String, double> sets, volume;
  final int unquantifiedSets, rangeSets;
}

RoutineMuscleLoad plannedRoutineMuscles(
  Iterable<RoutineLogTarget> targets, {
  required Exercise? Function(String) exerciseById,
  required bool Function(String) countsForMuscles,
}) {
  final sets = <String, double>{};
  final volume = <String, double>{};
  var unquantified = 0;
  var ranges = 0;
  void add(Map<String, double> out, Exercise exercise, double value) {
    if (value <= 0) return;
    if (exercise.primary.isNotEmpty) {
      out.update(exercise.primary, (n) => n + value, ifAbsent: () => value);
    }
    for (final m in exercise.secondary.toSet()) {
      if (m.isEmpty || m == exercise.primary) continue;
      out.update(m, (n) => n + value / 2, ifAbsent: () => value / 2);
    }
  }

  for (final target in targets) {
    final plan = target.plan;
    final exercise = exerciseById(target.exerciseId);
    if (exercise == null || !countsForMuscles(target.exerciseId) || plan.kind == SetKind.warmup) continue;
    add(sets, exercise, 1);
    final weight = plan.weightKg;
    final reps = plan.reps;
    if (target.timed || reps == null || weight == null || !weight.isFinite || weight < 0 || reps < 0) {
      unquantified++;
      continue;
    }
    if (plan.repsMax != null && plan.repsMax! > reps) ranges++;
    final multiplier = plan.executionMode == ExecutionMode.normal ? 1 : 2;
    add(volume, exercise, weight * reps * multiplier);
  }
  return RoutineMuscleLoad(sets: sets, volume: volume, unquantifiedSets: unquantified, rangeSets: ranges);
}
