import 'package:flutter/material.dart';
import '../l10n/l10n.dart';
import '../l10n/coahos_copy.dart';

import '../models/exercise.dart';
import '../models/workout.dart';
import '../services/routine_notation.dart';
import '../state/fit_state.dart';
import '../theme/app_colors.dart';
import 'exercises_screen.dart';
import 'routine_log_screen.dart';
import 'routine_progress_screen.dart';
import 'routine_muscle_load_screen.dart';

/// Web-first editor. Sections are visual; the ordered slots and explicit
/// rounds are saved to the same Routine model used by the workout player.
class RoutineBuilderScreen extends StatefulWidget {
  const RoutineBuilderScreen({
    super.key,
    required this.routine,
    required this.onClassic,
  });

  final Routine routine;
  final VoidCallback onClassic;

  @override
  State<RoutineBuilderScreen> createState() => _RoutineBuilderScreenState();
}

class _Part {
  _Part(this.title, [List<_Block>? blocks]) : blocks = blocks ?? [];
  String? title;
  final List<_Block> blocks;
}

class _Block {
  _Block(this.rounds, this.moves, {this.title = '', this.groupId});
  int? rounds;
  String title;
  final String? groupId;
  final List<_Move> moves;
}

class _Move {
  _Move(this.name, this.id, this.plan, this.count, {this.originalSlot});
  String name;
  String? id;
  List<PlannedSet>? plan;
  int count;
  final String? originalSlot;
}

String _normal(String value) => value.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '');

class _RoutineBuilderScreenState extends State<RoutineBuilderScreen> {
  late final Routine _source;
  late final TextEditingController _name;
  final List<_Part> _parts = [];
  final Set<_Part> _collapsed = {};
  late final Map<int, List<String>> _initialPlanByDay;
  late final bool _initialMultiPlan;
  late final Set<int> _weekdays;
  bool _dirty = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _source = Routine.fromJson(widget.routine.toJson());
    _name = TextEditingController(text: _source.name);
    _initialPlanByDay = {for (var day = 1; day <= 7; day++) day: List.of(fit.planIdsOn(day))};
    _initialMultiPlan = fit.multiPlan;
    _weekdays = {for (final entry in _initialPlanByDay.entries)
      if (entry.value.contains(_source.id)) entry.key};
    final seen = <String>{};
    final groupBySlot = {
      for (final group in _source.exerciseGroups)
        for (final slot in group.exerciseSlots) slot: group,
    };
    for (final slot in _source.exerciseIds) {
      final group = groupBySlot[slot];
      if (group != null && !seen.add(group.id)) continue;
      final section = _source.sections[slot];
      if (_parts.isEmpty || _parts.last.title != section) _parts.add(_Part(section));
      final slots = group == null
          ? [slot]
          : _source.exerciseIds.where(group.exerciseSlots.contains).toList();
      _parts.last.blocks.add(_Block(
        group?.rounds,
        [
          for (final member in slots)
            _Move(
              fit.exerciseById(slotExercise(member))?.name ?? slotExercise(member),
              fit.exerciseById(slotExercise(member))?.id,
              _source.plan[member]?.toList(),
              fit.routineSets(_source, member),
              originalSlot: member,
            ),
        ],
        title: group?.title ?? '',
        groupId: group?.id,
      ));
    }
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Iterable<_Block> get _blocks => _parts.expand((part) => part.blocks);
  Iterable<_Move> get _moves => _blocks.expand((block) => block.moves);

  void _change(VoidCallback action) => setState(() {
    action();
    _dirty = true;
    _error = null;
  });

  void _swap<T>(List<T> items, int index, int delta) {
    final other = index + delta;
    if (other < 0 || other >= items.length) return;
    _change(() {
      final item = items[index];
      items[index] = items[other];
      items[other] = item;
    });
  }

  _Part _root() {
    if (_parts.isNotEmpty && _parts.last.title == null) return _parts.last;
    final part = _Part(null);
    _parts.add(part);
    return part;
  }

