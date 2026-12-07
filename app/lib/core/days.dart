/// [days] calendar days after [day] (negative = before), at midnight.
///
/// `add(Duration(days: n))` adds n × 24 hours and misses a day across a
/// daylight saving change: the Monday after the spring change minus 24 hours
/// is Saturday 23:00.
DateTime addDays(DateTime day, int days) => DateTime(day.year, day.month, day.day + days);
