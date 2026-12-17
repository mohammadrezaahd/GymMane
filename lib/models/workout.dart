import 'route_track.dart';

enum SetKind { normal, warmup, drop, failure, restPause, cluster }

enum ExecutionMode { normal, each, pair }

ExecutionMode executionModeFrom(Object? raw) {
  final i = (raw as num?)?.toInt() ?? 0;
  return ExecutionMode.values[i.clamp(0, ExecutionMode.values.length - 1)];
}

SetKind setKindFrom(Object? raw) {
  final i = (raw as num?)?.toInt() ?? 0;
  return SetKind.values[i.clamp(0, SetKind.values.length - 1)];
}

const _rpeTable = [
  1.0, .978, .955, .939, .922, .907, .892, .878, .863, .85, .837, .824, .811, .799, .786, .774,
  .762, .751, .739, .723, .707, .694, .68, .667, .653, .64, .626, .613, .599, .586, .574,
];

double? rpePercent(int reps, double? rpe) {
  if (rpe == null || rpe < 6 || rpe > 10 || reps < 1 || reps > 12) return null;
  final i = (reps - 1) * 2 + ((10 - rpe) * 2).round();
  return i < _rpeTable.length ? _rpeTable[i] : null;
}

final Set<String> pairedDumbbells = {};

double Function(String id, double weight, DateTime day)? setLoad;

class LoggedSet {
  LoggedSet(this.reps, this.weight,
      {this.kind = SetKind.normal,
      this.rpe,
      this.sec,
      this.km,
      this.note = '',
      this.left,
      this.right,
      this.equipment,
      this.executionMode = ExecutionMode.normal,
      this.logTarget});
  final RoutineLogTarget? logTarget;
  final int reps;
  final int? left;
  final int? right;
  final String note;
  final String? equipment;
  final ExecutionMode executionMode;
  final double weight;
  final SetKind kind;
  final double? rpe;
  final int? sec;
  final double? km;

  bool get counts => kind != SetKind.warmup;
  bool get sided => left != null && right != null;
  double? get rir => rpe == null ? null : 10 - rpe!;
  double get volume =>
      counts ? (sided ? left! + right! : reps) * weight * (executionMode == ExecutionMode.pair ? 2 : 1) : 0;

  double get oneRm {
    if (!counts || reps <= 0) return 0;
    final pct = rpePercent(reps, rpe);
    return pct == null ? weight * (1 + reps / 30) : weight / pct;
  }

  Map<String, dynamic> toJson() => {
        'r': reps,
        'w': weight,
        if (sided) 'rl': left,
        if (sided) 'rr': right,
        if (kind != SetKind.normal) 'k': kind.index,
        if (rpe != null) 'e': rpe,
        if (sec != null) 't': sec,
        if (km != null) 'km': km,
        if (note.isNotEmpty) 'n': note,
        if (equipment != null && equipment!.trim().isNotEmpty) 'eq': equipment,
        if (executionMode != ExecutionMode.normal) 'em': executionMode.index,
        if (logTarget != null) 'lt': logTarget!.toJson(),
      };
  factory LoggedSet.fromJson(Map<String, dynamic> j) => LoggedSet(
        (j['r'] as num).toInt(),
        (j['w'] as num).toDouble(),
        kind: setKindFrom(j['k']),
        rpe: (j['e'] as num?)?.toDouble(),
        sec: (j['t'] as num?)?.toInt(),
        km: (j['km'] as num?)?.toDouble(),
        note: j['n'] as String? ?? '',
        left: (j['rl'] as num?)?.toInt(),
        equipment: (j['eq'] as String?)?.trim(),
        executionMode: executionModeFrom(j['em']),
        right: (j['rr'] as num?)?.toInt(),
        logTarget: j['lt'] is Map ? RoutineLogTarget.fromJson((j['lt'] as Map).cast<String, dynamic>()) : null,
      );
}

enum PrKind {
  weight,
  distance,
  time,
  reps;

  double score(LoggedSet s) => switch (this) {
        PrKind.weight => s.weight,
        PrKind.distance => s.km ?? 0,
        PrKind.time => (s.sec ?? 0).toDouble(),
        PrKind.reps => s.reps.toDouble(),
      };
}

typedef PersonalRecord = ({String id, String name, PrKind kind, double best, double oneRm});

