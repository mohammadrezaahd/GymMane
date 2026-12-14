import 'package:flutter_test/flutter_test.dart';
import 'package:gymmane/models/workout.dart';
import 'package:gymmane/services/routine_progress.dart';

void main() {
  test('all workout charts include freestyle sessions and only actual measurements', () {
    final a = LoggedSession(DateTime(2026, 1, 1), 0, [
      LoggedExercise('hold', 'Hold', 'abdomen', [LoggedSet(0, 0, sec: 30)]),
      LoggedExercise('row', 'Row', 'back', [LoggedSet(0, 20), LoggedSet(10, 5, kind: SetKind.warmup)]),
    ]);
    final b = LoggedSession(DateTime(2026, 1, 2), 0, [], routineId: 'other');
    final points = workoutProgress([b, a]);
    expect(points.first.session, a);
    expect(points.first.exercises['hold']!.repSets, 0);
    expect(points.first.exercises['hold']!.timedSets, 1);
    expect(points.first.exercises['row']!.repSets, 1);
    expect(points.first.exercises['row']!.reps, 0);
    expect(points.first.exercises['row']!.sets, 1);
  });

  test('progress uses actuals for the selected stable routine only', () {
    final a = LoggedSession(DateTime(2026, 1, 1), 600, [
      LoggedExercise('squat', 'Squat', 'quads', [LoggedSet(5, 80), LoggedSet(10, 20, kind: SetKind.warmup)]),
    ], routineId: 'power');
    final b = LoggedSession(DateTime(2026, 1, 8), 720, [
      LoggedExercise('squat', 'Squat', 'quads', [LoggedSet(6, 85)]),
      LoggedExercise('row', 'Row', 'back', [LoggedSet(4, 10, left: 4, right: 5, executionMode: ExecutionMode.each)]),
      LoggedExercise('press', 'Press', 'chest', [LoggedSet(5, 10, executionMode: ExecutionMode.pair)]),
    ], routineId: 'power');
    final other = LoggedSession(DateTime(2026, 1, 9), 1200, a.exercises, routineId: 'other', name: 'Power');
    final points = routineProgress('power', [b, other, a]);
    expect(points.length, 2);
    expect(points.first.sets, 1);
    expect(points.first.volumeKg, 400);
    expect(points.last.volumeKg, 700);
    expect(points.last.exercises['squat']!.topLoad, 85);
    expect(points.last.exercises['row']!.reps, 9);
    expect(points.last.completion, isNull);
    expect(progressChange(0, 80), isNull);
    expect(progressChange(400, 500), 25);
  });
}
