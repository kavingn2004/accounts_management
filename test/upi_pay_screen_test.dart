import 'package:accounts_app/core/theme.dart';
import 'package:accounts_app/data/history.dart';
import 'package:accounts_app/data/local_repository.dart';
import 'package:accounts_app/data/local_store.dart';
import 'package:accounts_app/features/upi/upi_pay_screen.dart';
import 'package:accounts_app/services/providers.dart';
import 'package:accounts_app/services/upi/upi_payment.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('UPI ID → details → opening screen → payment app', (t) async {
    // Tall enough that the whole category menu, with "Add category" at the
    // bottom, is on screen.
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

    expect(find.text('Scan QR'), findsOneWidget);
    expect(find.text('Mobile number'), findsOneWidget);
    expect(find.text('UPI ID'), findsOneWidget);

    await t.tap(find.text('UPI ID'));
    await t.pumpAndSettle();
    // A mobile number in the UPI ID box is rejected.
    await t.enterText(find.byType(TextField).first, '9876543210');
    await t.tap(find.text('Next'));
    await t.pump();
    expect(find.text('Enter a UPI ID like name@okaxis'), findsOneWidget);

    await t.enterText(find.byType(TextField).first, 'ravi@okaxis');
    await t.enterText(find.byType(TextField).at(1), 'Ravi Stores');
    await t.tap(find.text('Next'));
    await t.pumpAndSettle();

    await t.enterText(find.byType(TextField).first, '250');

    // Add a new category from the dropdown; it is selected and remembered.
    await t.tap(find.text('General'));
    await t.pumpAndSettle();
    await t.tap(find.text('Add category').last);
    await t.pumpAndSettle();
    await t.enterText(find.widgetWithText(TextField, 'Name'), 'Pets');
    await t.tap(find.text('Add'));
    await t.pumpAndSettle();
    expect(find.text('Pets'), findsOneWidget);
    expect(store.customCategories('expenses'), ['Pets']);
    expect(find.text('Pay with Paytm'), findsOneWidget);
    await t.ensureVisible(find.text('Pay with Google Pay'));
    await t.pumpAndSettle();
    await t.tap(find.text('Pay with Google Pay'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('Opening Google Pay…'), findsOneWidget);
    expect(find.text('to Ravi Stores'), findsOneWidget);
    expect(launched, isEmpty, reason: 'hand-off waits for the animation');

    await t.pump(const Duration(milliseconds: 1300));
    await t.pump(const Duration(milliseconds: 500));
    expect(launched.single.scheme, 'gpay');
    expect(store.pendingUpi, contains('"category":"Pets"'));
    expect(find.text('open'), findsOneWidget,
        reason: 'back to where Pay began');
  });

  testWidgets('a UPI ID paid before fills in its name',
      (t) async {
    SharedPreferences.setMockInitialValues({});
    final store = LocalStore(await SharedPreferences.getInstance());
    await store.write('expenses', [
      {'id': '1', 'payee': 'Ravi Stores', 'amount': 50, 'upi_to': 'ravi@okaxis'},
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
    await t.enterText(find.byType(TextField).first, 'ravi@okaxis');
    await t.pump();
    expect(find.text('From your past payments'), findsOneWidget);
    expect(
        t.widget<TextField>(find.byType(TextField).at(1)).controller!.text,
        'Ravi Stores');
  });
}
