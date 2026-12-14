/// Shared native routine JSON validation for app import and remote MCP.
/// Compact enum ranges match ExecutionMode and SetKind in workout.dart.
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

bool _whole(Object? value, int lo, int hi) =>
    value is num && value.isFinite && value == value.round() && value >= lo && value <= hi;
bool _bounded(Object? value, num lo, num hi) =>
    value is num && value.isFinite && value >= lo && value <= hi;

void validateRoutineJson(Map<String, dynamic> j) {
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
              set['em'] != null && !_whole(set['em'], 0, 2) ||
              set['k'] != null && !_whole(set['k'], 0, 5)) {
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
