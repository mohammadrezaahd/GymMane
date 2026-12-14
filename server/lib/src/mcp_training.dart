import 'dart:convert';
import 'dart:math';

import 'package:sync/routine_validation.dart';

import 'mcp_catalog.g.dart';
import 'state_store.dart';

typedef Json = Map<String, dynamic>;
typedef Schema = Map<String, Object?>;

const trainingRead = 'training:read';
const trainingWrite = 'training:write';
const _muscles = {'chest', 'shoulders', 'biceps', 'abdomen', 'obliques',
  'quads', 'forearm', 'trapezius', 'back', 'lowerback', 'triceps',
  'glutes', 'hamstrings', 'calves'};
const _equipment = ['Barbell', 'Dumbbell', 'Cable', 'Machine', 'Bodyweight',
  'Weighted', 'Band', 'Kettlebell', 'Rings', 'Other'];

class TrainingError implements Exception {
  const TrainingError(this.message);
  final String message;
}

Never _bad(String message) => throw TrainingError(message);
Json _object(Object? v, String field) {
  if (v is! Map<String, dynamic>) _bad(field + ' must be an object.');
  return v;
}
List<dynamic> _array(Object? v, String field, {int max = 500}) {
  if (v is! List || v.length > max) _bad(field + ' must be a bounded list.');
  return v;
}
String _text(Object? v, String field, {int max = 500, bool empty = false}) {
  if (v is! String || v.length > max || (!empty && v.trim().isEmpty)) {
    _bad(field + ' must be a valid string.');
  }
  return v.trim();
}
int _integer(Object? v, String field, int min, int max) {
  if (v is! num || !v.isFinite || v != v.round() || v < min || v > max) {
    _bad(field + ' is outside its integer range.');
  }
  return v.toInt();
}
num _number(Object? v, String field, num min, num max) {
  if (v is! num || !v.isFinite || v < min || v > max) {
    _bad(field + ' is outside its numeric range.');
  }
  return v;
}
void _keys(Json j, Set<String> allowed) {
  for (final k in j.keys) {
    if (!allowed.contains(k)) _bad('Unknown field: ' + k);
  }
}
String _id(String prefix) {
  final random = Random.secure();
  return prefix + List.generate(16, (_) => random.nextInt(256)
      .toRadixString(16).padLeft(2, '0')).join();
}
String _base(String slot) => slot.split('#').first;
List<Json> _rows(Json state, String key) {
  final list = state[key] ?? <dynamic>[];
  return _array(list, key, max: 1000000).map((e) => _object(e, key)).toList();
}
Json _find(List<Json> rows, String id, {String key = 'id'}) {
  final matches = rows.where((r) => r[key] == id).toList();
  if (matches.length != 1) _bad('No unique record for ' + id + '.');
  return matches.single;
}

Schema _str(String description, {List<String>? values}) => {
  'type': 'string', 'description': description, if (values != null) 'enum': values
};
Schema _int(String description, int min, int max) =>
  {'type': 'integer', 'description': description, 'minimum': min, 'maximum': max};
Schema _num(String description, num min, num max) =>
  {'type': 'number', 'description': description, 'minimum': min, 'maximum': max};
Schema _list(Schema item, {int max = 500}) =>
  {'type': 'array', 'items': item, 'maxItems': max};
Schema _map(Schema value) => {'type': 'object', 'additionalProperties': value};
Schema _schema(Map<String, Object?> fields, [List<String> required = const []]) =>
  {'type': 'object', 'properties': fields, 'required': required, 'additionalProperties': false};
const _bool = {'type': 'boolean'};
final _slot = _str('Exercise ID, or ID#2, ID#3 for repeated occurrences.');
final _set = _schema({
  'r': _int('Reps', 0, 999), 'rm': _int('Maximum reps', 0, 999),
  'w': _num('Load in kg; omit for unspecified planned load', 0, 1000),
  'eq': _str('Actual equipment, e.g. DB or med ball'),
  'em': _int('Execution mode: 0 normal, 1 each, 2 pair', 0, 2),
  'k': _int('Set kind: 0 normal, 1 warmup, 2 drop, 3 failure, 4 rest-pause, 5 cluster', 0, 5),
  't': _int('Seconds', 1, 86400), 'km': _num('Distance in km', 0, 1000),
});
final _loggedSet = _schema({
  ...(Map<String, Object?>.from(_set['properties']! as Map)..remove('rm')),
  'rl': _int('Actual left reps', 0, 999), 'rr': _int('Actual right reps', 0, 999),
  'e': _num('Actual RPE', 0, 10), 'n': _str('Set note'),
}, ['r', 'w']);
final _exerciseFields = <String, Object?>{
  'n': _str('Exercise name'), 'p': _str('Primary muscle', values: _muscles.toList()),
  'e': _str('Equipment category'), 'd': _str('Difficulty', values: ['Beginner','Intermediate','Advanced']),
  's': _list(_str('Secondary muscle', values: _muscles.toList()), max: 14),
  'st': _list(_str('Instruction'), max: 50),
  'k': _str('Mode', values: ['', 'cardio', 'time']),
  'a': _list(_str('Alias'), max: 50),
  'ty': _str('Kind', values: ['', 'strength','calisthenics','cardio','stretch','sport']),
};
final _routineFields = <String, Object?>{
  'n': _str('Routine name'), 'ex': _list(_slot),
  'p': _map(_list(_set, max: 100)),
  's': _map(_int('Number of sets', 1, 100)),
  'r': _map(_int('Rest seconds', 0, 600)),
  'sec': _map(_str('Section title')),
  'notes': _map(_str('Exercise note')),
  'eg': _list(_schema({'id': _str('Unique group ID'), 'n': _str('Group title'),
    'ex': _list(_slot), 'r': _int('Rounds', 1, 50)}, ['id','ex','r'])),
  'c': _list(_slot), 'j': _list(_slot),
  'alt': _map(_list(_slot)), 'lad': _list(_list(_slot)),
  'g': _str('Routine folder'), 'k': _int('Color', -1, 4294967295),
};
final _programFields = <String, Object?>{
  'n': _str('Program name'), 'w': _map(_str('Routine ID by weekday 1=Monday to 7=Sunday')),
  'x': _map(_list(_str('Additional routine IDs by weekday'), max: 20)),
  'm': _bool,
};
final _workoutFields = <String, Object?>{
  'd': _str('Actual local end timestamp YYYY-MM-DDTHH:mm:ss, not an invented time'),
  'dur': _int('Actual duration in seconds; 0 only if unknown', 0, 86400),
  'n': _str('Workout name'), 'r': _str('Routine ID (optional; does not change planned targets)'),
  'ex': _list(_schema({
    'id': _str('Existing exercise ID'), 's': _list(_loggedSet, max: 100),
  }, ['id','s']), max: 500),
};
final _structuredActual = _schema({
  'i': _int('Exact target sequence from get_routine_targets or the historical snapshot', 0, 4999),
  'w': _num('Actual kg, explicitly confirmed; 0 for no external load', 0, 1000),
  'r': _int('Actual reps, or actual left reps for each-side mode', 0, 999),
  'rr': _int('Actual right reps for each-side mode', 0, 999),
  't': _int('Actual seconds for timed targets', 1, 86400),
  'km': _num('Actual distance for cardio targets', 0, 1000),
  'e': _num('Actual RPE if recorded', 1, 10),
  'n': _str('Actual set note'),
}, ['i','w']);
final _structuredFields = <String,Object?>{
  'actuals': _list(_structuredActual,max:5000),
  'skipped': _list(_int('Explicitly skipped target sequence',0,4999),max:5000),
  'minutes': _int('Actual total duration in minutes, omit if unknown',0,1440),
  'note': _str('Workout note'),
};
final _revision = _int('Revision returned by a read tool. On conflict, re-read; do not overwrite.', 0, 9007199254740991);
final _page = <String, Object?>{
  'limit': _int('Maximum records (default 30)', 1, 100),
  'offset': _int('Skip records (default 0)', 0, 1000000),
};
final _dates = <String, Object?>{
  'from': _str('Inclusive local calendar date YYYY-MM-DD'),
  'to': _str('Inclusive local calendar date YYYY-MM-DD'),
};

