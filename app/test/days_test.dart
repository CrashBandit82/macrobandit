import 'package:flutter_test/flutter_test.dart';
import 'package:macrobandit/core/days.dart';

void main() {
  // Proves something only in a zone with daylight saving time:
  // TZ=Europe/Vienna flutter test
  test('addDays counts calendar days across daylight saving changes', () {
    // spring change 28.03.2027: Monday minus 24 h would be Saturday 23:00
    expect(addDays(DateTime(2027, 3, 29), -1), DateTime(2027, 3, 28));
    expect(addDays(DateTime(2027, 3, 27), 1), DateTime(2027, 3, 28));
    expect(addDays(DateTime(2027, 4, 5), -10), DateTime(2027, 3, 26));
    // autumn change 31.10.2027
    expect(addDays(DateTime(2027, 11, 1), -1), DateTime(2027, 10, 31));
    expect(addDays(DateTime(2027, 10, 30), 2), DateTime(2027, 11, 1));
    // month and year ends
    expect(addDays(DateTime(2027, 3, 1), -1), DateTime(2027, 2, 28));
    expect(addDays(DateTime(2026, 12, 31), 1), DateTime(2027, 1, 1));
  });
}