class LoggedExercise {
  LoggedExercise(this.id, this.name, this.primary, this.sets, {this.incline, this.kcal});
  final String id;
  final String name;
  final String primary;
  final List<LoggedSet> sets;
  double? incline;
  int? kcal;
  DateTime? on;

  List<LoggedSet> get workingSets => sets.where((s) => s.counts).toList();

  double get volume {
    final load = setLoad;
    final day = on ?? DateTime.now();
    final paired = pairedDumbbells.contains(id);
    return workingSets.fold(0.0, (s, x) {
      final reps = x.sided ? x.left! + x.right! : x.reps;
      if (reps <= 0) return s;
      final kg = load == null ? x.weight : load(id, x.weight, day);
      final multiplier = x.executionMode == ExecutionMode.pair ? 2 : (x.logTarget == null && !x.sided && paired ? 2 : 1);
      return s + reps * kg * multiplier;
    });
  }
  double get topWeight {
    final w = workingSets;
    return w.isEmpty ? 0 : w.map((s) => s.weight).reduce((a, b) => a > b ? a : b);
  }

  double get bestOneRm {
    final w = workingSets;
    return w.isEmpty ? 0 : w.map((s) => s.oneRm).reduce((a, b) => a > b ? a : b);
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'n': name,
        'p': primary,
        's': sets.map((s) => s.toJson()).toList(),
        if (incline != null) 'g': incline,
        if (kcal != null) 'kc': kcal,
      };
  factory LoggedExercise.fromJson(Map<String, dynamic> j) => LoggedExercise(
        j['id'] as String,
        j['n'] as String,
        j['p'] as String,
        (j['s'] as List).map((e) => LoggedSet.fromJson(e as Map<String, dynamic>)).toList(),
        incline: (j['g'] as num?)?.toDouble(),
        kcal: (j['kc'] as num?)?.toInt(),
      );
}

/// Optional, manually entered measurements for a section of a workout.
class RoutineSectionMetrics {
  RoutineSectionMetrics({this.avgBpm, this.maxBpm, this.caloriesKcal}) {
    if ((avgBpm != null && (avgBpm! < 1 || avgBpm! > 300)) ||
        (maxBpm != null && (maxBpm! < 1 || maxBpm! > 300)) ||
        (avgBpm != null && maxBpm != null && avgBpm! > maxBpm!) ||
        (caloriesKcal != null && (!caloriesKcal!.isFinite || caloriesKcal! < 0 ||
          caloriesKcal! > 100000))) {
      throw ArgumentError('Invalid section metrics');
    }
  }

  final int? avgBpm, maxBpm;
  final double? caloriesKcal;
  bool get isEmpty => avgBpm == null && maxBpm == null && caloriesKcal == null;

  factory RoutineSectionMetrics.fromInputs(String avg, String max, String calories) {
    final a = avg.trim(), m = max.trim(), c = calories.trim().replaceAll(',', '.');
    final avgBpm = int.tryParse(a), maxBpm = int.tryParse(m);
    final kcal = double.tryParse(c);
    if ((a.isNotEmpty && avgBpm == null) || (m.isNotEmpty && maxBpm == null) ||
        (c.isNotEmpty && kcal == null)) throw const FormatException('Invalid section metrics');
    return RoutineSectionMetrics(avgBpm: avgBpm, maxBpm: maxBpm, caloriesKcal: kcal);
  }

  Map<String, dynamic> toJson() => {
    if (avgBpm != null) 'avgBpm': avgBpm,
    if (maxBpm != null) 'maxBpm': maxBpm,
    if (caloriesKcal != null) 'caloriesKcal': caloriesKcal,
  };

  factory RoutineSectionMetrics.fromJson(Map<String, dynamic> j) => RoutineSectionMetrics(
    avgBpm: (j['avgBpm'] as num?)?.toInt(),
    maxBpm: (j['maxBpm'] as num?)?.toInt(),
    caloriesKcal: (j['caloriesKcal'] as num?)?.toDouble(),
  );
}

class LoggedSession {
  LoggedSession(this.date, this.durationSec, this.exercises, {this.routineId, this.name, this.hrAvg, this.hrMax, this.sleep, this.energy, this.stars, this.strain, this.deload = false, this.route, this.routineLog,
    Map<int, RoutineSectionMetrics> sectionMetrics = const {}})
    : sectionMetrics = Map.unmodifiable(sectionMetrics) {
    for (final e in exercises) {
      e.on ??= date;
    }
  }
  final DateTime date;
  int durationSec;
  final List<LoggedExercise> exercises;
  final String? routineId;
  String? name;
  int? hrAvg;
  int? hrMax;
  int? sleep;
  int? energy;
  double? stars;
  int? strain;
  final bool deload;
  RouteTrack? route;
  final RoutineLogDetails? routineLog;
  /// Keyed by the first sequence in each section of the saved target snapshot.
  /// Kept at session level so existing cloud metadata edits preserve the field.
  final Map<int, RoutineSectionMetrics> sectionMetrics;