Json _tool(String name, String description, Schema schema,
    {bool write = false, bool destructive = false}) {
  final security = [{'type': 'oauth2', 'scopes': [write ? trainingWrite : trainingRead]}];
  return {
    'name': name, 'description': description, 'inputSchema': schema,
    'annotations': {'readOnlyHint': !write, 'destructiveHint': destructive,
      'idempotentHint': !write, 'openWorldHint': false},
    'securitySchemes': security, '_meta': {'securitySchemes': security},
  };
}
Json _mutation(String name, String desc, Map<String, Object?> fields,
    List<String> required, {bool destructive = false}) =>
  _tool(name, desc, _schema({'expected_revision': _revision, ...fields},
      ['expected_revision', ...required]), write: true, destructive: destructive);

final List<Json> trainingTools = [
  _tool('get_overview', 'Training data overview, current plan, units and revision.', _schema({})),
  _tool('list_exercises', 'Search built-in and custom exercises by name, ID, alias or muscle. Use returned IDs; do not invent them.',
      _schema({..._page, 'query': _str('Search'), 'muscle': _str('Primary muscle', values: _muscles.toList())})),
  _tool('get_exercise', 'Read an exercise by exact ID.', _schema({'id': _str('Exercise ID')}, ['id'])),
  _tool('list_equipment', 'List native and custom equipment categories.', _schema({})),
  _tool('list_routines', 'List routine summaries; get_routine reads the actual plan.', _schema({..._page})),
  _tool('get_routine', 'Read full native routine, sets, equipment and repeat groups.', _schema({'id': _str('Routine ID')}, ['id'])),
  _tool('get_routine_targets', 'Expand the current native routine into ordered set targets, including repeat rounds. Read before logging actual sets.',
      _schema({'id': _str('Routine ID')}, ['id'])),
  _tool('list_programs', 'List saved weekly training programs and active schedule.', _schema({..._page})),
  _tool('get_program', 'Read saved weekly program by ID.', _schema({'id': _str('Program ID')}, ['id'])),
  _tool('list_workouts', 'Read historical workout summaries. Dates are local calendar dates.',
      _schema({..._page, ..._dates})),
  _tool('get_workout', 'Read actual logged sets; use exact end timestamp from list_workouts.',
      _schema({'ended_at': _str('Exact native end timestamp')}, ['ended_at'])),
  _tool('exercise_history', 'Actual logged sets of one exercise, newest first.',
      _schema({..._page, ..._dates, 'id': _str('Exercise ID')}, ['id'])),
  _tool('training_summary', 'Summarize actual recorded sessions, sets, minutes and external load volume. Excludes estimated bodyweight/assistance.',
      _schema({..._dates})),
  _tool('personal_records', 'Heaviest recorded working set and reps per exercise in kg.',
      _schema({..._page, ..._dates})),
  _tool('body_weight', 'Read actual recorded bodyweight entries in kg.',
      _schema({..._page, ..._dates})),
  _mutation('create_equipment', 'Add a custom equipment category without altering existing categories.',
      {'name': _str('Equipment category')}, ['name']),
  _mutation('create_exercise', 'Create one custom exercise. Search first and reuse existing IDs.',
      {'exercise': _schema(_exerciseFields, ['n','p','e'])}, ['exercise']),
  _mutation('update_exercise', 'Edit a custom exercise only. Does not rewrite historical logs.',
      {'id': _str('Custom exercise ID'), 'patch': _schema(_exerciseFields)}, ['id','patch'], destructive: true),
  _mutation('create_routine', 'Create native routine using existing exercise IDs, planned sets (kg), sections and contiguous repeat groups. Omit unknown loads.',
      {'routine': _schema(_routineFields, ['n','ex'])}, ['routine']),
  _mutation('update_routine', 'Patch native routine. If changing slots, explicitly update all associated maps and repeat groups. Historical logs are not modified.',
      {'id': _str('Routine ID'), 'patch': _schema(_routineFields)}, ['id','patch'], destructive: true),
  _mutation('create_program', 'Create a saved weekly program from existing routine IDs; does not activate it.',
      {'program': _schema(_programFields, ['n','w'])}, ['program']),
  _mutation('update_program', 'Edit saved weekly schedule; updates active schedule if this is the current program.',
      {'id': _str('Program ID'), 'patch': _schema(_programFields)}, ['id','patch'], destructive: true),
  _mutation('activate_program', 'Switch active weekly program, preserving the previous schedule.',
      {'id': _str('Program ID')}, ['id'], destructive: true),
  _mutation('log_workout', 'Register an actually completed historical or current workout. Supply actual end timestamp, duration, repetitions and kg; never turn a planned set into a completed set without confirmation.',
      {'workout': _schema(_workoutFields, ['d','dur','ex'])}, ['workout']),
  _mutation('log_routine_workout', 'Record an actually completed routine on a calendar date, with explicit confirmed actual values and skipped target sequences. No invented workout time. Read get_routine_targets first; unreported targets stay unlogged.',
      {'id':_str('Routine ID'),'day':_str('Actual local date YYYY-MM-DD'),..._structuredFields}, ['id','day','actuals']),
  _mutation('update_routine_workout', 'Correct a date-only historical routine log using its ORIGINAL target snapshots, not the current routine. Supply the entire confirmed actual and skipped list. Measured or route logs must be edited in the app.',
      {'ended_at':_str('Exact native record timestamp from list_workouts'),..._structuredFields}, ['ended_at','actuals'], destructive:true),
  _mutation('update_workout', 'Edit actual values of an existing manual log by exact end timestamp. For date-only routine logs use update_routine_workout. Measured or route logs must be edited in the app; timestamp cannot be changed.',
      {'ended_at': _str('Exact native end timestamp'), 'patch': _schema({..._workoutFields}..remove('d'))},
      ['ended_at','patch'], destructive: true),
];

