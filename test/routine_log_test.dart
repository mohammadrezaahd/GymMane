import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:gymmane/models/exercise.dart';
import 'package:gymmane/models/workout.dart';
import 'package:gymmane/services/local_store.dart';
import 'package:gymmane/services/cloud/cloud_training.dart';
import 'package:gymmane/services/routine_log.dart';
import 'package:gymmane/state/fit_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

Exercise ex(String id, {String mode = ''}) => Exercise(
  id: id, name: id, primary: 'quads', secondary: const [],
  equipment: 'Barbell', difficulty: 'Beginner', art: '', steps: const [], mode: mode,
);

List<RoutineLogTarget> expand(Routine routine) => routineLogTargets(
  routine, exerciseById: (id) => ex(id, mode: id == 'rope' ? 'time' : ''),
  modeOf: (id) => id == 'rope' ? 'time' : '',
  setCount: (slot) => routine.sets[slot] ?? 3,
);

void main() {
  test('quick log prefills only complete and unambiguous prescriptions', () {
    RoutineLogTarget target(int i, PlannedSet plan, {bool timed = false}) => RoutineLogTarget(
      sequence: i, slot: 'ex', exerciseId: 'ex', exerciseName: 'Exercise', primary: 'back',
      setNumber: i + 1, plan: plan, timed: timed,
    );
    final targets = [
      target(0, const PlannedSet(reps: 8, weightKg: 20)),
      target(1, const PlannedSet(reps: 6, weightKg: 12, executionMode: ExecutionMode.each)),
      target(2, const PlannedSet(reps: 8, repsMax: 10, weightKg: 40)),
      target(3, const PlannedSet(reps: 10)),
      target(4, const PlannedSet(sec: 30, weightKg: 0), timed: true),
      target(5, const PlannedSet(weightKg: 0), timed: true),
    ];
    final values = prefillRoutineLog(targets);
    expect(values.keys, [0, 1, 4]);
    expect(values[0]!.reps, 8);
    expect(values[1]!.right, 6);
    expect(values[4]!.sec, 30);
    expect(identical(values[0]!.logTarget, targets.first), isTrue);
  });

  TestWidgetsFlutterBinding.ensureInitialized();

  test('section groups use immutable snapshot identity even with repeated or unnamed sections', () {
    final routine = Routine('r', 'Power', ['a', 'b', 'c', 'd'],
      sections: {'a': 'Warmup', 'c': 'Warmup', 'd': 'Strength'},
      plan: {for (final id in ['a', 'b', 'c', 'd'])
        id: [const PlannedSet(reps: 8, weightKg: 20)]});
    final targets = expand(routine);
    final sections = routineLogSections(targets.reversed);
    expect(sections.map((s) => s.title), ['Warmup', null, 'Strength']);
    expect(sections.map((s) => s.startSequence), [0, 1, 3]);
    expect(sections.first.targets.map((target) => target.sequence), [0, 2]);
    final entry = buildRoutineLog(routineId: routine.id, templateName: routine.name,
      day: DateTime(2021, 6, 7), targets: targets, actuals: prefillRoutineLog(targets),
      skipped: {}, sectionMetrics: {
        0: RoutineSectionMetrics(avgBpm: 120, maxBpm: 155, caloriesKcal: 42.5),
        1: RoutineSectionMetrics(caloriesKcal: 0),
        3: RoutineSectionMetrics(),
      });
    expect(entry.sectionMetrics.keys, [0, 1]);
    final restored = LoggedSession.fromJson(jsonDecode(jsonEncode(entry.toJson())) as Map<String, dynamic>);
    expect(restored.sectionMetrics[0]!.avgBpm, 120);
    expect(restored.sectionMetrics[0]!.maxBpm, 155);
    expect(restored.sectionMetrics[0]!.caloriesKcal, 42.5);
    expect(restored.sectionMetrics[1]!.avgBpm, isNull);
    expect(restored.sectionMetrics[1]!.caloriesKcal, 0);
    expect(restored.hrAvg, isNull);
    expect(restored.hrMax, isNull);
    final synced = trainingProjection({'sessions': [restored.toJson()]});
    expect((synced['sessions'] as List).single['sectionMetrics'], restored.toJson()['sectionMetrics']);
    final legacy = restored.toJson()..remove('sectionMetrics');
    expect(LoggedSession.fromJson(legacy).sectionMetrics, isEmpty);
    expect(() => buildRoutineLog(routineId: routine.id, templateName: routine.name,
      day: DateTime(2021, 6, 7), targets: targets, actuals: prefillRoutineLog(targets),
      skipped: {}, sectionMetrics: {2: RoutineSectionMetrics(avgBpm: 120)}), throwsArgumentError);
  });

  test('optional section metrics reject invalid input without inventing zeroes', () {
    expect(RoutineSectionMetrics.fromInputs('', '', '').isEmpty, isTrue);
    final partial = RoutineSectionMetrics.fromInputs('', '160', '40,5');
    expect(partial.avgBpm, isNull);
    expect(partial.maxBpm, 160);
    expect(partial.caloriesKcal, 40.5);
    expect(() => RoutineSectionMetrics.fromInputs('160', '140', ''), throwsArgumentError);
    expect(() => RoutineSectionMetrics.fromInputs('0', '', ''), throwsArgumentError);
    expect(() => RoutineSectionMetrics.fromInputs('101.5', '', ''), throwsFormatException);
    expect(() => RoutineSectionMetrics.fromInputs('', '', '-1'), throwsArgumentError);
    expect(() => RoutineSectionMetrics.fromInputs('', '', 'NaN'), throwsArgumentError);
  });

  test('ordered section, repeated occurrences, single and multi-exercise groups are independent', () {
    final routine = Routine('r', 'Power', ['rope', 'squat', 'squat#2', 'squat#3', 'raise', 'row'],
      sections: {'rope': 'Warmup', 'squat': 'Squat', 'squat#2': 'Squat', 'squat#3': 'Squat'},
      exerciseGroups: [
        RoutineExerciseGroup('g1', 'Heavy', ['squat#3'], rounds: 3),
        RoutineExerciseGroup('g2', 'Upper', ['raise', 'row'], rounds: 2),
      ],
      plan: {
        'rope': [const PlannedSet(sec: 180, weightKg: 0)],
        'squat': [const PlannedSet(reps: 7, weightKg: 70)],
        'squat#2': [const PlannedSet(reps: 6, weightKg: 80)],
        'squat#3': [const PlannedSet(reps: 4, weightKg: 80)],
        'raise': [const PlannedSet(reps: 10, weightKg: 5, executionMode: ExecutionMode.pair)],
        'row': [const PlannedSet(reps: 8, weightKg: 20, executionMode: ExecutionMode.each)],
      },
    );
    final rows = expand(routine);
    expect(rows.map((r) => r.slot), [
      'rope', 'squat', 'squat#2', 'squat#3', 'squat#3', 'squat#3', 'raise', 'row', 'raise', 'row',
    ]);
    expect(rows.map((r) => r.round), [null, null, null, 1, 2, 3, 1, 1, 2, 2]);
    expect(rows[1].plan.weightKg, 70);
    expect(rows[2].plan.weightKg, 80);
    expect(rows[3].plan.reps, 4);
    expect(rows.first.timed, isTrue);
    expect(rows.first.plan.sec, 180);
    expect(rows.last.section, isNull);
    expect(rows.last.plan.executionMode, ExecutionMode.each);
    expect(rows.map((r) => r.sequence).toSet().length, rows.length);
  });

  test('timed each-side expands both sides inside every repeat round and preserves snapshots', () {
    final routine = Routine('r', 'Speed', ['rope', 'hold', 'row'],
      exerciseGroups: [RoutineExerciseGroup('g', 'Warm-up', ['hold', 'row'], rounds: 2)],
      plan: {
        'rope': [const PlannedSet(sec: 180, weightKg: 0)],
        'hold': [const PlannedSet(sec: 20, weightKg: 0, executionMode: ExecutionMode.each)],
        'row': [const PlannedSet(reps: 8, weightKg: 20)],
      });
    final rows = expand(routine);
    expect(rows.map((r) => r.slot), ['rope', 'hold', 'hold', 'row', 'hold', 'hold', 'row']);
    expect(rows.map((r) => r.timedSide), [null, 'left', 'right', null, 'left', 'right', null]);
    expect(rows.map((r) => r.round), [null, 1, 1, 1, 2, 2, 2]);
    final actuals = prefillRoutineLog(rows);
    expect(actuals[1]!.sec, 20);
    expect(actuals[2]!.sec, 20);
    expect(actuals[1]!.reps, 0);
    expect(actuals[2]!.sided, isFalse);
    final entry = buildRoutineLog(routineId: routine.id, templateName: routine.name,
      day: DateTime(2021, 6, 7), targets: rows, actuals: actuals, skipped: {});
    final decoded = LoggedSession.fromJson(jsonDecode(jsonEncode(entry.toJson())) as Map<String, dynamic>);
    final sides = decoded.exercises.expand((e) => e.sets).where((s) => s.logTarget!.timedSide != null);
    expect(sides.map((s) => s.logTarget!.timedSide), ['left', 'right', 'left', 'right']);
    expect(sides.map((s) => s.sec), [20, 20, 20, 20]);
  });

  test('timed, each-side, pair and blank actuals are validated', () {
    final routine = Routine('r', 'Power', ['rope', 'row', 'raise', 'unknown'], plan: {
      'rope': [const PlannedSet(sec: 180, weightKg: 0)],
      'row': [const PlannedSet(reps: 8, weightKg: 20, executionMode: ExecutionMode.each)],
      'raise': [const PlannedSet(reps: 10, weightKg: 5, executionMode: ExecutionMode.pair)],
      'unknown': [const PlannedSet(reps: 8, repsMax: 10)],
    });
    final rows = expand(routine);
    expect(routineLogActual(rows[0], seconds: 0, weightKg: 0), isNull);
    final timed = routineLogActual(rows[0], seconds: 150, weightKg: 0)!;
    expect(timed.reps, 0);
    expect(timed.sec, 150);
    expect(routineLogActual(rows[1], reps: 8, weightKg: 20), isNull);
    final each = routineLogActual(rows[1], reps: 8, right: 6, weightKg: 20)!;
    expect(each.left, 8);
    expect(each.right, 6);
    expect(each.reps, 6);
    expect(each.volume, 280);
    final pair = actualFromRoutineTarget(rows[2])!;
    expect(pair.volume, 100);
    expect(actualFromRoutineTarget(rows[3]), isNull);
    expect(routineLogActual(rows[2], reps: 10, weightKg: double.nan), isNull);
    expect(routineLogActual(rows[2], reps: 10, weightKg: 5, rpe: 11), isNull);
  });

  test('partial log preserves selected day and target snapshot; only confirmed sets count', () {
    final routine = Routine('r', 'Power', ['squat', 'squat#2', 'squat#3'], plan: {
      'squat': [const PlannedSet(reps: 7, weightKg: 70)],
      'squat#2': [const PlannedSet(reps: 6, weightKg: 80)],
      'squat#3': [const PlannedSet(reps: 4, weightKg: 80)],
    });
    final rows = expand(routine);
    final day = DateTime(2020, 5, 6);
    final actual = routineLogActual(rows.first, reps: 5, weightKg: 65, note: 'Actual')!;
    final session = buildRoutineLog(
      routineId: routine.id, templateName: routine.name, day: day,
      targets: rows, actuals: {0: actual}, skipped: {1}, minutes: 120, note: 'Session note',
    );
    expect(session.day, day);
    expect(session.setCount, 1);
    expect(session.exercises.single.sets.single.weight, 65);
    expect(session.routineLog!.missed.map((m) => m.skipped), [true, false]);
    final restored = LoggedSession.fromJson(jsonDecode(jsonEncode(session.toJson())) as Map<String, dynamic>);
    routine.plan['squat'] = [const PlannedSet(reps: 20, weightKg: 100)];
    expect(restored.day, day);
    expect(restored.routineLog!.note, 'Session note');
    expect(restored.exercises.single.sets.single.logTarget!.plan.reps, 7);
    expect(restored.exercises.single.sets.single.logTarget!.plan.weightKg, 70);
    expect(restored.exercises.single.sets.single.reps, 5);
    expect(restored.routineLog!.missed.last.target.slot, 'squat#3');
    expect(() => buildRoutineLog(routineId: 'r', templateName: 'Power',
      day: DateTime.now().add(const Duration(days: 1)), targets: rows,
      actuals: {0: actual}, skipped: {}), throwsArgumentError);
    expect(() => buildRoutineLog(routineId: 'r', templateName: 'Power',
      day: day, targets: rows, actuals: {}, skipped: {}), throwsArgumentError);
  });

  test('old session JSON still restores without structured fields', () {
    final old = LoggedSession(DateTime(2020, 5, 6, 12), 3600, [
      LoggedExercise('a', 'A', 'quads', [LoggedSet(5, 40)]),
    ]);
    final restored = LoggedSession.fromJson(old.toJson());
    expect(restored.routineLog, isNull);
    expect(restored.exercises.single.sets.single.logTarget, isNull);
    expect(restored.day, DateTime(2020, 5, 6, 11));
  });

  test('native store round-trips a past log and edits replace rather than duplicate', () async {
    SharedPreferences.setMockInitialValues({});
    await Store.instance.init();
    fit.resetAllData();
    final exercise = fit.allExercises.firstWhere((e) => fit.modeOf(e.id).isEmpty);
    final id = fit.createRoutine('Power test');
    fit.toggleRoutineExercise(id, exercise.id);
    fit.setPlannedSets(id, exercise.id, const [PlannedSet(reps: 5, weightKg: 40)]);
    final routine = fit.routines.single;
    final targets = routineLogTargets(routine, exerciseById: fit.exerciseById, modeOf: fit.modeOf,
      setCount: (slot) => fit.routineSets(routine, slot));
    final day = DateTime(2021, 6, 7);
    final entry = buildRoutineLog(routineId: id, templateName: routine.name, day: day,
      targets: targets, actuals: {0: actualFromRoutineTarget(targets.first)!}, skipped: {},
      sectionMetrics: {0: RoutineSectionMetrics(avgBpm: 115, maxBpm: 145, caloriesKcal: 32)});
    expect(fit.saveStructuredWorkout(entry), isTrue);
    await pumpEventQueue();
    fit.loadFromStore();
    final loaded = fit.sessions.single;
    expect(loaded.day, day);
    expect(loaded.sectionMetrics[0]!.caloriesKcal, 32);
    expect(loaded.sectionMetrics[0]!.avgBpm, 115);
    expect(loaded.exercises.single.sets.single.logTarget!.plan.weightKg, 40);
    final target = loaded.exercises.single.sets.single.logTarget!;
    final updated = buildRoutineLog(routineId: id, templateName: routine.name, day: day,
      targets: [target], actuals: {0: routineLogActual(target, reps: 3, weightKg: 45)!},
      skipped: {}, previousAnchor: loaded.date,
      sectionMetrics: loaded.sectionMetrics);
    expect(fit.saveStructuredWorkout(updated, replacing: loaded), isTrue);
    expect(fit.sessions, hasLength(1));
    expect(fit.sessions.single.exercises.single.sets.single.reps, 3);
    expect(fit.sessions.single.sectionMetrics[0]!.maxBpm, 145);
    // Editing the most recent log updates the routine but not the saved snapshot.
    expect(fit.routines.single.plan[exercise.id]!.single.weightKg, 45);
    expect(fit.routines.single.plan[exercise.id]!.single.reps, 3);
    expect(fit.sessions.single.exercises.single.sets.single.logTarget!.plan.weightKg, 40);
    final older = buildRoutineLog(routineId: id, templateName: routine.name,
      day: DateTime(2021, 6, 6), targets: [target],
      actuals: {0: routineLogActual(target, reps: 10, weightKg: 20)!}, skipped: {});
    expect(fit.saveStructuredWorkout(older), isTrue);
    expect(fit.routines.single.plan[exercise.id]!.single.weightKg, 45);
    expect(fit.routines.single.plan[exercise.id]!.single.reps, 3);
    expect(fit.sessions, hasLength(2));
    expect(fit.saveStructuredWorkout(updated, replacing: loaded), isFalse);
    fit.resetAllData();
  });
}
