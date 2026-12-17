import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:gymmane/models/workout.dart';
import 'package:gymmane/services/active_routine.dart';

RoutineLogTarget target(int i, String slot, {int? round, bool timed = false,
  ExecutionMode mode = ExecutionMode.normal, String? side}) => RoutineLogTarget(
    sequence: i, slot: slot, exerciseId: slot, exerciseName: slot,
    primary: 'quads', setNumber: 1, section: 'Squat',
    groupId: round == null ? null : 'g', groupTitle: round == null ? null : 'Repeat group',
    round: round, rounds: round == null ? null : 2,
    timed: timed, timedSide: side,
    plan: PlannedSet(reps: timed ? null : 5, sec: timed ? 20 : null,
      weightKg: timed ? 0 : 40, executionMode: mode),
  );

const start = 1700000000000;
ActiveRoutineRun create(List<RoutineLogTarget> targets) => ActiveRoutineRun(
  routineId: 'r', templateName: 'Power', day: DateTime(2023, 11, 14),
  startMs: start, targets: targets,
);

ActiveRoutineRun restore(ActiveRoutineRun run) => ActiveRoutineRun.fromJson(
  jsonDecode(jsonEncode(run.toJson())) as Map<String, dynamic>,
);

void complete(ActiveRoutineRun run, int from, int to) {
  run.start(start + from); run.end(start + to);
  expect(run.confirmActual(), isTrue);
}

