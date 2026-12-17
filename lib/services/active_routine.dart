import '../models/workout.dart';
import 'routine_log.dart';

enum RoutineRunPhase { ready, working, review, finished }

/// A single in-progress routine, independent of the legacy freestyle player.
/// All actions take an explicit timestamp, so counting is not tied to a UI
/// timer or browser visibility. Drafts round-trip through the normal store.
class ActiveRoutineRun {
  ActiveRoutineRun({
    required this.routineId,
    required this.templateName,
    required this.day,
    required this.startMs,
    required List<RoutineLogTarget> targets,
  }) : targets = List.unmodifiable(targets) {
    if (targets.isEmpty || startMs < 0 ||
        targets.indexed.any((pair) => pair.$1 != pair.$2.sequence)) {
      throw ArgumentError('Invalid workout targets');
    }
    _prefill();
  }

  final String routineId, templateName;
  final DateTime day;
  final int startMs;
  final List<RoutineLogTarget> targets;
  final Map<int, LoggedSet> actuals = {};
  final Set<int> skipped = {};
  final List<RoutineMovementTiming> intervals = [];
  final List<RoutinePauseTiming> pauses = [];
  int? pausedAtMs;
  bool get isPaused => pausedAtMs != null;
  bool get canPrevious => !isPaused && index > 0 &&
      (phase == RoutineRunPhase.ready || phase == RoutineRunPhase.finished);
  int index = 0;
  int? activeStartMs, pendingEndMs, finishedMs, switchStartMs;
  static const switchDurationMs = 5000;
  bool get isSwitchingSides => switchStartMs != null;
  bool _isSidePair(RoutineLogTarget left, RoutineLogTarget right) =>
    left.timedSide == 'left' && right.timedSide == 'right' &&
    left.slot == right.slot && left.setNumber == right.setNumber &&
    left.groupId == right.groupId && left.round == right.round;

  String reps = '', right = '', weight = '', distance = '', note = '';
  bool countReps = false;

  RoutineLogTarget? get current => index < targets.length ? targets[index] : null;
  RoutineRunPhase get phase => finishedMs != null ? RoutineRunPhase.finished
    : pendingEndMs != null ? RoutineRunPhase.review
    : activeStartMs != null ? RoutineRunPhase.working
    : RoutineRunPhase.ready;

  int get lastEndMs => intervals.isEmpty ? startMs : intervals.last.endMs;
  bool get each => current != null && !current!.timed && current!.plan.executionMode == ExecutionMode.each;
  int get completed => actuals.length;

  int _checked(int at) {
    var latest = pendingEndMs ?? activeStartMs ?? switchStartMs ?? lastEndMs;
    if (pauses.isNotEmpty && pauses.last.endMs > latest) latest = pauses.last.endMs;
    if (pausedAtMs != null && pausedAtMs! > latest) latest = pausedAtMs!;
    if (at < latest || at < startMs) {
      throw StateError('The device clock moved backwards. Correct it before continuing.');
    }
    if (at - startMs > 86400000) {
      throw StateError('This session exceeds 24 hours. Review or discard it before starting another.');
    }
    return at;
  }

  void _prefill() {
    final p = current?.plan;
    final exact = p?.reps != null && (p!.repsMax == null || p.repsMax == p.reps);
    reps = exact ? p!.reps.toString() : '';
    right = each ? reps : '';
    weight = p?.weightKg?.toString() ?? '';
    distance = p?.km?.toString() ?? '';
    note = '';
    countReps = false;
  }

  void pause(int at) {
    if (isPaused || phase == RoutineRunPhase.finished) throw StateError('Cannot pause now');
    pausedAtMs = _checked(at);
  }

  void resume(int at) {
    final start = pausedAtMs;
    if (start == null) throw StateError('Not paused');
    final end = _checked(at);
    pauses.add(RoutinePauseTiming(start, end));
    pausedAtMs = null;
  }

