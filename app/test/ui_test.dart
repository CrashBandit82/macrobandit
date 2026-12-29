import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:macrobandit/data/api.dart';
import 'package:macrobandit/data/db.dart';
import 'package:macrobandit/data/models.dart';
import 'package:macrobandit/data/session.dart';
import 'package:macrobandit/l10n/app_localizations.dart';
import 'package:macrobandit/ui/add_meal_sheet.dart';
import 'package:macrobandit/ui/goals_sheet.dart';
import 'package:macrobandit/ui/stats.dart';
import 'package:macrobandit/ui/theme.dart';
import 'package:macrobandit/ui/widgets.dart';
import 'package:sqlite3/sqlite3.dart' show sqlite3;

/// Session with a ready database, without secure storage and app directory.
class _TestSession extends Session {
  _TestSession(this._testApi, this._testUser);

  final Api _testApi;
  User _testUser;

  @override
  Api get api => _testApi;

  @override
  User get user => _testUser;

  @override
  bool get ready => true;

  @override
  void updateUser(User u) {
    _testUser = u;
    notifyListeners();
  }
}

void main() {
  late Api api;
  final searches = <Uri>[];

  setUp(() {
    searches.clear();
    api = Api(
      prepare(sqlite3.openInMemory()),
      filesDir: '',
      loadBls: () => File('assets/bls.tsv').readAsString(),
      client: MockClient((req) async {
        if (req.url.host != 'search.openfoodfacts.org') return http.Response('{"status": 0}', 404);
        searches.add(req.url);
        return http.Response(
          jsonEncode({
            'hits': [
              {
                'code': '4000000000009',
                'product_name': 'Testskyr',
                'nutriments': {'energy-kcal_100g': 63},
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }),
    );
  });

  Future<void> pumpApp(WidgetTester tester, Widget home, {Locale locale = const Locale('de')}) =>
      tester.runAsync(() async {
        await tester.pumpWidget(
          SessionScope(
            session: _TestSession(api, await api.me()),
            child: MaterialApp(
              locale: locale,
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              theme: buildTheme(Brightness.light),
              home: home,
            ),
          ),
        );
      });

  // Regression: "0,4" passed the check and was stored as a goal of 0.
  testWidgets('goals below 1 after rounding are refused', (tester) async {
    await pumpApp(tester, const Scaffold(body: GoalsSheet()));
    await tester.enterText(find.byType(TextFormField).first, '0,4');
    await tester.tap(find.byType(GradientButton));
    await tester.pump();

    expect(find.text('Bitte eine ganze Zahl ab 1 eingeben'), findsOneWidget);
    expect((await tester.runAsync(api.me))!.goals.kcal, Goals.defaults.kcal);
  });

  // Regression: a goal of 0 and an empty week gave 0 / 0 for the goal line.
  testWidgets('week chart with a goal of 0', (tester) async {
    await pumpApp(tester, const Scaffold(body: WeeklyCard(calorieGoal: 0)));
    await tester.pump();
    await tester.pump();

    expect(tester.takeException(), isNull);
  });

  // Regression: moving the caret in the search field hid the online results.
  testWidgets('online results stay when only the caret moves', (tester) async {
    await pumpApp(
      tester,
      Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showSheet<bool>(context, (_) => const AddMealSheet()),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'Skyr');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byIcon(Icons.public));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pump();
    expect(find.text('Testskyr'), findsOneWidget);

    tester.widget<TextField>(find.byType(TextField).first).controller!.selection = const TextSelection.collapsed(
      offset: 1,
    );
    await tester.pump();

    expect(find.text('Testskyr'), findsOneWidget);
  });

  // Regression: the online search was always German.
  for (final lang in ['de', 'en']) {
    testWidgets('online search in the app language: $lang', (tester) async {
      await pumpApp(tester, const Scaffold(body: AddMealSheet()), locale: Locale(lang));
      await tester.pump();
      await tester.enterText(find.byType(TextField).first, 'Skyr');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byIcon(Icons.public));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump();

      expect(find.text('Testskyr'), findsOneWidget);
      expect(searches.single.queryParameters['langs'], lang);
      expect(searches.single.queryParameters['fields'], contains('product_name_$lang'));
    });
  }
}