  DateTime get day => routineLog?.day ?? date.subtract(Duration(seconds: durationSec));
  double get volume => exercises.fold(0.0, (s, e) => s + (e..on ??= date).volume);
  int get setCount => exercises.fold(0, (s, e) => s + e.workingSets.length);

  Map<String, dynamic> toJson() => {
        'd': date.toIso8601String(),
        'dur': durationSec,
        'ex': exercises.map((e) => e.toJson()).toList(),
        if (routineId != null) 'r': routineId,
        if (name != null) 'n': name,
        if (hrAvg != null) 'hra': hrAvg,
        if (hrMax != null) 'hrm': hrMax,
        if (sleep != null) 'sl': sleep,
        if (energy != null) 'en': energy,
        if (stars != null) 'stars': stars! % 1 == 0 ? stars!.toInt() : stars,
        if (strain != null) 'strain': strain,
        if (deload) 'dl': true,
        if (route != null) 'rt': route!.toJson(),
        if (routineLog != null) 'rlg': routineLog!.toJson(),
        if (sectionMetrics.isNotEmpty) 'sectionMetrics': sectionMetrics.map(
          (key, value) => MapEntry('$key', value.toJson())),
      };
  factory LoggedSession.fromJson(Map<String, dynamic> j) => LoggedSession(
        DateTime.parse(j['d'] as String),
        (j['dur'] as num?)?.toInt() ?? 0,
        (j['ex'] as List).map((e) => LoggedExercise.fromJson(e as Map<String, dynamic>)).toList(),
        routineId: j['r'] as String?,
        name: j['n'] as String?,
        hrAvg: (j['hra'] as num?)?.toInt(),
        hrMax: (j['hrm'] as num?)?.toInt(),
        sleep: (j['sl'] as num?)?.toInt().clamp(1, 5),
        energy: (j['en'] as num?)?.toInt().clamp(1, 5),
        stars: j['stars'] is num ? (((j['stars'] as num) * 2).round() / 2).clamp(0.5, 5.0) : null,
        strain: (j['strain'] as num?)?.toInt().clamp(1, 5),
        deload: j['dl'] == true,
        route: RouteTrack.fromJson(j['rt']),
        routineLog: j['rlg'] is Map ? RoutineLogDetails.fromJson((j['rlg'] as Map).cast<String, dynamic>()) : null,
        sectionMetrics: (j['sectionMetrics'] as Map? ?? const {}).map<int, RoutineSectionMetrics>(
          (key, value) => MapEntry(int.parse(key.toString()),
            RoutineSectionMetrics.fromJson((value as Map).cast<String, dynamic>()))),
      );
}

class BodyweightEntry {
  BodyweightEntry(this.date, this.kg, {this.note = ''});
  final DateTime date;
  final double kg;
  final String note;

  Map<String, dynamic> toJson() => {'d': date.toIso8601String(), 'kg': kg, if (note.isNotEmpty) 'n': note};
  factory BodyweightEntry.fromJson(Map<String, dynamic> j) => BodyweightEntry(
      DateTime.parse(j['d'] as String), (j['kg'] as num).toDouble(),
      note: j['n'] as String? ?? '');
}

class PlannedSet {
  const PlannedSet({
    this.reps,
    this.repsMax,
    this.weightKg,
    this.equipment,
    this.executionMode = ExecutionMode.normal,
    this.kind = SetKind.normal,
    this.sec,
    this.km,
  });
  final int? reps;
  final int? repsMax;

  String? get repsLabel => reps == null ? null : (repsMax != null && repsMax! > reps! ? '$reps-$repsMax' : '$reps');
  final double? weightKg;
  final String? equipment;
  final ExecutionMode executionMode;
  final SetKind kind;
  final int? sec;
  final double? km;

