import 'dart:async';
import 'dart:ui' show FontFeature;

import 'package:flutter/material.dart';
import '../l10n/l10n.dart';
import '../l10n/coahos_copy.dart';
import 'package:flutter/services.dart';

import '../models/workout.dart';
import '../services/active_routine.dart';
import '../state/fit_state.dart';
import '../theme/app_colors.dart';
import 'next_routine_review.dart';

String _duration(int ms) {
  final seconds = ms ~/ 1000;
  final mm = (seconds ~/ 60 % 60).toString().padLeft(2, '0');
  final ss = (seconds % 60).toString().padLeft(2, '0');
  return seconds >= 3600 ? '${seconds ~/ 3600}:$mm:$ss' : '$mm:$ss';
}

String _targetName(RoutineLogTarget target) => target.timedSide == null
  ? target.exerciseName
  : '${target.exerciseName} · ${t.coahosCopy(target.timedSide == 'left' ? CoahosCopy.leftSideLabel : CoahosCopy.rightSideLabel)}';

String _number(num value) => value == value.round() ? value.round().toString() : value.toString();

class ActiveRoutineScreen extends StatefulWidget {
  const ActiveRoutineScreen({super.key, required this.run});
  final ActiveRoutineRun? run;
  @override
  State<ActiveRoutineScreen> createState() => _ActiveRoutineScreenState();
}

class _ActiveRoutineScreenState extends State<ActiveRoutineScreen> {
  late final Timer _ticker;
  final _now = ValueNotifier<int>(DateTime.now().millisecondsSinceEpoch);
  final _reps = TextEditingController();
  final _right = TextEditingController();
  final _weight = TextEditingController();
  final _distance = TextEditingController();
  String? _error;
  bool _saving = false;

  ActiveRoutineRun? get run => widget.run;

  @override
  void initState() {
    super.initState();
    _loadInputs();
    _ticker = Timer.periodic(const Duration(milliseconds: 250), (_) {
      final at = DateTime.now().millisecondsSinceEpoch;
      _now.value = at;
      final r = run;
      if (!mounted || _saving || r == null) return;
      try {
        if (r.startNextSideIfDue(at)) {
          fit.persistNow();
          setState(() => _error = null);
        } else if (r.endTimedIfDue(at)) {
          FocusScope.of(context).unfocus();
          _confirmActual();
        }
      } on StateError catch (error) {
        if (_error == null) setState(() => _error = error.message.toString());
      }
    });
  }

  @override
  void dispose() {
    _ticker.cancel(); _now.dispose();
    for (final c in [_reps, _right, _weight, _distance]) { c.dispose(); }
    super.dispose();
  }

  void _loadInputs() {
    final r = run;
    _reps.text = r?.reps ?? '';
    _right.text = r?.right ?? '';
    _weight.text = r?.weight ?? '';
    _distance.text = r?.distance ?? '';
  }

  void _inputChanged() {
    final r = run;
    if (r == null) return;
    r.reps = _reps.text; r.right = _right.text;
    r.weight = _weight.text; r.distance = _distance.text;
    fit.persistNow();
    if (mounted) setState(() => _error = null);
  }

  void _transition(VoidCallback action, {bool reload = false}) {
    try {
      action();
      _now.value = DateTime.now().millisecondsSinceEpoch;
      if (reload) _loadInputs();
      fit.persistNow();
      if (mounted) setState(() => _error = null);
    } on StateError catch (error) {
      if (mounted) setState(() => _error = error.message.toString());
    } on ArgumentError catch (error) {
      if (mounted) setState(() => _error = error.message.toString());
    }
  }

