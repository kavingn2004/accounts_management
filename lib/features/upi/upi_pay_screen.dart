import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../core/formatters.dart';
import '../../services/providers.dart';
import '../../services/upi/upi_payment.dart';

/// Scan a UPI QR, then hand the payment to Google Pay or Amazon Pay. The
/// Expense is saved when the user comes back (see AccountsApp).
class UpiPayScreen extends ConsumerStatefulWidget {
  const UpiPayScreen({super.key});

  @override
  ConsumerState<UpiPayScreen> createState() => _UpiPayScreenState();
}

class _UpiPayScreenState extends ConsumerState<UpiPayScreen> {
  UpiQr? _qr;
  bool _notUpi = false;
  final _amount = TextEditingController();

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    if (_qr != null) return;
    for (final code in capture.barcodes) {
      final qr = parseUpiQr(code.rawValue ?? '');
      if (qr != null) {
        setState(() {
          _qr = qr;
          if (qr.amount != null) _amount.text = qr.amount!.toStringAsFixed(2);
        });
        return;
      }
    }
    if (!_notUpi) setState(() => _notUpi = true);
  }

  Future<void> _pay(UpiApp app) async {
    final qr = _qr!;
    final amount = qr.amount ?? double.tryParse(_amount.text.trim());
    final messenger = ScaffoldMessenger.of(context);
    if (amount == null || amount <= 0) {
      messenger.showSnackBar(const SnackBar(content: Text('Enter an amount')));
      return;
    }
    final opened = await ref.read(upiRecorderProvider).pay(app, qr, amount);
    if (!mounted) return;
    if (opened) {
      Navigator.pop(context);
    } else {
      messenger.showSnackBar(
          SnackBar(content: Text('${app.label} is not installed')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final qr = _qr;
    return Scaffold(
      appBar: AppBar(title: const Text('Pay by UPI')),
      body: qr == null
          ? Stack(
              children: [
                MobileScanner(onDetect: _onDetect),
                Align(
                  alignment: Alignment.bottomCenter,
                  child: Container(
                    width: double.infinity,
                    color: Colors.black54,
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      _notUpi
                          ? 'That is not a UPI QR — point at the shop\'s UPI code'
                          : 'Point the camera at the UPI QR code',
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white),
                    ),
                  ),
                ),
              ],
            )
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text(qr.name, style: Theme.of(context).textTheme.titleLarge),
                Text(qr.vpa),
                const SizedBox(height: 16),
                TextField(
                  controller: _amount,
                  autofocus: qr.amount == null,
                  // A QR that fixes the amount can't be changed.
                  readOnly: qr.amount != null,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
                  ],
                  decoration: InputDecoration(
                    labelText: 'Amount',
                    helperText: qr.amount != null
                        ? 'Fixed by the QR: ${money(qr.amount)}'
                        : null,
                  ),
                ),
                const SizedBox(height: 24),
                for (final app in UpiApp.values)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: FilledButton(
                      onPressed: () => _pay(app),
                      child: Text('Pay with ${app.label}'),
                    ),
                  ),
                const Text(
                  'The expense is saved when you come back to this app. '
                  'If you cancel the payment, tap Undo.',
                ),
              ],
            ),
    );
  }
}