  PlannedSet copyWith({
    int? reps,
    int? repsMax,
    bool clearRange = false,
    double? weightKg,
    String? equipment,
    bool clearEquipment = false,
    ExecutionMode? executionMode,
    SetKind? kind,
    int? sec,
    double? km,
    bool autoWeight = false,
  }) =>
      PlannedSet(
        reps: reps ?? this.reps,
        repsMax: clearRange ? null : (repsMax ?? this.repsMax),
        weightKg: autoWeight ? null : (weightKg ?? this.weightKg),
        equipment: clearEquipment ? null : (equipment ?? this.equipment),
        executionMode: executionMode ?? this.executionMode,
        kind: kind ?? this.kind,
        sec: sec ?? this.sec,
        km: km ?? this.km,
      );

  Map<String, dynamic> toJson() => {
        if (reps != null) 'r': reps,
        if (repsMax != null) 'rm': repsMax,
        if (weightKg != null) 'w': weightKg,
        if (equipment != null && equipment!.trim().isNotEmpty) 'eq': equipment,
        if (executionMode != ExecutionMode.normal) 'em': executionMode.index,
        if (kind != SetKind.normal) 'k': kind.index,
        if (sec != null) 't': sec,
        if (km != null) 'km': km,
      };
  factory PlannedSet.fromJson(Map<String, dynamic> j) => PlannedSet(
        reps: (j['r'] as num?)?.toInt(),
        repsMax: (j['rm'] as num?)?.toInt(),
        weightKg: (j['w'] as num?)?.toDouble(),
        equipment: (j['eq'] as String?)?.trim(),
        executionMode: executionModeFrom(j['em']),
        kind: setKindFrom(j['k']),
        sec: (j['t'] as num?)?.toInt(),
        km: (j['km'] as num?)?.toDouble(),
      );
}


/// A historical target is a snapshot, not a reference to the current routine.
/// Unique sequence numbers distinguish repeated occurrences of the same exercise.
class RoutineLogTarget {
  const RoutineLogTarget({
    required this.sequence,
    required this.slot,
    required this.exerciseId,
    required this.exerciseName,
    required this.primary,
    required this.setNumber,
    required this.plan,
    this.section,
    this.groupId,
    this.groupTitle,
    this.round,
    this.rounds,
    this.timed = false,
    this.timedSide,
    this.cardio = false,
    this.exerciseNote = '',
  });

  final int sequence, setNumber;
  final String slot, exerciseId, exerciseName, primary;
  final String? section, groupId, groupTitle;
  final int? round, rounds;
  final PlannedSet plan;
  final bool timed, cardio;
  final String? timedSide;
  final String exerciseNote;

  Map<String, dynamic> toJson() => {
    'i': sequence, 'slot': slot, 'id': exerciseId, 'n': exerciseName,
    'p': primary, 'set': setNumber, 'plan': plan.toJson(),
    if (section != null) 'section': section,
    if (groupId != null) 'group': groupId,
    if (groupTitle != null) 'groupTitle': groupTitle,
    if (round != null) 'round': round,
    if (rounds != null) 'rounds': rounds,
    if (timed) 'timed': true,
    if (timedSide != null) 'side': timedSide,
    if (cardio) 'cardio': true,
    if (exerciseNote.isNotEmpty) 'note': exerciseNote,
  };

  factory RoutineLogTarget.fromJson(Map<String, dynamic> j) => RoutineLogTarget(
    sequence: (j['i'] as num).toInt(),
    slot: j['slot'] as String,
    exerciseId: j['id'] as String,
    exerciseName: j['n'] as String,
    primary: j['p'] as String,
    setNumber: (j['set'] as num).toInt(),
    plan: PlannedSet.fromJson((j['plan'] as Map).cast<String, dynamic>()),
    section: j['section'] as String?,
    groupId: j['group'] as String?,
    groupTitle: j['groupTitle'] as String?,
    round: (j['round'] as num?)?.toInt(),
    rounds: (j['rounds'] as num?)?.toInt(),
    timed: j['timed'] == true,
    timedSide: j['side'] == 'left' || j['side'] == 'right' ? j['side'] as String : null,
    cardio: j['cardio'] == true,
    exerciseNote: j['note'] as String? ?? '',
  );
}

class RoutineLogMiss {
  const RoutineLogMiss(this.target, {required this.skipped});
  final RoutineLogTarget target;
  final bool skipped;

