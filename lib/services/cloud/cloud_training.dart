import 'dart:convert';

import 'package:crypto/crypto.dart';

/// Explicitly opt-in training scope, not the device's entire health backup.
/// Keep in sync with TRAINING_KEYS in cloud-mcp/lib/service.js.
typedef CloudJson = Map<String, dynamic>;

const trainingKeys = <String>{
  'routines',
  'sessions',
  'custom',
  'savedPlans',
  'customGear',
  'bodyweight',
  'weeklyPlan',
  'planExtras',
  'planId',
  'multiPlan',
  'rotation',
  'rotationIds',
  'rotationNext',
  'rotationRest',
  'planMoves',
  'groupNames',
  'collapsedGroups',
  'units',
  'lengthUnits',
  'rest',
  'miniRest',
  'changeRest',
  'sideRest',
  'repsOnly',
  'repsOnlyOff',
  'eachSide',
  'eachSideOff',
  'keepCounting',
  'pairOn',
  'assisted',
  'assistedOff',
  'bodyOn',
  'bodyOff',
  'bodyShare',
  'exRest',
  'exUnits',
  'exDist',
  'barKg',
  'stacks',
  'plateBar',
  'exMode',
  'exSecondary',
  'progress',
  'holdStep',
  'progressRules',
  'warmup',
  'rpe',
  'effort',
  'stepKg',
  'stepLb',
  'autoProgress',
  'autoAdvance',
  'autoHold',
  'countdown',
  'deload',
  'deloadFrom',
  'weekStart',
};

const _lists = ['routines', 'sessions', 'custom', 'savedPlans', 'customGear', 'bodyweight'];
const _maps = ['weeklyPlan', 'planExtras'];

Object? _ordered(Object? value) {
  if (value is Map) {
    final keys = value.keys.cast<String>().toList()..sort();
    return <String, Object?>{for (final k in keys) k: _ordered(value[k])};
  }
  if (value is List) return value.map(_ordered).toList();
  if (value is double && !value.isFinite) return 0;
  if (value is double && value == value.roundToDouble()) return value.toInt();
  return value;
}

CloudJson copyCloudJson(CloudJson value) =>
    jsonDecode(jsonEncode(_ordered(value))) as CloudJson;

CloudJson trainingProjection(CloudJson state) {
  final out = <String, dynamic>{
    for (final k in _lists) k: <dynamic>[],
    for (final k in _maps) k: <String, dynamic>{},
    'units': 'kg',
    for (final k in trainingKeys)
      if (state.containsKey(k)) k: state[k],
  };
  if (_lists.any((k) => out[k] is! List) || _maps.any((k) => out[k] is! Map)) {
    throw const FormatException('Invalid training data');
  }
  return copyCloudJson(out);
}

String trainingFingerprint(CloudJson state) =>
    sha256.convert(utf8.encode(jsonEncode(trainingProjection(state)))).toString();

bool cloudWorkoutActive(CloudJson state) =>
    state['live'] != null || state['activeRoutine'] != null;

CloudJson replaceTraining(CloudJson local, CloudJson training) {
  final result = copyCloudJson(local);
  for (final key in trainingKeys) {
    result.remove(key);
  }
  result.addAll(trainingProjection(training));
  return result;
}

class TrainingCounts {
  TrainingCounts(CloudJson data)
      : routines = (data['routines'] as List? ?? []).length,
        programs = (data['savedPlans'] as List? ?? []).length,
        workouts = (data['sessions'] as List? ?? []).length,
        exercises = (data['custom'] as List? ?? []).length;
  final int routines, programs, workouts, exercises;
  String get description =>
      '$routines routines · $programs programs · $workouts workouts · $exercises custom exercises';
}

class CloudBaseline {
  const CloudBaseline(this.local, this.remote, this.revision);
  final String local, remote;
  final int revision;
  CloudJson toJson() => {'local': local, 'remote': remote, 'revision': revision};
  static CloudBaseline? fromJson(Object? value) {
    if (value is! Map) return null;
    final l = value['local'], r = value['remote'], rev = value['revision'];
    final hash = RegExp(r'^[a-f0-9]{64}$');
    if (l is! String || r is! String || !hash.hasMatch(l) ||
        !hash.hasMatch(r) || rev is! int || rev < 1) return null;
    return CloudBaseline(l, r, rev);
  }
}

enum SyncDecision { review, unchanged, upload, download, conflict, activeWorkout }

SyncDecision decideTrainingSync(CloudJson local, CloudJson remote, CloudBaseline? baseline) {
  if (cloudWorkoutActive(local) || cloudWorkoutActive(remote)) return SyncDecision.activeWorkout;
  if (baseline == null) return SyncDecision.review;
  final l = trainingFingerprint(local), r = trainingFingerprint(remote);
  final localChanged = l != baseline.local, remoteChanged = r != baseline.remote;
  if (!localChanged && !remoteChanged) return SyncDecision.unchanged;
  if (l == r) return SyncDecision.unchanged;
  if (localChanged && remoteChanged) return SyncDecision.conflict;
  return localChanged ? SyncDecision.upload : SyncDecision.download;
}
