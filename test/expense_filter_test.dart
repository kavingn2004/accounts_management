import 'package:accounts_app/features/common/entity_screen.dart';
import 'package:accounts_app/features/registry.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final rows = [
    {'payee': 'A', 'category': 'Food', 'note': 'Lunch with office'},
    {'payee': 'B', 'category': 'Fuel', 'note': 'Bike petrol'},
    {'payee': 'C', 'category': 'Food', 'note': 'Tea'},
    {'payee': 'D'},
  ];
  List<String> payees(List<Map<String, dynamic>> r) =>
      [for (final x in r) x['payee'] as String];

  test('no filter keeps every row, including ones without a category', () {
    expect(payees(filterRowsByCategoryAndNote(rows, null, '')),
        ['A', 'B', 'C', 'D']);
  });

  test('filters by category', () {
    expect(payees(filterRowsByCategoryAndNote(rows, 'Food', '')), ['A', 'C']);
  });

  test('searches the note, ignoring case', () {
    expect(payees(filterRowsByCategoryAndNote(rows, null, ' LUNCH ')), ['A']);
  });

  test('searches the name too, so "kiki" finds kiki', () {
    final mixed = [
      {'payee': 'kiki', 'note': ''},
      {'payee': 'jana', 'note': 'paid back kiki'},
      {'source': 'Kiki rent', 'note': ''},
      {'payee': 'bakery', 'note': 'bread'},
    ];
    expect(filterRowsByCategoryAndNote(mixed, null, 'KIKI'), hasLength(3));
  });

  test('note shown beside the name drops the UPI tail', () {
    expect(rowNote({'note': ' egg '}), 'egg');
    expect(rowNote({'note': 'Lunch · UPI · Google Pay · shop@okaxis'}), 'Lunch');
    expect(rowNote({'note': 'UPI · Google Pay · shop@okaxis'}), 'UPI');
    expect(rowNote({}), '');
  });

  test('category and note together', () {
    expect(payees(filterRowsByCategoryAndNote(rows, 'Food', 'tea')), ['C']);
    expect(filterRowsByCategoryAndNote(rows, 'Fuel', 'tea'), isEmpty);
  });

  test('category list: built-in, then added, then used elsewhere', () {
    final list = allCategories(
      expenseCategories,
      [' Pets ', 'food'],
      [
        {'category': 'Gifts'},
        {'category': 'pets'},
        {'payee': 'no category'},
      ],
    );
    expect(list.take(expenseCategories.length), expenseCategories);
    expect(list.skip(expenseCategories.length), ['Pets', 'Gifts'],
        reason: 'trimmed, and no case-only duplicates of Food or Pets');
  });
}
