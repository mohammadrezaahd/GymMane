import 'package:flutter_test/flutter_test.dart';
import 'package:gymmane/models/workout.dart';
import 'package:gymmane/services/routine_notation.dart';

void main() {
  test('notation preserves ordered sections, loose movements, rounds and prescriptions', () {
    final plan = parseRoutineNotation('''
Name: Example
[
#Preparation
Rope jump: 3 min
(Wall seat 20 sec + Dynamic movement * 10) * 2
]
[
#Strength
(Front squat <eq bar, plate 40kg> * 5) * 2
Back squat <eq bar, plate 70kg> * 7
Back squat <eq bar, plate 80kg> * 6
(Back squat <eq bar, plate 80kg> * 4) * 3
]
(Jump box <eq step 7, db 20kg> * 6) * 3
(Side rise <eq db 5kg> <pair> * 10 + Single row <eq db 20kg> <each> * 8) * 2
''');
    expect(plan.name, 'Example');
    expect(plan.blocks.map((b) => b.section), [
      'Preparation', 'Preparation', 'Strength', 'Strength', 'Strength', 'Strength', null, null,
    ]);
    expect(plan.blocks.first.moves.single.set.sec, 180);
    expect(plan.blocks[1].moves.first.set.sec, 20);
    expect(plan.blocks[2].rounds, 2);
    expect(plan.blocks[3].moves.single.set.weightKg, 70);
    expect(plan.blocks[4].moves.single.set.weightKg, 80);
    expect(plan.blocks[5].rounds, 3);
    expect(plan.blocks[6].moves.single.set.equipment, 'step 7, db');
    expect(plan.blocks.last.moves.first.set.executionMode, ExecutionMode.pair);
    expect(plan.blocks.last.moves.last.set.executionMode, ExecutionMode.each);
  });

  test('timed each notation preserves time per side', () {
    final plan = parseRoutineNotation('Name: Speed\nCopenhagen plank <each> 20 sec');
    expect(plan.blocks.single.moves.single.set.sec, 20);
    expect(plan.blocks.single.moves.single.set.executionMode, ExecutionMode.each);
  });

  test('invalid input is rejected with a line number instead of partially imported', () {
    expect(() => parseRoutineNotation('Name: Test\nSquat <eq bar 40kg><eq bar 80kg> * 5'),
        throwsA(isA<FormatException>().having((e) => e.message, 'message', contains('Line 2'))));
    expect(() => parseRoutineNotation('Name: Test\n(A * 5 + B + 15) * 2'), throwsFormatException);
    expect(() => parseRoutineNotation('Name: Test\n[\n#Test\nA * 5'), throwsFormatException);
  });

  test('one-movement group and repeated slots survive routine serialization', () {
    final routine = Routine('r', 'Example', ['squat', 'squat#2', 'squat#3'],
      sections: {'squat': 'Strength', 'squat#2': 'Strength', 'squat#3': 'Strength'},
      exerciseGroups: [RoutineExerciseGroup('g', 'Repeat', ['squat#3'], rounds: 3)],
      plan: {
        'squat': [const PlannedSet(reps: 7, weightKg: 70)],
        'squat#2': [const PlannedSet(reps: 6, weightKg: 80)],
        'squat#3': [const PlannedSet(reps: 4, weightKg: 80)],
      },
    );
    final restored = Routine.fromJson(routine.toJson());
    expect(restored.exerciseIds, routine.exerciseIds);
    expect(restored.sections, routine.sections);
    expect(restored.exerciseGroups.single.exerciseSlots, ['squat#3']);
    expect(restored.exerciseGroups.single.rounds, 3);
    expect(restored.plan['squat#3']!.single.reps, 4);
    restored.dropSlot('squat');
    expect(restored.exerciseGroups.single.exerciseSlots, ['squat#3']);
  });
}