  Future<bool> _ask(String title, String detail, String label) async =>
    await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(title), content: Text(detail),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(t.cancel)),
          FilledButton(onPressed: () => Navigator.pop(dialog, true), child: Text(label)),
        ],
      ),
    ) ?? false;

  Future<void> _discard() async {
    if (_saving) return;
    if (await _ask(t.coahosCopy(CoahosCopy.discardThisWorkout), t.coahosCopy(CoahosCopy.theInProgressRecordingWillBeRemovedSaved), t.discard) && mounted) {
      fit.discardActiveRoutine();
    }
  }

  Future<void> _finish() async {
    final r = run;
    if (r == null || r.completed == 0 || r.phase != RoutineRunPhase.ready) return;
    if (!await _ask(t.coahosCopy(CoahosCopy.finishWorkoutEarly), 'Save ${r.completed} completed sets. Remaining targets will be unlogged, not completed.', t.coahosCopy(CoahosCopy.finishWorkout))) return;
    if (mounted) _transition(() => r.finish(DateTime.now().millisecondsSinceEpoch));
  }

  Future<void> _mainAction() async {
    final r = run;
    if (r == null || _saving || r.isSwitchingSides) return;
    if (r.isPaused) {
      _transition(() => r.resume(DateTime.now().millisecondsSinceEpoch));
      return;
    }
    switch (r.phase) {
      case RoutineRunPhase.ready:
        FocusScope.of(context).unfocus();
        _transition(() => r.start(DateTime.now().millisecondsSinceEpoch));
      case RoutineRunPhase.working:
        // Stop the work clock at the button press, even if an actual is missing.
        FocusScope.of(context).unfocus();
        _transition(() => r.end(DateTime.now().millisecondsSinceEpoch));
        if (r.phase == RoutineRunPhase.review) _confirmActual();
      case RoutineRunPhase.review:
        _confirmActual();
      case RoutineRunPhase.finished:
        await _saveFinished(r);
    }
  }

  Future<void> _saveFinished(ActiveRoutineRun r, {bool editNext = false}) async {
    if (_saving || r.phase != RoutineRunPhase.finished || r.completed == 0) return;
    setState(() => _saving = true);
    try {
      if (editNext) {
        final plan = await reviewNextRoutine(context, r.toSession());
        if (!mounted) return;
        if (plan == null) { setState(() => _saving = false); return; }
        if (fit.saveActiveRoutine(nextPlan: plan)) return;
      } else {
        if (fit.saveActiveRoutine()) return;
      }
      if (mounted) setState(() { _saving = false; _error = t.coahosCopy(CoahosCopy.nextPlanSaveFailed); });
    } catch (error) {
      if (mounted) setState(() { _saving = false; _error = 'Unable to save: $error'; });
    }
  }

  void _confirmActual() {
    final r = run!;
    if (!r.confirmActual(at: DateTime.now().millisecondsSinceEpoch)) {
      setState(() => _error = t.coahosCopy(CoahosCopy.checkSetValues));
      fit.persistNow();
      return;
    }
    _loadInputs();
    fit.persistNow();
    HapticFeedback.selectionClick();
    setState(() => _error = null);
  }

  Future<void> _previous(ActiveRoutineRun r) async {
    if (!r.canPrevious || _saving) return;
    if (!await _ask(t.coahosCopy(CoahosCopy.previousSet),
      t.coahosCopy(CoahosCopy.previousSetHint), t.coahosCopy(CoahosCopy.previousSet))) return;
    if (mounted && r.canPrevious) _transition(r.previous, reload: true);
  }

  Future<void> _retry(ActiveRoutineRun r) async {
    if (!await _ask(t.coahosCopy(CoahosCopy.retrySet),
      t.coahosCopy(CoahosCopy.retrySetHint), t.coahosCopy(CoahosCopy.retrySet))) return;
    if (mounted && !r.isPaused && r.phase == RoutineRunPhase.review) {
      _transition(r.retryReview, reload: true);
    }
  }

  Future<void> _overview(ActiveRoutineRun r) => showModalBottomSheet<void>(
    context: context, isScrollControlled: true, showDragHandle: true,
    builder: (context) => SafeArea(child: FractionallySizedBox(heightFactor: .82,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
          child: Text(t.coahosCopy(CoahosCopy.routineOverview),
            style: Theme.of(context).textTheme.headlineSmall)),
        Padding(padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Text(r.templateName)),
        const SizedBox(height: 8),
        Expanded(child: ListView.builder(itemCount: r.targets.length, itemBuilder: (_, i) {
          final target = r.targets[i];
          final actual = r.actuals[target.sequence];
          final state = runLight([target], r);
          final p = target.plan;
          final actualText = actual == null ? null : [
            if (actual.sec != null && actual.reps == 0) '${actual.sec} sec'
            else if (actual.sided) 'L ${actual.left} / R ${actual.right}'
            else '${actual.reps} reps',
            '${_number(actual.weight)} kg',
            if (actual.km != null) '${_number(actual.km!)} km',
          ].join(' · ');
          final description = [
            if (target.section != null) target.section!,
            if (target.round != null) '${target.round}/${target.rounds}',
            if (actualText != null) actualText
            else if (target.sequence == r.index) [
              if (target.timed && p.sec != null) '${p.sec} sec',
              if (!target.timed && r.each) 'L ${r.reps} / R ${r.right} reps'
              else if (!target.timed && r.reps.isNotEmpty) '${r.reps} reps'
              else if (!target.timed && p.repsLabel != null) '${p.repsLabel} reps',
              if (r.weight.isNotEmpty) '${r.weight} kg',
            ].join(' · ')
            else ...[
              if (p.repsLabel != null) '${p.repsLabel} reps',
              if (p.sec != null) '${p.sec} sec',
              if (p.weightKg != null) '${_number(p.weightKg!)} kg',
            ],
            if (p.equipment?.isNotEmpty == true) p.equipment!,
          ].join(' · ');
          return ListTile(leading: _light('${i + 1}', state),
            title: Text(_targetName(target)), subtitle: Text(description),
            selected: state == RunLight.current);
        })),
      ]),
    )),
  );

  Widget _panel(Widget child, {Color? fill, Color? border, EdgeInsets padding = const EdgeInsets.all(16)}) {
    final gc = context.gc;
    return Container(
      padding: padding,
      decoration: BoxDecoration(color: fill ?? gc.bgRaised, borderRadius: BorderRadius.circular(20),
        border: Border.all(color: border ?? gc.border)),
      child: child,
    );
  }

  Widget _clock(ActiveRoutineRun r) => ValueListenableBuilder<int>(
    valueListenable: _now,
    builder: (context, at, _) {
      final gc = context.gc;
      final working = r.phase == RoutineRunPhase.working;
      final complete = r.phase == RoutineRunPhase.finished;
      final seconds = r.current?.timed == true ? (r.current?.plan.sec ?? 0) : 0;
      final switching = r.isSwitchingSides;
      final countdown = switching || working && seconds > 0;
      final countdownMs = switching ? ActiveRoutineRun.switchDurationMs : seconds * 1000;
      final elapsed = r.phaseElapsedMs(at);
      final displayed = countdown
        ? ((countdownMs - elapsed).clamp(0, countdownMs) + 999) ~/ 1000 * 1000
        : complete ? r.elapsedMs(at) : elapsed;
      final rest = r.intervals.isNotEmpty || r.phase == RoutineRunPhase.review;
      final label = r.isPaused ? t.coahosCopy(CoahosCopy.workoutPaused) : switching ? t.coahosCopy(CoahosCopy.switchSides) : complete ? t.coahosCopy(CoahosCopy.workoutComplete) : working ? t.inProgress : rest ? t.rest : t.coahosCopy(CoahosCopy.ready);
      final color = r.isPaused ? gc.warn : switching ? gc.accent : complete || working ? gc.sage : rest ? gc.accent : gc.textSecondary;
      return _panel(Column(children: [
        Row(children: [
          const SizedBox(width: 48),
          Expanded(child: Center(child: Text(label, textAlign: TextAlign.center,
            style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w800, letterSpacing: 1.2)))),
          if (complete) const SizedBox(width: 48)
          else SizedBox(width: 48, height: 48, child: IconButton.filledTonal(
            key: const ValueKey('workout-pause-resume'),
            tooltip: t.coahosCopy(r.isPaused ? CoahosCopy.resumeWorkout : CoahosCopy.pauseWorkout),
            onPressed: _saving ? null : () {
              FocusScope.of(context).unfocus();
              final now = DateTime.now().millisecondsSinceEpoch;
              _transition(() => r.isPaused ? r.resume(now) : r.pause(now));
            },
            icon: Icon(r.isPaused ? Icons.play_arrow_rounded : Icons.pause_rounded, size: 26),
          )),
        ]),
        const SizedBox(height: 8),
        Text(_duration(displayed),
          style: TextStyle(color: gc.text, fontSize: 58, height: 1.1, letterSpacing: -2,
            fontWeight: FontWeight.w700, fontFeatures: const [FontFeature.tabularFigures()])),
        const SizedBox(height: 6),
        Text(switching ? t.coahosCopy(CoahosCopy.switchSidesHint) : complete ? t.coahosCopy(CoahosCopy.totalWorkoutTime) : working ? t.coahosCopy(countdown ? CoahosCopy.timeRemaining : CoahosCopy.movementTime) : rest ? t.coahosCopy(CoahosCopy.sinceTheLastMovementEnded) : t.coahosCopy(CoahosCopy.workoutStartedGetReady),
          style: TextStyle(color: gc.textSecondary, fontSize: 12)),
      ]), fill: working ? gc.sageSoft : gc.bgRaised, border: working ? gc.sage.withValues(alpha: .55) : gc.border);
    },
  );

  Widget _light(String label, RunLight state) {
    final gc = context.gc;
    final color = switch (state) {
      RunLight.completed => gc.sage,
      RunLight.current => gc.accent,
      RunLight.partial => gc.warn,
      RunLight.skipped => gc.textSecondary,
      RunLight.waiting => gc.border,
    };
    final filled = state == RunLight.completed;
    return Semantics(label: '$label, ${state.name}', child: Tooltip(
      message: '$label · ${state.name}',
      child: Container(
        width: 36, height: 36,
        decoration: BoxDecoration(shape: BoxShape.circle,
          color: filled ? gc.sage : state == RunLight.current ? gc.accentSoft : Colors.transparent,
          border: Border.all(color: color, width: state == RunLight.current ? 2 : 1.4)),
        alignment: Alignment.center,
        child: filled
          ? Icon(Icons.check, color: gc.bg, size: 19)
          : state == RunLight.skipped
            ? Icon(Icons.remove, color: color, size: 18)
            : Text(label, style: TextStyle(color: state == RunLight.waiting ? gc.textSecondary : color,
                fontWeight: FontWeight.w700, fontSize: 13)),
      ),
    ));
  }

  Widget _block(ActiveRoutineRun r, RoutineLogTarget target) {
    final gc = context.gc;
    final grouped = target.groupId != null;
    final peers = r.targets.where((t) => grouped ? t.groupId == target.groupId : t.slot == target.slot && t.groupId == null).toList();
    final numbers = grouped ? peers.map((p) => p.round!).toSet().toList() : peers.map((p) => p.setNumber).toSet().toList();
    final roundPeers = peers.where((p) => p.round == target.round).toList();
    return _panel(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Icon(grouped ? Icons.repeat : Icons.layers_outlined, size: 18, color: gc.accent),
        const SizedBox(width: 7),
        Expanded(child: Text(grouped ? 'Repeat group · round ${target.round}/${target.rounds}' : 'Set ${target.setNumber}/${numbers.length}',
          style: TextStyle(color: gc.text, fontWeight: FontWeight.w700))),
      ]),
      const SizedBox(height: 12),
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final n in numbers) _light('$n', runLight(peers.where((p) => grouped ? p.round == n : p.setNumber == n), r)),
      ]),
      if (grouped && roundPeers.length > 1) ...[
        const SizedBox(height: 13),
        Text(t.coahosCopy(CoahosCopy.thisRound), style: TextStyle(color: gc.textSecondary, fontSize: 10, fontWeight: FontWeight.w700, letterSpacing: 1)),
        const SizedBox(height: 6),
        for (final item in roundPeers)
          Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: Row(children: [
            Icon(r.actuals.containsKey(item.sequence) ? Icons.check_circle : r.skipped.contains(item.sequence) ? Icons.remove_circle_outline
              : item.sequence == target.sequence ? Icons.play_circle_outline : Icons.radio_button_unchecked,
              size: 17, color: r.actuals.containsKey(item.sequence) ? gc.sage : item.sequence == target.sequence ? gc.accent : gc.textSecondary),
            const SizedBox(width: 8),
            Expanded(child: Text(_targetName(item), style: TextStyle(fontSize: 13, fontWeight: item.sequence == target.sequence ? FontWeight.w700 : FontWeight.normal))),
          ])),
      ],
    ]));
  }

  Widget _field(String label, TextEditingController controller, {bool decimal = false, String? hint}) => TextField(
    controller: controller, readOnly: run?.isPaused == true, onChanged: (_) => _inputChanged(),
    keyboardType: TextInputType.numberWithOptions(decimal: decimal),
    textInputAction: TextInputAction.done,
    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 20),
    decoration: InputDecoration(labelText: label, hintText: hint, border: const OutlineInputBorder(), isDense: true),
  );

  void _count(bool rightSide) {
    final controller = rightSide ? _right : _reps;
    final next = ((int.tryParse(controller.text) ?? 0) + 1).clamp(0, 999);
    controller.text = '$next';
    _inputChanged();
  }

  Widget _repDots(RoutineLogTarget target, TextEditingController controller, String side) {
    final gc = context.gc;
    final planned = target.plan.repsMax ?? target.plan.reps ?? 0;
    final count = int.tryParse(controller.text) ?? 0;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (side.isNotEmpty) Text(side, style: TextStyle(fontSize: 12, color: gc.textSecondary)),
      if (planned > 0) Wrap(spacing: 5, runSpacing: 5, children: [
        for (var i = 0; i < planned.clamp(0, 30); i++)
          Container(width: 13, height: 13, decoration: BoxDecoration(shape: BoxShape.circle,
            color: i < count ? gc.sage : Colors.transparent, border: Border.all(color: i < count ? gc.sage : gc.border))),
        if (planned > 30) Text('+${planned - 30}', style: TextStyle(fontSize: 12, color: gc.textSecondary)),
      ]),
    ]);
  }

  Widget _setValues(ActiveRoutineRun r, RoutineLogTarget target) {
    final gc = context.gc;
    final p = target.plan;
    final seconds = r.phase == RoutineRunPhase.review ? r.proposedActual?.sec : p.sec;
    final timedText = seconds == null ? t.coahosCopy(CoahosCopy.openTime) : '$seconds sec';
    final load = _field(p.executionMode == ExecutionMode.pair ? t.coahosCopy(CoahosCopy.kgPerImplement)
        : t.coahosCopy(CoahosCopy.loadKg), _weight, decimal: true);
    final reps = _field(r.each ? t.coahosCopy(CoahosCopy.leftReps) :
        t.coahosCopy(CoahosCopy.repsLabel), _reps, hint: p.repsLabel);
    return _panel(Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (p.equipment?.isNotEmpty == true) ...[
        Text(p.equipment!, style: TextStyle(color: gc.textSecondary, fontSize: 12)),
        const SizedBox(height: 10),
      ],
      if (target.exerciseNote.isNotEmpty) ...[
        Text(target.exerciseNote, style: TextStyle(color: gc.textSecondary)),
        const SizedBox(height: 10),
      ],
      if (target.timed) Row(children: [
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(t.coahosCopy(CoahosCopy.secondsLabel), style: TextStyle(color: gc.textSecondary, fontSize: 12)),
          Text(timedText, style: TextStyle(color: gc.text, fontWeight: FontWeight.w800, fontSize: 20)),
        ])),
        const SizedBox(width: 10), Expanded(child: load),
      ])
      else if (r.each) ...[
        Row(children: [
          Expanded(child: reps), const SizedBox(width: 8),
          Expanded(child: _field(t.coahosCopy(CoahosCopy.rightReps), _right, hint: p.repsLabel)),
        ]),
        const SizedBox(height: 10), load,
      ]
      else Row(children: [
        Expanded(child: reps), const SizedBox(width: 10), Expanded(child: load),
      ]),
      if (target.cardio) ...[
        const SizedBox(height: 10),
        _field(t.coahosCopy(CoahosCopy.distanceKmOptional), _distance, decimal: true),
      ],
      if (!target.timed && r.phase != RoutineRunPhase.review && !r.countReps)
        Align(alignment: AlignmentDirectional.centerStart, child: TextButton.icon(
          onPressed: r.isPaused ? null : () {
            setState(() { r.countReps = true; _reps.text = '0'; if (r.each) _right.text = '0'; });
            _inputChanged();
          }, icon: const Icon(Icons.touch_app_outlined, size: 18),
          label: Text(t.coahosCopy(CoahosCopy.countRepsFromZero)),
        )),
      if (r.countReps) ...[
        const SizedBox(height: 9),
        _repDots(target, _reps, r.each ? 'Left' : 'Repetitions'),
        if (r.each) ...[const SizedBox(height: 8), _repDots(target, _right, 'Right')],
        const SizedBox(height: 9),
        Row(children: [
          Expanded(child: OutlinedButton(onPressed: !r.isPaused && r.phase == RoutineRunPhase.working
            ? () => _count(false) : null, child: Text(r.each ? '+1 left' : '+1 rep'))),
          if (r.each) ...[const SizedBox(width: 8), Expanded(child: OutlinedButton(
            onPressed: !r.isPaused && r.phase == RoutineRunPhase.working ? () => _count(true) : null,
            child: Text(t.coahosCopy(CoahosCopy.label1Right))))],
        ]),
      ],
      if (r.phase == RoutineRunPhase.review)
        Padding(padding: const EdgeInsets.only(top: 8),
          child: Text(t.coahosCopy(CoahosCopy.confirmSetValuesHint),
            style: TextStyle(fontSize: 11, color: gc.textSecondary))),
    ]));
  }

  Widget _summary(ActiveRoutineRun r) {
    final gc = context.gc;
    final timing = r.timing;
    return _panel(Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(t.coahosCopy(CoahosCopy.workoutSummary), style: TextStyle(fontSize: 23, fontWeight: FontWeight.w800, color: gc.text)),
      const SizedBox(height: 14),
      for (final (label, value) in [
        ('Completed sets', '${r.completed} / ${r.targets.length}'),
        ('Skipped', '${r.skipped.length}'),
        ('Unlogged', '${r.targets.length - r.completed - r.skipped.length}'),
        if (timing != null) ...[
          ('Work time', _duration(timing.workMs)),
          ('Rest time', _duration(timing.restMs)),
          ('Setup / closing', '${_duration(timing.setupMs)} / ${_duration(timing.closingMs)}'),
          if (timing.pausedMs > 0) (t.coahosCopy(CoahosCopy.pausedTime), _duration(timing.pausedMs)),
          ('Total', _duration(timing.totalMs)),
        ],
      ]) Padding(padding: const EdgeInsets.symmetric(vertical: 7), child: Row(children: [
        Expanded(child: Text(label, style: TextStyle(color: gc.textSecondary))),
        Text(value, style: const TextStyle(fontWeight: FontWeight.w700)),
      ])),
      const SizedBox(height: 6),
      Text(r.completed == 0 ? 'No confirmed sets to save.' : 'Save to Workout Logs. Your routine will use the latest recorded values.',
        style: TextStyle(color: gc.textSecondary, fontSize: 12)),
    ]));
  }

  @override
  Widget build(BuildContext context) {
    final r = run;
    final gc = context.gc;
    if (r == null) {
      return Scaffold(backgroundColor: gc.bg, body: SafeArea(child: Center(child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(fit.activeRoutineError ?? t.coahosCopy(CoahosCopy.noActiveWorkout), textAlign: TextAlign.center),
          const SizedBox(height: 16),
          FilledButton(onPressed: fit.discardActiveRoutine, child: Text(t.coahosCopy(CoahosCopy.returnHome))),
        ]),
      ))));
    }
    final target = r.current;
    final done = r.phase == RoutineRunPhase.finished;
    final working = r.phase == RoutineRunPhase.working;
    final review = r.phase == RoutineRunPhase.review;
    final next = r.index + 1 < r.targets.length ? r.targets[r.index + 1] : null;
    final cta = r.isPaused ? t.coahosCopy(CoahosCopy.workoutPaused) : r.isSwitchingSides ? t.coahosCopy(CoahosCopy.switchSides) : done ? t.coahosCopy(CoahosCopy.saveWorkout) : working ? t.coahosCopy(CoahosCopy.endMovement) : review ? t.coahosCopy(CoahosCopy.confirmSetValues) : t.coahosCopy(CoahosCopy.startMovement);
    return PopScope(canPop: false, onPopInvokedWithResult: (popped, _) {
      if (!popped && !_saving) _discard();
    }, child: Scaffold(
      backgroundColor: gc.bg,
      appBar: AppBar(
        backgroundColor: gc.bg,
        leading: IconButton(tooltip: t.coahosCopy(CoahosCopy.discardWorkout), onPressed: _discard, icon: const Icon(Icons.close)),
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(r.templateName, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
          ValueListenableBuilder<int>(valueListenable: _now, builder: (_, at, _) =>
            Text('SESSION  ${_duration(r.elapsedMs(at))}', style: TextStyle(color: gc.textSecondary, fontSize: 11, letterSpacing: .7))),
        ]),
        actions: [
          IconButton(tooltip: t.coahosCopy(CoahosCopy.routineOverview), onPressed: () => _overview(r),
            icon: const Icon(Icons.format_list_bulleted)),
          if (r.phase == RoutineRunPhase.ready && r.completed > 0 && !r.isPaused)
            TextButton(onPressed: _finish, child: Text(t.recoveryFinish)),
        ],
      ),
      body: SafeArea(top: false, child: Center(child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: Column(children: [
          Expanded(child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(18, 8, 18, 24),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                Expanded(child: Text(done ? t.coahosCopy(CoahosCopy.workoutComplete) : 'SET ${r.index + 1} OF ${r.targets.length}',
                  style: TextStyle(color: gc.accent, fontWeight: FontWeight.w800, fontSize: 11, letterSpacing: 1.2))),
                Text('${r.completed} completed', style: TextStyle(color: gc.textSecondary, fontSize: 12)),
              ]),
              const SizedBox(height: 9),
              ClipRRect(borderRadius: BorderRadius.circular(5), child: LinearProgressIndicator(
                value: (r.completed + r.skipped.length) / r.targets.length,
                minHeight: 5, color: gc.sage, backgroundColor: gc.bgRaised2)),
              const SizedBox(height: 20),
              if (!done && target != null) ...[
                Text(target.section ?? t.coahosCopy(CoahosCopy.outsideSection), style: TextStyle(color: gc.accent, fontWeight: FontWeight.w700, fontSize: 13)),
                const SizedBox(height: 5),
                Text(_targetName(target), style: TextStyle(color: gc.text, fontSize: 30, height: 1.1, fontWeight: FontWeight.w800, letterSpacing: -.7)),
                const SizedBox(height: 16),
              ],
              _clock(r),
              const SizedBox(height: 14),
              if (done) _summary(r)
              else if (target != null) ...[
                _block(r, target),
                const SizedBox(height: 14),
                _setValues(r, target),
                if (next != null) ...[
                  const SizedBox(height: 14),
                  _panel(Row(children: [
                    Icon(Icons.arrow_forward, color: gc.textSecondary, size: 20),
                    const SizedBox(width: 12),
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(t.coahosCopy(CoahosCopy.upNext), style: TextStyle(color: gc.textSecondary, fontSize: 10, letterSpacing: 1, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 4),
                      Text(_targetName(next), style: const TextStyle(fontWeight: FontWeight.w700)),
                    ])),
                    if (next.round != null) Text('Round ${next.round}', style: TextStyle(color: gc.textSecondary, fontSize: 12)),
                  ])),
                ],
              ],
            ]),
          )),
          Container(padding: const EdgeInsets.fromLTRB(18, 10, 18, 14),
            decoration: BoxDecoration(color: gc.bg, border: Border(top: BorderSide(color: gc.border))),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (_error != null) Padding(padding: const EdgeInsets.only(bottom: 9),
                child: Text(_error!, style: TextStyle(color: gc.danger, fontWeight: FontWeight.w600))),
              if (review && !r.isPaused) Text(t.coahosCopy(CoahosCopy.movementEndedRestIsRunningWhileYouConfirm),
                style: TextStyle(color: gc.textSecondary, fontSize: 12)),
              Wrap(alignment: WrapAlignment.spaceBetween, spacing: 8, children: [
                if (review && !r.isPaused)
                  OutlinedButton.icon(onPressed: () => _retry(r),
                    icon: const Icon(Icons.replay), label: Text(t.coahosCopy(CoahosCopy.retrySet))),
                if (done && r.completed > 0)
                  TextButton.icon(onPressed: _saving ? null : () => _saveFinished(r, editNext: true),
                    icon: const Icon(Icons.tune), label: Text(t.coahosCopy(CoahosCopy.editNextWorkout))),
              ]),
              if (r.canPrevious) ...[
                SizedBox(height: 52, child: OutlinedButton.icon(
                  key: const ValueKey('workout-previous-set'),
                  onPressed: _saving ? null : () => _previous(r),
                  icon: const Icon(Icons.arrow_back_rounded, size: 23),
                  label: Text(t.coahosCopy(CoahosCopy.previousSet),
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                )),
                const SizedBox(height: 8),
              ],
              SizedBox(height: 58, child: FilledButton.icon(
                onPressed: _saving || r.isPaused || r.isSwitchingSides || done && r.completed == 0 ? null : _mainAction,
                icon: Icon(r.isPaused ? Icons.pause_rounded : done ? Icons.save_outlined : working ? Icons.stop_rounded : review ? Icons.check : Icons.play_arrow_rounded, size: 26),
                label: Text(_saving ? t.coahosCopy(CoahosCopy.saving) : cta, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                style: FilledButton.styleFrom(backgroundColor: working ? gc.sage : gc.ember, foregroundColor: working ? gc.bg : gc.onEmber),
              )),
              if (r.phase == RoutineRunPhase.ready && !r.isPaused)
                TextButton(onPressed: () => _transition(() => r.skip(DateTime.now().millisecondsSinceEpoch), reload: true),
                  child: Text(t.coahosCopy(CoahosCopy.skipThisSet))),
            ])),
        ]),
      ))),
    ));
  }
}
