import 'package:flutter_test/flutter_test.dart';
import 'package:gymmane/models/exercise.dart';
import 'package:gymmane/state/fit_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('catalog index respects invalidation and custom exercise changes', () {
    final state = FitState();
    addTearDown(state.dispose);
    final ex = state.allExercises.first;
    expect(state.exerciseById(ex.id), same(ex));
    final muscle = kMuscles.firstWhere((m) => m.id != ex.primary && !ex.secondary.contains(m.id)).id;
    state.setSecondary(ex.id, [muscle]);
    expect(state.exerciseById(ex.id)!.secondary, [muscle]);
    state.resetSecondary(ex.id);
    expect(state.exerciseById(ex.id)!.secondary, ex.secondary);
    final custom = Exercise(id: 'cache-custom', name: 'Test', primary: 'quads', secondary: [],
      equipment: 'Other', difficulty: 'Beginner', art: '', steps: []);
    state.customExercises.add(custom);
    expect(state.exerciseById(custom.id), same(custom));
    state.customExercises[0] = custom.copyWith(name: 'Edited');
    expect(state.exerciseById(custom.id)!.name, 'Edited');
    state.customExercises.clear();
    expect(state.exerciseById(custom.id), isNull);
  });
}