  Map<String, dynamic> toJson() => {'target': target.toJson(), 'skipped': skipped};
  factory RoutineLogMiss.fromJson(Map<String, dynamic> j) => RoutineLogMiss(
    RoutineLogTarget.fromJson((j['target'] as Map).cast<String, dynamic>()),
    skipped: j['skipped'] == true,
  );
}


/// A measured movement has its own wall-clock interval, independent of the
/// prescription and of the duration field used by time-based exercises.
/// Epoch milliseconds make intervals independent of timezone and UI refreshes.
class RoutineMovementTiming {
  RoutineMovementTiming(this.sequence, this.startMs, this.endMs, {this.pausedMs = 0}) {
    if (sequence < 0 || startMs < 0 || endMs < startMs ||
        pausedMs < 0 || pausedMs > endMs - startMs) {
      throw ArgumentError('Invalid movement interval');
    }
  }

  final int sequence, startMs, endMs, pausedMs;
  int get durationMs => endMs - startMs - pausedMs;

  Map<String, dynamic> toJson() => {
    'i': sequence, 'start': startMs, 'end': endMs,
    if (pausedMs > 0) 'paused': pausedMs,
  };
  factory RoutineMovementTiming.fromJson(Map<String, dynamic> j) => RoutineMovementTiming(
    (j['i'] as num).toInt(), (j['start'] as num).toInt(), (j['end'] as num).toInt(),
    pausedMs: (j['paused'] as num?)?.toInt() ?? 0,
  );
}

/// Wall-clock pause intervals are separate from work, rest, setup and closing.
class RoutinePauseTiming {
  RoutinePauseTiming(this.startMs, this.endMs) {
    if (startMs < 0 || endMs < startMs) throw ArgumentError('Invalid pause interval');
  }
  final int startMs, endMs;
  int overlap(int from, int to) {
    final start = startMs > from ? startMs : from;
    final end = endMs < to ? endMs : to;
    return end > start ? end - start : 0;
  }
  Map<String, dynamic> toJson() => {'start': startMs, 'end': endMs};
  factory RoutinePauseTiming.fromJson(Map<String, dynamic> j) =>
    RoutinePauseTiming((j['start'] as num).toInt(), (j['end'] as num).toInt());
}

int routinePausedBetween(Iterable<RoutinePauseTiming> pauses, int from, int to) =>
    pauses.fold<int>(0, (total, pause) => total + pause.overlap(from, to));

/// Snapshot of the live clock. The gap between consecutive movement intervals
/// is rest, including any time spent entering actuals. Setup and closing time
/// are explicitly separate, so work + rest + setup + closing = session duration.
class RoutineRunTiming {
  RoutineRunTiming({required this.startMs, required this.endMs,
    required List<RoutineMovementTiming> movements, this.demo = false,
    List<RoutinePauseTiming> pauses = const []})
    : movements = List.unmodifiable(movements), pauses = List.unmodifiable(pauses) {
    if (startMs < 0 || endMs < startMs || endMs - startMs > 86400000 || movements.isEmpty) {
      throw ArgumentError('Invalid session interval');
    }
    var pauseEnd = startMs;
    for (final pause in this.pauses) {
      if (pause.startMs < pauseEnd || pause.endMs > endMs) {
        throw ArgumentError('Pause intervals must be ordered and within the session');
      }
      pauseEnd = pause.endMs;
    }
    var previousEnd = startMs;
    var previousSequence = -1;
    for (final m in this.movements) {
      if (m.sequence <= previousSequence || m.startMs < previousEnd || m.endMs > endMs ||
          m.pausedMs != routinePausedBetween(this.pauses, m.startMs, m.endMs)) {
        throw ArgumentError('Movement intervals must be ordered and non-overlapping');
      }
      previousEnd = m.endMs;
      previousSequence = m.sequence;
    }
  }

  final int startMs, endMs;
  final List<RoutineMovementTiming> movements;
  final List<RoutinePauseTiming> pauses;
  final bool demo;

  int get wallMs => endMs - startMs;
  int get pausedMs => routinePausedBetween(pauses, startMs, endMs);
  int get totalMs => wallMs - pausedMs;
  int get workMs => movements.fold<int>(0, (n, m) => n + m.durationMs);
  int _elapsed(int from, int to) => to - from - routinePausedBetween(pauses, from, to);
  int get setupMs => _elapsed(startMs, movements.first.startMs);
  int get closingMs => _elapsed(movements.last.endMs, endMs);
  int get restMs => totalMs - workMs - setupMs - closingMs;

