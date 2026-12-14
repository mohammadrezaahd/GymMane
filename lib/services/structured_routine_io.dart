import 'dart:convert';

import '../models/exercise.dart';
import '../models/workout.dart';

/// Native routine interchange. Unlike a backup restore, only routine templates
/// and their referenced custom exercises may enter the existing library.
class RoutineBundle {
  const RoutineBundle(this.routines, this.custom);
  final List<Routine> routines;
  final List<Exercise> custom;
  int get slots => routines.fold(0, (n, r) => n + r.exerciseIds.length);
}

Map<String, dynamic> _map(Object? value) {
  if (value is! Map<String, dynamic>) throw const FormatException('Expected an object.');
  return value;
}

List<String> _strings(Object? value) {
  if (value is! List || value.any((e) => e is! String || e.trim().isEmpty)) {
    throw const FormatException('Invalid exercise identifiers.');
  }
  return value.cast<String>();
}

List<String> _references(Routine routine) => [
  ...routine.exerciseIds.map(slotExercise),
  ...routine.alts.values.expand((e) => e).map(slotExercise),
  ...routine.ladders.expand((e) => e).map(slotExercise),
];

String encodeRoutineBundle(List<Routine> routines, List<Exercise> custom) {
  final ids = routines.expand(_references).toSet();
  return const JsonEncoder.withIndent('  ').convert({
    'coahos': 'routine-bundle', 'version': 1,
    'routines': routines.map((r) => r.toJson()).toList(),
    'custom': custom.where((e) => ids.contains(e.id)).map((e) => e.toJson()).toList(),
  });
}

bool _whole(Object? value, int lo, int hi) =>
    value is num && value.isFinite && value == value.round() && value >= lo && value <= hi;
bool _bounded(Object? value, num lo, num hi) =>
    value is num && value.isFinite && value >= lo && value <= hi;

void _validateRoutine(Map<String, dynamic> j) {
  if (j['id'] is! String || j['n'] is! String || (j['n'] as String).trim().isEmpty) {
    throw const FormatException('A routine needs a name and identifier.');
  }
  final slots = _strings(j['ex']);
  final known = slots.toSet();
  if (slots.isEmpty || slots.length > 500 || known.length != slots.length) {
    throw const FormatException('A routine must have 1–500 unique exercise slots.');
  }
  for (final k in ['s', 'p', 'r', 'sec', 'notes', 'alt']) {
    if (j[k] == null) continue;
    final map = _map(j[k]);
    if (map.keys.any((id) => !known.contains(id))) {
      throw const FormatException('A target refers to an unknown exercise slot.');
    }
    for (final value in map.values) {
      if (k == 's' && !_whole(value, 1, 100) || k == 'r' && !_whole(value, 0, 600)) {
        throw const FormatException('Invalid set count or rest time.');
      }
      if (k == 'sec' || k == 'notes') {
        if (value is! String) throw const FormatException('Invalid section or note.');
      }
      if (k == 'alt') _strings(value);
      if (k == 'p') {
        if (value is! List || value.length > 100) throw const FormatException('Invalid planned sets.');
        for (final raw in value) {
          final set = _map(raw);
          for (final key in ['r', 'rm']) {
            if (set[key] != null && !_whole(set[key], 0, 999)) throw const FormatException('Invalid reps.');
          }
          if (set['rm'] != null && (set['r'] == null || (set['rm'] as num) < (set['r'] as num))) {
            throw const FormatException('Invalid rep range.');
          }
          if (set['w'] != null && !_bounded(set['w'], 0, 1000) ||
              set['km'] != null && !_bounded(set['km'], 0, 1000) ||
              set['t'] != null && !_whole(set['t'], 1, 86400) ||
              set['em'] != null && !_whole(set['em'], 0, ExecutionMode.values.length - 1) ||
              set['k'] != null && !_whole(set['k'], 0, SetKind.values.length - 1)) {
            throw const FormatException('Invalid planned load, time, or mode.');
          }
          if (set['eq'] != null && set['eq'] is! String) throw const FormatException('Invalid equipment.');
        }
      }
    }
  }
  for (final key in ['c', 'j']) {
    if (j[key] != null && _strings(j[key]).any((id) => !known.contains(id))) {
      throw const FormatException('Unknown linked exercise slot.');
    }
  }
  final assigned = <String>{};
  final groupIds = <String>{};
  for (final raw in (j['eg'] as List? ?? const [])) {
    final group = _map(raw);
    final members = _strings(group['ex']);
    final indexes = members.map(slots.indexOf).toList();
    if (group['id'] is! String || !groupIds.add(group['id'] as String) ||
        members.isEmpty || !_whole(group['r'], 1, 50) ||
        members.any((id) => !known.contains(id) || !assigned.add(id)) ||
        indexes.indexed.any((pair) => pair.$2 != indexes.first + pair.$1)) {
      throw const FormatException('Invalid or overlapping repeat groups.');
    }
  }
  for (final ladder in (j['lad'] as List? ?? const [])) {
    if (_strings(ladder).length < 2) throw const FormatException('Invalid progression ladder.');
  }
}