  /// Undo only the last advancement. A confirmed set reopens for review with
  /// its original measured interval and actual values; a skipped set is ready.
  void previous() {
    if (!canPrevious) throw StateError('No previous set available');
    finishedMs = null;
    switchStartMs = null;
    index--;
    final actual = actuals.remove(index);
    skipped.remove(index);
    _prefill();
    if (actual != null) {
      final interval = intervals.removeLast();
      activeStartMs = interval.startMs;
      pendingEndMs = interval.endMs;
      reps = (actual.left ?? actual.reps).toString();
      right = actual.right?.toString() ?? '';
      weight = actual.weight.toString();
      distance = actual.km?.toString() ?? '';
      note = actual.note;
    }
  }

  /// An accidental end can be retried without inventing a movement interval.
  void retryReview() {
    if (isPaused || phase != RoutineRunPhase.review) throw StateError('No movement to retry');
    activeStartMs = null;
    pendingEndMs = null;
  }

  int _elapsed(int from, int to) =>
      (to - from - routinePausedBetween(pauses, from, to)).clamp(0, 86400000);

  void start(int at) {
    if (isPaused || isSwitchingSides || phase != RoutineRunPhase.ready || current == null) throw StateError('Not ready to start');
    activeStartMs = _checked(at);
  }

  /// Freeze the clock before validating actuals. If a value needs correction,
  /// the review time is rest, not movement time.
  void end(int at) {
    if (isPaused || phase != RoutineRunPhase.working) throw StateError('No movement is running');
    pendingEndMs = _checked(at);
  }

  /// Changing position is rest, not movement. A delayed tick starts the
  /// second side at the observed time; it never invents elapsed work.
  bool startNextSideIfDue(int at) {
    final from = switchStartMs;
    if (from == null || isPaused || phase != RoutineRunPhase.ready ||
        _elapsed(from, at) < switchDurationMs) return false;
    _checked(at);
    switchStartMs = null;
    start(at);
    return true;
  }

  /// Automatically stop a prescribed timed movement once its active duration
  /// has elapsed. Pauses do not count; a late UI tick must not inflate the
  /// recorded movement time. An open-duration or rep-based set stays manual.
  bool endTimedIfDue(int at) {
    final target = current;
    final seconds = target?.plan.sec;
    if (isPaused || phase != RoutineRunPhase.working ||
        target?.timed != true || seconds == null || seconds <= 0 ||
        phaseElapsedMs(at) < seconds * 1000) return false;
    _checked(at);
    final start = activeStartMs!;
    var deadline = start + seconds * 1000;
    for (final pause in pauses) {
      if (pause.endMs <= start) continue;
      if (pause.startMs >= deadline) break;
      deadline += pause.endMs - (pause.startMs < start ? start : pause.startMs);
    }
    pendingEndMs = deadline;
    return true;
  }

  LoggedSet? get proposedActual {
    final target = current;
    final start = activeStartMs;
    final end = pendingEndMs;
    if (target == null || start == null || end == null) return null;
    final km = distance.trim().isEmpty ? null : double.tryParse(distance.trim());
    if (distance.trim().isNotEmpty && km == null) return null;
    return routineLogActual(target,
      reps: int.tryParse(reps.trim()),
      right: int.tryParse(right.trim()),
      seconds: target.timed ? ((_elapsed(start, end) + 500) ~/ 1000).clamp(1, 86400) : null,
      weightKg: double.tryParse(weight.trim()), km: km, note: note,
    );
  }

  bool confirmActual({int? at}) {
    if (isPaused || phase != RoutineRunPhase.review) return false;
    final actual = proposedActual;
    if (actual == null) return false;
    final end = pendingEndMs!;
    final completedTarget = current!;
    final nextTarget = index + 1 < targets.length ? targets[index + 1] : null;
    final switchSides = nextTarget != null && _isSidePair(completedTarget, nextTarget);
    final checkedAt = switchSides && at != null ? _checked(at) : null;
    actuals[completedTarget.sequence] = actual;
    intervals.add(RoutineMovementTiming(current!.sequence, activeStartMs!, end,
      pausedMs: routinePausedBetween(pauses, activeStartMs!, end)));
    final advanceAt = pauses.isNotEmpty && pauses.last.endMs > end ? pauses.last.endMs : end;
    _advance(advanceAt);
    if (switchSides) {
      switchStartMs = checkedAt != null && checkedAt > advanceAt ? checkedAt : advanceAt;
      // Preserve the explicitly entered load for the second side.
      weight = actual.weight.toString();
    }
    return true;
  }

