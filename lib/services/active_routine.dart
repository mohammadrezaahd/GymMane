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
  int index = 0;
  int? activeStartMs, pendingEndMs, finishedMs;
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
    final latest = pendingEndMs ?? activeStartMs ?? lastEndMs;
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

  void start(int at) {
    if (phase != RoutineRunPhase.ready || current == null) throw StateError('Not ready to start');
    activeStartMs = _checked(at);
  }

  /// Freeze the clock before validating actuals. If a value needs correction,
  /// the review time is rest, not movement time.
  void end(int at) {
    if (phase != RoutineRunPhase.working) throw StateError('No movement is running');
    pendingEndMs = _checked(at);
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
      seconds: target.timed ? ((end - start + 500) ~/ 1000).clamp(1, 86400) : null,
      weightKg: double.tryParse(weight.trim()), km: km, note: note,
    );
  }

  bool confirmActual() {
    if (phase != RoutineRunPhase.review) return false;
    final actual = proposedActual;
    if (actual == null) return false;
    final end = pendingEndMs!;
    actuals[current!.sequence] = actual;
    intervals.add(RoutineMovementTiming(current!.sequence, activeStartMs!, end));
    _advance(end);
    return true;
  }

  void _advance(int at) {
    index++;
    activeStartMs = null;
    pendingEndMs = null;
    if (index == targets.length) {
      finishedMs = at;
    } else {
      _prefill();
    }
  }

  void skip(int at) {
    if (phase != RoutineRunPhase.ready || current == null) throw StateError('End the current movement first');
    final time = _checked(at);
    skipped.add(current!.sequence);
    _advance(time);
  }

  void finish(int at) {
    if (phase != RoutineRunPhase.ready || actuals.isEmpty) throw StateError('Confirm a movement and end any active set first');
    finishedMs = _checked(at);
  }

  int elapsedMs(int at) => ((finishedMs ?? at) - startMs).clamp(0, 86400000);

  int phaseElapsedMs(int at) {
    final from = phase == RoutineRunPhase.working ? activeStartMs!
      : phase == RoutineRunPhase.review ? pendingEndMs!
      : lastEndMs;
    return ((finishedMs ?? at) - from).clamp(0, 86400000);
  }

  RoutineRunTiming? get timing => finishedMs == null || intervals.isEmpty ? null : RoutineRunTiming(
    startMs: startMs, endMs: finishedMs!, movements: intervals,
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
    if (activeStartMs != null) 'active': activeStartMs,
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
    run.pendingEndMs = (j['pending'] as num?)?.toInt();
    run.finishedMs = (j['finished'] as num?)?.toInt();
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
    var end = run.startMs;
    var seq = -1;
    for (final m in run.intervals) {
      if (m.startMs < end || m.sequence <= seq || m.endMs - run.startMs > 86400000) {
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
