import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:gymmane/config/coahos.dart';
import 'package:gymmane/models/workout.dart';
import 'package:gymmane/services/active_routine.dart';
import 'package:gymmane/services/local_store.dart';
import 'package:gymmane/state/fit_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('release preserves existing preferences and medals while award granting is off', () async {
    SharedPreferences.setMockInitialValues({});
    await Store.instance.init();
    fit.resetAllData();
    final data = fit.toJson();
    data['onboarded'] = true;
    data['gamify'] = true;
    data['awards'] = {'firstStep': '2025-01-01T12:00:00.000'};
    fit.applyBackup(data);
    expect(fit.toJson()['gamify'], true);
    expect(fit.hasAward(AwardId.firstStep), true);
    if (!coahosAwardsEnabled) {
      final before = Map.of(fit.awards);
      fit.refreshAwards();
      fit.toggleGamification();
      expect(fit.gamification, false);
      expect(fit.awards, before);
      expect(fit.pendingAwards, isEmpty);
      expect(fit.toJson()['gamify'], true);
    }
    fit.resetAllData();
  });

  test('phone player and v3 draft/history survive native-store save, reload and backup', () async {
    SharedPreferences.setMockInitialValues({});
    await Store.instance.init();
    fit.resetAllData();
    fit.structuredRoutinePlayerEnabled = true;
    addTearDown(() {
      fit.structuredRoutinePlayerEnabled = false;
      fit.resetAllData();
    });
    final exercise = fit.allExercises.firstWhere((e) => fit.modeOf(e.id).isEmpty);
    final id = fit.createRoutine('Synthetic upgrade check');
    fit.toggleRoutineExercise(id, exercise.id);
    fit.setPlannedSets(id, exercise.id, const [
      PlannedSet(reps: 5, weightKg: 40),
      PlannedSet(reps: 4, weightKg: 50),
    ]);
    fit.assignRoutineToDay(1, id);
    final r = fit.routines.single;
    fit.startRoutine(r);
    expect(fit.route, 'active-routine');
    final run = fit.activeRoutineRun!;
    final start = run.startMs;
    run.start(start + 1000);
    run.end(start + 15000);
    expect(run.confirmActual(), true);
    fit.persistNow();
    await pumpEventQueue();
    fit.loadFromStore();
    final restored = fit.activeRoutineRun!;
    expect(restored.phase, RoutineRunPhase.ready);
    expect(restored.index, 1);
    expect(restored.actuals[0]!.reps, 5);
    expect(restored.intervals.single.durationMs, 14000);
    restored.start(start + 45000);
    restored.end(start + 60000);
    restored.weight = '52.5';
    restored.reps = '6';
    expect(restored.confirmActual(), true);
    expect(fit.saveActiveRoutine(), true);
    final log = fit.sessions.single;
    expect(log.durationSec, 60);
    expect(log.routineLog!.timing!.restMs, 30000);
    expect(fit.activeRoutineRun, isNull);

    // Keep the native v1 preference key and all V3 snapshot JSON fields.
    fit.persistNow();
    await pumpEventQueue();
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey('gymmane_v1'), true);
    fit.loadFromStore();
    expect(fit.sessions.single.routineLog!.timing!.workMs, 29000);
    final previous = jsonDecode(fit.exportJson()) as Map<String, dynamic>;
    fit.applyBackup(previous);
    expect(fit.weeklyPlan[1], id);
    expect(fit.routines.single.plan[exercise.id]!.last.weightKg, 52.5);
    expect(fit.routines.single.plan[exercise.id]!.last.reps, 6);
    expect(fit.sessions.single.exercises.single.sets.last.logTarget!.plan.weightKg, 50);
    expect(fit.sessions.single.routineLog!.timing!.restMs, 30000);
    expect(fit.sessions.single.exercises.first.sets.first.logTarget!.plan.reps, 5);
  });
}
