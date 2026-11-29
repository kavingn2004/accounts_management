import 'dart:convert';

import 'package:accounts_app/data/history.dart';
import 'package:accounts_app/data/local_repository.dart';
import 'package:accounts_app/data/local_store.dart';
import 'package:accounts_app/services/upi/upi_payment.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('parseUpiQr', () {
    test('reads a plain shop QR', () {
      final qr =
          parseUpiQr('upi://pay?pa=shop@okaxis&pn=Ravi%20Stores&cu=INR')!;
      expect(qr.vpa, 'shop@okaxis');
      expect(qr.name, 'Ravi Stores');
      expect(qr.amount, isNull);
    });

    test('keeps an amount fixed by the QR', () {
      expect(parseUpiQr('UPI://PAY?pa=a@ybl&am=120.50')!.amount, 120.5);
    });

    test('falls back to the VPA when there is no name', () {
      expect(parseUpiQr('upi://pay?pa=a@ybl')!.name, 'a@ybl');
    });

    test('rejects anything that is not a UPI pay link', () {
      expect(parseUpiQr('https://example.com'), isNull);
      expect(parseUpiQr('upi://pay?pn=NoVpa'), isNull);
      expect(parseUpiQr('upi://mandate?pa=a@ybl'), isNull);
      expect(parseUpiQr('upi://pay?pa=not-a-vpa'), isNull);
    });
  });

  group('parsePayee', () {
    test('a typed UPI ID works like a QR', () {
      final p = parsePayee(' ravi@okaxis ', 'Ravi')!;
      expect(p.phone, isFalse);
      expect(p.name, 'Ravi');
    });

    test('a mobile number, with +91, 0, spaces or dashes', () {
      for (final n in ['9876543210', '+91 98765 43210', '098765-43210']) {
        final p = parsePayee(n, '')!;
        expect(p.phone, isTrue, reason: n);
        expect(p.vpa, '9876543210', reason: n);
        expect(p.name, '9876543210', reason: n);
      }
    });

    test('rejects what is neither', () {
      for (final bad in ['', '12345', '5876543210', 'ravi', 'ravi@']) {
        expect(parsePayee(bad, ''), isNull, reason: bad);
      }
    });
  });

  group('knownPayees', () {
    test('newest name wins, one per UPI ID or number, old notes still read',
        () {
      final list = knownPayees([
        // newest first, as the repository returns them
        {'payee': 'Ravi Stores', 'upi_to': 'ravi@okaxis'},
        {'payee': 'Ravi', 'upi_to': 'RAVI@okaxis'},
        {'payee': 'Amma', 'note': 'Home · UPI · Google Pay · 9876543210'},
        {'payee': 'shop@ybl', 'upi_to': 'shop@ybl'},
        {'payee': 'Rent', 'note': 'Landlord'},
      ]);
      expect([
        for (final k in list) '${k.name}|${k.to}|${k.phone}'
      ], [
        'Ravi Stores|ravi@okaxis|false',
        'Amma|9876543210|true',
      ]);
    });
  });

  group('handoffUri', () {
    test('each app opens on its own link, empty, never the bare upi:// one',
        () {
      expect(handoffUri(UpiApp.gpay).toString(), 'gpay://upi/');
      expect(handoffUri(UpiApp.amazonPay).toString(), 'amazonpay://');
      expect(handoffUri(UpiApp.paytm).toString(), 'paytmmp://');
      for (final app in UpiApp.values) {
        expect(handoffUri(app).scheme, isNot('upi'),
            reason: 'iOS sends upi:// to WhatsApp');
        expect(handoffUri(app).query, isEmpty,
            reason: 'banks refuse filled-in payments from other apps');
      }
    });
  });

  group('UpiRecorder', () {
    late LocalStore store;
    late HistoryRepository repo;
    late List<Uri> launched;
    var launchOk = true;

    UpiRecorder recorder() => UpiRecorder(
          repo: repo,
          store: store,
          launch: (u) async {
            launched.add(u);
            return launchOk;
          },
        );

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      store = LocalStore(await SharedPreferences.getInstance());
      repo = HistoryRepository(LocalRepository(store), HistoryLog(store));
      launched = [];
      launchOk = true;
      await store.setUpiAccount('Indian Bank');
    });

    final shop = parseUpiQr('upi://pay?pa=shop@okaxis&pn=Ravi%20Stores')!;

    test('nothing is saved until the user confirms; then from Indian Bank',
        () async {
      expect(await recorder().pay(UpiApp.gpay, payee: shop), isTrue);
      expect(launched.single.toString(), 'gpay://upi/');
      expect(store.read('expenses'), isEmpty, reason: 'not before confirming');

      final p = recorder().pending!;
      expect(p.app, UpiApp.gpay);
      expect(p.payee, 'Ravi Stores');
      final saved = await recorder().confirm(p,
          amount: 250, payee: 'Ravi Stores', category: 'Food', note: 'Lunch');
      expect(saved.amount, 250);
      final row = store.read('expenses').single;
      expect(row['payee'], 'Ravi Stores');
      expect(row['account'], 'Indian Bank');
      expect(row['category'], 'Food');
      expect(row['note'], 'Lunch · UPI · Google Pay · shop@okaxis');
      expect(row['upi_to'], 'shop@okaxis');
      expect(recorder().pending, isNull, reason: 'asked once');
    });

    test('an amount typed before paying fills the card; a QR amount wins',
        () async {
      await recorder().pay(UpiApp.gpay, amount: 250);
      expect(recorder().pending!.amount, 250);
      await recorder().pay(UpiApp.gpay,
          payee: parseUpiQr('upi://pay?pa=m@hdfc&am=99')!, amount: 250);
      expect(recorder().pending!.amount, 99);
      await recorder().pay(UpiApp.gpay, amount: 0);
      expect(recorder().pending!.amount, isNull);
      expect(launched.every((u) => u.query.isEmpty), isTrue,
          reason: 'the amount is never sent to the payment app');
    });

    test("\"Didn't pay\" saves nothing", () async {
      await recorder().pay(UpiApp.amazonPay);
      await recorder().discard();
      expect(recorder().pending, isNull);
      expect(store.read('expenses'), isEmpty);
    });

    test('paying without picking a payee: name typed on return', () async {
      await recorder().pay(UpiApp.paytm);
      final p = recorder().pending!;
      expect(p.payee, isNull);
      await recorder().confirm(p, amount: 40, payee: ' Tea stall ');
      final row = store.read('expenses').single;
      expect(row['payee'], 'Tea stall');
      expect(row['note'], 'UPI · Paytm');
      expect(row.containsKey('upi_to'), isFalse);
    });

    test('nothing is pending when the payment app is not installed', () async {
      launchOk = false;
      expect(await recorder().pay(UpiApp.gpay, payee: shop), isFalse);
      expect(recorder().pending, isNull);
    });

    test('a hand-off older than 30 minutes is dropped, not asked about',
        () async {
      await store.setPendingUpi(jsonEncode({
        'app': 'gpay',
        'at': DateTime.now()
            .subtract(const Duration(minutes: 31))
            .millisecondsSinceEpoch,
      }));
      expect(recorder().pending, isNull);
      expect(store.read('expenses'), isEmpty);
    });

    test('Undo removes a confirmed payment', () async {
      await recorder().pay(UpiApp.gpay, payee: shop);
      final saved = await recorder()
          .confirm(recorder().pending!, amount: 40, payee: 'Ravi Stores');
      await repo.undo(saved.historyId!);
      expect(store.read('expenses'), isEmpty);
    });

    test('a mobile number is remembered with the name typed', () async {
      await recorder()
          .pay(UpiApp.gpay, payee: parsePayee('9876543210', 'Amma')!);
      await recorder().confirm(recorder().pending!,
          amount: 500, payee: 'Amma', note: 'Home');
      final row = store.read('expenses').single;
      expect(row['note'], 'Home · UPI · Google Pay · 9876543210');
      expect(knownPayees(store.read('expenses')).single.name, 'Amma');
    });

    test('Shortcut link records amount and payee', () async {
      final saved = await recorder().recordFromLink(
          Uri.parse('accountsapp://expense?amount=1,250.5&payee=Tea%20Shop'));
      expect(saved!.amount, 1250.5);
      final row = store.read('expenses').single;
      expect(row['payee'], 'Tea Shop');
      expect(row['account'], 'Indian Bank');
    });

    test('Shortcut link can carry category and note', () async {
      await recorder().recordFromLink(Uri.parse(
          'accountsapp://expense?amount=60&payee=Cafe&category=Food&note=Tea'));
      final row = store.read('expenses').single;
      expect(row['category'], 'Food');
      expect(row['note'], 'Tea · UPI · Shortcut');
    });

    test('Shortcut link with a bad amount records nothing', () async {
      for (final a in ['', '0', '-5', 'abc', '99999999999']) {
        expect(
            await recorder()
                .recordFromLink(Uri.parse('accountsapp://expense?amount=$a')),
            isNull,
            reason: a);
      }
      expect(store.read('expenses'), isEmpty);
    });
  });
}
