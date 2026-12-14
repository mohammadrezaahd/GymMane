import '../models/workout.dart';

/// Use the actual sets stored under the stable routine ID, not current
/// prescriptions, name matching, or unconfirmed/skipped sets.
class RoutineProgressPoint {
  RoutineProgressPoint(this.session) {
    for (final ex in session.exercises) {
      final metric = exercises.putIfAbsent(ex.id, () => ExerciseProgress(ex.name));
      for (final s in ex.sets) {
        confirmed++;
        if (!s.counts) continue;
        sets++;
        final reps = s.sided ? s.left! + s.right! : s.reps;
        volumeKg += s.volume;
        repetitions += reps;
        metric.sets++;
        metric.reps += reps;
        metric.volumeKg += s.volume;
        if (s.weight > metric.topLoad) metric.topLoad = s.weight;
        if (s.sec != null) metric.seconds += s.sec!;
        if (s.sec == null || s.reps > 0 || s.sided) metric.repSets++;
        if (s.sec != null && s.sec! > 0) metric.timedSets++;
      }
    }
  }

  final LoggedSession session;
  DateTime get date => session.date;
  int confirmed = 0, sets = 0, repetitions = 0;
  double volumeKg = 0;
  double get minutes => session.durationSec / 60;
  double? get completion {
    final log = session.routineLog;
    if (log == null) return null;
    final total = confirmed + log.missed.length;
    return total == 0 ? null : confirmed * 100 / total;
  }
  final Map<String, ExerciseProgress> exercises = {};
}

class ExerciseProgress {
  ExerciseProgress(this.name);
  final String name;
  int sets = 0, reps = 0, seconds = 0, repSets = 0, timedSets = 0;
  double topLoad = 0, volumeKg = 0;
}

List<RoutineProgressPoint> workoutProgress(Iterable<LoggedSession> sessions) =>
  (sessions.map(RoutineProgressPoint.new).toList()
    ..sort((a, b) => a.date.compareTo(b.date)));

List<RoutineProgressPoint> routineProgress(String routineId, Iterable<LoggedSession> sessions) =>
    workoutProgress(sessions.where((s) => s.routineId == routineId));

double? progressChange(double previous, double current) =>
    previous == 0 ? null : (current - previous) / previous * 100;
