import 'package:flutter_test/flutter_test.dart';
import 'package:gymmane/l10n/l10n.dart';
import 'package:gymmane/models/live_session.dart';
import 'package:gymmane/services/local_store.dart';
import 'package:gymmane/state/fit_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Store.instance.init();
    fit.resetAllData();
    setAppLanguage('en');
  });

  test('routine groups persist and run round by round with one working set per movement', () {
    final routineId = fit.createRoutine('Upper circuit');
    final ids = fit.allExercises.take(3).map((exercise) => exercise.id).toList();
    for (final id in ids) {
      fit.toggleRoutineExercise(routineId, id);
    }

    fit.createRoutineExerciseGroup(routineId, [ids[0], ids[2]], 'Arms and legs', 3);
    var routine = fit.routines.single;
    expect(routine.exerciseGroups, hasLength(1));
    expect(routine.exerciseGroups.single.exerciseSlots, [ids[0], ids[2]]);
    expect(routine.exerciseGroups.single.rounds, 3);
    fit.setRoutineExerciseSection(routineId, [ids[1]], 'Warmup');
    expect(routine.sections[ids[1]], 'Warmup');
    expect(routine.exerciseGroups.single.exerciseSlots, [ids[0], ids[2]]);
    expect(routine.exerciseIds, [ids[0], ids[2], ids[1]],
        reason: 'members of a new group are kept together in the routine editor');

    fit.persistNow();
    fit.loadFromStore();
    routine = fit.routines.single;
    expect(routine.exerciseGroups.single.title, 'Arms and legs');
    expect(routine.sections[ids[1]], 'Warmup');

    fit.startRoutine(routine);
    final session = fit.session!;
    expect(session.exercises.map((exercise) => exercise.id), [
      ids[0],
      ids[2],
      ids[0],
      ids[2],
      ids[0],
      ids[2],
      ids[1],
    ]);
    expect(session.exercises.take(6).map((exercise) => exercise.groupRound), [1, 1, 2, 2, 3, 3]);
    expect(session.exercises.take(6).every((exercise) => exercise.sets.length == 1), isTrue);
    expect(session.exercises.last.groupRound, isNull);

    final restored = WorkoutSession.fromJson(session.toJson());
    expect(restored.exercises.take(6).map((exercise) => exercise.groupTitle),
        List.filled(6, 'Arms and legs'));
    expect(restored.exercises.take(6).map((exercise) => exercise.groupRounds), List.filled(6, 3));
  });

  test('removing a group member dissolves a one-exercise group and undo restores it', () {
    final routineId = fit.createRoutine('Pair');
    final ids = fit.allExercises.take(2).map((exercise) => exercise.id).toList();
    for (final id in ids) {
      fit.toggleRoutineExercise(routineId, id);
    }
    fit.createRoutineExerciseGroup(routineId, ids, 'Pair', 4);

    final undo = fit.removeRoutineExercise(routineId, ids.first)!;
    expect(fit.routines.single.exerciseGroups, isEmpty);
    undo();
    expect(fit.routines.single.exerciseGroups, hasLength(1));
    expect(fit.routines.single.exerciseGroups.single.exerciseSlots, ids);
  });

  test('deleting a group keeps its exercises in the routine', () {
    final routineId = fit.createRoutine('Circuit');
    final ids = fit.allExercises.take(2).map((exercise) => exercise.id).toList();
    for (final id in ids) {
      fit.toggleRoutineExercise(routineId, id);
    }
    fit.createRoutineExerciseGroup(routineId, ids, 'Circuit', 2);
    final groupId = fit.routines.single.exerciseGroups.single.id;

    fit.removeRoutineExerciseGroup(routineId, groupId);

    expect(fit.routines.single.exerciseGroups, isEmpty);
    expect(fit.routines.single.exerciseIds, ids);
  });
}