bool isTrainingWrite(Json tool) => (tool['annotations'] as Map)['readOnlyHint'] == false;

class McpTraining {
  McpTraining(this.store, {this.onChanged, DateTime Function()? clock})
      : clock = clock ?? DateTime.now;
  final StateStore store;
  final void Function()? onChanged;
  final DateTime Function() clock;

  Future<Json> call(String name, Json args) async {
    final tool = trainingTools.where((t) => t['name'] == name).firstOrNull;
    if (tool == null) _bad('Unknown tool.');
    final schema = tool['inputSchema'] as Map;
    _keys(args, (schema['properties'] as Map).keys.cast<String>().toSet());
    for (final key in schema['required'] as List) {
      if (!args.containsKey(key)) _bad('Missing required argument: ' + key.toString());
    }
    final snap = store.current;
    if (snap.text == null) _bad('No training data has been initialized or synced in this account.');
    final state = _object(jsonDecode(snap.text!), 'state');
    final write = isTrainingWrite(tool);
    if (!write) return {'revision': snap.rev, ..._read(name, args, state)};
    final expected = _integer(args['expected_revision'], 'expected_revision', 0, 9007199254740991);
    if (expected != snap.rev) _bad('Revision conflict. Re-read before retrying. Current revision: ' + snap.rev.toString());
    if (state['live'] != null || state['activeRoutine'] != null) {
      _bad('A workout is in progress. Finish or discard it in the app first.');
    }
    final result = _write(name, args, state);
    final saved = await store.write(jsonEncode(state), baseRev: snap.rev, source: 'mcp');
    if (saved.conflict) _bad('Revision conflict. Re-read before retrying. Current revision: ' + saved.rev.toString());
    onChanged?.call();
    return {'revision': saved.rev, ...result};
  }

