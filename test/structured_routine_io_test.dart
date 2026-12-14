import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:gymmane/models/exercise.dart';
import 'package:gymmane/models/workout.dart';
import 'package:gymmane/services/structured_routine_io.dart';
import 'package:gymmane/state/fit_state.dart';
import 'package:gymmane/services/local_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Store.instance.init();
  });
  const ex = Exercise(id: 'test-import-custom', name: 'Test squat', primary: 'quads',
    secondary: [], equipment: 'Other', difficulty: 'Beginner', art: '', steps: []);
  final source = Routine('original', 'Power', [ex.id, '${ex.id}#2'],
    sections: {ex.id: 'Squat', '${ex.id}#2': 'Squat'},
    exerciseGroups: [RoutineExerciseGroup('g', 'Repeat', [ex.id], rounds: 3)],
    plan: {ex.id: [const PlannedSet(reps: 5, weightKg: 80, executionMode: ExecutionMode.each, equipment: 'bar')],
      '${ex.id}#2': [const PlannedSet(reps: 4, weightKg: 90)]});
  test('native export and old backup import are additive, preserving groups and targets', () {
    final state = FitState();
    addTearDown(state.dispose);
    final previous = state.createRoutine('Existing');
    state.weeklyPlan[1] = previous;
    state.sessions.add(LoggedSession(DateTime(2020), 120, []));
    final before = jsonEncode(state.sessions.map((s) => s.toJson()).toList());
    final raw = jsonEncode({'routines': [source.toJson()], 'custom': [ex.toJson()], 'sessions': [], 'weeklyPlan': {'1': 'original'}});
    expect(state.addRoutineBundle(raw), 1);
    expect(state.routines.map((r) => r.name), ['Existing', 'Power']);
    expect(state.weeklyPlan[1], previous);
    expect(jsonEncode(state.sessions.map((s) => s.toJson()).toList()), before);
    final added = state.routines.last;
    expect(added.id, isNot(source.id));
    expect(added.exerciseGroups.single.rounds, 3);
    expect(added.plan[ex.id]!.single.toJson(), source.plan[ex.id]!.single.toJson());
    expect(added.sections, source.sections);
    expect(state.addRoutineBundle(state.exportRoutineBundle([added])), 1);
    expect(state.customExercises.where((e) => e.id == ex.id).length, 1);
    expect(state.routines.last.id, isNot(added.id));
  });
  test('custom ID collision remaps every repeated slot without replacing original exercise', () {
    final raw = encodeRoutineBundle([source], [ex]);
    final bundle = prepareRoutineBundle(raw, findExercise: (id) => id == ex.id ? ex.copyWith(name: 'Different') : null,
      routineIdInUse: (_) => false, seed: 'test')!;
    final id = bundle.custom.single.id;
    expect(id, isNot(ex.id));
    expect(bundle.routines.single.exerciseIds, [id, '$id#2']);
    expect(bundle.routines.single.exerciseGroups.single.exerciseSlots, [id]);
    expect(bundle.routines.single.plan[id]!.single.weightKg, 80);
  });
  test('malformed native bundle is rejected before any changes', () {
    final state = FitState();
    addTearDown(state.dispose);
    final before = state.routines.length;
    expect(() => state.addRoutineBundle(jsonEncode({'coahos':'routine-bundle','version':1,'routines':[source.toJson()]})), throwsFormatException);
    expect(state.routines.length, before);
    expect(state.customExercises, isEmpty);
  });
}
