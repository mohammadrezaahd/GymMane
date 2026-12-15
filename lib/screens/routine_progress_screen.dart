import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../l10n/l10n.dart';
import '../l10n/coahos_copy.dart';
import '../models/workout.dart';
import '../services/routine_progress.dart';
import '../state/fit_state.dart';

Future<void> showRoutineProgress(BuildContext context, Routine routine) async {
  final points = routineProgress(routine.id, fit.sessions);
  await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) =>
    RoutineProgressScreen(name: fit.routineTitle(routine), points: points)));
}

Future<void> showWorkoutProgress(BuildContext context, Iterable<LoggedSession> sessions) async {
  await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) =>
    RoutineProgressScreen(name: t.coahosCopy(CoahosCopy.workoutCharts),
      points: workoutProgress(sessions), allRoutines: true)));
}

Future<void> pickRoutineProgress(BuildContext context) async {
  final routines = fit.routines.where((r) => r.exerciseIds.isNotEmpty).toList();
  if (routines.isEmpty) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(t.coahosCopy(CoahosCopy.createRoutineFirst))));
    return;
  }
  final selected = await showDialog<Routine>(context: context, builder: (dialog) =>
    SimpleDialog(title: Text(t.coahosCopy(CoahosCopy.routineProgress)), children: [
      for (final r in routines) SimpleDialogOption(onPressed: () => Navigator.pop(dialog, r),
        child: Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text(fit.routineTitle(r)))),
    ]));
  if (selected != null && context.mounted) await showRoutineProgress(context, selected);
}

String _n(num value) => value == value.round() ? value.round().toString() : value.toStringAsFixed(1);
String _date(BuildContext context, DateTime date) => MaterialLocalizations.of(context).formatShortDate(date);

class RoutineProgressScreen extends StatefulWidget {
  const RoutineProgressScreen({super.key, required this.name, required this.points, this.allRoutines = false});
  final String name;
  final List<RoutineProgressPoint> points;
  final bool allRoutines;
  @override
  State<RoutineProgressScreen> createState() => _RoutineProgressScreenState();
}

class _RoutineProgressScreenState extends State<RoutineProgressScreen> {
  int _range = 0;
  String? _exercise;
  String? _routine;
  DateTimeRange? _customRange;
  int _metric = 0;

  Future<void> _pickRange() async {
    final now = DateTime.now();
    final dates = await showDateRangePicker(context: context,
      firstDate: DateTime(1900), lastDate: DateTime(now.year, now.month, now.day),
      initialDateRange: _customRange);
    if (dates != null && mounted) setState(() { _customRange = dates; _range = -1; });
  }

