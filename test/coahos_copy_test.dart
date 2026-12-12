import 'package:flutter_test/flutter_test.dart';
import 'package:gymmane/l10n/l10n.dart';
import 'package:gymmane/l10n/coahos_copy.dart';

void main() {
  tearDown(() => setAppLanguage('en'));
  test('structured training copy is available for every shipped locale', () {
    for (final language in appLanguages) {
      setAppLanguage(language);
      for (final key in CoahosCopy.values) {
        expect(t.coahosCopy(key).trim(), isNotEmpty, reason: '$language / $key');
      }
    }
  });
  test('structured training copy follows selected language', () {
    setAppLanguage('en');
    expect(t.coahosCopy(CoahosCopy.workoutLogs), 'Workout logs');
    setAppLanguage('es');
    expect(t.coahosCopy(CoahosCopy.workoutLogs), 'Historial de entrenamientos');
    setAppLanguage('de');
    expect(t.coahosCopy(CoahosCopy.workoutLogs), 'Trainingsprotokolle');
    setAppLanguage('fa');
    expect(t.coahosCopy(CoahosCopy.workoutLogs), 'لاگ‌های تمرین');
  });
}