void main() {
  test('timed each-side sequence holds for 20s, changes position for 5s, then starts right', () {
    var run = create([
      target(0, 'copenhagen', timed: true, mode: ExecutionMode.each, side: 'left'),
      target(1, 'copenhagen', timed: true, mode: ExecutionMode.each, side: 'right'),
      target(2, 'row'),
    ]);
    run.start(start);
    expect(run.endTimedIfDue(start + 19999), isFalse);
    expect(run.endTimedIfDue(start + 20000), isTrue);
    expect(run.confirmActual(at: start + 20000), isTrue);
    expect(run.current!.timedSide, 'right');
    expect(run.isSwitchingSides, isTrue);
    expect(() => run.start(start + 20001), throwsStateError);
    run = restore(run);
    expect(run.startNextSideIfDue(start + 24999), isFalse);
    expect(run.startNextSideIfDue(start + 25000), isTrue);
    expect(run.phase, RoutineRunPhase.working);
    expect(run.endTimedIfDue(start + 45000), isTrue);
    expect(run.confirmActual(at: start + 45000), isTrue);
    expect(run.phase, RoutineRunPhase.ready);
    expect(run.isSwitchingSides, isFalse);
    expect(run.current!.slot, 'row');
    expect(run.actuals.values.map((s) => s.sec), [20, 20]);
    expect(run.intervals[1].startMs - run.intervals[0].endMs, 5000);
    run.finish(start + 45000);
    final timing = run.timing!;
    expect(timing.workMs, 40000);
    expect(timing.restMs, 5000);
    final restored = LoggedSession.fromJson(run.toSession().toJson());
    expect(restored.exercises.first.sets.map((s) => s.logTarget!.timedSide), ['left', 'right']);
  });

  test('pause during side switch freezes its countdown and restores correctly', () {
    var run = create([
      target(0, 'hold', timed: true, mode: ExecutionMode.each, side: 'left'),
      target(1, 'hold', timed: true, mode: ExecutionMode.each, side: 'right'),
    ]);
    run.start(start);
    run.end(start + 20000);
    expect(run.confirmActual(), isTrue);
    run.pause(start + 22000);
    run = restore(run);
    expect(run.phaseElapsedMs(start + 30000), 2000);
    expect(run.startNextSideIfDue(start + 30000), isFalse);
    run.resume(start + 30000);
    expect(run.startNextSideIfDue(start + 32999), isFalse);
    expect(run.startNextSideIfDue(start + 33000), isTrue);
    expect(run.endTimedIfDue(start + 53000), isTrue);
    expect(run.confirmActual(), isTrue);
    expect(run.timing!.pausedMs, 8000);
    expect(run.timing!.restMs, 5000);
    expect(run.timing!.workMs, 40000);
  });

  test('pause during setup and movement survives restore without counting paused time', () {
    var run = create([target(0, 'hold', timed: true)]);
    run.pause(start + 1000);
    run = restore(run);
    expect(run.isPaused, isTrue);
    expect(run.elapsedMs(start + 9000), 1000);
    expect(() => run.start(start + 9000), throwsStateError);
    run.resume(start + 10000);
    run.start(start + 11000);
    run.pause(start + 14000);
    run = restore(run);
    expect(run.phaseElapsedMs(start + 20000), 3000);
    expect(() => run.end(start + 20000), throwsStateError);
    run.resume(start + 24000);
    run.end(start + 29000);
    expect(run.confirmActual(), isTrue);
    run = restore(run);
    final timing = run.timing!;
    expect(timing.wallMs, 29000);
    expect(timing.pausedMs, 19000);
    expect(timing.workMs, 8000);
    expect(timing.setupMs, 2000);
    expect(timing.totalMs, 10000);
    expect(run.toSession().exercises.single.sets.single.sec, 8);
    final saved = LoggedSession.fromJson(run.toSession().toJson());
    expect(saved.routineLog!.timing!.pausedMs, 19000);
    expect(saved.routineLog!.timing!.movements.single.durationMs, 8000);
  });

  test('retry restores ready without inventing a completed set or movement time', () {
    final run = create([target(0, 'hold', timed: true)]);
    run.start(start + 1000);
    run.end(start + 4000);
    run.retryReview();
    expect(run.phase, RoutineRunPhase.ready);
    expect(run.completed, 0);
    expect(run.intervals, isEmpty);
    complete(run, 6000, 10000);
    expect(run.timing!.movements.single.durationMs, 4000);
    expect(run.toSession().exercises.single.sets.single.sec, 4);
  });

  test('previous reopens a confirmed set for editing and restores skipped steps', () {
    var run = create([target(0, 'squat'), target(1, 'row')]);
    complete(run, 1000, 4000);
    run.previous();
    run = restore(run);
    expect(run.phase, RoutineRunPhase.review);
    expect(run.index, 0);
    expect(run.weight, '40.0');
    expect(run.completed, 0);
    run.reps = '7';
    expect(run.confirmActual(), isTrue);
    expect(run.actuals[0]!.reps, 7);
    expect(run.intervals.single.durationMs, 3000);
    run.skip(start + 5000);
    expect(run.phase, RoutineRunPhase.finished);
    run.previous();
    expect(run.phase, RoutineRunPhase.ready);
    expect(run.skipped, isEmpty);
    complete(run, 6000, 10000);
    expect(run.toSession().setCount, 2);
    expect(run.timing!.movements.map((m) => m.sequence), [0, 1]);
  });

  test('ordered round lights only complete when all member sets are confirmed', () {
    final rows = [
      target(0, 'squat', round: 1), target(1, 'row', round: 1),
      target(2, 'squat', round: 2), target(3, 'row', round: 2),
    ];
    final run = create(rows);
    expect(runLight(rows.take(2), run), RunLight.current);
    expect(runLight(rows.skip(2), run), RunLight.waiting);
    complete(run, 1000, 10000);
    expect(runLight(rows.take(2), run), RunLight.current);
    complete(run, 15000, 25000);
    expect(runLight(rows.take(2), run), RunLight.completed);
    expect(runLight(rows.skip(2), run), RunLight.current);
    run.skip(start + 30000);
    complete(run, 35000, 45000);
    expect(run.phase, RoutineRunPhase.finished);
    expect(runLight(rows.skip(2), run), RunLight.partial);
    final timing = run.timing!;
    expect(timing.totalMs, 45000);
    expect(timing.setupMs, 1000);
    expect(timing.workMs, 29000);
    expect(timing.restMs, 15000);
    expect(timing.closingMs, 0);
    expect(timing.restBefore(0), isNull);
    expect(timing.restBefore(1), 5000);
    expect(timing.restBefore(3), 10000);
    expect(run.toSession().routineLog!.missed.single.target.sequence, 2);
  });

  test('refresh restores ready, working, review and finished states and precise intervals', () {
    var run = create([target(0, 'row', mode: ExecutionMode.each), target(1, 'hold', timed: true)]);
    run = restore(run);
    run.start(start + 1000);
    run.reps = '8'; run.right = '6'; run.weight = '';
    run = restore(run);
    expect(run.phase, RoutineRunPhase.working);
    expect(run.phaseElapsedMs(start + 8000), 7000);
    run.end(start + 9000);
    expect(run.confirmActual(), isFalse);
    run = restore(run);
    expect(run.phase, RoutineRunPhase.review);
    expect(run.phaseElapsedMs(start + 12000), 3000);
    run.weight = '20';
    expect(run.confirmActual(), isTrue);
    run = restore(run);
    expect(run.phase, RoutineRunPhase.ready);
    expect(run.actuals[0]!.left, 8);
    expect(run.actuals[0]!.right, 6);
    run.start(start + 18000);
    run.end(start + 39550);
    expect(run.confirmActual(), isTrue);
    run = restore(run);
    expect(run.phase, RoutineRunPhase.finished);
    final session = run.toSession();
    expect(session.durationSec, 39);
    expect(session.routineLog!.timing!.workMs, 29550);
    expect(session.routineLog!.timing!.restMs, 9000);
    expect(session.exercises.last.sets.single.sec, 22);
    final reread = LoggedSession.fromJson(jsonDecode(jsonEncode(session.toJson())) as Map<String, dynamic>);
    expect(reread.routineLog!.timing!.movements.last.durationMs, 21550);
    expect(reread.routineLog!.timing!.restBefore(1), 9000);
    expect(reread.routineLog!.timing!.demo, false);
  });

  test('partial finish, setup and closing time are separate; duplicate actions are rejected', () {
    final run = create([target(0, 'squat'), target(1, 'row'), target(2, 'raise')]);
    run.start(start + 5000);
    expect(() => run.start(start + 6000), throwsStateError);
    expect(() => run.end(start + 4000), throwsStateError);
    run.end(start + 25000);
    expect(() => run.end(start + 30000), throwsStateError);
    expect(run.confirmActual(), isTrue);
    expect(run.confirmActual(), isFalse);
    run.skip(start + 35000);
    run.finish(start + 40000);
    expect(run.timing!.totalMs, 40000);
    expect(run.timing!.workMs, 20000);
    expect(run.timing!.setupMs, 5000);
    expect(run.timing!.restMs, 0);
    expect(run.timing!.closingMs, 15000);
    final session = run.toSession();
    expect(session.setCount, 1);
    expect(session.routineLog!.missed.map((m) => m.skipped), [true, false]);
    expect(() => run.start(start + 45000), throwsStateError);
  });

  test('timing model refuses unordered or overlapping movements', () {
    expect(() => RoutineRunTiming(startMs: start, endMs: start + 100,
      movements: [
        RoutineMovementTiming(0, start, start + 50),
        RoutineMovementTiming(1, start + 40, start + 80),
      ]), throwsArgumentError);
  });

  test('legacy and manual logs do not acquire fabricated timing', () {
    final s = LoggedSession(DateTime(2023, 11, 14), 600, [
      LoggedExercise('x', 'Squat', 'quads', [LoggedSet(5, 40)]),
    ], routineLog: RoutineLogDetails(day: DateTime(2023, 11, 14), templateName: 'Power'));
    final restored = LoggedSession.fromJson(s.toJson());
    expect(restored.routineLog!.timing, isNull);
  });
}