/// Recognize both native routine-only exports and existing native backups.
/// The caller applies only the prepared additions. No schedule, logs, settings,
/// IDs from another person's history, or existing exercises are overwritten.
RoutineBundle? prepareRoutineBundle(String raw, {
  required Exercise? Function(String) findExercise,
  required bool Function(String) routineIdInUse,
  required String seed,
}) {
  Object? decoded;
  try { decoded = jsonDecode(raw.trim()); } on FormatException { return null; }
  if (decoded is! Map<String, dynamic>) return null;
  final list = decoded['routines'];
  final marked = decoded['coahos'] == 'routine-bundle';
  final native = list is List && list.any((r) => r is Map && r.containsKey('ex'));
  if (!marked && !native) return null;
  if (marked && decoded['version'] != 1) throw const FormatException('Unsupported routine bundle version.');
  if (list is! List || list.isEmpty || list.length > 100) throw const FormatException('No supported routines in file.');

  final originals = <Routine>[];
  for (final rawRoutine in list) {
    final j = _map(rawRoutine);
    _validateRoutine(j);
    originals.add(Routine.fromJson(j));
  }
  final requiredIds = originals.expand(_references).toSet();
  final incoming = <String, Exercise>{};
  for (final rawExercise in (decoded['custom'] as List? ?? const [])) {
    final j = _map(rawExercise);
    final id = j['id'];
    if (id is! String || !requiredIds.contains(id)) continue;
    final ex = Exercise.fromJson(j);
    if (id.isEmpty || id.contains('#') || ex.name.trim().isEmpty ||
        !kMuscles.any((m) => m.id == ex.primary) || incoming.containsKey(id)) {
      throw const FormatException('Invalid or duplicate custom exercise.');
    }
    incoming[id] = ex;
  }
  final aliases = <String, String>{};
  final additions = <Exercise>[];
  final reserved = <String>{...requiredIds};
  var n = 0;
  for (final id in requiredIds) {
    final ex = incoming[id];
    final existing = findExercise(id);
    if (ex == null) {
      if (existing == null) throw FormatException('Exercise not found: $id.');
      aliases[id] = id;
      continue;
    }
    if (existing != null && jsonEncode(existing.toJson()) == jsonEncode(ex.toJson())) {
      aliases[id] = id;
      continue;
    }
    var next = id;
    if (existing != null) {
      do { next = 'cimport-$seed-${n++}'; } while (reserved.contains(next) || findExercise(next) != null);
    }
    reserved.add(next);
    aliases[id] = next;
    additions.add(Exercise.fromJson({...ex.toJson(), 'id': next}));
  }
  String remap(String slot) {
    final base = slotExercise(slot);
    final id = aliases[base];
    if (id == null) throw const FormatException('Unresolved exercise reference.');
    return id + slot.substring(base.length);
  }
  final result = <Routine>[];
  final allocated = <String>{};
  for (final original in originals) {
    String id;
    do { id = 'rimport-$seed-${n++}'; } while (allocated.contains(id) || routineIdInUse(id));
    allocated.add(id);
    final r = Routine(id, original.name, original.exerciseIds.map(remap).toList(),
      group: original.group, color: original.color,
      exerciseGroups: [for (final g in original.exerciseGroups)
        RoutineExerciseGroup(g.id, g.title, g.exerciseSlots.map(remap).toList(), rounds: g.rounds)],
      sets: original.sets.map((k, v) => MapEntry(remap(k), v)),
      plan: original.plan.map((k, v) => MapEntry(remap(k), List.of(v))),
      rest: original.rest.map((k, v) => MapEntry(remap(k), v)),
      chained: original.chained.map(remap).toSet(), jumped: original.jumped.map(remap).toSet(),
      sections: original.sections.map((k, v) => MapEntry(remap(k), v)),
      exerciseNotes: original.exerciseNotes.map((k, v) => MapEntry(remap(k), v)),
      alts: original.alts.map((k, v) => MapEntry(remap(k), v.map(remap).toList())),
      ladders: original.ladders.map((v) => v.map(remap).toList()).toList(),
    );
    result.add(r);
  }
  return RoutineBundle(result, additions);
}
