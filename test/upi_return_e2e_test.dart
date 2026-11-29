import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

/// Leave for the payment app, come back: the real app asks whether you paid,
/// and only "Save" writes an expense.
void main() {
  setUp(E2E.installSecureStorageMock);

  Future<void> leaveAndReturn(WidgetTester t) async {
    final b = t.binding;
    b.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    b.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    b.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    b.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pumpAndSettle();
  }

  Future<void> handOff(String payee) =>
      E2E.lastStore!.setPendingUpi(jsonEncode({
        'app': 'gpay',
        'payee': payee,
        'to': 'ravi@okaxis',
        'at': DateTime.now().millisecondsSinceEpoch,
      }));

  testWidgets('Save on return records the expense', (t) async {
    t.view.physicalSize = const Size(800, 2400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await E2E.launch(t);
    final before = E2E.lastStore!.read('expenses').length;

    await handOff('Ravi Stores');
    await leaveAndReturn(t);
    expect(find.text('Did you pay in Google Pay?'), findsOneWidget);

    await t.enterText(find.widgetWithText(TextField, 'Amount paid'), '120');
    await t.tap(find.text('Save'));
    await t.pumpAndSettle();

    final rows = E2E.lastStore!.read('expenses');
    expect(rows.length, before + 1);
    final row = rows.firstWhere((r) => r['payee'] == 'Ravi Stores');
    expect(row['amount'], 120);
    expect(row['upi_to'], 'ravi@okaxis');
    expect(find.textContaining('Recorded'), findsOneWidget);
    expect(E2E.lastStore!.pendingUpi, isNull);
  });

  testWidgets("\"Didn't pay\" on return records nothing", (t) async {
    t.view.physicalSize = const Size(800, 2400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await E2E.launch(t);
    final before = E2E.lastStore!.read('expenses').length;

    await handOff('Ravi Stores');
    await leaveAndReturn(t);
    await t.tap(find.text("Didn't pay"));
    await t.pumpAndSettle();

    expect(E2E.lastStore!.read('expenses').length, before);
    expect(E2E.lastStore!.pendingUpi, isNull);

    // Coming back again doesn't ask again.
    await leaveAndReturn(t);
    expect(find.text('Did you pay in Google Pay?'), findsNothing);
  });

  testWidgets('an amount typed before paying is already in the card',
      (t) async {
    t.view.physicalSize = const Size(800, 2400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await E2E.launch(t);
    await E2E.lastStore!.setPendingUpi(jsonEncode({
      'app': 'paytm',
      'amount': 75,
      'at': DateTime.now().millisecondsSinceEpoch,
    }));
    await leaveAndReturn(t);
    expect(
        t
            .widget<TextField>(find.widgetWithText(TextField, 'Amount paid'))
            .controller!
            .text,
        '75.00');
    await t.enterText(find.widgetWithText(TextField, 'Paid to'), 'Tea stall');
    await t.tap(find.text('Save'));
    await t.pumpAndSettle();
    expect(
        E2E.lastStore!
            .read('expenses')
            .any((r) => r['payee'] == 'Tea stall' && r['amount'] == 75),
        isTrue);
  });
}
