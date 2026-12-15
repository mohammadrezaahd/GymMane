import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:gymmane/models/workout.dart';
import 'package:gymmane/services/next_routine_plan.dart';
import 'package:gymmane/services/routine_log.dart';
import 'package:gymmane/state/fit_state.dart';
import 'package:gymmane/services/local_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Store.instance.init();
  });
  test('future changes affect only chosen slots, never historical targets or actuals', () {
    final state = FitState();
    addTearDown(state.dispose);
    final ex = state.allExercises.firstWhere((e) => state.modeOf(e.id).isEmpty);
    final id = state.createRoutine('Power');
    final routine = state.routineById(id)!;
    final slot2 = '${ex.id}#2';
    routine.exerciseIds.addAll([ex.id, slot2]);
    routine.plan[ex.id] = [const PlannedSet(reps: 5, weightKg: 80)];
    routine.plan[slot2] = [const PlannedSet(reps: 4, weightKg: 90)];
    routine.exerciseGroups.add(RoutineExerciseGroup('g', 'Repeat', [ex.id], rounds: 2));
    final targets = routineLogTargets(routine, exerciseById: state.exerciseById, modeOf: state.modeOf, setCount: (_) => 1);
    final actuals = {for (final target in targets) target.sequence: routineLogActual(target, reps: 6, weightKg: 82)!};
    final log = buildRoutineLog(routineId: id, templateName: 'Power', day: DateTime.now(), targets: targets, actuals: actuals, skipped: {});
    final original = jsonEncode(log.toJson());
    final seeded = NextPlanDraft(routine, log, exerciseName: (_) => ex.name,
      modeOf: state.modeOf, setCount: (_) => 1, seedFromLog: true);
    expect(seeded.value(seeded.rows.first).weightKg, 82);
    expect(seeded.value(seeded.rows.first).reps, 6);
    expect(seeded.value(seeded.rows.last).weightKg, 82);
    expect(seeded.result().changes.keys, unorderedEquals([ex.id, slot2]));
    expect(jsonEncode(log.toJson()), original);
    final draft = NextPlanDraft(routine, log, exerciseName: (_) => ex.name, modeOf: state.modeOf, setCount: (_) => 1);
    expect(draft.rows.length, 2);
    expect(draft.rows.first.actuals.length, 2);
    expect(draft.rows.first.rounds, 2);
    draft.set(draft.rows.first, const PlannedSet(reps: 5, weightKg: 85));
    expect(draft.result(keepAll: true).changes, isEmpty);
    expect(draft.changedCount, 1);
    expect(state.saveStructuredWorkout(log, nextPlan: draft.result()), isTrue);
    expect(routine.plan[ex.id]!.single.weightKg, 85);
    expect(routine.plan[slot2]!.single.weightKg, 90);
    expect(jsonEncode(state.sessions.single.toJson()), original);
    expect(targets.first.plan.weightKg, 80);
    expect(state.saveStructuredWorkout(log, nextPlan: draft.result()), isFalse);
    expect(state.sessions.length, 1);
  });

  test('latest log seeds the last compatible round; explicit next values win', () {
    final state = FitState();
    addTearDown(state.dispose);
    final ex = state.allExercises.firstWhere((e) => state.modeOf(e.id).isEmpty);
    final id = state.createRoutine('Rounds');
    final routine = state.routineById(id)!;
    routine.exerciseIds.add(ex.id);
    routine.plan[ex.id] = [const PlannedSet(reps: 8, weightKg: 20)];
    routine.exerciseGroups.add(RoutineExerciseGroup('g', 'Rounds', [ex.id], rounds: 2));
    final targets = routineLogTargets(routine, exerciseById: state.exerciseById,
      modeOf: state.modeOf, setCount: (_) => 1);
    final entry = buildRoutineLog(routineId: id, templateName: routine.name, day: DateTime.now(),
      targets: targets, actuals: {
        0: routineLogActual(targets[0], reps: 8, weightKg: 25)!,
        1: routineLogActual(targets[1], reps: 7, weightKg: 30)!,
      }, skipped: {});
    final draft = NextPlanDraft(routine, entry, exerciseName: (_) => ex.name,
      modeOf: state.modeOf, setCount: (_) => 1, seedFromLog: true);
    expect(draft.value(draft.rows.single).weightKg, 30);
    expect(draft.value(draft.rows.single).reps, 7);
    draft.set(draft.rows.single, const PlannedSet(reps: 9, weightKg: 32));
    expect(state.saveStructuredWorkout(entry, nextPlan: draft.result()), isTrue);
    expect(routine.plan[ex.id]!.single.weightKg, 32);
    final edit = buildRoutineLog(routineId: id, templateName: routine.name, day: entry.day,
      targets: targets, actuals: {
        for (final exercise in entry.exercises)
          for (final set in exercise.sets) set.logTarget!.sequence: set,
      }, skipped: {}, note: 'note only', previousAnchor: entry.date);
    expect(state.saveStructuredWorkout(edit, replacing: entry), isTrue);
    expect(routine.plan[ex.id]!.single.weightKg, 32);
    expect(routine.plan[ex.id]!.single.reps, 9);
    expect(state.sessions.single.exercises.last.sets.last.weight, 30);
  });
}
