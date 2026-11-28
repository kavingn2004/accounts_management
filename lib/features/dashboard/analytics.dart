import 'package:intl/intl.dart';

import '../../data/finance_repository.dart';

enum Period { today, week, month, year }

extension PeriodLabel on Period {
  String get label => switch (this) {
        Period.today => 'Today',
        Period.week => 'Week',
        Period.month => 'Month',
        Period.year => 'Year',
      };
}

/// One bar group on the income-vs-expense chart.
class Bucket {
  Bucket(this.label, [this.income = 0, this.expense = 0]);
  final String label;
  double income;
  double expense;
}

/// One row of the expense breakdown.
class BreakdownSlice {
  BreakdownSlice(this.label, this.value);
  final String label;
  final double value;
}

DateTime? _parseDate(dynamic v) =>
    v == null ? null : DateTime.tryParse(v.toString());

double _amount(Json r) => (r['amount'] as num?)?.toDouble() ?? 0;

/// Inclusive start of the selected period (relative to now).
DateTime _periodStart(Period p, DateTime now) => switch (p) {
      Period.today => DateTime(now.year, now.month, now.day),
      Period.week => DateTime(now.year, now.month, now.day)
          .subtract(const Duration(days: 6)),
      Period.month => DateTime(now.year, now.month, 1),
      Period.year => DateTime(now.year, 1, 1),
    };

bool _inPeriod(DateTime d, Period p, DateTime now) =>
    !d.isBefore(_periodStart(p, now)) &&
    !d.isAfter(DateTime(now.year, now.month, now.day, 23, 59, 59));

/// Build the time buckets (7 days / weeks of month / 12 months) and fill them
/// with income + expense totals.
List<Bucket> buildBuckets(Period p, List<Json> income, List<Json> expenses) {
  final now = DateTime.now();
  final List<Bucket> buckets;
  int Function(DateTime) indexOf;

  switch (p) {
    case Period.today:
      buckets = [Bucket('Today')];
      indexOf = (_) => 0;
      break;
    case Period.week:
      buckets = List.generate(7, (i) {
        final day = now.subtract(Duration(days: 6 - i));
        return Bucket(DateFormat('E').format(day)); // Mon, Tue...
      });
      indexOf = (d) => 6 - now.difference(d).inDays;
      break;
    case Period.month:
      buckets = [Bucket('W1'), Bucket('W2'), Bucket('W3'), Bucket('W4')];
      indexOf = (d) => ((d.day - 1) ~/ 7).clamp(0, 3);
      break;
    case Period.year:
      buckets = List.generate(
          12, (i) => Bucket(DateFormat('MMM').format(DateTime(now.year, i + 1))));
      indexOf = (d) => d.month - 1;
      break;
  }

  void apply(List<Json> rows, bool isIncome) {
    for (final r in rows) {
      final d = _parseDate(r['date']);
      if (d == null || !_inPeriod(d, p, now)) continue;
      final i = indexOf(d);
      if (i < 0 || i >= buckets.length) continue;
      if (isIncome) {
        buckets[i].income += _amount(r);
      } else {
        buckets[i].expense += _amount(r);
      }
    }
  }

  apply(income, true);
  apply(expenses, false);
  return buckets;
}

/// The breakdown bar an expense row belongs to: its category, or its payee
/// when it has none (so uncategorised spending still shows by name rather
/// than as one opaque lump). Shared by the totals and the drill-down so a
/// row can never be counted under one label and listed under another.
String expenseSliceKey(Json r) {
  final category = (r['category'] ?? '').toString().trim();
  if (category.isNotEmpty) return category;
  return (r['payee'] ?? 'Unlabelled').toString();
}

/// Expense totals grouped by category (see [expenseSliceKey]) within the
/// period, largest first.
///
/// Every payee is returned — no "Other" catch-all. The dashboard shows the
/// first few and lets the user expand to the full list, so rolling the tail
/// into one opaque bucket would only hide detail the user can already ask for.
List<BreakdownSlice> buildExpenseBreakdown(Period p, List<Json> expenses) {
  final now = DateTime.now();
  final totals = <String, double>{};
  for (final r in expenses) {
    final d = _parseDate(r['date']);
    if (d == null || !_inPeriod(d, p, now)) continue;
    final key = expenseSliceKey(r);
    totals[key] = (totals[key] ?? 0) + _amount(r);
  }
  final entries = totals.entries.toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  return entries.map((e) => BreakdownSlice(e.key, e.value)).toList();
}

/// The individual expenses behind one breakdown bar — same period window, same
/// category (or payee) — newest first. Their amounts sum to that bar's value.
List<Json> expensesInSlice(Period p, List<Json> expenses, String label) {
  final now = DateTime.now();
  final rows = expenses.where((r) {
    final d = _parseDate(r['date']);
    return d != null && _inPeriod(d, p, now) && expenseSliceKey(r) == label;
  }).toList();
  rows.sort((a, b) =>
      (b['date'] ?? '').toString().compareTo((a['date'] ?? '').toString()));
  return rows;
}