  Future<String?> _askTitle(String label, {String initial = '', bool allowEmpty = false}) async {
    var value = initial;
    return showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(label),
        content: TextFormField(
          initialValue: initial,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          decoration: InputDecoration(hintText: t.coahosCopy(CoahosCopy.eGWarmup)),
          onChanged: (text) => value = text,
          onFieldSubmitted: (_) {
            if (allowEmpty || value.trim().isNotEmpty) Navigator.pop(dialog, value.trim());
          },
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog), child: Text(t.cancel)),
          FilledButton(
            onPressed: () {
              if (allowEmpty || value.trim().isNotEmpty) Navigator.pop(dialog, value.trim());
            },
            child: Text(t.coahosCopy(CoahosCopy.apply)),
          ),
        ],
      ),
    );
  }

  Future<void> _section([_Part? part]) async {
    final title = await _askTitle(part == null ? 'New section' : 'Rename section', initial: part?.title ?? '');
    if (title == null || !mounted) return;
    if (_parts.any((item) => item != part && item.title?.toLowerCase() == title.toLowerCase())) {
      setState(() => _error = 'Choose a unique section name.');
      return;
    }
    _change(() {
      if (part == null) {
        _parts.add(_Part(title));
      } else {
        part.title = title;
      }
    });
  }

  Future<bool> _confirm(String title, String detail, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(title),
          content: Text(detail),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(t.cancel)),
            FilledButton(onPressed: () => Navigator.pop(dialog, true), child: Text(action)),
          ],
        ),
      ) ?? false;

  Future<void> _leave({bool classic = false}) async {
    if (_dirty && !await _confirm('Discard unsaved routine changes?',
        'Your last saved routine will remain unchanged.', 'Discard')) return;
    if (!mounted) return;
    if (classic) {
      widget.onClassic();
    } else {
      fit.closeRoutineEdit();
    }
  }

  bool _compatible(_Move move) {
    final id = move.id;
    if (id == null || fit.exerciseById(id) == null) return false;
    final timed = fit.modeOf(id).isNotEmpty;
    // The catalog defines how the existing workout player renders a target.
    return (move.plan ?? const <PlannedSet>[]).every((set) =>
      !(set.sec != null && set.reps == null && !timed) &&
      !(set.reps != null && set.sec == null && timed));
  }

  List<Exercise> _matches(String query) {
    final key = _normal(query);
    final list = fit.allExercises.where((ex) {
      if (fit.isArchived(ex.id)) return false;
      if (key.isEmpty) return true;
      return [ex.name, exerciseName(ex), ...ex.aliases].any((name) => _normal(name).contains(key));
    }).toList();
    list.sort((a, b) {
      int rank(Exercise ex) {
        final names = [ex.name, exerciseName(ex), ...ex.aliases].map(_normal);
        if (names.contains(key)) return 0;
        if (names.any((name) => name.startsWith(key))) return 1;
        return 2;
      }
      final cmp = rank(a).compareTo(rank(b));
      return cmp == 0 ? exerciseName(a).compareTo(exerciseName(b)) : cmp;
    });
    return list;
  }

  Future<Exercise?> _pick({String initial = '', bool? timed}) async {
    var query = initial;
    return showDialog<Exercise>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (context, update) {
          final all = _matches(query);
          final matches = timed == null
              ? all
              : all.where((ex) => fit.modeOf(ex.id).isNotEmpty == timed).toList();
          return AlertDialog(
            title: Text(t.coahosCopy(CoahosCopy.chooseExercise)),
            content: SizedBox(
              width: 520,
              height: (MediaQuery.sizeOf(context).height * .55).clamp(180.0, 460.0).toDouble(),
              child: Column(
                children: [
                  TextFormField(
                    initialValue: initial,
                    autofocus: true,
                    decoration: InputDecoration(
                      prefixIcon: Icon(Icons.search),
                      hintText: t.coahosCopy(CoahosCopy.searchNameOrAlias),
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (value) => update(() => query = value),
                  ),
                  const SizedBox(height: 8),
                  if (timed != null)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text(timed ? 'Showing time-based movements' : 'Showing repetition-based movements'),
                    ),
                  Expanded(
                    child: matches.isEmpty
                        ? Center(child: Text(t.coahosCopy(CoahosCopy.noMatchingExercisesTryAnotherNameOrCreate)))
                        : ListView.builder(
                            itemCount: matches.length,
                            itemBuilder: (_, i) {
                              final ex = matches[i];
                              return ListTile(
                                title: Text(exerciseName(ex)),
                                subtitle: Text('${muscleLabel(ex.primary)} · ${ex.equipment}'),
                                trailing: const Icon(Icons.add_circle_outline),
                                onTap: () => Navigator.pop(dialog, ex),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
            actions: [TextButton(onPressed: () => Navigator.pop(dialog), child: Text(t.cancel))],
          );
        },
      ),
    );
  }

  bool? _targetType(_Move move) {
    final plan = move.plan;
    if (plan == null || plan.isEmpty) return null;
    if (plan.any((p) => p.sec != null && p.reps == null)) return true;
    if (plan.any((p) => p.reps != null)) return false;
    return null;
  }

  _Move _newMove(Exercise ex) {
    final timed = fit.modeOf(ex.id).isNotEmpty;
    return _Move(exerciseName(ex), ex.id, [
      PlannedSet(reps: timed ? null : 10, sec: timed ? 30 : null),
    ], 1);
  }

  Future<void> _addMove({_Part? part, _Block? block}) async {
    final ex = await _pick();
    if (ex == null || !mounted) return;
    final move = _newMove(ex);
    _change(() {
      if (block != null) {
        block.moves.add(move);
      } else {
        (part ?? _root()).blocks.add(_Block(null, [move]));
      }
      if (part != null) _collapsed.remove(part);
    });
    await _edit(move, grouped: block != null);
  }

  void _customMove({_Part? part, _Block? block, _Move? resolve}) {
    showCreateExerciseSheet(
      context,
      initialName: resolve?.name ?? '',
      onCreated: (id) {
        if (!mounted) return;
        final ex = fit.exerciseById(id);
        if (ex == null) return;
        _change(() {
          if (resolve != null) {
            resolve.id = id;
          } else if (block != null) {
            block.moves.add(_newMove(ex));
          } else {
            (part ?? _root()).blocks.add(_Block(null, [_newMove(ex)]));
          }
          if (part != null) _collapsed.remove(part);
        });
      },
    );
  }

  Future<void> _resolve(_Move move) async {
    final ex = await _pick(initial: move.name, timed: _targetType(move));
    if (ex == null || !mounted) return;
    _change(() => move.id = ex.id);
  }

  Future<void> _addGroup([_Part? part]) async {
    final ex = await _pick();
    if (ex == null || !mounted) return;
    final move = _newMove(ex);
    _change(() {
      final target = part ?? _root();
      target.blocks.add(_Block(2, [move]));
      _collapsed.remove(target);
    });
    await _edit(move, grouped: true);
  }

  Future<void> _edit(_Move move, {required bool grouped}) async {
    final id = move.id;
    if (id == null || !mounted) return;
    final result = await showDialog<List<PlannedSet>>(
      context: context,
      builder: (_) => _PrescriptionDialog(
        title: fit.exerciseById(id)?.name ?? move.name,
        timed: fit.modeOf(id).isNotEmpty,
        cardio: fit.modeOf(id) == 'cardio',
        grouped: grouped,
        initial: move.plan ?? List.generate(grouped ? 1 : move.count, (_) => const PlannedSet()),
      ),
    );
    if (result == null || !mounted) return;
    _change(() {
      move.plan = result;
      move.count = result.length;
    });
  }

  Future<void> _import() async {
    final parsed = await showDialog<RoutineNotation>(
      context: context,
      builder: (_) => const _NotationDialog(),
    );
    if (parsed == null || !mounted) return;
    if (_blocks.isNotEmpty && !await _confirm('Replace the current draft?',
        'The imported routine will replace the exercises in this editor only. Your saved routine stays unchanged until you save.', 'Replace draft')) return;
    if (!mounted) return;
    _change(() {
      _name.text = parsed.name;
      _parts.clear();
      _collapsed.clear();
      for (final block in parsed.blocks) {
        if (_parts.isEmpty || _parts.last.title != block.section) _parts.add(_Part(block.section));
        _parts.last.blocks.add(_Block(block.rounds, [
          for (final move in block.moves) _importedMove(move),
        ]));
      }
    });
  }

  _Move _importedMove(NotationMove move) {
    final key = _normal(move.name);
    final matches = _matches(move.name).where((ex) =>
      [ex.name, exerciseName(ex), ...ex.aliases].any((name) => _normal(name) == key) &&
      (fit.modeOf(ex.id).isNotEmpty == (move.set.sec != null))
    ).toList();
    return _Move(move.name, matches.length == 1 ? matches.single.id : null, [move.set], 1);
  }

  String? _validation() {
    if (_name.text.trim().isEmpty) return 'Enter a routine name.';
    if (_blocks.isEmpty) return 'Add at least one exercise.';
    if (_parts.any((part) => part.title != null && part.blocks.isEmpty)) return 'Add an exercise to every section or remove the empty section.';
    final titles = _parts.map((part) => part.title?.toLowerCase()).whereType<String>().toList();
    if (titles.toSet().length != titles.length) return 'Section names must be unique.';
    if (_moves.any((move) => !_compatible(move))) return 'Resolve every exercise and its target type before saving.';
    if (_blocks.any((block) => block.moves.isEmpty)) return 'Groups must contain at least one exercise.';
    return null;
  }

  Routine _materialize() {
    final next = Routine(
      _source.id,
      _name.text.trim(),
      [],
      group: _source.group,
      color: _source.color,
      archived: _source.archived,
      ladders: [for (final ladder in _source.ladders) [...ladder]],
    );
    // Existing slot keys are retained even when the exercise is reordered.
    // Allocate new occurrences only after reserving the surviving keys.
    final reserved = {
      for (final move in _moves)
        if (move.originalSlot != null && slotExercise(move.originalSlot!) == move.id) move.originalSlot!,
    };
    final allocated = <String>{...reserved};
    var groupNumber = 0;
    for (final part in _parts) {
      for (final block in part.blocks) {
        final members = <String>[];
        for (final move in block.moves) {
          final id = move.id!;
          String slot;
          if (move.originalSlot != null && reserved.contains(move.originalSlot)) {
            slot = move.originalSlot!;
          } else {
            slot = id;
            var suffix = 2;
            while (allocated.contains(slot)) {
              slot = '$id#$suffix';
              suffix++;
            }
            allocated.add(slot);
          }
          members.add(slot);
          next.exerciseIds.add(slot);
          if (part.title != null) next.sections[slot] = part.title!;
          next.sets[slot] = move.count;
          if (move.plan != null) next.plan[slot] = List.of(move.plan!);
          final old = move.originalSlot;
          if (old != null && slotExercise(old) == id) {
            if (_source.rest.containsKey(old)) next.rest[slot] = _source.rest[old]!;
            if (_source.alts.containsKey(old)) next.alts[slot] = [..._source.alts[old]!];
            if (_source.exerciseNotes.containsKey(old)) next.exerciseNotes[slot] = _source.exerciseNotes[old]!;
          }
        }
        if (block.rounds != null) {
          final groupId = block.groupId ?? 'builder-${DateTime.now().microsecondsSinceEpoch}-${groupNumber++}';
          next.exerciseGroups.add(RoutineExerciseGroup(
            groupId,
            block.title.trim().isEmpty ? 'Repeat group' : block.title.trim(),
            members,
            rounds: block.rounds!,
          ));
        }
      }
    }
    // A legacy link connects adjacent slots. Keep it only when the same
    // adjacent pair still exists, rather than silently linking another move.
    for (var i = 0; i + 1 < next.exerciseIds.length; i++) {
      final slot = next.exerciseIds[i];
      final oldIndex = _source.exerciseIds.indexOf(slot);
      if (oldIndex < 0 || oldIndex + 1 >= _source.exerciseIds.length ||
          _source.exerciseIds[oldIndex + 1] != next.exerciseIds[i + 1]) continue;
      if (_source.chained.contains(slot)) next.chained.add(slot);
      if (_source.jumped.contains(slot)) next.jumped.add(slot);
    }
    return next;
  }

  Future<void> _toggleWeekday(int day) async {
    if (!_weekdays.contains(day) && !fit.multiPlan &&
        fit.planIdsOn(day).any((id) => id != _source.id)) {
      if (!await _confirm(t.weekday(day), t.coahosCopy(CoahosCopy.replaceScheduledRoutine),
          t.coahosCopy(CoahosCopy.apply)) || !mounted) return;
    }
    _change(() {
      if (!_weekdays.remove(day)) _weekdays.add(day);
    });
  }

  void _save({bool start = false}) {
    final error = _validation();
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    final changes = <int, bool>{
      for (final entry in _initialPlanByDay.entries)
        if (_weekdays.contains(entry.key) != entry.value.contains(_source.id))
          entry.key: _weekdays.contains(entry.key),
    };
    if (changes.isNotEmpty && (fit.multiPlan != _initialMultiPlan ||
        changes.keys.any((day) => fit.planIdsOn(day).join('\u0000') != _initialPlanByDay[day]!.join('\u0000')))) {
      setState(() => _error = t.coahosCopy(CoahosCopy.scheduleChanged));
      return;
    }
    final next = _materialize();
    if (!fit.saveRoutineStructure(next, scheduleChanges: changes)) {
      setState(() => _error = 'The routine changed or could not be saved. Reopen the editor and try again.');
      return;
    }
    _dirty = false;
    if (start) {
      fit.startRoutine(next);
    } else {
      fit.closeRoutineEdit();
    }
  }

  String _target(PlannedSet set) {
    final pieces = <String>[];
    if (set.kind != SetKind.normal) pieces.add(set.kind.name);
    if (set.sec != null) pieces.add(set.sec! >= 60 && set.sec! % 60 == 0 ? '${set.sec! ~/ 60} min' : '${set.sec} sec');
    if (set.repsLabel != null) pieces.add('${set.repsLabel} reps');
    if (set.km != null) pieces.add('${set.km} km');
    if (set.weightKg != null) pieces.add('${set.weightKg!.toStringAsFixed(set.weightKg! % 1 == 0 ? 0 : 1)} kg');
    if (set.equipment?.trim().isNotEmpty == true) pieces.add(set.equipment!);
    if (set.executionMode == ExecutionMode.each) pieces.add('Each side');
    if (set.executionMode == ExecutionMode.pair) pieces.add('Pair');
    return pieces.isEmpty ? 'Automatic' : pieces.join(' · ');
  }

  Widget _icon(IconData icon, String label, VoidCallback? action) =>
      IconButton(tooltip: label, onPressed: action, icon: Icon(icon, size: 19), visualDensity: VisualDensity.compact);

  Widget _moveRow(_Move move, _Block block, _Part part, int i) {
    final gc = context.gc;
    final grouped = block.rounds != null;
    final ex = move.id == null ? null : fit.exerciseById(move.id!);
    final valid = _compatible(move);
    final plan = move.plan;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: gc.bgRaised,
          border: Border.all(color: valid ? gc.border : gc.warn),
          borderRadius: BorderRadius.circular(13),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 9, 6, 9),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(valid ? Icons.fitness_center : Icons.warning_amber_rounded,
                      color: valid ? gc.textSecondary : gc.warn, size: 19),
                  const SizedBox(width: 9),
                  Expanded(
                    child: InkWell(
                      onTap: ex == null ? () => _resolve(move) : () => _edit(move, grouped: grouped),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(ex == null ? move.name : exerciseName(ex),
                              style: TextStyle(fontWeight: FontWeight.w700, color: gc.text, fontSize: 15)),
                          if (ex != null && _normal(move.name) != _normal(ex.name))
                            Text('Imported as ${move.name}', style: TextStyle(color: gc.textSecondary, fontSize: 11)),
                          const SizedBox(height: 3),
                          Text(
                            plan == null ? '${move.count} sets · Automatic'
                                : plan.map(_target).join('  /  '),
                            style: TextStyle(fontSize: 12, height: 1.4, color: gc.textSecondary),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (ex != null) _icon(Icons.edit_outlined, 'Edit prescription', () => _edit(move, grouped: grouped)),
                  PopupMenuButton<String>(
                    tooltip: 'Exercise actions',
                    onSelected: (action) {
                      switch (action) {
                        case 'match':
                          _resolve(move);
                        case 'custom':
                          _customMove(resolve: move);
                        case 'up':
                          _swap(block.moves, i, -1);
                        case 'down':
                          _swap(block.moves, i, 1);
                        case 'duplicate':
                          _change(() {
                            final copy = _Move(move.name, move.id, move.plan?.toList(), move.count);
                            if (grouped) {
                              block.moves.insert(i + 1, copy);
                            } else {
                              part.blocks.insert(part.blocks.indexOf(block) + 1, _Block(null, [copy]));
                            }
                          });
                        case 'remove':
                          _change(() {
                            block.moves.remove(move);
                            if (block.moves.isEmpty) part.blocks.remove(block);
                            if (part.title == null && part.blocks.isEmpty) _parts.remove(part);
                          });
                      }
                    },
                    itemBuilder: (_) => [
                      PopupMenuItem(value: 'match', child: Text(t.coahosCopy(CoahosCopy.chooseExercise))),
                      PopupMenuItem(value: 'custom', child: Text(t.coahosCopy(CoahosCopy.createCustomExercise))),
                      if (grouped && i > 0) PopupMenuItem(value: 'up', child: Text(t.planMoveUp)),
                      if (grouped && i + 1 < block.moves.length) PopupMenuItem(value: 'down', child: Text(t.planMoveDown)),
                      PopupMenuItem(value: 'duplicate', child: Text(t.coahosCopy(CoahosCopy.duplicateOccurrence))),
                      PopupMenuItem(value: 'remove', child: Text(t.coahosCopy(CoahosCopy.remove))),
                    ],
                    icon: const Icon(Icons.more_vert, size: 20),
                  ),
                ],
              ),
              if (!valid)
                Padding(
                  padding: const EdgeInsets.only(top: 5, left: 28),
                  child: Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 5,
                    children: [
                      Text(ex == null ? 'Exercise not matched' : 'Target type does not match exercise',
                          style: TextStyle(color: gc.warn, fontSize: 12)),
                      TextButton(onPressed: () => _resolve(move), child: Text(t.coahosCopy(CoahosCopy.choose))),
                      if (ex == null) TextButton(onPressed: () => _customMove(resolve: move), child: Text(t.coahosCopy(CoahosCopy.createCustom))),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _block(_Part part, _Block block, int i) {
    final gc = context.gc;
    final grouped = block.rounds != null;
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            if (grouped) ...[
              Icon(Icons.repeat, color: gc.accent, size: 19),
              const SizedBox(width: 6),
              Expanded(
                child: Text(block.title.trim().isEmpty ? 'Repeat group' : block.title,
                    style: TextStyle(fontWeight: FontWeight.w700, color: gc.accent)),
              ),
              _icon(Icons.remove_circle_outline, 'Fewer rounds', block.rounds! > 1
                  ? () => _change(() => block.rounds = block.rounds! - 1) : null),
              Text('${block.rounds}×', style: TextStyle(fontWeight: FontWeight.w800, color: gc.text)),
              _icon(Icons.add_circle_outline, 'More rounds', block.rounds! < 50
                  ? () => _change(() => block.rounds = block.rounds! + 1) : null),
            ] else ...[
              Expanded(child: Text(t.noteExerciseLabel, style: TextStyle(fontSize: 10, letterSpacing: 1, color: gc.textSecondary))),
            ],
            PopupMenuButton<String>(
              tooltip: 'Block actions',
              onSelected: (value) async {
                if (value == 'up') _swap(part.blocks, i, -1);
                if (value == 'down') _swap(part.blocks, i, 1);
                if (value == 'rename') {
                  final title = await _askTitle('Group label (optional)', initial: block.title, allowEmpty: true);
                  if (title != null && mounted) _change(() => block.title = title);
                }
                if (value == 'rounds') {
                  final title = await _askTitle('Number of rounds (1–50)', initial: '${block.rounds}');
                  final n = int.tryParse(title ?? '');
                  if (n != null && n >= 1 && n <= 50 && mounted) _change(() => block.rounds = n);
                }
                if (value == 'remove' && await _confirm('Remove block?', 'This removes its exercises from the draft.', 'Remove') && mounted) {
                  _change(() {
                    part.blocks.remove(block);
                    if (part.title == null && part.blocks.isEmpty) _parts.remove(part);
                  });
                }
                if (value == 'move') {
                  final destination = await showDialog<_Part>(
                    context: context,
                    builder: (dialog) => SimpleDialog(
                      title: Text(t.coahosCopy(CoahosCopy.moveBlockTo)),
                      children: [
                        for (final other in _parts.where((p) => p != part))
                          SimpleDialogOption(onPressed: () => Navigator.pop(dialog, other),
                            child: Text(other.title ?? 'Outside section')),
                        SimpleDialogOption(onPressed: () => Navigator.pop(dialog, _Part(null)),
                          child: Text(t.coahosCopy(CoahosCopy.outsideSectionAtEnd))),
                      ],
                    ),
                  );
                  if (destination != null && mounted) _change(() {
                    part.blocks.remove(block);
                    if (!_parts.contains(destination)) _parts.add(destination);
                    destination.blocks.add(block);
                    if (part.title == null && part.blocks.isEmpty) _parts.remove(part);
                    _collapsed.remove(destination);
                  });
                }
              },
              itemBuilder: (_) => [
                if (i > 0) PopupMenuItem(value: 'up', child: Text(t.coahosCopy(CoahosCopy.moveBlockUp))),
                if (i + 1 < part.blocks.length) PopupMenuItem(value: 'down', child: Text(t.coahosCopy(CoahosCopy.moveBlockDown))),
                PopupMenuItem(value: 'move', child: Text(t.coahosCopy(CoahosCopy.moveToSection))),
                if (grouped) PopupMenuItem(value: 'rename', child: Text(t.groupRename)),
                if (grouped) PopupMenuItem(value: 'rounds', child: Text(t.coahosCopy(CoahosCopy.setRoundCount))),
                PopupMenuItem(value: 'remove', child: Text(t.coahosCopy(CoahosCopy.removeBlock))),
              ],
              icon: const Icon(Icons.more_horiz, size: 20),
            ),
          ],
        ),
        for (var j = 0; j < block.moves.length; j++) _moveRow(block.moves[j], block, part, j),
        if (grouped)
          Wrap(
            spacing: 8,
            children: [
              TextButton.icon(onPressed: () => _addMove(part: part, block: block), icon: const Icon(Icons.add, size: 17), label: Text(t.circuitAdd)),
              TextButton(onPressed: () => _customMove(part: part, block: block), child: Text(t.coahosCopy(CoahosCopy.createCustom))),
            ],
          ),
      ],
    );
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: EdgeInsets.all(grouped ? 10 : 2),
      decoration: grouped ? BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        color: gc.accentSoft,
        border: Border.all(color: gc.accent.withValues(alpha: .45)),
      ) : null,
      child: content,
    );
  }

  Widget _sectionCard(_Part part, int i, {bool footer = false}) {
    final gc = context.gc;
    final collapsed = _collapsed.contains(part);
    return Container(
      margin: EdgeInsets.only(bottom: footer || collapsed ? 16 : 6),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: gc.bg,
        border: Border.all(color: gc.border),
        borderRadius: BorderRadius.circular(19),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!footer) Row(
            children: [
              _icon(collapsed ? Icons.chevron_right : Icons.expand_more, collapsed ? 'Expand section' : 'Collapse section',
                () => setState(() => collapsed ? _collapsed.remove(part) : _collapsed.add(part))),
              const SizedBox(width: 3),
              Expanded(
                child: InkWell(
                  onTap: () => setState(() => collapsed ? _collapsed.remove(part) : _collapsed.add(part)),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(part.title ?? 'Outside section', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: gc.text)),
                      Text('${part.blocks.length} blocks · ${part.blocks.fold<int>(0, (n, b) => n + b.moves.length)} movements',
                          style: TextStyle(fontSize: 11, color: gc.textSecondary)),
                    ],
                  ),
                ),
              ),
              PopupMenuButton<String>(
                tooltip: 'Section actions',
                onSelected: (value) async {
                  if (value == 'up') _swap(_parts, i, -1);
                  if (value == 'down') _swap(_parts, i, 1);
                  if (value == 'rename') await _section(part);
                  if (value == 'ungroup') _change(() => part.title = null);
                  if (value == 'remove' && await _confirm('Remove section?', 'All its blocks will be removed from this draft.', 'Remove') && mounted) {
                    _change(() => _parts.remove(part));
                  }
                },
                itemBuilder: (_) => [
                  if (i > 0) PopupMenuItem(value: 'up', child: Text(t.coahosCopy(CoahosCopy.moveSectionUp))),
                  if (i + 1 < _parts.length) PopupMenuItem(value: 'down', child: Text(t.coahosCopy(CoahosCopy.moveSectionDown))),
                  if (part.title != null) PopupMenuItem(value: 'rename', child: Text(t.coahosCopy(CoahosCopy.renameSection))),
                  if (part.title != null) PopupMenuItem(value: 'ungroup', child: Text(t.coahosCopy(CoahosCopy.removeSectionKeepBlocks))),
                  PopupMenuItem(value: 'remove', child: Text(t.coahosCopy(CoahosCopy.removeAll))),
                ],
              ),
            ],
          ),
          if (footer) ...[
            if (part.blocks.isEmpty)
              Padding(
                padding: const EdgeInsets.all(8),
                child: Text(t.coahosCopy(CoahosCopy.addTheFirstExerciseOrRepeatGroup), style: TextStyle(color: gc.textSecondary)),
              ),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                OutlinedButton.icon(onPressed: () => _addMove(part: part), icon: const Icon(Icons.add, size: 17), label: Text(t.recapCardLift)),
                OutlinedButton.icon(onPressed: () => _addGroup(part), icon: const Icon(Icons.repeat, size: 17), label: Text(t.routineGroup)),
                TextButton(onPressed: () => _customMove(part: part), child: Text(t.custom)),
              ],
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final gc = context.gc;
    final count = _moves.length;
    final unresolved = _moves.where((move) => !_compatible(move)).length;
    final total = _blocks.fold<int>(0, (n, block) => n + block.moves.fold<int>(
      0, (sum, move) => sum + (block.rounds ?? move.count)));
    // Lazily build headers, blocks and footers; a large section no longer
    // creates every exercise row during the initial layout or on each scroll.
    final rows = <(int, int)>[
      for (var i = 0; i < _parts.length; i++) ...[
        (i, -1),
        if (!_collapsed.contains(_parts[i])) ...[
          for (var j = 0; j < _parts[i].blocks.length; j++) (i, j),
          (i, -2),
        ],
      ],
    ];
    return SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
            child: Row(
              children: [
                _icon(Icons.arrow_back, 'Back to routines', () => _leave()),
                Expanded(
                  child: Text(t.coahosCopy(CoahosCopy.routineBuilder), style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: gc.text)),
                ),
                PopupMenuButton<String>(
                  tooltip: 'Builder options',
                  onSelected: (value) {
                    if (value == 'classic') _leave(classic: true);
                    if (value == 'import') _import();
                    if (value == 'expand') setState(() => _collapsed.clear());
                    if (value == 'collapse') setState(() => _collapsed.addAll(_parts));
                  },
                  itemBuilder: (_) => [
                    PopupMenuItem(value: 'import', child: Text(t.coahosCopy(CoahosCopy.pasteStructuredRoutine))),
                    PopupMenuItem(value: 'expand', child: Text(t.coahosCopy(CoahosCopy.expandAllSections))),
                    PopupMenuItem(value: 'collapse', child: Text(t.coahosCopy(CoahosCopy.collapseAllSections))),
                    PopupMenuItem(value: 'classic', child: Text(t.coahosCopy(CoahosCopy.classicEditorSchedule))),
                  ],
                ),
              ],
            ),
          ),
          Expanded(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 850),
                child: ListView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                  itemCount: rows.length + 1,
                  itemBuilder: (_, index) {
                    if (index > 0) {
                      final (i, j) = rows[index - 1];
                      final part = _parts[i];
                      if (j < 0) return _sectionCard(part, i, footer: j == -2);
                      return Padding(padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: RepaintBoundary(child: _block(part, part.blocks[j], j)));
                    }
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                      TextField(
                        controller: _name,
                        onChanged: (_) => _change(() {}),
                        style: TextStyle(fontSize: 23, fontWeight: FontWeight.w800, color: gc.text),
                        decoration: InputDecoration(labelText: 'Routine name', hintText: t.coahosCopy(CoahosCopy.eGPower), border: OutlineInputBorder()),
                      ),
                      const SizedBox(height: 10),
                      Text('$count movements · $total planned sets / rounds · ${_parts.where((p) => p.title != null).length} sections',
                        style: TextStyle(color: gc.textSecondary, fontSize: 13)),
                      if (unresolved > 0)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Text('$unresolved movements need a catalog match or target correction.',
                              style: TextStyle(color: gc.warn, fontWeight: FontWeight.w600)),
                        ),
                      const SizedBox(height: 14),
                      Text(t.coahosCopy(CoahosCopy.weeklyRoutineSchedule),
                        style: Theme.of(context).textTheme.titleSmall),
                      const SizedBox(height: 4),
                      Text(t.coahosCopy(CoahosCopy.weeklyRoutineScheduleHint),
                        style: TextStyle(color: gc.textSecondary, fontSize: 12)),
                      Wrap(spacing: 6, runSpacing: 4, children: [
                        for (var i = 0; i < 7; i++)
                          FilterChip(label: Text(t.weekdayShort(fit.weekdayAt(i))),
                            selected: _weekdays.contains(fit.weekdayAt(i)),
                            onSelected: (_) => _toggleWeekday(fit.weekdayAt(i))),
                      ]),
                      const SizedBox(height: 18),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          OutlinedButton.icon(onPressed: _section, icon: const Icon(Icons.create_new_folder_outlined, size: 18), label: Text(t.coahosCopy(CoahosCopy.section))),
                          OutlinedButton.icon(onPressed: () => _addGroup(), icon: const Icon(Icons.repeat, size: 18), label: Text(t.routineGroup)),
                          OutlinedButton.icon(onPressed: () => _addMove(), icon: const Icon(Icons.add, size: 18), label: Text(t.recapCardLift)),
                          TextButton.icon(onPressed: _import, icon: const Icon(Icons.content_paste, size: 17), label: Text(t.coahosCopy(CoahosCopy.pastePlan))),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(t.coahosCopy(CoahosCopy.sectionsOrganizeThePlanGroupsRepeatTheirMovements),
                          style: TextStyle(fontSize: 12, height: 1.4, color: gc.textSecondary)),
                      const SizedBox(height: 12),
                      Wrap(spacing: 8, runSpacing: 8, children: [
                        FilledButton.tonalIcon(
                          onPressed: !_dirty && count > 0 ? () => openRoutineLogEditor(context, _source) : null,
                          icon: const Icon(Icons.event_note_outlined, size: 18),
                          label: Text(t.coahosCopy(CoahosCopy.logWorkout)),
                        ),
                        TextButton.icon(onPressed: count > 0 && unresolved == 0
                            ? () => showRoutineMuscleLoad(context, _materialize()) : null,
                          icon: const Icon(Icons.bar_chart, size: 18),
                          label: Text(t.coahosCopy(CoahosCopy.plannedMuscleLoad))),
                        TextButton.icon(onPressed: !_dirty && count > 0 ? () => showRoutineProgress(context, _source) : null,
                          icon: const Icon(Icons.show_chart, size: 18), label: Text(t.coahosCopy(CoahosCopy.routineProgress))),
                        TextButton.icon(onPressed: !_dirty ? () => fit.pushRoute('workout-logs') : null,
                          icon: const Icon(Icons.history, size: 18), label: Text(t.coahosCopy(CoahosCopy.workoutLogs))),
                      ]),
                      if (_dirty) Text(t.coahosCopy(CoahosCopy.saveRoutineChangesBeforeCreatingAWorkoutLog), style: TextStyle(color: gc.textSecondary, fontSize: 12)),
                      const SizedBox(height: 18),
                      if (_parts.isEmpty)
                        Container(
                          padding: const EdgeInsets.all(24),
                          decoration: BoxDecoration(border: Border.all(color: gc.border), borderRadius: BorderRadius.circular(18)),
                          child: Column(
                            children: [
                              Icon(Icons.view_agenda_outlined, size: 36, color: gc.accent),
                              const SizedBox(height: 10),
                              Text(t.coahosCopy(CoahosCopy.buildYourFirstBlock), style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                              const SizedBox(height: 8),
                              Text(t.coahosCopy(CoahosCopy.addASectionARepeatingGroupOrAn), textAlign: TextAlign.center),
                              const SizedBox(height: 14),
                              FilledButton.icon(onPressed: _section, icon: const Icon(Icons.add), label: Text(t.coahosCopy(CoahosCopy.addSection))),
                              TextButton(onPressed: _import, child: Text(t.coahosCopy(CoahosCopy.pasteAWrittenPlan))),
                            ],
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
          Container(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
            decoration: BoxDecoration(color: gc.bgRaised, border: Border(top: BorderSide(color: gc.border))),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_error != null) Padding(
                  padding: const EdgeInsets.only(bottom: 9),
                  child: Text(_error!, style: TextStyle(color: gc.danger, fontWeight: FontWeight.w600)),
                ),
                Text(_dirty ? 'Unsaved routine changes' : 'Saved routine', style: TextStyle(color: gc.textSecondary, fontSize: 11)),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(child: OutlinedButton(onPressed: count == 0 ? null : () => _save(start: true), child: Text(t.coahosCopy(CoahosCopy.saveStart)))),
                    const SizedBox(width: 8),
                    Expanded(child: FilledButton(onPressed: () => _save(), child: Text(t.coahosCopy(CoahosCopy.saveRoutine)))),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _TargetDraft {
  _TargetDraft(PlannedSet set, bool timed)
    : target = (timed ? set.sec : set.reps)?.toString() ?? '',
      max = set.repsMax?.toString() ?? '',
      weight = set.weightKg?.toString() ?? '',
      equipment = set.equipment ?? '',
      km = set.km?.toString() ?? '',
      kind = set.kind,
      mode = timed ? ExecutionMode.normal : set.executionMode;
  String target, max, weight, equipment, km;
  SetKind kind;
  ExecutionMode mode;

  PlannedSet? parse(bool timed, bool cardio) {
    final count = target.trim().isEmpty ? null : int.tryParse(target.trim());
    final load = weight.trim().isEmpty ? null : double.tryParse(weight.trim());
    final upper = max.trim().isEmpty ? null : int.tryParse(max.trim());
    final distance = km.trim().isEmpty ? null : double.tryParse(km.trim());
    if (target.trim().isNotEmpty && (count == null || count <= 0)) return null;
    if (weight.trim().isNotEmpty && (load == null || !load.isFinite || load < 0)) return null;
    if (!timed && max.trim().isNotEmpty && (upper == null || count == null || upper < count)) return null;
    if (cardio && km.trim().isNotEmpty && (distance == null || !distance.isFinite || distance < 0)) return null;
    return PlannedSet(
      reps: timed ? null : count,
      repsMax: timed ? null : upper,
      sec: timed ? count : null,
      km: cardio ? distance : null,
      weightKg: load,
      equipment: equipment.trim().isEmpty ? null : equipment.trim(),
      executionMode: timed ? ExecutionMode.normal : mode,
      kind: kind,
    );
  }
}

class _PrescriptionDialog extends StatefulWidget {
  const _PrescriptionDialog({required this.title, required this.timed, required this.cardio,
    required this.grouped, required this.initial});
  final String title;
  final bool timed, cardio, grouped;
  final List<PlannedSet> initial;

  @override
  State<_PrescriptionDialog> createState() => _PrescriptionDialogState();
}

class _PrescriptionDialogState extends State<_PrescriptionDialog> {
  late final List<_TargetDraft> _rows = [
    for (final set in widget.initial) _TargetDraft(set, widget.timed),
  ];
  String? _error;

  Widget _field(String label, String value, ValueChanged<String> change, {bool numeric = true}) =>
      TextFormField(
        initialValue: value,
        keyboardType: numeric ? const TextInputType.numberWithOptions(decimal: true) : TextInputType.text,
        decoration: InputDecoration(labelText: label, border: const OutlineInputBorder(), isDense: true),
        onChanged: change,
      );

  Widget _row(_TargetDraft row, int i) {
    return Padding(
      key: ObjectKey(row),
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text(widget.grouped ? 'Target per round' : 'Set ${i + 1}', style: const TextStyle(fontWeight: FontWeight.w700))),
              if (!widget.grouped && _rows.length > 1)
                IconButton(tooltip: 'Remove set', onPressed: () => setState(() => _rows.removeAt(i)), icon: const Icon(Icons.close, size: 17)),
            ],
          ),
          Row(
            children: [
              Expanded(child: _field(widget.timed ? 'Seconds' : 'Reps', row.target, (v) => row.target = v)),
              const SizedBox(width: 9),
              Expanded(child: _field('Load (kg)', row.weight, (v) => row.weight = v)),
            ],
          ),
          const SizedBox(height: 9),
          _field('Equipment (optional)', row.equipment, (v) => row.equipment = v, numeric: false),
          if (!widget.timed) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 7,
              runSpacing: 5,
              children: [
                for (final mode in ExecutionMode.values)
                  ChoiceChip(
                    label: Text(switch (mode) {
                      ExecutionMode.normal => 'Standard',
                      ExecutionMode.each => 'Each side',
                      ExecutionMode.pair => 'Pair',
                    }),
                    selected: row.mode == mode,
                    onSelected: (_) => setState(() => row.mode = mode),
                  ),
              ],
            ),
            if (row.mode != ExecutionMode.normal)
              Padding(
                padding: const EdgeInsets.only(top: 5),
                child: Text(row.mode == ExecutionMode.each
                    ? 'Repetitions per side; load per active side.'
                    : 'Both sides together; enter the weight of one implement.',
                    style: const TextStyle(fontSize: 12)),
              ),
          ],
          if (widget.cardio || row.max.isNotEmpty || row.kind != SetKind.normal) ...[
            const SizedBox(height: 9),
            if (widget.cardio) _field('Distance (km, optional)', row.km, (v) => row.km = v),
            if (!widget.timed && row.max.isNotEmpty) _field('Maximum reps', row.max, (v) => row.max = v),
            if (row.kind != SetKind.normal) Text('Set type: ${row.kind.name}'),
          ],
        ],
      ),
    );
  }

  void _submit() {
    final sets = _rows.map((row) => row.parse(widget.timed, widget.cardio)).toList();
    if (sets.any((set) => set == null)) {
      setState(() => _error = 'Enter valid positive targets and non-negative loads.');
      return;
    }
    if (widget.grouped && sets.where((set) => set!.kind != SetKind.warmup).length != 1) {
      setState(() => _error = 'A repeat group has exactly one working target per movement.');
      return;
    }
    Navigator.pop(context, sets.cast<PlannedSet>());
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: SizedBox(
      width: 470,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(widget.grouped ? 'This target is repeated once in each group round.'
                : 'Enter a target for each set. Blank fields use the existing automatic target. Enter 0 kg for no external load.'),
            const SizedBox(height: 14),
            for (var i = 0; i < _rows.length; i++) _row(_rows[i], i),
            if (!widget.grouped && _rows.length < 20)
              OutlinedButton.icon(
                onPressed: () => setState(() => _rows.add(_TargetDraft(
                  _rows.last.parse(widget.timed, widget.cardio) ?? const PlannedSet(), widget.timed))),
                icon: const Icon(Icons.add),
                label: Text(t.coahosCopy(CoahosCopy.addSet)),
              ),
            if (_error != null) Text(_error!, style: TextStyle(color: context.gc.danger)),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(t.cancel)),
      FilledButton(onPressed: _submit, child: Text(t.coahosCopy(CoahosCopy.apply))),
    ],
  );
}

