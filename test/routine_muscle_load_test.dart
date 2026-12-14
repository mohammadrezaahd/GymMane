import 'package:flutter_test/flutter_test.dart';
import 'package:gymmane/models/exercise.dart';
import 'package:gymmane/models/workout.dart';
import 'package:gymmane/services/routine_muscle_load.dart';

void main() {
  const ex = Exercise(id: 'row', name: 'Row', primary: 'back',
    secondary: ['biceps', 'biceps', 'back'], equipment: 'DB',
    difficulty: '', art: '', steps: []);
  RoutineLogTarget target(int i, PlannedSet plan, {bool timed = false}) => RoutineLogTarget(
    sequence: i, slot: 'row', exerciseId: 'row', exerciseName: 'Row',
    primary: 'back', setNumber: i + 1, plan: plan, timed: timed,
  );
  test('planned muscle volume respects ranges, modes, repetitions and warm-ups', () {
    final targets = [
      target(0, const PlannedSet(reps: 10, weightKg: 20, executionMode: ExecutionMode.pair)),
      target(1, const PlannedSet(reps: 8, repsMax: 10, weightKg: 10, executionMode: ExecutionMode.each)),
      target(2, const PlannedSet(reps: 10, weightKg: 5, kind: SetKind.warmup)),
      target(3, const PlannedSet(reps: 8)),
      target(4, const PlannedSet(sec: 30, weightKg: 10), timed: true),
      target(5, const PlannedSet(reps: 10, weightKg: 0)),
    ];
    final load = plannedRoutineMuscles(targets, exerciseById: (_) => ex, countsForMuscles: (_) => true);
    expect(load.sets, {'back': 5.0, 'biceps': 2.5});
    expect(load.volume, {'back': 560.0, 'biceps': 280.0});
    expect(load.unquantifiedSets, 2);
    expect(load.rangeSets, 1);
  });
}
