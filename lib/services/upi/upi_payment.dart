import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:url_launcher/url_launcher.dart';

import '../../core/formatters.dart';
import '../../data/finance_repository.dart';
import '../../data/history.dart';
import '../../data/local_store.dart';

/// Payment apps a UPI payment can be handed to.
enum UpiApp {
  gpay('Google Pay'),
  amazonPay('Amazon Pay'),
  paytm('Paytm');

  const UpiApp(this.label);
  final String label;
}

/// A scanned `upi://pay?pa=…&pn=…&am=…` QR.
class UpiQr {
  const UpiQr({
    required this.vpa,
    required this.name,
    this.amount,
    required this.params,
    this.phone = false,
  });

  /// [vpa] holds a mobile number, not a UPI ID. A UPI link can't name a
  /// number as the payee, so the payment app opens without one and the user
  /// pastes the number there.
  final bool phone;

  final String vpa;
  final String name;

  /// Fixed by the QR (dynamic/merchant QRs). Null for a plain shop QR.
  final double? amount;

  /// Every query parameter, passed through untouched to the payment app —
  /// merchant QRs carry `tr`, `mc`, `sign`… that the app checks.
  final Map<String, String> params;
}

UpiQr? parseUpiQr(String raw) {
  final uri = Uri.tryParse(raw.trim());
  if (uri == null ||
      uri.scheme.toLowerCase() != 'upi' ||
      uri.host.toLowerCase() != 'pay') {
    return null;
  }
  final params = uri.queryParameters;
  final vpa = params['pa']?.trim() ?? '';
  if (!RegExp(r'^[\w.\-]+@[\w.\-]+$').hasMatch(vpa)) return null;
  final am = double.tryParse(params['am'] ?? '');
  final name = params['pn']?.trim() ?? '';
  return UpiQr(
    vpa: vpa,
    name: name.isEmpty ? vpa : name,
    amount: am != null && am > 0 ? am : null,
    params: params,
  );
}

/// A payee typed by hand: a UPI ID (`name@bank`) or a 10-digit Indian
/// mobile number (`+91` / `0` prefix and spaces allowed). Null otherwise.
UpiQr? parsePayee(String input, String name) {
  final raw = input.trim();
  final label = name.trim();
  final vpa = parseUpiQr('upi://pay?pa=${Uri.encodeComponent(raw)}');
  if (vpa != null) {
    return UpiQr(
      vpa: vpa.vpa,
      name: label.isEmpty ? vpa.vpa : label,
      params: {'pa': vpa.vpa, if (label.isNotEmpty) 'pn': label},
    );
  }
  final digits = raw.replaceAll(RegExp(r'[\s-]'), '');
  final m = RegExp(r'^(?:\+?91|0)?([6-9]\d{9})$').firstMatch(digits);
  if (m == null) return null;
  final number = m.group(1)!;
  return UpiQr(
    vpa: number,
    name: label.isEmpty ? number : label,
    params: const {},
    phone: true,
  );
}

/// The link that opens [app] with the payment filled in.
Uri handoffUri(UpiApp app, UpiQr qr, double amount) {
  // shortcut: only Google Pay has a known iOS link to just open the app;
  // Amazon Pay isn't offered for numbers until its link is confirmed.
  if (qr.phone) return Uri.parse('gpay://upi/');
  final q = {
    ...qr.params,
    // A QR's own amount is part of what a signed merchant QR signs; keep it.
    if (qr.amount == null) 'am': amount.toStringAsFixed(2),
    'cu': 'INR',
  };
  // Built by hand: Uri(queryParameters:) encodes spaces as '+', which some
  // UPI apps show literally in the payee name.
  final query = q.entries
      .map((e) => '${e.key}=${Uri.encodeComponent(e.value)}')
      .join('&');
  return Uri.parse(switch (app) {
    UpiApp.gpay => 'gpay://upi/pay?$query',
    // shortcut: Amazon Pay has no documented iOS scheme, so this is the generic
    // UPI link and iOS opens whichever UPI app claims it; swap in Amazon's own
    // scheme once it is confirmed on a device.
    UpiApp.amazonPay => 'upi://pay?$query',
    // shortcut: Paytm's app link as used on Android; unconfirmed on iOS.
    UpiApp.paytm => 'paytmmp://pay?$query',
  });
}

/// Saves UPI payments as Expenses: ones handed to a payment app from here
/// (recorded when the user comes back), and ones sent by the iOS Shortcut.
class UpiRecorder {
  UpiRecorder({required this.repo, required this.store, this.launch = _launch});

  final FinanceRepository repo;
  final LocalStore store;
  final Future<bool> Function(Uri) launch;

  static Future<bool> _launch(Uri uri) => launchUrl(
        uri,
        mode: LaunchMode.externalApplication,
        // Web (Safari): navigate this tab. A new window opened after an await
        // is no longer a user tap, and Safari's pop-up blocker drops it.
        webOnlyWindowName: kIsWeb ? '_self' : null,
      );

  /// A hand-off older than this was never paid (the payment app didn't open,
  /// or the user walked away); it is dropped instead of recorded.
  static const pendingFor = Duration(minutes: 30);

