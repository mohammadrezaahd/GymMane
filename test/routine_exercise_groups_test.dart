import 'package:flutter_test/flutter_test.dart';
import 'package:gymmane/l10n/l10n.dart';
import 'package:gymmane/models/live_session.dart';
import 'package:gymmane/models/workout.dart';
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

  test('planned sets persist equipment, each-side and paired execution without breaking old data', () {
    const planned = PlannedSet(
      reps: 8,
      weightKg: 20,
      equipment: 'dumbbell',
      executionMode: ExecutionMode.each,
    );
    final restored = PlannedSet.fromJson(planned.toJson());
    expect(restored.reps, 8);
    expect(restored.weightKg, 20);
    expect(restored.equipment, 'dumbbell');
    expect(restored.executionMode, ExecutionMode.each);

    final routine = Routine('routine', 'Power', ['squat'], plan: {
      'squat': [planned],
    });
    final restoredRoutine = Routine.fromJson(routine.toJson());
    expect(restoredRoutine.plan['squat']!.single.equipment, 'dumbbell');
    expect(restoredRoutine.plan['squat']!.single.executionMode, ExecutionMode.each);

    const paired = PlannedSet(
      reps: 10,
      weightKg: 5,
      equipment: 'dumbbell',
      executionMode: ExecutionMode.pair,
    );
    expect(PlannedSet.fromJson(paired.toJson()).executionMode, ExecutionMode.pair);

    final legacy = PlannedSet.fromJson({'r': 5, 'w': 40});
    expect(legacy.executionMode, ExecutionMode.normal);
    expect(legacy.equipment, isNull);

    final activeSet = SessionSet(
      8,
      20,
      false,
      repsR: 8,
      equipment: 'dumbbell',
      executionMode: ExecutionMode.each,
    );
    final restoredActiveSet = SessionSet.fromJson(activeSet.toJson());
    expect(restoredActiveSet.repsR, 8);
    expect(restoredActiveSet.equipment, 'dumbbell');
    expect(restoredActiveSet.executionMode, ExecutionMode.each);
    expect(restoredActiveSet.logged.executionMode, ExecutionMode.each);

    final pairedLog = LoggedSet(10, 5, executionMode: ExecutionMode.pair);
    expect(pairedLog.volume, 100);
  });

  test('routine prescriptions carry each-side and paired equipment into the live session', () {
    final exercise = fit.allExercises.firstWhere((item) => fit.modeOf(item.id).isEmpty);
    final routineId = fit.createRoutine('Strength details');
    fit.toggleRoutineExercise(routineId, exercise.id);
    fit.setPlannedSets(routineId, exercise.id, const [
      PlannedSet(
        reps: 8,
        weightKg: 20,
        equipment: 'dumbbell',
        executionMode: ExecutionMode.each,
      ),
      PlannedSet(
        reps: 10,
        weightKg: 5,
        equipment: 'dumbbell',
        executionMode: ExecutionMode.pair,
      ),
    ]);

    fit.startRoutine(fit.routines.single);
    final sets = fit.session!.exercises.single.sets;
    expect(sets, hasLength(2));
    expect(sets[0].repsR, 8);
    expect(sets[0].executionMode, ExecutionMode.each);
    expect(sets[0].equipment, 'dumbbell');
    expect(sets[1].executionMode, ExecutionMode.pair);
    expect(sets[1].equipment, 'dumbbell');
    expect(sets[1].logged.volume, 100);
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

  test('removing a group member retains a one-exercise repeat group and undo restores it', () {
    final routineId = fit.createRoutine('Pair');
    final ids = fit.allExercises.take(2).map((exercise) => exercise.id).toList();
    for (final id in ids) {
      fit.toggleRoutineExercise(routineId, id);
    }
    fit.createRoutineExerciseGroup(routineId, ids, 'Pair', 4);

    final undo = fit.removeRoutineExercise(routineId, ids.first)!;
    expect(fit.routines.single.exerciseGroups.single.exerciseSlots, [ids[1]]);
    expect(fit.routines.single.exerciseGroups.single.rounds, 4);
    undo();
    expect(fit.routines.single.exerciseGroups, hasLength(1));
    expect(fit.routines.single.exerciseGroups.single.exerciseSlots, ids);
  });

  test('groups and sections reject duplicate exercise entries and sections can be managed', () {
    final routineId = fit.createRoutine('No duplicates');
    final ids = fit.allExercises.take(3).map((exercise) => exercise.id).toList();
    for (final id in ids) {
      fit.toggleRoutineExercise(routineId, id);
    }
    final duplicate = fit.addRoutineSlot(routineId, ids.first);
    fit.createRoutineExerciseGroup(routineId, [ids.first, duplicate, ids[1]], 'Pair', 2);
    var routine = fit.routines.single;
    expect(routine.exerciseGroups.single.exerciseSlots, [ids.first, ids[1]]);
    expect(routine.exerciseGroups.single.exerciseSlots.map(slotExercise).toSet().length, 2);

    fit.setRoutineExerciseSection(routineId, [ids.first, duplicate, ids[2]], 'Warmup');
    routine = fit.routines.single;
    expect(routine.sections.values.toSet(), {'Warmup'});
    expect(routine.sections.keys.map(slotExercise).toSet().length, routine.sections.length);

    fit.updateRoutineExerciseSection(routineId, 'Warmup', [ids[2]], 'Prep');
    routine = fit.routines.single;
    expect(routine.sections[ids[2]], 'Prep');
    expect(routine.sections.containsKey(ids.first), isFalse);
    expect(routine.sections.keys.map(slotExercise).toSet().length, routine.sections.length);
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
