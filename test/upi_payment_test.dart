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
      expect(handoffUri(UpiApp.gpay, p, 100).toString(),
          'gpay://upi/pay?pa=ravi%40okaxis&pn=Ravi&am=100.00&cu=INR');
    });

    test('a mobile number, with +91, 0, spaces or dashes', () {
      for (final n in ['9876543210', '+91 98765 43210', '098765-43210']) {
        final p = parsePayee(n, '')!;
        expect(p.phone, isTrue, reason: n);
        expect(p.vpa, '9876543210', reason: n);
        expect(p.name, '9876543210', reason: n);
      }
    });

    test('a number opens Google Pay without a payee', () {
      expect(
          handoffUri(UpiApp.gpay, parsePayee('9876543210', 'Amma')!, 50)
              .toString(),
          'gpay://upi/');
    });

    test('rejects what is neither', () {
      for (final bad in ['', '12345', '5876543210', 'ravi', 'ravi@']) {
        expect(parsePayee(bad, ''), isNull, reason: bad);
      }
    });
  });

  group('knownPayees', () {
    test('newest name wins, one per UPI ID or number, old notes still read', () {
      final list = knownPayees([
        // newest first, as the repository returns them
        {'payee': 'Ravi Stores', 'upi_to': 'ravi@okaxis'},
        {'payee': 'Ravi', 'upi_to': 'RAVI@okaxis'},
        {'payee': 'Amma', 'note': 'Home · UPI · Google Pay · 9876543210'},
        {'payee': 'shop@ybl', 'upi_to': 'shop@ybl'},
        {'payee': 'Rent', 'note': 'Landlord'},
      ]);
      expect([for (final k in list) '${k.name}|${k.to}|${k.phone}'], [
        'Ravi Stores|ravi@okaxis|false',
        'Amma|9876543210|true',
      ]);
    });
  });

  group('handoffUri', () {
    final shop = parseUpiQr('upi://pay?pa=shop@okaxis&pn=Ravi%20Stores')!;

    test('opens Google Pay with the typed amount, spaces as %20', () {
      final uri = handoffUri(UpiApp.gpay, shop, 250).toString();
      expect(uri, startsWith('gpay://upi/pay?'));
      expect(uri, contains('pn=Ravi%20Stores'));
      expect(uri, contains('am=250.00'));
      expect(uri, contains('cu=INR'));
    });

    test('never rewrites an amount the QR fixed (merchant signatures)', () {
      final fixed = parseUpiQr('upi://pay?pa=m@hdfc&am=99&sign=abc')!;
      final uri = handoffUri(UpiApp.amazonPay, fixed, 5);
      expect(uri.scheme, 'upi');
      expect(uri.queryParameters['am'], '99');
      expect(uri.queryParameters['sign'], 'abc');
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

    test('records the handed-off payment on return, from Indian Bank',
        () async {
      expect(await recorder().pay(UpiApp.gpay, shop, 250), isTrue);
      expect(launched.single.scheme, 'gpay');
      expect(store.read('expenses'), isEmpty, reason: 'not before coming back');

      final saved = await recorder().recordPending();
      expect(saved!.amount, 250);
      final row = store.read('expenses').single;
      expect(row['payee'], 'Ravi Stores');
      expect(row['account'], 'Indian Bank');
      expect(row['note'], 'UPI · Google Pay · shop@okaxis');

      expect(await recorder().recordPending(), isNull, reason: 'recorded once');
    });

    test('nothing is pending when the payment app is not installed', () async {
      launchOk = false;
      expect(await recorder().pay(UpiApp.gpay, shop, 250), isFalse);
      expect(await recorder().recordPending(), isNull);
    });

    test('a hand-off older than 30 minutes is dropped, not recorded', () async {
      await store.setPendingUpi(jsonEncode({
        'amount': 99,
        'payee': 'Old',
        'note': 'UPI',
        'at': DateTime.now()
            .subtract(const Duration(minutes: 31))
            .millisecondsSinceEpoch,
      }));
      expect(await recorder().recordPending(), isNull);
      expect(store.pendingUpi, isNull);
      expect(store.read('expenses'), isEmpty);
    });

    test('Undo removes a recorded payment', () async {
      await recorder().pay(UpiApp.amazonPay, shop, 40);
      final saved = await recorder().recordPending();
      await repo.undo(saved!.historyId!);
      expect(store.read('expenses'), isEmpty);
    });

    test('Shortcut link records amount and payee', () async {
      final saved = await recorder().recordFromLink(
          Uri.parse('accountsapp://expense?amount=1,250.5&payee=Tea%20Shop'));
      expect(saved!.amount, 1250.5);
      final row = store.read('expenses').single;
      expect(row['payee'], 'Tea Shop');
      expect(row['account'], 'Indian Bank');
    });

    test('category and note typed before paying are saved', () async {
      await recorder()
          .pay(UpiApp.gpay, shop, 80, category: 'Food', note: 'Lunch');
      await recorder().recordPending();
      final row = store.read('expenses').single;
      expect(row['category'], 'Food');
      expect(row['note'], 'Lunch · UPI · Google Pay · shop@okaxis');
    });

    test('paying a number records it with the typed name', () async {
      await recorder().pay(UpiApp.gpay, parsePayee('9876543210', 'Amma')!, 500,
          category: 'General', note: 'Home');
      await recorder().recordPending();
      final row = store.read('expenses').single;
      expect(row['payee'], 'Amma');
      expect(row['amount'], 500);
      expect(row['note'], 'Home · UPI · Google Pay · 9876543210');
      expect(row['upi_to'], '9876543210');
      expect(knownPayees(store.read('expenses')).single.name, 'Amma');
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