  /// Opens [app] with the payment. Remembers it first, so it is still recorded
  /// if iOS kills this app while the payment app is open.
  Future<bool> pay(UpiApp app, UpiQr qr, double amount,
      {String? category, String note = ''}) async {
    final paid = qr.amount ?? amount;
    await store.setPendingUpi(jsonEncode({
      'amount': paid,
      'payee': qr.name,
      if (category != null) 'category': category,
      'note': _note(note, 'UPI · ${app.label} · ${qr.vpa}'),
      'to': qr.vpa,
      'at': DateTime.now().millisecondsSinceEpoch,
    }));
    final opened = await launch(handoffUri(app, qr, paid));
    if (!opened) await store.setPendingUpi(null);
    return opened;
  }

  /// Records the payment handed off before the user left. Returns what was
  /// saved, or null when nothing was pending. A failed save stays pending and
  /// is retried on the next resume.
  Future<RecordedUpi?> recordPending() async {
    final raw = store.pendingUpi;
    if (raw == null) return null;
    final p = jsonDecode(raw) as Map<String, dynamic>;
    final at =
        DateTime.fromMillisecondsSinceEpoch((p['at'] as num?)?.toInt() ?? 0);
    if (DateTime.now().difference(at) > pendingFor) {
      await store.setPendingUpi(null);
      return null;
    }
    final saved = await save(
      amount: (p['amount'] as num).toDouble(),
      payee: p['payee'] as String,
      category: p['category'] as String?,
      to: p['to'] as String?,
      note: p['note'] as String,
    );
    await store.setPendingUpi(null);
    return saved;
  }

  /// Records a payment sent by the Shortcut: `…?amount=250&payee=Shop`
  /// (`accountsapp://expense?…` in the iOS app, `https://<site>/#/expense?…`
  /// on the web).
  /// Null when the link has no valid amount (it is not ours, or mistyped).
  Future<RecordedUpi?> recordFromLink(Uri link) async {
    final q = link.queryParameters;
    final amount = double.tryParse((q['amount'] ?? '').replaceAll(',', ''));
    // Any app can open this link: only a sane positive amount gets written.
    if (amount == null || amount <= 0 || amount > 10000000) return null;
    final payee = (q['payee'] ?? '').trim();
    final category = (q['category'] ?? '').trim();
    return save(
      amount: amount,
      payee: payee.isEmpty ? 'UPI payment' : payee,
      category: category.isEmpty ? null : category,
      note: _note(q['note'] ?? '', 'UPI · Shortcut'),
    );
  }

  /// The user's own note first (that is what they search for), then where
  /// the payment came from.
  static String _note(String mine, String source) =>
      mine.trim().isEmpty ? source : '${mine.trim()} · $source';

  Future<RecordedUpi> save({
    required double amount,
    required String payee,
    String? category,
    required String note,
    String? to,
  }) async {
    final account = store.upiAccount;
    final row = {
      'amount': amount,
      'payee': payee,
      if (category != null) 'category': category,
      if (account != null) 'account': account,
      'note': note,
      // The UPI ID or number paid, so its name can be filled in next time.
      if (to != null) 'upi_to': to,
      'date': isoDate(DateTime.now()),
    };
    await recordAction(
      repo,
      label: 'Paid by UPI · $payee',
      table: 'expenses',
      body: () => repo.insert('expenses', row),
    );
    final r = repo;
    final historyId =
        r is HistoryRepository ? r.log.entries().firstOrNull?.id : null;
    return RecordedUpi(amount: amount, payee: payee, historyId: historyId);
  }
}

class RecordedUpi {
  const RecordedUpi(
      {required this.amount, required this.payee, this.historyId});
  final double amount;
  final String payee;

  /// History entry to undo it with; null when the repository keeps no history.
  final String? historyId;
}

/// Someone paid before by UPI ID or mobile number, with the name used then.
class KnownPayee {
  const KnownPayee({required this.to, required this.name, required this.phone});

  /// UPI ID or 10-digit number.
  final String to;
  final String name;
  final bool phone;

  UpiQr get payee => parsePayee(to, name)!;
}

/// People paid before, most recent first, one per UPI ID / number. Read from
/// the expenses themselves (`upi_to`, or the UPI ID at the end of the note on
/// rows saved before `upi_to` existed), so it follows the user's data to
/// every device. A payee whose name was never typed (name == ID) is skipped.
List<KnownPayee> knownPayees(List<Json> expenses) {
  final seen = <String>{};
  final out = <KnownPayee>[];
  for (final r in expenses) {
    var to = (r['upi_to'] ?? '').toString();
    if (to.isEmpty) to = (r['note'] ?? '').toString().split(' · ').last;
    final p = parsePayee(to, '');
    if (p == null) continue;
    final name = (r['payee'] ?? '').toString().trim();
    if (!seen.add(p.vpa.toLowerCase())) continue;
    if (name.isEmpty || name == p.vpa) continue;
    out.add(KnownPayee(to: p.vpa, name: name, phone: p.phone));
  }
  return out;
}