class _NotationDialog extends StatefulWidget {
  const _NotationDialog();
  @override
  State<_NotationDialog> createState() => _NotationDialogState();
}

class _NotationDialogState extends State<_NotationDialog> {
  final _text = TextEditingController();
  String? _error;
  RoutineNotation? _parsed;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _parse() {
    try {
      final parsed = parseRoutineNotation(_text.text);
      setState(() { _parsed = parsed; _error = null; });
    } on FormatException catch (error) {
      setState(() { _parsed = null; _error = error.message.toString(); });
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(t.coahosCopy(CoahosCopy.pasteStructuredRoutine)),
    content: SizedBox(
      width: 570,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(t.coahosCopy(CoahosCopy.useAndForSectionsForSectionTitlesAnd)),
            const SizedBox(height: 12),
            TextField(
              controller: _text,
              minLines: 5,
              maxLines: 10,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                hintText: coahosNotationExample,
              ),
              onChanged: (_) => setState(() { _parsed = null; _error = null; }),
            ),
            if (_error != null)
              Padding(padding: const EdgeInsets.only(top: 10), child: Text(_error!, style: TextStyle(color: context.gc.danger))),
            if (_parsed != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text('${_parsed!.name} · ${_parsed!.blocks.length} ordered blocks · ${_parsed!.blocks.fold<int>(0, (n, block) => n + block.moves.length)} movements. Review and match exercises before saving.'),
              ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(t.cancel)),
      if (_parsed == null) FilledButton(onPressed: _parse, child: Text(t.coahosCopy(CoahosCopy.preview)))
      else FilledButton(onPressed: () => Navigator.pop(context, _parsed), child: Text(t.coahosCopy(CoahosCopy.useDraft))),
    ],
  );
}
