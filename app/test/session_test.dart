import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:macrobandit/data/api.dart';
import 'package:macrobandit/data/db.dart';
import 'package:macrobandit/data/models.dart';
import 'package:macrobandit/data/session.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const prefs = FlutterSecureStorage();
  late Api api;

  setUp(() => api = Api(prepare(sqlite3.openInMemory()), filesDir: '', loadBls: () async => ''));

  test('TDEE inputs move from the secure storage into the database', () async {
    FlutterSecureStorage.setMockInitialValues({
      'tdee_gender': 'female',
      'tdee_age': '44',
      'tdee_height': '170',
      'theme_mode': 'dark',
    });
    await moveTdeeInputs(api, prefs);
    final t = await api.tdeeInputs();
    expect((t.male, t.age, t.heightCm), (false, 44, 170));
    expect(await prefs.readAll(), {'theme_mode': 'dark'});

    // second start: nothing left to move, database unchanged
    await moveTdeeInputs(api, prefs);
    expect((await api.tdeeInputs()).age, 44);
  });

  test('values already in the database win, old copy still goes', () async {
    await api.saveTdeeInputs(const TdeeInputs(male: true, age: 30, heightCm: 180));
    FlutterSecureStorage.setMockInitialValues({'tdee_gender': 'female', 'tdee_age': '44', 'tdee_height': '170'});
    await moveTdeeInputs(api, prefs);
    final t = await api.tdeeInputs();
    expect((t.male, t.age, t.heightCm), (true, 30, 180));
    expect(await prefs.readAll(), isEmpty);
  });

  test('without old values nothing changes', () async {
    FlutterSecureStorage.setMockInitialValues({'theme_mode': 'light'});
    await moveTdeeInputs(api, prefs);
    expect((await api.tdeeInputs()).isEmpty, isTrue);
    expect(await prefs.readAll(), {'theme_mode': 'light'});
  });
}
