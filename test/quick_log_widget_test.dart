import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gymmane/l10n/coahos_copy.dart';
import 'package:gymmane/l10n/l10n.dart';
import 'package:gymmane/models/workout.dart';
import 'package:gymmane/screens/active_routine_screen.dart';
import 'package:gymmane/screens/routine_log_screen.dart';
import 'package:gymmane/services/local_store.dart';
import 'package:gymmane/state/fit_state.dart';
import 'package:gymmane/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Store.instance.init();
    fit.resetAllData();
    fit.onboarded = true;
    setAppLanguage('en');
  });
  Routine makeRoutine() {
    final exercise = fit.allExercises.firstWhere((e) => fit.modeOf(e.id).isEmpty);
    final id = fit.createRoutine('Quick log');
    fit.toggleRoutineExercise(id, exercise.id);
    fit.setPlannedSets(id, exercise.id, const [
      PlannedSet(reps: 8, weightKg: 20),
      PlannedSet(reps: 10, weightKg: 30),
    ]);
    return fit.routineById(id)!;
  }

  testWidgets('a historical log is filled, editable, and saves without a next-workout page', (tester) async {
    final routine = makeRoutine();
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(theme: AppTheme.dark,
      home: Scaffold(body: Builder(builder: (context) => TextButton(
        onPressed: () => openRoutineLogEditor(context, routine, day: DateTime(2021, 6, 7)),
        child: const Text('Open log'),
      )))));
    await tester.tap(find.text('Open log'));
    await tester.pumpAndSettle();
    final value = find.text('8 reps · 20 kg');
    // Text fields also contain Scrollables. Select the outer viewport by
    // its SliverList rather than matching every descendant of the log.
    final setList = find.descendant(of: find.byType(CustomScrollView),
      matching: find.byType(SliverList));
    expect(setList, findsOneWidget);
    final logViewport = find.ancestor(of: setList, matching: find.byType(Scrollable));
    expect(logViewport, findsOneWidget);
    await tester.scrollUntilVisible(value, 220, scrollable: logViewport);
    expect(value, findsOneWidget);
    expect(find.text('Use target'), findsNothing);
    expect(find.text('ACTUAL'), findsNothing);
    await tester.tap(value);
    await tester.pumpAndSettle();
    final fields = find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField));
    expect(tester.widget<TextField>(fields.at(0)).controller!.text, '8');
    await tester.enterText(fields.at(1), '25');
    await tester.tap(find.descendant(of: find.byType(AlertDialog),
      matching: find.widgetWithText(FilledButton, t.coahosCopy(CoahosCopy.apply))));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, t.coahosCopy(CoahosCopy.saveWorkoutLog)));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(AlertDialog),
      matching: find.widgetWithText(FilledButton, t.coahosCopy(CoahosCopy.saveLog))));
    await tester.pumpAndSettle();
    expect(fit.sessions.single.day, DateTime(2021, 6, 7));
    expect(fit.sessions.single.exercises.single.sets.map((set) => set.weight), [25, 30]);
    expect(routine.plan.values.single.map((set) => set.weightKg), [25, 30]);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('the clock owns pause and resume, while one set of numbers stays editable', (tester) async {
    final routine = makeRoutine();
    fit.structuredRoutinePlayerEnabled = true;
    addTearDown(() { fit.structuredRoutinePlayerEnabled = false; fit.resetAllData(); });
    fit.startRoutine(routine);
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(theme: AppTheme.dark,
      home: ActiveRoutineScreen(run: fit.activeRoutineRun!)));
    await tester.pump(const Duration(milliseconds: 100));
    final pause = find.byKey(const ValueKey('workout-pause-resume'));
    expect(pause, findsOneWidget);
    await tester.ensureVisible(pause);
    await tester.tap(pause);
    await tester.pump();
    expect(fit.activeRoutineRun!.isPaused, isTrue);
    expect(tester.widget<IconButton>(pause).tooltip, t.coahosCopy(CoahosCopy.resumeWorkout));
    expect(find.text(t.coahosCopy(CoahosCopy.actual)), findsNothing);
    await tester.tap(pause);
    await tester.pump();
    expect(fit.activeRoutineRun!.isPaused, isFalse);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