  RoutineMovementTiming? movement(int sequence) =>
    movements.where((m) => m.sequence == sequence).firstOrNull;

  int? restBefore(int sequence) {
    for (var i = 0; i < movements.length; i++) {
      if (movements[i].sequence == sequence) {
        return i == 0 ? null : _elapsed(movements[i - 1].endMs, movements[i].startMs);
      }
    }
    return null;
  }

  Map<String, dynamic> toJson() => {
    'start': startMs, 'end': endMs,
    'moves': movements.map((m) => m.toJson()).toList(),
    if (pauses.isNotEmpty) 'pauses': pauses.map((p) => p.toJson()).toList(),
    if (demo) 'demo': true,
  };
  factory RoutineRunTiming.fromJson(Map<String, dynamic> j) => RoutineRunTiming(
    startMs: (j['start'] as num).toInt(),
    endMs: (j['end'] as num).toInt(),
    movements: [for (final item in j['moves'] as List)
      RoutineMovementTiming.fromJson((item as Map).cast<String, dynamic>())],
    pauses: [for (final item in (j['pauses'] as List?) ?? const [])
      RoutinePauseTiming.fromJson((item as Map).cast<String, dynamic>())],
    demo: j['demo'] == true,
  );
}

/// Date-only manual logs do not imply an exact workout time. Completed actuals
/// are kept in the existing LoggedExercise/LoggedSet list; only missed targets
/// are stored here. This keeps statistics and history on one source of truth.
class RoutineLogDetails {
  RoutineLogDetails({required DateTime day, required this.templateName,
    this.note = '', List<RoutineLogMiss> missed = const [], this.timing})
    : day = DateTime(day.year, day.month, day.day),
      missed = List.unmodifiable(missed);

  final DateTime day;
  final String templateName, note;
  final List<RoutineLogMiss> missed;
  final RoutineRunTiming? timing;

  Map<String, dynamic> toJson() => {
    'day': day.toIso8601String(), 'name': templateName,
    if (note.isNotEmpty) 'note': note,
    if (missed.isNotEmpty) 'missed': missed.map((m) => m.toJson()).toList(),
    if (timing != null) 'timing': timing!.toJson(),
  };
  factory RoutineLogDetails.fromJson(Map<String, dynamic> j) => RoutineLogDetails(
    day: DateTime.parse(j['day'] as String),
    templateName: j['name'] as String? ?? '',
    note: j['note'] as String? ?? '',
    timing: j['timing'] is Map ? RoutineRunTiming.fromJson((j['timing'] as Map).cast<String, dynamic>()) : null,
    missed: [for (final item in (j['missed'] as List?) ?? const [])
      RoutineLogMiss.fromJson((item as Map).cast<String, dynamic>())],
  );
}

class SavedPlan {
  SavedPlan(this.id, this.name, this.week, this.extras, {this.multi = false});
  final String id;
  String name;
  final Map<int, String> week;
  final Map<int, List<String>> extras;
  final bool multi;

  bool uses(String routineId) => week.containsValue(routineId) || extras.values.any((ids) => ids.contains(routineId));

  void drop(String routineId) {
    week.removeWhere((_, v) => v == routineId);
    for (final ids in extras.values) {
      ids.remove(routineId);
    }
    for (final day in [...extras.keys]) {
      final ids = extras[day]!;
      if (week[day] == null && ids.isNotEmpty) week[day] = ids.removeAt(0);
      if (ids.isEmpty) extras.remove(day);
    }
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'n': name,
        'w': week.map((k, v) => MapEntry('$k', v)),
        if (extras.isNotEmpty) 'x': extras.map((k, v) => MapEntry('$k', v)),
        if (multi) 'm': true,
      };
  factory SavedPlan.fromJson(Map<String, dynamic> j) => SavedPlan(
        j['id'] as String,
        j['n'] as String? ?? '',
        ((j['w'] as Map?) ?? const {}).map((k, v) => MapEntry(int.parse(k as String), v as String)),
        ((j['x'] as Map?) ?? const {})
            .map((k, v) => MapEntry(int.parse(k as String), (v as List).cast<String>().toList())),
        multi: j['m'] as bool? ?? false,
      );
}

String slotExercise(String slot) {
  final i = slot.indexOf('#');
  return i < 0 ? slot : slot.substring(0, i);
}

class RoutineExerciseGroup {
  RoutineExerciseGroup(this.id, this.title, this.exerciseSlots, {this.rounds = 3});

