import 'package:flutter/material.dart';
import '../l10n/coahos_copy.dart';
import '../l10n/l10n.dart';
import '../models/workout.dart';
import '../services/routine_log.dart';
import '../services/routine_muscle_load.dart';
import '../state/fit_state.dart';
import '../widgets/body_map.dart';

Future<void> showRoutineMuscleLoad(BuildContext context, Routine routine) async {
  try {
    final targets = routineLogTargets(routine, exerciseById: fit.exerciseById,
      modeOf: fit.modeOf, setCount: (slot) => fit.routineSets(routine, slot));
    final load = plannedRoutineMuscles(targets, exerciseById: fit.exerciseById,
      countsForMuscles: fit.countsForMuscles);
    await showModalBottomSheet<void>(context: context, isScrollControlled: true,
      showDragHandle: true, builder: (_) => _MuscleLoadSheet(name: routine.name, load: load));
  } on StateError {
    if (context.mounted) ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(t.coahosCopy(CoahosCopy.muscleLoadUnavailable))));
  }
}

class _MuscleLoadSheet extends StatefulWidget {
  const _MuscleLoadSheet({required this.name, required this.load});
  final String name;
  final RoutineMuscleLoad load;

  @override
  State<_MuscleLoadSheet> createState() => _MuscleLoadSheetState();
}

class _MuscleLoadSheetState extends State<_MuscleLoadSheet> {
  bool _volume = true;
  @override
  Widget build(BuildContext context) {
    final load = widget.load;
    final values = _volume ? load.volume : load.sets;
    final ranked = values.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    final top = ranked.firstOrNull?.value ?? 0;
    final unit = _volume ? 'kg × reps' : t.coahosCopy(CoahosCopy.setEquivalents);
    return SafeArea(child: FractionallySizedBox(heightFactor: .88,
      child: ListView(padding: const EdgeInsets.fromLTRB(20, 6, 20, 24), children: [
        Text(t.coahosCopy(CoahosCopy.plannedMuscleLoad), style: Theme.of(context).textTheme.headlineSmall),
        Text(widget.name),
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8, children: [
          ChoiceChip(label: Text(t.coahosCopy(CoahosCopy.volumeLabel)), selected: _volume,
            onSelected: (_) => setState(() => _volume = true)),
          ChoiceChip(label: Text(t.coahosCopy(CoahosCopy.workingSets)), selected: !_volume,
            onSelected: (_) => setState(() => _volume = false)),
        ]),
        const SizedBox(height: 10),
        Text(t.coahosCopy(CoahosCopy.muscleLoadMethod)),
        if (load.rangeSets > 0) Text(t.coahosCopy(CoahosCopy.muscleLoadRanges)),
        if (load.unquantifiedSets > 0) Text('${t.coahosCopy(CoahosCopy.muscleLoadMissing)}: ${load.unquantifiedSets}'),
        const SizedBox(height: 14),
        if (ranked.isEmpty) Text(t.coahosCopy(CoahosCopy.noMetricValues))
        else ...[
          Center(child: FittedBox(fit: BoxFit.scaleDown,
            child: MiniBody(sets: values, height: 220))),
          const SizedBox(height: 16),
          for (final entry in ranked)
            Padding(padding: const EdgeInsets.only(bottom: 12), child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(children: [
                  Expanded(child: Text(t.muscle(entry.key))),
                  Text('${entry.value.toStringAsFixed(entry.value % 1 == 0 ? 0 : 1)} $unit'),
                ]),
                const SizedBox(height: 5),
                LinearProgressIndicator(value: entry.value / top, minHeight: 6),
              ],
            )),
        ],
      ]),
    ));
  }
}
