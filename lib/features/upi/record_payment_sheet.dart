import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme.dart';
import '../../services/upi/upi_payment.dart';
import '../common/category_dropdown.dart';
import '../registry.dart';

/// What the user typed on the "Record this payment" card.
class PaymentDetails {
  const PaymentDetails({
    required this.amount,
    required this.payee,
    required this.category,
    required this.note,
  });
  final double amount;
  final String payee;
  final String category;
  final String note;
}

/// Asked on return from the payment app: did you pay, and what for? Returns
/// the details on "Save", null on "Didn't pay" (or when dismissed) — so a
/// cancelled or failed payment is never recorded.
Future<PaymentDetails?> askRecordPayment(
    BuildContext context, PendingPayment p) {
  return showModalBottomSheet<PaymentDetails>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _RecordPaymentSheet(pending: p),
  );
}

class _RecordPaymentSheet extends StatefulWidget {
  const _RecordPaymentSheet({required this.pending});
  final PendingPayment pending;

  @override
  State<_RecordPaymentSheet> createState() => _RecordPaymentSheetState();
}

class _RecordPaymentSheetState extends State<_RecordPaymentSheet> {
  late final _amount = TextEditingController(
      text: widget.pending.amount?.toStringAsFixed(2) ?? '');
  late final _payee = TextEditingController(text: widget.pending.payee ?? '');
  final _note = TextEditingController();
  String _category = expenseCategories.first;
  String? _error;

  @override
  void dispose() {
    _amount.dispose();
    _payee.dispose();
    _note.dispose();
    super.dispose();
  }

  void _save() {
    final amount = double.tryParse(_amount.text.trim());
    if (amount == null || amount <= 0) {
      setState(() => _error = 'Enter the amount you paid');
      return;
    }
    Navigator.pop(
      context,
      PaymentDetails(
        amount: amount,
        payee: _payee.text,
        category: _category,
        note: _note.text,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = widget.pending.app.label;
    return Padding(
      padding: EdgeInsets.only(
        left: AppTheme.screenPad,
        right: AppTheme.screenPad,
        top: 20,
        bottom: MediaQuery.viewInsetsOf(context).bottom + 20,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Did you pay in $app?', style: context.text.titleLarge),
            const SizedBox(height: 4),
            Text('Save it to Expenses, or skip if it was cancelled or failed.',
                style: context.text.bodySmall
                    ?.copyWith(color: context.colors.textSecondary)),
            const SizedBox(height: 16),
            TextField(
              controller: _amount,
              autofocus: widget.pending.amount == null,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
              ],
              decoration: InputDecoration(
                labelText: 'Amount paid',
                prefixText: '₹ ',
                errorText: _error,
              ),
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _payee,
              textCapitalization: TextCapitalization.words,
              decoration: InputDecoration(
                labelText: 'Paid to',
                helperText: widget.pending.to,
              ),
            ),
            const SizedBox(height: 12),
            CategoryDropdown(
              table: 'expenses',
              value: _category,
              onChanged: (v) => setState(() => _category = v ?? _category),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _note,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'Note'),
            ),
            const SizedBox(height: 20),
            FilledButton(onPressed: _save, child: const Text('Save')),
            const SizedBox(height: 8),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text("Didn't pay"),
            ),
          ],
        ),
      ),
    );
  }
}