  final String id;
  String title;
  final List<String> exerciseSlots;
  int rounds;

  RoutineExerciseGroup copy() => RoutineExerciseGroup(id, title, [...exerciseSlots], rounds: rounds);

  Map<String, dynamic> toJson() => {
        'id': id,
        'n': title,
        'ex': exerciseSlots,
        'r': rounds,
      };

  factory RoutineExerciseGroup.fromJson(Map<String, dynamic> j) => RoutineExerciseGroup(
        j['id'] as String? ?? 'group-${DateTime.now().microsecondsSinceEpoch}',
        j['n'] as String? ?? '',
        ((j['ex'] as List?) ?? const []).whereType<String>().toList(),
        rounds: ((j['r'] as num?)?.toInt() ?? 3).clamp(1, 50),
      );
}

class Routine {
  Routine(this.id, this.name, this.exerciseIds,
      {List<RoutineExerciseGroup>? exerciseGroups,
      Map<String, int>? sets,
      Set<String>? chained,
      Set<String>? jumped,
      Map<String, List<PlannedSet>>? plan,
      Map<String, int>? rest,
      List<List<String>>? ladders,
      Map<String, List<String>>? alts,
      Map<String, String>? exerciseNotes,
      Map<String, String>? sections,
      this.group = '',
      this.color = -1,
      this.archived = false})
      : exerciseGroups = exerciseGroups ?? [],
        sets = sets ?? {},
        chained = chained ?? {},
        jumped = jumped ?? {},
        plan = plan ?? {},
        rest = rest ?? {},
        ladders = ladders ?? [],
        alts = alts ?? {},
        exerciseNotes = exerciseNotes ?? {},
        sections = sections ?? {};
  final String id;
  String name;
  String group;
  int color;
  bool archived;
  final List<String> exerciseIds;
  final List<RoutineExerciseGroup> exerciseGroups;
  final Map<String, int> sets;
  final Set<String> chained;
  final Set<String> jumped;
  final Map<String, List<PlannedSet>> plan;
  final Map<String, int> rest;
  final List<List<String>> ladders;
  final Map<String, List<String>> alts;
  final Map<String, String> exerciseNotes;
  /// Display-only section assignment for each exercise slot.
  final Map<String, String> sections;

  List<String> slotsOf(String exId) => [for (final s in exerciseIds) if (slotExercise(s) == exId) s];

  bool hasExercise(String exId) => exerciseIds.any((s) => slotExercise(s) == exId);

  String freeSlot(String exId) {
    if (!exerciseIds.contains(exId)) return exId;
    var n = 2;
    while (exerciseIds.contains('$exId#$n')) {
      n++;
    }
    return '$exId#$n';
  }

  ({int n, int of}) repeatOf(String slot) {
    final same = slotsOf(slotExercise(slot));
    return (n: same.indexOf(slot) + 1, of: same.length);
  }

  void dropSlot(String slot) {
    exerciseIds.remove(slot);
    for (final group in [...exerciseGroups]) {
      group.exerciseSlots.remove(slot);
      if (group.exerciseSlots.isEmpty) exerciseGroups.remove(group);
    }
    sets.remove(slot);
    plan.remove(slot);
    rest.remove(slot);
    chained.remove(slot);
    jumped.remove(slot);
    alts.remove(slot);
    exerciseNotes.remove(slot);
    sections.remove(slot);
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'n': name,
        if (ladders.isNotEmpty) 'lad': ladders,
        if (alts.isNotEmpty) 'alt': alts,
        'ex': exerciseIds,
        if (exerciseGroups.isNotEmpty) 'eg': exerciseGroups.map((g) => g.toJson()).toList(),
        if (exerciseNotes.isNotEmpty) 'notes': exerciseNotes,
        if (sections.isNotEmpty) 'sec': sections,
        if (rest.isNotEmpty) 'r': rest,
        if (sets.isNotEmpty) 's': sets,
        if (chained.isNotEmpty) 'c': chained.toList(),
        if (jumped.isNotEmpty) 'j': jumped.toList(),
        if (group.isNotEmpty) 'g': group,
        if (color >= 0) 'k': color,
        if (archived) 'a': true,
        if (plan.isNotEmpty)
          'p': plan.map((k, v) => MapEntry(k, v.map((s) => s.toJson()).toList())),
      };
  static List<String> _uniqueSlots(Iterable<String> raw) {
    final out = <String>[];
    for (final s in raw) {
      if (s.isEmpty) continue;
      if (!out.contains(s)) {
        out.add(s);
        continue;
      }
      final base = slotExercise(s);
      var n = 2;
      while (out.contains('$base#$n')) {
        n++;
      }
      out.add('$base#$n');
    }
    return out;
  }