  void _advance(int at) {
    index++;
    switchStartMs = null;
    activeStartMs = null;
    pendingEndMs = null;
    if (index == targets.length) {
      finishedMs = at;
    } else {
      _prefill();
    }
  }

  void skip(int at) {
    if (isPaused || phase != RoutineRunPhase.ready || current == null) throw StateError('End the current movement first');
    final time = _checked(at);
    skipped.add(current!.sequence);
    _advance(time);
  }

  void finish(int at) {
    if (isPaused || phase != RoutineRunPhase.ready || actuals.isEmpty) throw StateError('Confirm a movement and end any active set first');
    finishedMs = _checked(at);
    switchStartMs = null;
  }

  int elapsedMs(int at) => _elapsed(startMs, finishedMs ?? pausedAtMs ?? at);

  int phaseElapsedMs(int at) {
    final from = phase == RoutineRunPhase.working ? activeStartMs!
      : phase == RoutineRunPhase.review ? pendingEndMs!
      : switchStartMs ?? lastEndMs;
    return _elapsed(from, finishedMs ?? pausedAtMs ?? at);
  }

  RoutineRunTiming? get timing => finishedMs == null || intervals.isEmpty ? null : RoutineRunTiming(
    startMs: startMs, endMs: finishedMs!, movements: intervals, pauses: pauses,
  );

  LoggedSession toSession() {
    final measured = timing;
    if (measured == null) throw StateError('Finish at least one movement before saving');
    return buildRoutineLog(
      routineId: routineId, templateName: templateName, day: day,
      targets: targets, actuals: actuals, skipped: skipped, timing: measured,
    );
  }

  Map<String, dynamic> toJson() => {
    'routine': routineId, 'name': templateName, 'day': day.toIso8601String(), 'start': startMs,
    'targets': targets.map((t) => t.toJson()).toList(), 'index': index,
    'actuals': actuals.values.map((s) => s.toJson()).toList(),
    'skipped': skipped.toList(), 'intervals': intervals.map((t) => t.toJson()).toList(),
    if (pauses.isNotEmpty) 'pauses': pauses.map((p) => p.toJson()).toList(),
    if (pausedAtMs != null) 'pausedAt': pausedAtMs,
    if (activeStartMs != null) 'active': activeStartMs,
    if (switchStartMs != null) 'switchStart': switchStartMs,
    if (pendingEndMs != null) 'pending': pendingEndMs,
    if (finishedMs != null) 'finished': finishedMs,
    'reps': reps, 'right': right, 'weight': weight, 'distance': distance, 'note': note,
    'countReps': countReps,
  };

