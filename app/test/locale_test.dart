import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:macrobandit/data/session.dart';
import 'package:macrobandit/l10n/app_localizations.dart';
import 'package:macrobandit/main.dart';

/// Session that failed to start: the app then shows only a translated message.
class _FailedSession extends Session {
  @override
  String get error => 'test';
}

void main() {
  // Regression: every system language except German and English gave German.
  const german = Locale('de');
  const english = Locale('en');
  const cases = <(List<Locale>, Locale)>[
    ([Locale('de')], german),
    ([Locale('de', 'AT')], german),
    ([Locale('de', 'CH'), Locale('fr', 'CH')], german),
    ([Locale('en', 'US')], english),
    ([Locale('en', 'US'), Locale('de', 'AT')], english),
    ([Locale('fr', 'FR')], english),
    ([Locale('fr', 'FR'), Locale('de', 'DE')], english),
  ];

  for (final (system, expected) in cases) {
    testWidgets('system languages $system -> $expected', (tester) async {
      tester.platformDispatcher.localesTestValue = system;
      addTearDown(tester.platformDispatcher.clearLocalesTestValue);

      await tester.pumpWidget(SessionScope(session: _FailedSession(), child: const MacroBanditApp()));
      await tester.pump();

      final text = find.textContaining(lookupAppLocalizations(expected).errorGeneric);
      expect(text, findsOneWidget);
      // dates and numbers are formatted with this locale
      final context = tester.element(text);
      expect(Localizations.localeOf(context), expected);
      expect(MaterialLocalizations.of(context).cancelButtonLabel, expected == german ? 'Abbrechen' : 'Cancel');
    });
  }
}