  static List<RoutineExerciseGroup> _readExerciseGroups(List? raw, List<String> slots) {
    final available = slots.toSet();
    final assigned = <String>{};
    final groups = <RoutineExerciseGroup>[];
    for (final item in raw ?? const []) {
      if (item is! Map) continue;
      final group = RoutineExerciseGroup.fromJson(item.cast<String, dynamic>());
      group.exerciseSlots.removeWhere((slot) =>
          !available.contains(slot) ||
          !assigned.add(slot));
      if (group.exerciseSlots.isNotEmpty) groups.add(group);
    }
    return groups;
  }

  factory Routine.fromJson(Map<String, dynamic> j) => Routine(
        j['id'] as String,
        j['n'] as String,
        _uniqueSlots(((j['ex'] as List?) ?? []).whereType<String>()),
        exerciseGroups: _readExerciseGroups(
          j['eg'] as List?,
          _uniqueSlots(((j['ex'] as List?) ?? []).whereType<String>()),
        ),
        sets: ((j['s'] as Map?) ?? const {})
            .map((k, v) => MapEntry(k as String, (v as num).toInt())),
        chained: ((j['c'] as List?) ?? const []).cast<String>().toSet(),
        jumped: ((j['j'] as List?) ?? const []).cast<String>().toSet(),
        plan: ((j['p'] as Map?) ?? const {}).map((k, v) => MapEntry(
              k as String,
              (v as List).map((s) => PlannedSet.fromJson((s as Map).cast<String, dynamic>())).toList(),
            )),
        rest: ((j['r'] as Map?) ?? const {})
            .map((k, v) => MapEntry(k as String, ((v as num).toInt()).clamp(0, 600))),
        ladders: [
          for (final l in (j['lad'] as List?) ?? const [])
            if (l is List && l.length > 1) l.cast<String>().toList(),
        ],
        alts: {
          for (final e in ((j['alt'] as Map?) ?? const {}).entries)
            if (e.value is List && (e.value as List).isNotEmpty) e.key as String: (e.value as List).cast<String>().toList(),
        },
        exerciseNotes: {
          for (final e in ((j['notes'] as Map?) ?? const {}).entries)
            if (e.key is String && e.value is String && (e.value as String).trim().isNotEmpty)
              e.key as String: (e.value as String).trim(),
        },
        sections: {
          for (final e in ((j['sec'] as Map?) ?? const {}).entries)
            if (e.key is String && e.value is String && (e.value as String).trim().isNotEmpty)
              e.key as String: (e.value as String).trim(),
        },
        group: (j['g'] as String?) ?? '',
        color: (j['k'] as num?)?.toInt() ?? -1,
        archived: j['a'] == true,
      );
}

class MonthRecap {
  const MonthRecap({
    required this.month,
    required this.workouts,
    required this.days,
    required this.seconds,
    required this.longest,
    required this.sets,
    required this.volumeKg,
    required this.topExercise,
    required this.topExerciseKg,
    required this.heat,
    required this.topMuscle,
    required this.topMuscleSets,
    required this.records,
    required this.favDay,
    required this.usualStart,
    required this.weekdays,
    required this.lift,
    required this.sessionMinutes,
    required this.topLifts,
    required this.exerciseIds,
  });

  final DateTime month;
  final int workouts;
  final Set<int> days;
  final int seconds;
  final LoggedSession? longest;
  final int sets;
  final double volumeKg;
  final String? topExercise;
  final double topExerciseKg;
  final Map<String, double> heat;
  final String? topMuscle;
  final int topMuscleSets;
  final List<({String id, double kg})> records;
  final int? favDay;
  final int? usualStart;
  final List<int> weekdays;
  final ({String id, int sets, int times, double bestKg, double volumeKg})? lift;
  final List<int> sessionMinutes;
  final List<({String id, int sets})> topLifts;
  final List<String> exerciseIds;

  int get avgMinutes => workouts == 0 ? 0 : seconds ~/ 60 ~/ workouts;

  bool get empty => workouts == 0;
}

enum TrendKind { oneRm, top, reps, volume, sets, time, distance }
