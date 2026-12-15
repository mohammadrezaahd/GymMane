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

  testWidgets('multiple sections collapse, retain draft measurements and persist independently', (tester) async {
    final routine = makeRoutine();
    final first = routine.exerciseIds.single;
    final second = fit.allExercises.firstWhere((e) => e.id != first && fit.modeOf(e.id).isEmpty);
    fit.toggleRoutineExercise(routine.id, second.id);
    fit.setPlannedSets(routine.id, second.id, const [PlannedSet(reps: 6, weightKg: 15)]);
    routine.sections[first] = 'Warmup';
    routine.sections[second.id] = 'Strength';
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
    final viewport = find.descendant(of: log, matching: find.byType(Scrollable)).first;
    final header = find.byKey(const ValueKey('routine-log-section-0'));
    final row = find.byKey(const ValueKey('routine-log-set-0'));
    final avg = find.byKey(const ValueKey('routine-log-metric-avg-0'));
    final max = find.byKey(const ValueKey('routine-log-metric-max-0'));
    final calories = find.byKey(const ValueKey('routine-log-metric-calories-0'));

    await tester.scrollUntilVisible(header, 180, scrollable: viewport);
    await tester.ensureVisible(header);
    expect(row, findsNothing);
    await tester.tap(header);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(avg, 180, scrollable: viewport);
    await tester.ensureVisible(avg);
    await tester.enterText(avg, '124');
    await tester.ensureVisible(max);
    await tester.enterText(max, '156');
    await tester.ensureVisible(calories);
    await tester.enterText(calories, '45.5');
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(header, -180, scrollable: viewport);
    await tester.ensureVisible(header);
    await tester.tap(header);
    await tester.pumpAndSettle();
    expect(row, findsNothing);
    await tester.tap(header);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(avg, 180, scrollable: viewport);
    expect(tester.widget<TextField>(avg).controller!.text, '124');
    expect(tester.widget<TextField>(calories).controller!.text, '45.5');
    await tester.scrollUntilVisible(header, -180, scrollable: viewport);
    await tester.ensureVisible(header);
    await tester.tap(header);
    await tester.pumpAndSettle();

    final secondHeader = find.byKey(const ValueKey('routine-log-section-2'));
    await tester.scrollUntilVisible(secondHeader, 180, scrollable: viewport);
    await tester.ensureVisible(secondHeader);
    await tester.tap(secondHeader);
    await tester.pumpAndSettle();
    final secondMax = find.byKey(const ValueKey('routine-log-metric-max-2'));
    await tester.scrollUntilVisible(secondMax, 180, scrollable: viewport);
    await tester.ensureVisible(secondMax);
    expect(tester.widget<TextField>(secondMax).controller!.text, isEmpty);
    await tester.enterText(secondMax, '170');
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('routine-log-save')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('routine-log-confirm')));
    await tester.pumpAndSettle();
    final saved = fit.sessions.single;
    expect(saved.sectionMetrics[0]!.avgBpm, 124);
    expect(saved.sectionMetrics[0]!.maxBpm, 156);
    expect(saved.sectionMetrics[0]!.caloriesKcal, 45.5);
    expect(saved.sectionMetrics[2]!.avgBpm, isNull);
    expect(saved.sectionMetrics[2]!.maxBpm, 170);
    expect(saved.sectionMetrics[2]!.caloriesKcal, isNull);
    expect(saved.setCount, 3);
    await tester.pumpWidget(MaterialApp(theme: AppTheme.dark,
      home: Scaffold(body: StructuredWorkoutView(session: saved))));
    await tester.pumpAndSettle();
    final detail = find.byKey(const ValueKey('routine-log-detail-scroll'));
    final detailViewport = find.descendant(of: detail, matching: find.byType(Scrollable)).first;
    final detailHeader = find.byKey(const ValueKey('routine-detail-section-0'));
    await tester.scrollUntilVisible(detailHeader, 180, scrollable: detailViewport);
    await tester.ensureVisible(detailHeader);
    expect(find.byKey(const ValueKey('routine-detail-set-0')), findsNothing);
    await tester.tap(detailHeader);
    await tester.pumpAndSettle();
    final value = find.text('45.5');
    await tester.scrollUntilVisible(value, 180, scrollable: detailViewport);
    expect(value, findsOneWidget);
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