  factory ActiveRoutineRun.fromJson(Map<String, dynamic> j) {
    final targets = [for (final item in j['targets'] as List)
      RoutineLogTarget.fromJson((item as Map).cast<String, dynamic>())];
    final run = ActiveRoutineRun(
      routineId: j['routine'] as String, templateName: j['name'] as String,
      day: DateTime.parse(j['day'] as String), startMs: (j['start'] as num).toInt(),
      targets: targets,
    );
    run.index = (j['index'] as num).toInt();
    run.activeStartMs = (j['active'] as num?)?.toInt();
    run.switchStartMs = (j['switchStart'] as num?)?.toInt();
    run.pendingEndMs = (j['pending'] as num?)?.toInt();
    run.finishedMs = (j['finished'] as num?)?.toInt();
    run.pausedAtMs = (j['pausedAt'] as num?)?.toInt();
    run.pauses.addAll(((j['pauses'] as List?) ?? const []).map((v) =>
      RoutinePauseTiming.fromJson((v as Map).cast<String, dynamic>())));
    run.skipped.addAll((j['skipped'] as List).map((v) => (v as num).toInt()));
    run.intervals.addAll((j['intervals'] as List).map((v) =>
      RoutineMovementTiming.fromJson((v as Map).cast<String, dynamic>())));
    for (final item in j['actuals'] as List) {
      final old = LoggedSet.fromJson((item as Map).cast<String, dynamic>());
      final index = old.logTarget!.sequence;
      final target = targets[index];
      final actual = routineLogActual(target, reps: old.left ?? old.reps, right: old.right,
        seconds: old.sec, weightKg: old.weight, km: old.km, rpe: old.rpe, note: old.note);
      if (actual == null || run.actuals.containsKey(index)) throw ArgumentError('Invalid stored actual');
      run.actuals[index] = actual;
    }
    run.reps = j['reps'] as String? ?? '';
    run.right = j['right'] as String? ?? '';
    run.weight = j['weight'] as String? ?? '';
    run.distance = j['distance'] as String? ?? '';
    run.note = j['note'] as String? ?? '';
    run.countReps = j['countReps'] == true;
    if (run.index < 0 || run.index > targets.length ||
        (run.index == targets.length && run.finishedMs == null) ||
        (run.finishedMs != null && (run.activeStartMs != null || run.pendingEndMs != null)) ||
        (run.pendingEndMs != null && run.activeStartMs == null) ||
        run.actuals.keys.any((i) => i < 0 || i >= run.index || run.skipped.contains(i)) ||
        run.skipped.any((i) => i < 0 || i >= run.index) ||
        run.actuals.length + run.skipped.length != run.index ||
        run.intervals.length != run.actuals.length ||
        run.intervals.any((i) => !run.actuals.containsKey(i.sequence))) {
      throw ArgumentError('Invalid live workout draft');
    }
    final switchStart = run.switchStartMs;
    if (switchStart != null && (run.phase != RoutineRunPhase.ready ||
        run.index <= 0 || run.current == null ||
        !run._isSidePair(run.targets[run.index - 1], run.current!) ||
        !run.actuals.containsKey(run.index - 1) || switchStart < run.lastEndMs ||
        switchStart - run.startMs > 86400000 ||
        (run.pausedAtMs != null && run.pausedAtMs! < switchStart))) {
      throw ArgumentError('Invalid side-switch draft');
    }
    var pauseEnd = run.startMs;
    for (final p in run.pauses) {
      if (p.startMs < pauseEnd || p.endMs - run.startMs > 86400000) {
        throw ArgumentError('Invalid saved pause');
      }
      pauseEnd = p.endMs;
    }
    if ((run.finishedMs != null && (run.pausedAtMs != null || run.finishedMs! < pauseEnd)) ||
        (run.pausedAtMs != null && (run.pausedAtMs! < pauseEnd ||
          run.pausedAtMs! < (run.pendingEndMs ?? run.activeStartMs ?? run.lastEndMs) ||
          run.pausedAtMs! - run.startMs > 86400000))) {
      throw ArgumentError('Invalid saved pause state');
    }
    var end = run.startMs;
    var seq = -1;
    for (final m in run.intervals) {
      if (m.startMs < end || m.sequence <= seq || m.endMs - run.startMs > 86400000 ||
          m.pausedMs != routinePausedBetween(run.pauses, m.startMs, m.endMs)) {
        throw ArgumentError('Invalid saved clock');
      }
      end = m.endMs; seq = m.sequence;
    }
    if ((run.activeStartMs != null && run.activeStartMs! < end) ||
        (run.pendingEndMs != null && run.pendingEndMs! < run.activeStartMs!) ||
        (run.finishedMs != null && run.finishedMs! < end)) throw ArgumentError('Invalid saved clock');
    if (run.finishedMs != null && run.intervals.isNotEmpty) run.timing;
    return run;
  }
}

/// One status light per repeat round or standalone set; a multi-movement
/// round is complete only when ALL its member targets were actually logged.
enum RunLight { waiting, current, completed, partial, skipped }
RunLight runLight(Iterable<RoutineLogTarget> targets, ActiveRoutineRun run) {
  final ids = targets.map((t) => t.sequence).toList();
  if (ids.isEmpty) return RunLight.waiting;
  if (ids.every(run.actuals.containsKey)) return RunLight.completed;
  if (ids.every(run.skipped.contains)) return RunLight.skipped;
  if (run.phase != RoutineRunPhase.finished && ids.contains(run.current?.sequence)) return RunLight.current;
  if (ids.any(run.actuals.containsKey) || ids.any(run.skipped.contains)) return RunLight.partial;
  return RunLight.waiting;
}