  @override
  Widget build(BuildContext context) {
    final routines = <String, String>{
      for (final point in widget.points)
        if (point.session.routineId != null) point.session.routineId!: fit.sessionHeading(point.session),
    };
    final all = widget.points.where((p) => _routine == null ||
      (_routine == '__no_routine__' ? p.session.routineId == null : p.session.routineId == _routine)).toList();
    final now = DateTime.now();
    final points = all.where((p) {
      final day = DateTime(p.session.day.year, p.session.day.month, p.session.day.day);
      if (_range == -1 && _customRange != null) {
        return !day.isBefore(_customRange!.start) && !day.isAfter(_customRange!.end);
      }
      return _range == 0 || !day.isBefore(DateTime(now.year, now.month, now.day - _range + 1));
    }).toList();
    final ids = <String, String>{for (final p in all) for (final e in p.exercises.entries)
      if (e.value.sets > 0) e.key: e.value.name};
    final exercise = _exercise != null && ids.containsKey(_exercise) ? _exercise : ids.keys.firstOrNull;
    final exercisePoints = [for (final p in points) if (p.exercises[exercise] case final e?)
      if (e.sets > 0) (p.date, e)];
    final series = [
      (t.coahosCopy(CoahosCopy.highestLoad), 'kg', <(DateTime, double)>[for (final (d, e) in exercisePoints) (d, e.topLoad)]),
      (t.coahosCopy(CoahosCopy.totalReps), 'reps', <(DateTime, double)>[for (final (d, e) in exercisePoints) if (e.repSets > 0) (d, e.reps.toDouble())]),
      (t.coahosCopy(CoahosCopy.externalLoadVolume), 'kg × reps', <(DateTime, double)>[for (final (d, e) in exercisePoints) if (e.repSets > 0) (d, e.volumeKg)]),
      (t.coahosCopy(CoahosCopy.recordedMovementTime), 'sec', <(DateTime, double)>[for (final (d, e) in exercisePoints) if (e.timedSets > 0) (d, e.seconds.toDouble())]),
      (t.coahosCopy(CoahosCopy.workingSets), 'sets', <(DateTime, double)>[for (final (d, e) in exercisePoints) (d, e.sets.toDouble())]),
    ];
    final children = <Widget>[
      Text(widget.name, style: Theme.of(context).textTheme.headlineMedium),
      const SizedBox(height: 6),
      Text(t.coahosCopy(CoahosCopy.progressHint)),
      const SizedBox(height: 12),
      if (widget.allRoutines && routines.isNotEmpty)
        DropdownButtonFormField<String>(key: ValueKey(_routine),
          initialValue: _routine ?? '', isExpanded: true,
          decoration: InputDecoration(labelText: t.coahosCopy(CoahosCopy.routineFilter), border: const OutlineInputBorder()),
          items: [
            DropdownMenuItem(value: '', child: Text(t.coahosCopy(CoahosCopy.allWorkouts))),
            if (widget.points.any((p) => p.session.routineId == null))
              DropdownMenuItem(value: '__no_routine__', child: Text(t.coahosCopy(CoahosCopy.freestyleWorkouts))),
            for (final entry in routines.entries)
              DropdownMenuItem(value: entry.key, child: Text(entry.value, overflow: TextOverflow.ellipsis)),
          ],
          onChanged: (id) => setState(() { _routine = id == '' ? null : id; _exercise = null; })),
      const SizedBox(height: 8),
      Wrap(spacing: 8, runSpacing: 6, children: [
        for (final (n, label) in [(0, t.coahosCopy(CoahosCopy.allTime)), (30, t.coahosCopy(CoahosCopy.last30Days)), (90, t.coahosCopy(CoahosCopy.last90Days))])
          ChoiceChip(label: Text(label), selected: _range == n, onSelected: (_) => setState(() => _range = n)),
        FilterChip(label: Text(t.coahosCopy(CoahosCopy.customDateRange)), selected: _range == -1,
          onSelected: (_) => _pickRange()),
      ]),
      if (_range == -1 && _customRange != null)
        Text('${_date(context, _customRange!.start)} – ${_date(context, _customRange!.end)}'),
      const SizedBox(height: 12),
      if (points.isEmpty)
        Card(child: Padding(padding: const EdgeInsets.all(24), child: Text(t.coahosCopy(CoahosCopy.noRoutineWorkouts))))
      else ...[
        Text('${points.length} workouts · ${points.fold<int>(0, (n, p) => n + p.sets)} working sets',
          style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        const SizedBox(height: 12),
        Text(t.coahosCopy(CoahosCopy.exerciseProgress), style: Theme.of(context).textTheme.titleLarge),
        Text(t.coahosCopy(CoahosCopy.exerciseOccurrencesHint)),
        const SizedBox(height: 8),
        if (exercise != null) ...[
          DropdownButtonFormField<String>(key: ValueKey(exercise), initialValue: exercise, isExpanded: true,
            decoration: InputDecoration(labelText: t.coahosCopy(CoahosCopy.exerciseLabel), border: OutlineInputBorder()),
            items: [for (final e in ids.entries) DropdownMenuItem(value: e.key,
              child: Text(e.value, overflow: TextOverflow.ellipsis))],
            onChanged: (id) => setState(() => _exercise = id)),
          const SizedBox(height: 8),
          Wrap(spacing: 6, children: [for (final (i, label) in [t.coahosCopy(CoahosCopy.loadLabel), t.coahosCopy(CoahosCopy.repsLabel), t.coahosCopy(CoahosCopy.volumeLabel), t.coahosCopy(CoahosCopy.timeLabel),
            t.coahosCopy(CoahosCopy.workingSets)].indexed)
            ChoiceChip(label: Text(label), selected: _metric == i, onSelected: (_) => setState(() => _metric = i))]),
          _TrendCard(title: series[_metric].$1, unit: series[_metric].$2, points: series[_metric].$3),
        ],
        const SizedBox(height: 8),
        Text(t.coahosCopy(CoahosCopy.progressVolumeHint)),
        const SizedBox(height: 16),
        Text(t.coahosCopy(CoahosCopy.workoutOverviewCharts), style: Theme.of(context).textTheme.titleLarge),
        _TrendCard(title: t.coahosCopy(CoahosCopy.externalLoadVolume), unit: 'kg × reps', points: [for (final p in points) (p.date, p.volumeKg)]),
        _TrendCard(title: t.coahosCopy(CoahosCopy.workingSets), unit: 'sets', points: [for (final p in points) (p.date, p.sets.toDouble())]),
        _TrendCard(title: t.coahosCopy(CoahosCopy.workoutCompletion), unit: '%', points: [for (final p in points) if (p.completion case final c?) (p.date, c)]),
        _TrendCard(title: t.coahosCopy(CoahosCopy.sessionDuration), unit: 'min', points: [for (final p in points) if (p.minutes > 0) (p.date, p.minutes)]),
        const SizedBox(height: 12),
        Text(t.coahosCopy(CoahosCopy.recentWorkouts), style: Theme.of(context).textTheme.titleLarge),
        for (final p in points.reversed.take(12))
          ListTile(title: Text(_date(context, p.session.day)), subtitle: Text('${p.sets} sets · ${_n(p.volumeKg)} kg · ${_n(p.minutes)} min'),
            trailing: const Icon(Icons.chevron_right), onTap: () { Navigator.pop(context); fit.openWorkout(p.session); }),
      ],
    ];
    return Scaffold(appBar: AppBar(title: Text(t.coahosCopy(
      widget.allRoutines ? CoahosCopy.workoutCharts : CoahosCopy.routineProgress))),
      body: SafeArea(child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 760),
        child: ListView.builder(padding: const EdgeInsets.all(16), itemCount: children.length,
          itemBuilder: (_, i) => children[i])))));
  }
}

