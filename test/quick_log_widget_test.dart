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
    final log = find.byKey(const ValueKey('routine-log-scroll'));
    expect(log, findsOneWidget);
    // The first descendant Scrollable is the scroll view's own viewport.
    // The sliver and its lazy children can be offstage before scrolling.
    // Identify the root rather than querying an offstage SliverList.
    final viewport = find.descendant(of: log, matching: find.byType(Scrollable)).first;
    final row = find.byKey(const ValueKey('routine-log-set-0'));
    await tester.scrollUntilVisible(row, 180, scrollable: viewport);
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    expect(find.descendant(of: row, matching: find.text('8 reps · 20 kg')), findsOneWidget);
    expect(find.text(t.coahosCopy(CoahosCopy.useTarget)), findsNothing);
    expect(find.text(t.coahosCopy(CoahosCopy.actual)), findsNothing);
    await tester.tap(row);
    await tester.pumpAndSettle();
    final reps = find.byKey(const ValueKey('routine-log-reps'));
    final weight = find.byKey(const ValueKey('routine-log-weight'));
    expect(tester.widget<TextField>(reps).controller!.text, '8');
    expect(double.parse(tester.widget<TextField>(weight).controller!.text), 20);
    await tester.ensureVisible(weight);
    await tester.enterText(weight, '25');
    await tester.pumpAndSettle();
    // Icon buttons have a private FilledButton subclass; use their own keys.
    final apply = find.byKey(const ValueKey('routine-log-apply'));
    await tester.ensureVisible(apply);
    await tester.tap(apply);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    await tester.scrollUntilVisible(row, 180, scrollable: viewport);
    expect(find.descendant(of: row, matching: find.text('8 reps · 25 kg')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('routine-log-save')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('routine-log-confirm')));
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
