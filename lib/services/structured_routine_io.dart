import 'dart:convert';

import 'package:sync/routine_validation.dart';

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
    validateRoutineJson(j);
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