class _TrendCard extends StatelessWidget {
  const _TrendCard({required this.title, required this.unit, required this.points});
  final String title, unit;
  final List<(DateTime, double)> points;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = theme.colorScheme.primary;
    final latest = points.lastOrNull?.$2;
    final previous = points.length < 2 ? null : points[points.length - 2].$2;
    final delta = previous == null ? null : latest! - previous;
    final pct = previous == null ? null : progressChange(previous, latest!);
    return Card(margin: const EdgeInsets.only(top: 12), child: Padding(
      padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(title, style: theme.textTheme.titleMedium),
        if (latest == null) Text(t.coahosCopy(CoahosCopy.noMetricValues))
        else ...[
          Text('${_n(latest)} $unit', style: theme.textTheme.headlineSmall),
          if (delta != null) Text('${delta > 0 ? '+' : ''}${_n(delta)} $unit${pct == null ? '' : ' (${pct > 0 ? '+' : ''}${_n(pct)}%)'} ${t.coahosCopy(CoahosCopy.vsPreviousWorkout)}'),
          if (points.length == 1) Text(t.coahosCopy(CoahosCopy.anotherWorkoutTrend)),
          const SizedBox(height: 10),
          Semantics(label: '$title, ${points.length} workouts, latest ${_n(latest)} $unit',
            child: RepaintBoundary(child: SizedBox(height: 125,
              child: CustomPaint(painter: _TrendPainter(points, color, theme.dividerColor))))),
          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            Text(_date(context, points.first.$1), style: theme.textTheme.bodySmall),
            Text(_date(context, points.last.$1), style: theme.textTheme.bodySmall),
          ]),
          TextButton.icon(icon: const Icon(Icons.table_rows_outlined),
            label: Text(t.coahosCopy(CoahosCopy.recordedChartValues)),
            onPressed: () => showModalBottomSheet<void>(context: context,
              isScrollControlled: true, showDragHandle: true,
              builder: (context) => SafeArea(child: FractionallySizedBox(heightFactor: .75,
                child: Column(children: [
                  Padding(padding: const EdgeInsets.all(12),
                    child: Text(title, style: Theme.of(context).textTheme.titleLarge)),
                  Expanded(child: ListView.builder(itemCount: points.length,
                    itemBuilder: (_, index) {
                      final point = points[points.length - 1 - index];
                      return ListTile(title: Text(_date(context, point.$1)),
                        trailing: Text('${_n(point.$2)} $unit'));
                    })),
                ]),
              )),
            )),
        ],
      ])));
  }
}

class _TrendPainter extends CustomPainter {
  const _TrendPainter(this.points, this.color, this.grid);
  final List<(DateTime, double)> points;
  final Color color, grid;

  @override
  void paint(Canvas canvas, Size size) {
    if (points.isEmpty) return;
    final max = math.max(1.0, points.map((p) => p.$2).reduce(math.max));
    final left = 5.0, right = math.max(6.0, size.width - 5);
    final top = 7.0, bottom = math.max(8.0, size.height - 7);
    final start = points.first.$1.millisecondsSinceEpoch;
    final span = math.max(1, points.last.$1.millisecondsSinceEpoch - start);
    final line = Paint()..color = grid..strokeWidth = 1;
    for (var i = 0; i <= 4; i++) {
      final y = top + (bottom - top) * i / 4;
      canvas.drawLine(Offset(left, y), Offset(right, y), line);
    }
    final offsets = [for (final p in points)
      Offset(points.length == 1 ? (left + right) / 2 : left + (right-left) * (p.$1.millisecondsSinceEpoch - start) / span,
        bottom - (bottom-top) * (p.$2 / max).clamp(0, 1))];
    final paint = Paint()..color = color..strokeWidth = 2.5..style = PaintingStyle.stroke..strokeJoin = StrokeJoin.round;
    final path = Path()..moveTo(offsets.first.dx, offsets.first.dy);
    for (final p in offsets.skip(1)) { path.lineTo(p.dx, p.dy); }
    canvas.drawPath(path, paint);
    for (final p in offsets) { canvas.drawCircle(p, 3, Paint()..color = color); }
  }
  @override
  bool shouldRepaint(covariant _TrendPainter old) => old.points != points || old.color != color || old.grid != grid;
}
