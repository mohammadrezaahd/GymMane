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
  test('0.2.0 features have localized labels in supported languages', () {
    for (final (language, keep, update) in [
      ('en', 'Keep all same', 'Check for updates'),
      ('es', 'Mantener todo igual', 'Buscar actualizaciones'),
      ('de', 'Alles unverändert lassen', 'Nach Updates suchen'),
      ('fa', 'همه بدون تغییر بمانند', 'بررسی به‌روزرسانی'),
    ]) {
      setAppLanguage(language);
      expect(t.coahosCopy(CoahosCopy.keepAllSame), keep);
      expect(t.coahosCopy(CoahosCopy.checkForUpdates), update);
      expect(t.coahosCopy(CoahosCopy.routineProgress), isNotEmpty);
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
