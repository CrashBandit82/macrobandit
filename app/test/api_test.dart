import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:macrobandit/data/api.dart';
import 'package:macrobandit/data/db.dart';
import 'package:macrobandit/data/models.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  late Api api;
  late Directory dir;
  final requests = <Uri>[];

  Api newApi() => Api(
    prepare(sqlite3.openInMemory()),
    filesDir: dir.path,
    loadBls: () => File('assets/bls.tsv').readAsString(),
    client: MockClient((req) async {
      requests.add(req.url);
      if (req.url.path == '/api/v2/product/4000000000001.json') {
        return http.Response(
          jsonEncode({
            'status': 1,
            'product': {
              'product_name': 'Testmüsli',
              'brands': 'Bandit, Andere',
              'nutriments': {'energy-kcal_100g': 380, 'proteins_100g': '9.5'},
            },
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }
      return http.Response('{"status": 0}', 404);
    }),
  );

  setUp(() {
    dir = Directory.systemTemp.createTempSync('mb');
    requests.clear();
    api = newApi();
  });

  tearDown(() => dir.deleteSync(recursive: true));

  Future<Food> milk() =>
      api.createFood({'name': 'Milch', 'calories_per_100g': 64, 'protein_per_100g': 3.4, 'fat_per_100g': 3.5});

  test('profile defaults and goals', () async {
    var u = await api.me();
    expect(u.username, '');
    expect(u.goals.kcal, 2000);
    u = await api.updateGoals(const Goals(kcal: 1800, protein: 120, carbs: 200, fat: 60, fiber: 25));
    expect(u.goals.kcal, 1800);
    expect((await api.changeUsername('  Geri ')).username, 'Geri');
    expect((await api.changeUsername(' ')).username, '');
  });

  test('diary: add, totals, update, delete, use count', () async {
    final m = await milk();
    await api.addLog(m.id, 250);
    await api.addLog(m.id, 100);
    var t = await api.totals(null);
    expect(t.kcal, 224);
    expect(t.entries, 2);
    final logs = await api.logs(null);
    expect(logs.first.kcal, 160);
    await api.updateLogAmount(logs.first.id, 50);
    t = await api.totals(null);
    expect(t.kcal, 96);
    await api.deleteLog(logs.last.id);
    expect((await api.totals(null)).kcal, 32);
    expect((await api.foods()).single.useCount, 2);
  });

  test('deleting a food keeps diary entries', () async {
    final m = await milk();
    await api.addLog(m.id, 100);
    await api.deleteFood(m.id);
    final log = (await api.logs(null)).single;
    expect(log.foodId, isNull);
    expect(log.foodName, 'Milch');
  });

  test('weekly and monthly stats', () async {
    final m = await milk();
    await api.addLog(m.id, 1000);
    final w = await api.weekly(2000);
    expect(w.days, hasLength(7));
    expect(w.days.first.date.weekday, DateTime.monday);
    expect(w.total, 640);
    expect(w.avg, 640);
    final now = DateTime.now();
    final mo = await api.monthly(now.year, now.month);
    expect(mo.daysTracked, 1);
    expect(mo.avgKcal, 640);
    expect(mo.goalDays, 0);
    expect(mo.best!.kcal, 640);
    expect(mo.daily.single.label, '${now.day.toString().padLeft(2, '0')}.${now.month.toString().padLeft(2, '0')}.');
  });

  test('month: goal reached only at 100–105 %, above is over', () async {
    final m = await milk(); // 64 kcal / 100 g, goal 2000
    final now = DateTime.now();
    Future<MonthlyStats> month() => api.monthly(now.year, now.month);

    await api.addLog(m.id, 3000); // 1920 kcal = 96 %
    var mo = await month();
    expect((mo.goalDays, mo.daily.single.goalReached, mo.daily.single.over), (0, false, false));

    await api.addLog(m.id, 200); // 2048 kcal = 102 %
    mo = await month();
    expect((mo.goalDays, mo.daily.single.goalReached, mo.daily.single.over), (1, true, false));

    await api.addLog(m.id, 900); // 2624 kcal = 131 %
    mo = await month();
    expect((mo.goalDays, mo.daily.single.goalReached, mo.daily.single.over), (0, false, true));
  });

  test('templates: save, list, apply as one entry, edit', () async {
    final m = await milk();
    final oats = await api.createFood({'name': 'Hafer', 'calories_per_100g': 370});
    await api.saveTemplate(null, 'Frühstück', [(m.id, 200), (oats.id, 50)]);
    var list = await api.templates();
    expect(list.single.totalKcal, 313);
    await api.applyTemplate(list.single.id);
    final log = (await api.logs(null)).single;
    expect(log.foodName, '📋 Frühstück');
    expect(log.kcal, 313);
    expect(log.grams, 250);
    await api.saveTemplate(list.single.id, 'Klein', [(oats.id, 100)]);
    list = await api.templates();
    expect(list.single.name, 'Klein');
    expect(list.single.items.single.kcal, 370);
    await api.deleteTemplate(list.single.id);
    expect(await api.templates(), isEmpty);
  });

  test('weight: one value per day, history', () async {
    await api.logWeight(80.5);
    await api.logWeight(80.1);
    final h = await api.weightHistory();
    expect(h.entries.single.kg, 80.1);
    expect(h.latest, 80.1);
    expect(h.trend, isNull);
  });

  test('earlier days: log food and template, edit and delete there', () async {
    final m = await milk();
    final n = DateTime.now();
    final yesterday = DateTime(n.year, n.month, n.day - 1);
    await api.addLog(m.id, 100, day: yesterday);
    await api.saveTemplate(null, 'T', [(m.id, 50)]);
    await api.applyTemplate((await api.templates()).single.id, day: yesterday);
    expect(await api.logs(null), isEmpty);
    final logs = await api.logs(yesterday);
    expect([for (final l in logs) l.kcal], [64, 32]);
    await api.updateLogAmount(logs.first.id, 200);
    expect((await api.totals(yesterday)).kcal, 160);
    await api.deleteLog(logs.first.id);
    expect((await api.logs(yesterday)).single.foodName, '📋 T');
  });

  test('amount change scales the stored values: templates, deleted and changed foods', () async {
    final m = await milk(); // 64 kcal, 3.4 g protein per 100 g
    await api.addLog(m.id, 100);
    await api.saveTemplate(null, 'T', [(m.id, 100)]);
    await api.applyTemplate((await api.templates()).single.id);
    await api.updateFood(m.id, {'name': 'Milch', 'calories_per_100g': 999});
    var logs = await api.logs(null);
    await api.updateLogAmount(logs[0].id, 150); // food changed since: old values count
    await api.updateLogAmount(logs[1].id, 50); // template entry
    logs = await api.logs(null);
    expect([for (final l in logs) (l.grams, l.kcal, l.protein)], [(150, 96, 5.1), (50, 32, 1.7)]);

    await api.deleteFood(m.id);
    await api.updateLogAmount(logs[0].id, 300); // food deleted
    expect((await api.logs(null)).first.kcal, 192);
  });

  test('weight history: range of days or everything', () async {
    final db = prepare(sqlite3.openInMemory());
    final a = Api(db, filesDir: dir.path, loadBls: () async => '');
    final n = DateTime.now();
    String day(int back) {
      final d = DateTime(n.year, n.month, n.day - back);
      return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    }

    for (final (back, kg) in [(400, 90.0), (100, 85.0), (20, 82.0)]) {
      db.execute('INSERT INTO weights (day, kg) VALUES (?, ?)', [day(back), kg]);
    }
    await a.logWeight(80);
    expect([for (final e in (await a.weightHistory(days: 30)).entries) e.kg], [82, 80]);
    expect((await a.weightHistory(days: 365)).start, 85);
    final all = await a.weightHistory();
    expect((all.entries.length, all.start, all.latest), (4, 90, 80));
  });

  test('BLS search and copy into own foods', () async {
    final hits = await api.referenceFoods('vollmilch 3,5');
    expect(hits, isNotEmpty);
    expect(hits.first.name, contains('Vollmilch'));
    final copy = await api.useReference(hits.first.code);
    expect(copy.brand, 'BLS 4.0');
    expect((await api.useReference(hits.first.code)).id, copy.id);
    expect(await api.referenceFoods('kartoffeln'), isNotEmpty);
    expect((await api.referenceFoods('haehnchen brust')).first.name, startsWith('Hähnchen'));
  });

  test('barcode: Open Food Facts, then own saved food', () async {
    final off = await api.barcode('4000000000001', lang: 'de');
    expect(off.id, 0);
    expect(off.name, 'Testmüsli');
    expect(off.brand, 'Bandit');
    expect(off.protein, 9.5);
    final saved = await api.saveBarcodeFood('4000000000001', off.toCreateJson());
    requests.clear();
    expect((await api.barcode('4000000000001', lang: 'de')).id, saved.id);
    expect(requests, isEmpty);
    expect(
      () => api.barcode('4000000000002', lang: 'de'),
      throwsA(isA<ApiException>().having((e) => e.status, 'status', 404)),
    );
    expect(() => api.barcode('abc', lang: 'de'), throwsA(isA<ApiException>()));
  });

  // Regression: names and online search were German in the English app too.
  test('Open Food Facts follows the app language', () async {
    final searches = <Uri>[];
    final off = Api(
      prepare(sqlite3.openInMemory()),
      filesDir: dir.path,
      loadBls: () async => '',
      client: MockClient((req) async {
        const nutriments = {'energy-kcal_100g': 370};
        const names = {'product_name': 'Avena', 'product_name_de': 'Haferflocken', 'product_name_en': 'Oatmeal'};
        // like the real API: only the requested fields
        Map<String, dynamic> pick(Map<String, dynamic> p) => {
          for (final f in req.url.queryParameters['fields']!.split(',')) f: ?p[f],
        };
        final Object body;
        if (req.url.host == 'search.openfoodfacts.org') {
          searches.add(req.url);
          body = {
            'hits': [
              pick({...names, 'code': '1', 'nutriments': nutriments}),
              pick({'product_name': 'Only', 'product_name_en': ' ', 'code': '2', 'nutriments': nutriments}),
            ],
          };
        } else {
          final empty = req.url.path.endsWith('/4000000000002.json');
          body = {
            'status': 1,
            'product': pick({...names, if (empty) 'product_name_en': '', 'nutriments': nutriments}),
          };
        }
        return http.Response(jsonEncode(body), 200, headers: {'content-type': 'application/json; charset=utf-8'});
      }),
    );

    expect((await off.barcode('4000000000001', lang: 'de')).name, 'Haferflocken');
    expect((await off.barcode('4000000000001', lang: 'en')).name, 'Oatmeal');
    expect((await off.barcode('4000000000002', lang: 'en')).name, 'Avena');

    // same term in both languages: no hits of the other language from the cache
    for (var i = 0; i < 2; i++) {
      expect((await off.onlineFoods('oat', lang: 'de')).map((f) => f.name), ['Haferflocken', 'Only']);
      expect((await off.onlineFoods('oat', lang: 'en')).map((f) => f.name), ['Oatmeal', 'Only']);
    }
    expect(searches.map((u) => u.queryParameters['langs']), ['de', 'en']);
  });

  // Regression: brands were shown and saved as "xx:Just Spices".
  test('brands from Open Food Facts without language prefix', () async {
    const brands = <Object?, String?>{
      ['xx:Just Spices']: 'Just Spices',
      ['xx:Bay Valley Foods', 'xx:LLC']: 'Bay Valley Foods',
      ['de:Ehrmann']: 'Ehrmann',
      ['xx:']: null,
      <String>[]: null,
      null: null,
      // only a prefix at the start, two small letters and a colon
      ['xx:Re:Fuel']: 'Re:Fuel',
      ['Re:Fuel']: 'Re:Fuel',
      ['bio:Hof']: 'bio:Hof',
      ['Brand xx:Y']: 'Brand xx:Y',
      // the barcode lookup returns a text
      'xx:Just Spices, Andere': 'Just Spices',
      'H. & J. Brüggen KG': 'H. & J. Brüggen KG',
    };
    for (final MapEntry(key: raw, value: expected) in brands.entries) {
      final product = {
        'code': '4000000000001',
        'product_name': 'Test',
        'brands': raw,
        'nutriments': {'energy-kcal_100g': 100},
      };
      final off = Api(
        prepare(sqlite3.openInMemory()),
        filesDir: dir.path,
        loadBls: () async => '',
        client: MockClient(
          (_) async => http.Response(
            jsonEncode({
              'hits': [product],
              'status': 1,
              'product': product,
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          ),
        ),
      );
      final hit = (await off.onlineFoods('test', lang: 'de')).single;
      expect(hit.brand, expected, reason: 'search: $raw');
      expect((await off.barcode('4000000000001', lang: 'de')).brand, expected, reason: 'barcode: $raw');
      expect((await off.saveBarcodeFood(hit.code, hit.toCreateJson())).brand, expected, reason: 'saved: $raw');
    }
  });

  test('product from the online search picked twice: one own food', () async {
    final data = {'name': 'Skyr', 'calories_per_100g': 63};
    final first = await api.saveBarcodeFood('4000000000009', data);
    final again = await api.saveBarcodeFood('4000000000009', data);
    expect(again.id, first.id);
    expect(await api.foods('skyr'), hasLength(1));
  });

  test('backup round trip replaces all data', () async {
    final m = await milk();
    await api.addLog(m.id, 100);
    await api.saveTemplate(null, 'T', [(m.id, 50)]);
    await api.logWeight(75);
    await api.changeUsername('Geri');
    await api.saveTdeeInputs(const TdeeInputs(male: false, age: 44, heightCm: 170));
    final backup = await api.exportBackup();
    expect(api.checkBackup(backup), isNotNull);

    final other = newApi();
    await other.createFood({'name': 'Wird ersetzt'});
    await other.importBackup(backup);
    expect((await other.foods()).single.name, 'Milch');
    expect((await other.logs(null)).single.kcal, 64);
    expect((await other.templates()).single.items.single.grams, 50);
    expect((await other.weightHistory()).latest, 75);
    expect((await other.me()).username, 'Geri');
    final tdee = await other.tdeeInputs();
    expect((tdee.male, tdee.age, tdee.heightCm), (false, 44, 170));

    expect(() => other.checkBackup(utf8.encode('{"format": "x"}')), throwsA(isA<ApiException>()));
    expect(() => other.importBackup(utf8.encode('kaputt')), throwsA(isA<ApiException>()));
    expect((await other.foods()).single.name, 'Milch');
  });

  test('CSV export and delete all', () async {
    final m = await api.createFood({'name': '=Formel, "x"'});
    await api.addLog(m.id, 10);
    final csv = utf8.decode(await api.exportCsv());
    expect(csv, contains('"\'=Formel, ""x"""'));
    await api.saveTdeeInputs(const TdeeInputs(male: true, age: 30, heightCm: 180));
    await api.deleteAllData();
    expect(await api.foods(), isEmpty);
    expect((await api.tdeeInputs()).isEmpty, isTrue);
    expect((await api.me()).goals.kcal, 2000);
  });
}
