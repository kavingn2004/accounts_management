import 'package:accounts_app/core/theme.dart';
import 'package:accounts_app/data/history.dart';
import 'package:accounts_app/data/local_repository.dart';
import 'package:accounts_app/data/local_store.dart';
import 'package:accounts_app/features/upi/record_payment_sheet.dart';
import 'package:accounts_app/features/upi/upi_pay_screen.dart';
import 'package:accounts_app/services/providers.dart';
import 'package:accounts_app/services/upi/upi_payment.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The n-th text field inside the open pop-up (not the Pay screen behind it).
Finder _dialogField(int n) => find
    .descendant(of: find.byType(AlertDialog), matching: find.byType(TextField))
    .at(n);

void main() {
  testWidgets('pick a UPI ID (optional) → opening screen → payment app',
      (t) async {
    t.view.physicalSize = const Size(800, 2400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues({});
    final store = LocalStore(await SharedPreferences.getInstance());
    final repo = HistoryRepository(LocalRepository(store), HistoryLog(store));
    final launched = <Uri>[];
    await t.pumpWidget(ProviderScope(
      overrides: [
        localStoreProvider.overrideWithValue(store),
        repoProvider.overrideWithValue(repo),
        upiRecorderProvider.overrideWithValue(UpiRecorder(
          repo: repo,
          store: store,
          launch: (u) async {
            launched.add(u);
            return true;
          },
        )),
      ],
      child: MaterialApp(
        theme: AppTheme.light,
        home: Builder(
          builder: (ctx) => TextButton(
            onPressed: () => Navigator.push(
                ctx, MaterialPageRoute(builder: (_) => const UpiPayScreen())),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await t.tap(find.text('open'));
    await t.pumpAndSettle();

    // The main action: the three payment apps. Picking a payee is optional.
    // (Paytm's tile lettermark also reads "Paytm".)
    for (final app in ['Google Pay', 'Amazon Pay', 'Paytm']) {
      expect(find.text(app), findsWidgets);
    }
    expect(find.text('Scan QR'), findsOneWidget);
    expect(find.text('Mobile number'), findsOneWidget);
    expect(find.text('UPI ID'), findsOneWidget);

    await t.tap(find.text('UPI ID'));
    await t.pumpAndSettle();
    // A mobile number in the UPI ID box is rejected.
    await t.enterText(_dialogField(0), '9876543210');
    await t.tap(find.text('Next'));
    await t.pump();
    expect(find.text('Enter a UPI ID like name@okaxis'), findsOneWidget);

    await t.enterText(_dialogField(0), 'ravi@okaxis');
    await t.enterText(_dialogField(1), 'Ravi Stores');
    await t.tap(find.text('Next'));
    await t.pumpAndSettle();

    // The payee shows as a card; no amount is asked before paying.
    expect(find.text('Ravi Stores'), findsOneWidget);
    expect(find.text('ravi@okaxis'), findsOneWidget);
    expect(find.textContaining('the UPI ID copied'), findsOneWidget);
    await t.enterText(
        find.widgetWithText(TextField, 'Amount (optional)'), '250');

    await t.tap(find.text('Google Pay'));
    for (var i = 0; i < 5; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Opening Google Pay…'), findsOneWidget);
    expect(find.text('to Ravi Stores'), findsOneWidget);
    expect(find.textContaining('250'), findsWidgets);
    expect(launched, isEmpty, reason: 'hand-off waits for the animation');

    await t.pump(const Duration(milliseconds: 1300));
    await t.pump(const Duration(milliseconds: 500));
    expect(launched.single.toString(), 'gpay://upi/');
    expect(store.pendingUpi, contains('"to":"ravi@okaxis"'));
    expect(store.pendingUpi, contains('"amount":250'));
    expect(store.read('expenses'), isEmpty, reason: 'saved only on confirm');
    expect(find.text('open'), findsOneWidget,
        reason: 'back to where Pay began');
  });

  testWidgets('the "did you pay?" card: Save needs an amount, skip saves none',
      (t) async {
    t.view.physicalSize = const Size(800, 2400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues({});
    final store = LocalStore(await SharedPreferences.getInstance());
    final repo = HistoryRepository(LocalRepository(store), HistoryLog(store));
    final results = <PaymentDetails?>[];
    const pending = PendingPayment(
        app: UpiApp.gpay, payee: 'Ravi Stores', to: 'ravi@okaxis');
    await t.pumpWidget(ProviderScope(
      overrides: [
        localStoreProvider.overrideWithValue(store),
        repoProvider.overrideWithValue(repo),
      ],
      child: MaterialApp(
        theme: AppTheme.light,
        home: Builder(
          builder: (ctx) => TextButton(
            onPressed: () async =>
                results.add(await askRecordPayment(ctx, pending)),
            child: const Text('ask'),
          ),
        ),
      ),
    ));

    await t.tap(find.text('ask'));
    await t.pumpAndSettle();
    expect(find.text('Did you pay in Google Pay?'), findsOneWidget);
    expect(
        t
            .widget<TextField>(find.widgetWithText(TextField, 'Paid to'))
            .controller!
            .text,
        'Ravi Stores');

    await t.tap(find.text('Save'));
    await t.pump();
    expect(find.text('Enter the amount you paid'), findsOneWidget);

    await t.enterText(find.widgetWithText(TextField, 'Amount paid'), '250');
    await t.enterText(find.widgetWithText(TextField, 'Note'), 'Lunch');
    await t.tap(find.text('Save'));
    await t.pumpAndSettle();
    expect(results.single!.amount, 250);
    expect(results.single!.payee, 'Ravi Stores');
    expect(results.single!.category, 'General');
    expect(results.single!.note, 'Lunch');

    await t.tap(find.text('ask'));
    await t.pumpAndSettle();
    await t.tap(find.text("Didn't pay"));
    await t.pumpAndSettle();
    expect(results.last, isNull);
  });

  testWidgets('a UPI ID paid before fills in its name', (t) async {
    SharedPreferences.setMockInitialValues({});
    final store = LocalStore(await SharedPreferences.getInstance());
    await store.write('expenses', [
      {
        'id': '1',
        'payee': 'Ravi Stores',
        'amount': 50,
        'upi_to': 'ravi@okaxis'
      },
    ]);
    final repo = HistoryRepository(LocalRepository(store), HistoryLog(store));
    await t.pumpWidget(ProviderScope(
      overrides: [
        localStoreProvider.overrideWithValue(store),
        repoProvider.overrideWithValue(repo),
      ],
      child: MaterialApp(theme: AppTheme.light, home: const UpiPayScreen()),
    ));
    await t.pumpAndSettle();

    expect(find.text('Recent'), findsNothing);

    await t.tap(find.text('UPI ID'));
    await t.pumpAndSettle();
    await t.enterText(_dialogField(0), 'ravi@okaxis');
    await t.pump();
    expect(find.text('From your past payments'), findsOneWidget);
    expect(t.widget<TextField>(_dialogField(1)).controller!.text,
        'Ravi Stores');
  });
}