  Map<String, Json> _catalog(Json state) {
    final out = <String, Json>{for (final e in mcpCatalog) e['id'] as String: e};
    for (final e in _rows(state, 'custom')) {
      final id = e['id'];
      if (id is String) out.putIfAbsent(id, () => e);
    }
    return out;
  }
  Json _exercise(Json state, String id) {
    final e = _catalog(state)[id];
    if (e == null) _bad('Exercise not found: ' + id + '. Search the catalog first.');
    return e;
  }
  String _argId(Json a, [String key = 'id']) => _text(a[key], key, max: 200);
  List<T> _paginate<T>(List<T> rows, Json a) {
    final offset = a['offset'] == null ? 0 : _integer(a['offset'], 'offset', 0, 1000000);
    final limit = a['limit'] == null ? 30 : _integer(a['limit'], 'limit', 1, 100);
    return rows.skip(offset).take(limit).toList();
  }
  String _date(Object? v, String field) {
    final d = _text(v, field, max: 10);
    final parsed = DateTime.tryParse(d);
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(d) || parsed == null ||
        parsed.toIso8601String().substring(0, 10) != d) _bad('Invalid calendar date: ' + field);
    return d;
  }
  List<Json> _dated(Json s, String key, Json a) {
    final from = a['from'] == null ? null : _date(a['from'], 'from');
    final to = a['to'] == null ? null : _date(a['to'], 'to');
    if (from != null && to != null && from.compareTo(to) > 0) _bad('from must not be after to.');
    return _rows(s, key).where((x) {
      final d = x['d'];
      if (d is! String || d.length < 10 || DateTime.tryParse(d) == null) return false;
      final day = key=='sessions' ? _workoutDay(x) : d.substring(0, 10);
      return (from == null || day.compareTo(from) >= 0) && (to == null || day.compareTo(to) <= 0);
    }).toList()..sort((a,b) => (b['d'] as String).compareTo(a['d'] as String));
  }
  Json _activeProgram(Json s) => {
    'id': s['planId'] ?? '', 'w': s['weeklyPlan'] ?? <String, dynamic>{},
    'x': s['planExtras'] ?? <String, dynamic>{}, 'm': s['multiPlan'] == true,
    'rotation': s['rotation'] == true,
  };
  Json _program(Json s, String id) {
    final row = _find(_rows(s, 'savedPlans'), id);
    if (s['planId'] != id) return row;
    final active = _activeProgram(s);
    return {...row, 'w': active['w'], 'x': active['x'], 'm': active['m']};
  }
  List<Json> _sets(Json ex) => _rows(ex, 's');
  List<Json> _moves(Json workout) => _rows(workout, 'ex');
  bool _working(Json set) => set['k'] != 1;
  num _reps(Json set) => set['rl'] is num && set['rr'] is num
      ? (set['rl'] as num) + (set['rr'] as num) : (set['r'] as num? ?? 0);
  num _volume(Json set) => _working(set)
      ? _reps(set) * (set['w'] as num? ?? 0) * (set['em'] == 2 ? 2 : 1) : 0;
  String _workoutDay(Json w) {
    final details = w['rlg'];
    final d = details is Map && details['day'] is String ? details['day'] as String : w['d'] as String;
    if (details is Map) return d.substring(0,10);
    final parsed = DateTime.tryParse(d);
    if (parsed == null) return d.substring(0,10);
    return parsed.subtract(Duration(seconds:(w['dur'] as num? ?? 0).toInt())).toIso8601String().substring(0,10);
  }
  Json _summary(Json workout) {
    final moves = _moves(workout);
    final sets = moves.expand(_sets).where(_working);
    return {'ended_at': workout['d'], 'workout_day':_workoutDay(workout),
      'timestamp_is_sort_anchor':workout['rlg'] is Map && (workout['rlg'] as Map)['timing']==null,
      'duration_seconds': workout['dur'],
      'name': workout['n'], 'routine_id': workout['r'], 'exercise_count': moves.length,
      'working_sets': sets.length, 'external_volume_kg': sets.fold<num>(0, (a,b) => a + _volume(b)),
      'structured': workout['rlg'] != null, 'route': workout['rt'] != null};
  }
  Json _read(String name, Json a, Json s) {
    switch (name) {
      case 'get_overview':
        return {'units': s['units'] ?? 'kg', 'storage_load_unit': 'kg',
          'routine_count': _rows(s,'routines').length, 'program_count': _rows(s,'savedPlans').length,
          'workout_count': _rows(s,'sessions').length, 'custom_exercise_count': _rows(s,'custom').length,
          'active_program': _activeProgram(s), 'active_workout': s['live'] != null || s['activeRoutine'] != null};
      case 'list_exercises':
        final q = (a['query'] == null ? '' : _text(a['query'],'query', empty: true)).toLowerCase();
        final muscle = a['muscle'];
        if (muscle != null && !_muscles.contains(muscle)) _bad('Unknown muscle.');
        final custom = _rows(s,'custom').map((x) => x['id']).toSet();
        final rows = _catalog(s).values.where((x) {
          final text = [x['id'], x['n'], ...((x['a'] as List?) ?? const [])].join(' ').toLowerCase();
          return text.contains(q) && (muscle == null || x['p'] == muscle);
        }).map((x) => {...x, 'custom': custom.contains(x['id'])}).toList()
          ..sort((a,b) => (a['n'] as String).toLowerCase().compareTo((b['n'] as String).toLowerCase()));
        return {'total': rows.length, 'exercises': _paginate(rows,a)};
      case 'get_exercise': return {'exercise': _exercise(s, _argId(a))};
      case 'list_equipment': return {'equipment': [..._equipment, ...((s['customGear'] as List?) ?? const [])]};
      case 'list_routines':
        final rows = _rows(s,'routines').map((r) => {
          'id': r['id'], 'name': r['n'], 'folder': r['g'] ?? '', 'archived': r['a'] == true,
          'slots': (r['ex'] as List?)?.length ?? 0,
        }).toList();
        return {'total': rows.length, 'routines': _paginate(rows,a)};
      case 'get_routine': return {'routine': _find(_rows(s,'routines'), _argId(a))};
      case 'get_routine_targets':
        final routine = _find(_rows(s,'routines'),_argId(a));
        return {'routine_id':routine['id'],'name':routine['n'],'targets':_targets(routine,s)};
      case 'list_programs':
        final rows = _rows(s,'savedPlans');
        return {'total': rows.length, 'programs': _paginate(rows,a), 'active': _activeProgram(s)};
      case 'get_program': return {'program': _program(s, _argId(a))};
      case 'list_workouts':
        final rows = _dated(s,'sessions',a);
        return {'total': rows.length, 'workouts': _paginate(rows,a).map(_summary).toList()};
      case 'get_workout':
        final workout = {..._find(_rows(s,'sessions'), _argId(a,'ended_at'), key:'d')};
        final hasRoute = workout.remove('rt') != null;
        return {'workout':workout,'has_route':hasRoute,
          'workout_day':_workoutDay(workout),
          'timestamp_is_sort_anchor':workout['rlg'] is Map && (workout['rlg'] as Map)['timing']==null};
      case 'exercise_history':
        final id = _argId(a);
        final rows = <Json>[
          for (final w in _dated(s,'sessions',a))
            if (_moves(w).any((x) => x['id'] == id))
              {'ended_at': w['d'], 'workout_day':_workoutDay(w), 'exercises': _moves(w).where((x) => x['id'] == id).toList()}
        ];
        return {'total': rows.length, 'history': _paginate(rows,a)};
      case 'body_weight':
        final rows = _dated(s,'bodyweight',a);
        return {'unit':'kg', 'total':rows.length, 'entries':_paginate(rows,a)};
      case 'personal_records':
        final records = <String,Json>{};
        for (final w in _dated(s,'sessions',a)) {
          for (final ex in _moves(w)) {
            final id = ex['id'];
            if (id is! String) continue;
            for (final set in _sets(ex).where(_working)) {
              final kg = set['w'];
              if (kg is! num || kg < 0 || _reps(set) <= 0) continue;
              final old = records[id];
              if (old == null || kg > (old['weight_kg'] as num) ||
                  (kg == old['weight_kg'] && _reps(set) > (old['reps'] as num))) {
                records[id] = {'exercise_id':id,'name':ex['n'],'weight_kg':kg,'reps':_reps(set),'ended_at':w['d']};
              }
            }
          }
        }
        final rows = records.values.toList()..sort((a,b) => (b['weight_kg'] as num).compareTo(a['weight_kg'] as num));
        return {'total':rows.length,'records':_paginate(rows,a)};
      case 'training_summary':
        final workouts = _dated(s,'sessions',a);
        final moves = workouts.expand(_moves).toList();
        final sets = moves.expand(_sets).where(_working).toList();
        final muscleSets = <String,int>{};
        for (final ex in moves) {
          final p = ex['p'];
          if (p is String) muscleSets.update(p, (v) => v + _sets(ex).where(_working).length,
              ifAbsent: () => _sets(ex).where(_working).length);
        }
        return {'sessions':workouts.length, 'working_sets':sets.length,
          'duration_seconds':workouts.fold<num>(0,(n,w)=>n+(w['dur'] as num? ?? 0)),
          'external_volume_kg':sets.fold<num>(0,(n,x)=>n+_volume(x)),
          'working_sets_by_primary_muscle':muscleSets,
          'volume_basis':'Recorded external kg x reps; explicit pair mode counts two loads. No inferred bodyweight/assistance.'};
      default: _bad('Unknown read tool.');
    }
  }

  Json _exerciseInput(Json raw, Json state, {String? id}) {
    _keys(raw, {..._exerciseFields.keys, if (id != null) 'id', if (id != null) 'ar'});
    final name = _text(raw['n'],'n',max:160);
    final primary = _text(raw['p'],'p');
    if (!_muscles.contains(primary)) _bad('Invalid primary muscle.');
    final eq = _text(raw['e'],'e',max:100);
    if (![..._equipment,...((state['customGear'] as List?) ?? const [])].contains(eq)) {
      _bad('Unknown equipment category. Use list_equipment or create_equipment.');
    }
    for (final e in _catalog(state).values) {
      if (e['id'] != id && (e['n'] as String).trim().toLowerCase() == name.toLowerCase() &&
          (id == null || (_catalog(state)[id]?['n'] as String?)?.trim().toLowerCase() != name.toLowerCase())) {
        _bad('Exercise name already exists: ' + e['id'].toString());
      }
    }
    final difficulty = raw['d'] ?? 'Beginner';
    if (!['Beginner','Intermediate','Advanced'].contains(difficulty)) _bad('Invalid difficulty.');
    final mode = raw['k'] ?? '';
    final kind = raw['ty'] ?? '';
    if (!['','cardio','time'].contains(mode) || !['','strength','calisthenics','cardio','stretch','sport'].contains(kind)) {
      _bad('Invalid exercise mode or kind.');
    }
    final secondary = <String>{};
    for (final v in _array(raw['s'] ?? [],'s',max:14)) {
      if (!_muscles.contains(v) || v == primary) _bad('Invalid secondary muscle.');
      secondary.add(v as String);
    }
    final aliases = <String>[];
    final seen = {name.toLowerCase()};
    for (final v in _array(raw['a'] ?? [],'a',max:50)) {
      final alias = _text(v,'alias',max:160);
      if (seen.add(alias.toLowerCase())) aliases.add(alias);
    }
    final steps = _array(raw['st'] ?? [],'st',max:50).map((v)=>_text(v,'step',max:1000)).toList();
    return {'id':id ?? _id('cmcp-'),'n':name,'p':primary,'e':eq,'d':difficulty,
      if (secondary.isNotEmpty) 's':secondary.toList(), if (aliases.isNotEmpty) 'a':aliases,
      if (steps.isNotEmpty) 'st':steps, if (mode != '') 'k':mode, if (kind != '') 'ty':kind,
      if (id != null && raw['ar'] is String) 'ar':raw['ar']};
  }

  Json _routineInput(Json raw, Json state, {String? id}) {
    _keys(raw, {..._routineFields.keys, if (id != null) 'id', if (id != null) 'a'});
    final row = {...raw, 'id':id ?? _id('rmcp-'),'n':_text(raw['n'],'n',max:160)};
    try { validateRoutineJson(row); } on FormatException catch (e) { _bad(e.message); }
    final slots = _array(row['ex'],'ex').cast<String>();
    final catalog = _catalog(state);
    void checkSlot(String slot) {
      if (!RegExp(r'^[^#\s]+(?:#[2-9]\d*|#1\d+)?$').hasMatch(slot) ||
          !catalog.containsKey(_base(slot))) _bad('Invalid or unknown exercise slot: ' + slot);
    }
    for (final slot in slots) { checkSlot(slot); }
    for (final v in (row['alt'] as Map? ?? {}).values) {
      for (final slot in v as List) { checkSlot(slot as String); }
    }
    for (final v in (row['lad'] as List? ?? [])) {
      for (final slot in v as List) { checkSlot(slot as String); }
    }
    for (final entry in (row['p'] as Map? ?? {}).entries) {
      for (final v in entry.value as List) {
        final set = _object(v,'planned set');
        _keys(set, (_set['properties'] as Map).keys.cast<String>().toSet());
        if (set['eq'] != null) _text(set['eq'],'eq',max:200);
      }
    }
    for (final v in (row['eg'] as List? ?? [])) {
      final group = _object(v,'group');
      _keys(group, {'id','n','ex','r'});
      _text(group['id'],'group id',max:200);
      if (group['n'] != null) _text(group['n'],'group title',max:160,empty:true);
    }
    for (final k in ['notes','sec']) {
      for (final v in (row[k] as Map? ?? {}).values) { _text(v,k,max:2000,empty:true); }
    }
    if (row['g'] != null) _text(row['g'],'g',max:160,empty:true);
    if (row['k'] != null) _integer(row['k'],'k',-1,4294967295);
    if (row['a'] != null && row['a'] is! bool) _bad('Invalid archive flag.');
    return row;
  }

  Json _programInput(Json raw, Json state, {String? id}) {
    _keys(raw, {..._programFields.keys, if (id != null) 'id'});
    final name = _text(raw['n'],'n',max:160);
    final w = _object(raw['w'],'w');
    final x = _object(raw['x'] ?? <String,dynamic>{},'x');
    final multi = raw['m'] ?? false;
    if (multi is! bool) _bad('Invalid multi-plan flag.');
    final routines = _rows(state,'routines').where((r)=>r['a']!=true).map((r)=>r['id']).toSet();
    for (final day in {...w.keys,...x.keys}) {
      if (!RegExp(r'^[1-7]$').hasMatch(day)) _bad('Weekdays must be 1 through 7.');
      final main = w[day];
      if (!routines.contains(main)) _bad('Missing or archived primary routine on day ' + day);
      final extras = _array(x[day] ?? [],'x',max:20);
      if (extras.isNotEmpty && !multi) _bad('Extra routines require multi-plan mode.');
      final seen = {main};
      for (final v in extras) {
        if (!routines.contains(v) || !seen.add(v)) _bad('Invalid or duplicate extra routine on day ' + day);
      }
    }
    return {'id':id ?? _id('pmcp-'),'n':name,'w':w,if(x.isNotEmpty)'x':x,if(multi)'m':true};
  }
  void _activate(Json state, Json p) {
    state['planId'] = p['id'];
    state['weeklyPlan'] = p['w'] ?? <String,dynamic>{};
    state['planExtras'] = p['x'] ?? <String,dynamic>{};
    state['multiPlan'] = p['m'] == true;
  }
  Json _workoutInput(Json raw, Json state, {Json? previous}) {
    _keys(raw, _workoutFields.keys.toSet());
    final d = _text(raw['d'],'d',max:30);
    final parsed = DateTime.tryParse(d);
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,6})?$').hasMatch(d) ||
        parsed == null || parsed.toIso8601String().substring(0,19) != d.substring(0,19) ||
        d.substring(0,10).compareTo(clock().toIso8601String().substring(0,10)) > 0) {
      _bad('Supply a real, non-future local end timestamp (YYYY-MM-DDTHH:mm:ss).');
    }
    final duration = _integer(raw['dur'],'dur',0,86400);
    final exs = _array(raw['ex'],'ex');
    if (exs.isEmpty) _bad('Workout must contain completed exercises.');
    final result = <Json>[];
    for (final item in exs) {
      final ex = _object(item,'logged exercise');
      _keys(ex,{'id','s'});
      final id = _text(ex['id'],'exercise id',max:200);
      final e = _exercise(state,id);
      final sets = <Json>[];
      for (final item in _array(ex['s'],'sets',max:100)) {
        final set = _object(item,'set');
        _keys(set,(_loggedSet['properties'] as Map).keys.cast<String>().toSet());
        final reps = _integer(set['r'],'reps',0,999);
        _number(set['w'],'weight kg',0,1000);
        if (set['t'] != null) _integer(set['t'],'seconds',1,86400);
        if (set['km'] != null) _number(set['km'],'distance km',0,1000);
        if (reps == 0 && set['t'] == null && (set['km'] as num? ?? 0) == 0 && set['k'] != 3) _bad('A completed set needs reps, time or distance.');
        if ((set['rl'] == null) != (set['rr'] == null)) _bad('Supply both left and right reps.');
        for (final key in ['rl','rr']) { if(set[key]!=null) _integer(set[key],key,0,999); }
        if (set['k'] != null) _integer(set['k'],'set kind',0,5);
        if (set['em'] != null) _integer(set['em'],'execution mode',0,2);
        if (set['e'] != null) _number(set['e'],'RPE',0,10);
        if (set['eq'] != null) _text(set['eq'],'equipment',max:200);
        if (set['n'] != null) _text(set['n'],'note',max:2000,empty:true);
        sets.add(set);
      }
      if (sets.isEmpty) _bad('Each exercise needs actual completed sets.');
      result.add({'id':id,'n':e['n'],'p':e['p'],'s':sets});
    }
    final routineId = raw['r'];
    if (routineId != null) _find(_rows(state,'routines'),_text(routineId,'routine id'));
    final row = <String,dynamic>{...?previous,'d':d,'dur':duration,'ex':result};
    if (raw['n'] != null) row['n'] = _text(raw['n'],'workout name',max:160);
    if (routineId != null) row['r'] = routineId;
    return row;
  }

  List<Json> _targets(Json routine, Json state) {
    final slots = _array(routine['ex'],'ex').cast<String>();
    final groups = <String,Json>{};
    for(final group in _rows(routine,'eg')) {
      for(final slot in _array(group['ex'],'group slots').cast<String>()) {
        if(groups.containsKey(slot) || !slots.contains(slot)) _bad('Invalid routine group.');
        groups[slot] = group;
      }
    }
    final out = <Json>[];
    final seen = <String>{};
    final catalog = _catalog(state);
    String mode(String id) {
      final forced = (state['exMode'] as Map?)?[id];
      return forced=='weight' ? '' : (forced ?? catalog[id]?['k'] ?? '') as String;
    }
    List<Json> plans(String slot) => _array((routine['p'] as Map?)?[slot] ?? [],'planned sets',max:100)
        .map((v)=>_object(v,'planned set')).toList();
    void add(String slot,Json plan,int n,{Json? group,int? round}) {
      if(out.length>=5000) _bad('Routine contains too many targets.');
      final id = _base(slot);
      final ex = catalog[id];
      if(ex==null) _bad('Missing exercise: '+id);
      final m = mode(id);
      final section = (routine['sec'] as Map?)?[slot];
      final note = (routine['notes'] as Map?)?[slot];
      out.add({'i':out.length,'slot':slot,'id':id,'n':ex['n'],'p':ex['p'],'set':n,
        'plan':plan,if(section!=null)'section':section,
        if(group!=null)'group':group['id'],if(group!=null)'groupTitle':group['n']??'',
        if(round!=null)'round':round,if(group!=null)'rounds':group['r'],
        if(plan['t']!=null || (plan['r']==null && m.isNotEmpty))'timed':true,
        if(m=='cardio')'cardio':true,if(note is String && note.isNotEmpty)'note':note});
    }
    for(final slot in slots) {
      final group = groups[slot];
      if(group==null) {
        final pp = plans(slot);
        if(pp.isEmpty) {
          final n = _integer((routine['s'] as Map?)?[slot] ?? (mode(_base(slot))=='cardio'?1:3),'sets',1,100);
          for(var i=1;i<=n;i++) { add(slot,{},i); }
        } else {
          for(var i=0;i<pp.length;i++) { add(slot,pp[i],i+1); }
        }
        continue;
      }
      if(!seen.add(_text(group['id'],'group id'))) continue;
      final rounds = _integer(group['r'],'rounds',1,50);
      final members = slots.where((s)=>identical(groups[s],group));
      for(var round=1;round<=rounds;round++) {
        for(final member in members) {
          final pp = plans(member);
          var n=0;
          if(round==1) {
            for(final warm in pp.where((p)=>p['k']==1)) {
              add(member,warm,++n,group:group,round:round);
            }
          }
          add(member,pp.where((p)=>p['k']!=1).firstOrNull ?? {},++n,group:group,round:round);
        }
      }
    }
    return out;
  }

  List<Json> _historicalTargets(Json workout) {
    final details = _object(workout['rlg'],'routine log');
    final byId = <int,Json>{};
    void add(Object? v) {
      final target = _object(v,'original target');
      final i = _integer(target['i'],'sequence',0,4999);
      if(byId.containsKey(i)) _bad('Duplicate historical target.');
      byId[i]=target;
    }
    for(final ex in _moves(workout)) {
      for(final set in _sets(ex)) { add(set['lt']); }
    }
    for(final miss in _rows(details,'missed')) { add(miss['target']); }
    return byId.values.toList()..sort((a,b)=>(a['i'] as num).compareTo(b['i'] as num));
  }

  Json _structuredWorkout(Json a,List<Json> targets, String routineId,
      String templateName,String day,List<Json> existing,{Json? old}) {
    if(targets.isEmpty || targets.length>5000) _bad('No valid routine targets.');
    final byId = {for(final t in targets) t['i'] as int:t};
    if(byId.length!=targets.length) _bad('Duplicate routine targets.');
    final actuals = <int,Json>{};
    for(final v in _array(a['actuals'],'actuals',max:5000)) {
      final raw = _object(v,'actual');
      _keys(raw,(_structuredActual['properties'] as Map).keys.cast<String>().toSet());
      final i = _integer(raw['i'],'sequence',0,4999);
      final target = byId[i];
      if(target==null || actuals.containsKey(i)) _bad('Unknown or duplicate confirmed target.');
      final p = _object(target['plan'],'target plan');
      final timed = target['timed']==true;
      final each = !timed && p['em']==1;
      final weight = _number(raw['w'],'actual kg',0,1000);
      final reps = timed ? 0 : _integer(raw['r'],'actual reps',0,999);
      final right = each ? _integer(raw['rr'],'actual right reps',0,999) : null;
      if(!each && raw.containsKey('rr')) _bad('Right reps only apply to each-side sets.');
      if(timed && raw.containsKey('r')) _bad('Use seconds, not reps, for a timed target.');
      if(!timed && raw.containsKey('t')) _bad('Seconds only apply to timed targets.');
      if(target['cardio']!=true && raw.containsKey('km')) _bad('Distance only applies to cardio.');
      actuals[i] = {'r':each?min(reps,right!):reps,'w':weight,
        if(each)'rl':reps,if(each)'rr':right,
        if(timed)'t':_integer(raw['t'],'actual seconds',1,86400),
        if(raw['km']!=null)'km':_number(raw['km'],'km',0,1000),
        if(raw['e']!=null)'e':_number(raw['e'],'RPE',1,10),
        if(raw['n']!=null)'n':_text(raw['n'],'note',max:2000,empty:true),
        if(p['k']!=null && p['k']!=0)'k':p['k'],
        if(!timed && p['em']!=null && p['em']!=0)'em':p['em'],
        if(p['eq'] is String && (p['eq'] as String).trim().isNotEmpty)'eq':p['eq'],
        'lt':target};
    }
    if(actuals.isEmpty) _bad('Confirm at least one actual set.');
    final skipped = <int>{};
    for(final v in _array(a['skipped']??[],'skipped',max:5000)) {
      final i = _integer(v,'skipped sequence',0,4999);
      if(!byId.containsKey(i) || actuals.containsKey(i) || !skipped.add(i)) _bad('Invalid skipped target.');
    }
    final moves = <Json>[], missed = <Json>[];
    Json? previous;
    for(final target in targets) {
      final i = target['i'] as int;
      final actual = actuals[i];
      if(actual==null) {
        missed.add({'target':target,'skipped':skipped.contains(i)});
      } else {
        if(previous!=null && previous['slot']==target['slot'] && previous['round']==target['round'] && moves.isNotEmpty) {
          (moves.last['s'] as List).add(actual);
        } else {
          moves.add({'id':target['id'],'n':target['n'],'p':target['p'],'s':[actual]});
        }
        previous=target;
      }
    }
    final today=clock();
    if(day.compareTo(today.toIso8601String().substring(0,10))>0) _bad('Future workout date.');
    // Native date-only logs use a same-day internal registration anchor.
    // It is explicitly not an observed workout end time.
    var anchor=DateTime.parse(day+'T'+today.toIso8601String().split('T').last);
    if(old==null) {
      while(existing.any((v)=>DateTime.tryParse(v['d'].toString())==anchor)) {
        anchor=anchor.add(const Duration(microseconds:1));
        if(anchor.toIso8601String().substring(0,10)!=day) _bad('No unique historical timestamp available.');
      }
    }
    final oldDetails=old?['rlg'] as Map?;
    final duration = a['minutes']!=null ? _integer(a['minutes'],'minutes',0,1440)*60 : old?['dur']??0;
    final note = a.containsKey('note') ? _text(a['note'],'note',max:4000,empty:true) : oldDetails?['note']??'';
    return {...?old,'d':old?['d']??anchor.toIso8601String(),'dur':duration,
      'r':routineId,'n':templateName,'ex':moves,
      'rlg':{'day':day+'T00:00:00.000','name':templateName,
        if(note!='')'note':note,if(missed.isNotEmpty)'missed':missed}};
  }

  Json _write(String name, Json a, Json s) {
    switch (name) {
      case 'create_equipment':
        final n = _text(a['name'],'name',max:100);
        final existing = ((s['customGear'] as List?) ?? const []).cast<String>();
        if ([..._equipment,...existing].any((e)=>e.toLowerCase()==n.toLowerCase())) _bad('Equipment already exists.');
        s['customGear'] = [...existing,n];
        return {'equipment':n};
      case 'create_exercise':
        final row = _exerciseInput(_object(a['exercise'],'exercise'),s);
        s['custom'] = [..._rows(s,'custom'),row];
        return {'exercise':row};
      case 'update_exercise':
        final rows = _rows(s,'custom');
        final old = _find(rows,_argId(a));
        final patch = _object(a['patch'],'patch');
        _keys(patch,_exerciseFields.keys.toSet());
        final row = _exerciseInput({...old,...patch},s,id:old['id'] as String);
        rows[rows.indexOf(old)] = row;
        s['custom'] = rows;
        return {'exercise':row};
      case 'create_routine':
        final row = _routineInput(_object(a['routine'],'routine'),s);
        s['routines'] = [..._rows(s,'routines'),row];
        return {'routine':row};
      case 'update_routine':
        final rows = _rows(s,'routines');
        final old = _find(rows,_argId(a));
        final patch = _object(a['patch'],'patch');
        _keys(patch,_routineFields.keys.toSet());
        final row = _routineInput({...old,...patch},s,id:old['id'] as String);
        rows[rows.indexOf(old)] = row;
        s['routines'] = rows;
        return {'routine':row};
      case 'create_program':
        final row = _programInput(_object(a['program'],'program'),s);
        s['savedPlans'] = [..._rows(s,'savedPlans'),row];
        return {'program':row};
      case 'update_program':
        final rows = _rows(s,'savedPlans');
        final old = _find(rows,_argId(a));
        final patch = _object(a['patch'],'patch');
        _keys(patch,_programFields.keys.toSet());
        final row = _programInput({..._program(s,old['id'] as String),...patch},s,id:old['id'] as String);
        rows[rows.indexOf(old)] = row;
        s['savedPlans'] = rows;
        if(s['planId']==row['id']) _activate(s,row);
        return {'program':row,'active':s['planId']==row['id']};
      case 'activate_program':
        final rows = _rows(s,'savedPlans');
        final target = _program(s,_argId(a));
        if(s['rotation']==true) _bad('Rotation is enabled. Disable rotation in the app before switching weekly programs.');
        final active = _activeProgram(s);
        final index = rows.indexWhere((r)=>r['id']==s['planId']);
        String? preserved;
        if(index>=0){
          rows[index] = {...rows[index],'w':active['w'],'x':active['x'],'m':active['m']};
        } else if((active['w'] as Map).isNotEmpty || (active['x'] as Map).isNotEmpty) {
          preserved = _id('pmcp-');
          rows.add({'id':preserved,'n':'Previous schedule','w':active['w'],'x':active['x'],'m':active['m']});
        }
        final row = _programInput(target,s,id:target['id'] as String);
        s['savedPlans'] = rows;
        _activate(s,row);
        return {'program':row,if(preserved!=null)'preserved_previous_program_id':preserved};
      case 'log_routine_workout':
        final routine = _find(_rows(s,'routines'),_argId(a));
        final day = _date(a['day'],'day');
        final rows = _rows(s,'sessions');
        final row = _structuredWorkout(a,_targets(routine,s),routine['id'] as String,routine['n'] as String,day,rows);
        rows.add(row);
        rows.sort((a,b)=>(a['d'] as String).compareTo(b['d'] as String));
        s['sessions']=rows;
        return {'workout':row,'workout_day':day,'timestamp_is_sort_anchor':true};
      case 'update_routine_workout':
        final rows = _rows(s,'sessions');
        final old = _find(rows,_argId(a,'ended_at'),key:'d');
        final details = _object(old['rlg'],'routine log');
        if(details['timing']!=null || old['rt']!=null) _bad('Measured or route logs must be edited in the app.');
        final day = _date((details['day'] as String).substring(0,10),'day');
        final row = _structuredWorkout(a,_historicalTargets(old),old['r'] as String,
            details['name'] as String,day,rows,old:old);
        rows[rows.indexOf(old)]=row;
        s['sessions']=rows;
        return {'workout':row,'workout_day':day,'timestamp_is_sort_anchor':true};
      case 'log_workout':
        final row = _workoutInput(_object(a['workout'],'workout'),s);
        final rows = _rows(s,'sessions');
        if(rows.any((r)=>DateTime.tryParse(r['d'].toString())==DateTime.parse(row['d'] as String))) {
          _bad('A workout already has this timestamp. Read it before retrying.');
        }
        rows.add(row);
        rows.sort((a,b)=>(a['d'] as String).compareTo(b['d'] as String));
        s['sessions']=rows;
        return {'workout':row};
      case 'update_workout':
        final rows = _rows(s,'sessions');
        final old = _find(rows,_argId(a,'ended_at'),key:'d');
        if(old['rlg']!=null || old['rt']!=null) _bad('Use update_routine_workout for date-only routine logs; measured or route logs must be edited in the app.');
        final patch = _object(a['patch'],'patch');
        _keys(patch,{..._workoutFields.keys}..remove('d'));
        final existing = <String,dynamic>{for(final k in _workoutFields.keys)if(old.containsKey(k))k:old[k]};
        existing['ex'] = _moves(old).map((e)=>{'id':e['id'],'s':e['s']}).toList();
        final row = _workoutInput({...existing,...patch},s,previous:old);
        // Metadata-only edits must preserve historical names, incline, calories,
        // notes and the original logged set objects byte-for-byte in meaning.
        if (!patch.containsKey('ex')) row['ex'] = old['ex'];
        rows[rows.indexOf(old)] = row;
        s['sessions'] = rows;
        return {'workout':row};
      default: _bad('Unknown write tool.');
    }
  }
}
