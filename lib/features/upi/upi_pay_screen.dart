import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../core/formatters.dart';
import '../../core/theme.dart';
import '../common/category_dropdown.dart';
import '../registry.dart';
import '../../services/providers.dart';
import '../../services/upi/upi_payment.dart';

/// Pay by UPI: pick how to name the payee (scan, mobile number, UPI ID), fill
/// amount / category / note, then hand off to Google Pay or Amazon Pay. The
/// Expense is saved when the user comes back (see AccountsApp).
class UpiPayScreen extends ConsumerStatefulWidget {
  const UpiPayScreen({super.key});

  @override
  ConsumerState<UpiPayScreen> createState() => _UpiPayScreenState();
}

enum _PayeeKind { mobile, upiId }

class _UpiPayScreenState extends ConsumerState<UpiPayScreen> {
  UpiQr? _qr;
  bool _scanning = false;
  bool _notUpi = false;
  final _amount = TextEditingController();
  final _note = TextEditingController();
  String _category = expenseCategories.first;

  bool get _atStart => _qr == null && !_scanning;

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  /// Back from the scanner or the form returns to the three choices.
  void _restart() => setState(() {
        _qr = null;
        _scanning = false;
        _notUpi = false;
        _amount.clear();
      });

  void _onDetect(BarcodeCapture capture) {
    if (_qr != null) return;
    for (final code in capture.barcodes) {
      final qr = parseUpiQr(code.rawValue ?? '');
      if (qr != null) {
        setState(() {
          _qr = qr;
          _scanning = false;
          if (qr.amount != null) _amount.text = qr.amount!.toStringAsFixed(2);
        });
        return;
      }
    }
    if (!_notUpi) setState(() => _notUpi = true);
  }

  Future<void> _enterPayee(_PayeeKind kind) async {
    final mobile = kind == _PayeeKind.mobile;
    final idC = TextEditingController();
    final nameC = TextEditingController();
    String? error;
    final payee = await showDialog<UpiQr>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSt) => AlertDialog(
          title: Text(mobile ? 'Pay to mobile number' : 'Pay to UPI ID'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: idC,
                autofocus: true,
                keyboardType:
                    mobile ? TextInputType.phone : TextInputType.emailAddress,
                decoration: InputDecoration(
                  labelText: mobile ? 'Mobile number' : 'UPI ID',
                  hintText: mobile ? '98765 43210' : 'name@okaxis',
                  errorText: error,
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: nameC,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(labelText: 'Name (optional)'),
              ),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel')),
            FilledButton(
              onPressed: () {
                final p = parsePayee(idC.text, nameC.text);
                if (p == null || p.phone != mobile) {
                  setSt(() => error = mobile
                      ? 'Enter a 10-digit mobile number'
                      : 'Enter a UPI ID like name@okaxis');
                } else {
                  Navigator.pop(ctx, p);
                }
              },
              child: const Text('Next'),
            ),
          ],
        ),
      ),
    );
    // Not disposed here: the dialog's closing animation still builds the
    // fields after showDialog returns. They are garbage-collected with it.
    if (payee != null && mounted) setState(() => _qr = payee);
  }

  Future<void> _pay(UpiApp app) async {
    final qr = _qr!;
    final amount = qr.amount ?? double.tryParse(_amount.text.trim());
    final messenger = ScaffoldMessenger.of(context);
    if (amount == null || amount <= 0) {
      messenger.showSnackBar(const SnackBar(content: Text('Enter an amount')));
      return;
    }
    // Google Pay can't be told a number, so hand it over on the clipboard.
    if (qr.phone) await Clipboard.setData(ClipboardData(text: qr.vpa));
    if (!mounted) return;
    final opened = await Navigator.of(context).push<bool>(PageRouteBuilder(
      transitionDuration: const Duration(milliseconds: 250),
      pageBuilder: (_, __, ___) => _OpeningApp(
        app: app,
        payee: qr.name,
        amount: amount,
        open: () => ref
            .read(upiRecorderProvider)
            .pay(app, qr, amount, category: _category, note: _note.text),
      ),
      transitionsBuilder: (_, a, __, child) =>
          FadeTransition(opacity: a, child: child),
    ));
    if (!mounted) return;
    if (opened == true) {
      Navigator.pop(context);
    } else {
      messenger.showSnackBar(
          SnackBar(content: Text('${app.label} is not installed')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final qr = _qr;
    return PopScope(
      canPop: _atStart,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _restart();
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('Pay')),
        body: qr != null
            ? _details(qr)
            : _scanning
                ? _scanner()
                : _choices(),
      ),
    );
  }

  Widget _choices() {
    final c = context.colors;
    return ListView(
      padding: const EdgeInsets.all(AppTheme.screenPad),
      children: [
        Text('Who are you paying?', style: context.text.titleMedium),
        const SizedBox(height: 16),
        Row(
          children: [
            _PayTile(
              icon: Icons.qr_code_scanner,
              label: 'Scan QR',
              onTap: () => setState(() => _scanning = true),
            ),
            const SizedBox(width: 12),
            _PayTile(
              icon: Icons.phone_iphone,
              label: 'Mobile number',
              onTap: () => _enterPayee(_PayeeKind.mobile),
            ),
            const SizedBox(width: 12),
            _PayTile(
              icon: Icons.alternate_email,
              label: 'UPI ID',
              onTap: () => _enterPayee(_PayeeKind.upiId),
            ),
          ],
        ),
        const SizedBox(height: 20),
        Text(
          'You pay in Google Pay or Amazon Pay. The expense is saved here '
          'when you come back, with Undo if you cancelled.',
          style: context.text.bodySmall?.copyWith(color: c.textSecondary),
        ),
      ],
    );
  }

  Widget _scanner() {
    return Stack(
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
    );
  }

  Widget _details(UpiQr qr) {
    return ListView(
      padding: const EdgeInsets.all(AppTheme.screenPad),
      children: [
        Text(qr.name, style: Theme.of(context).textTheme.titleLarge),
        Text(qr.vpa),
        const SizedBox(height: 16),
        TextField(
          controller: _amount,
          autofocus: qr.amount == null,
          // A QR that fixes the amount can't be changed.
          readOnly: qr.amount != null,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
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
        const SizedBox(height: 24),
        if (qr.phone)
          const Padding(
            padding: EdgeInsets.only(bottom: 12),
            child: Text(
              'Google Pay opens with the number copied: choose '
              '"Pay phone number" and paste it.',
            ),
          ),
        for (final app in qr.phone ? [UpiApp.gpay] : UpiApp.values)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: FilledButton(
              onPressed: () => _pay(app),
              child: Text('Pay with ${app.label}'),
            ),
          ),
      ],
    );
  }
}

/// One of the three ways to pick a payee: a round icon over a label.
class _PayTile extends StatelessWidget {
  const _PayTile(
      {required this.icon, required this.label, required this.onTap});

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppTheme.rCard),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Column(
            children: [
              Container(
                width: 60,
                height: 60,
                decoration: BoxDecoration(
                  color: c.accent.withValues(alpha: c.chipAlpha + 0.04),
                  shape: BoxShape.circle,
                ),
                child: Icon(icon, size: 28, color: c.accentText),
              ),
              const SizedBox(height: 8),
              Text(label,
                  textAlign: TextAlign.center, style: context.text.labelMedium),
            ],
          ),
        ),
      ),
    );
  }
}

/// Full-screen "Opening Google Pay" moment: amount and payee over ripples,
/// then the hand-off. Pops `true` when the payment app opened.
class _OpeningApp extends StatefulWidget {
  const _OpeningApp({
    required this.app,
    required this.payee,
    required this.amount,
    required this.open,
  });

  final UpiApp app;
  final String payee;
  final double amount;
  final Future<bool> Function() open;

  @override
  State<_OpeningApp> createState() => _OpeningAppState();
}

class _OpeningAppState extends State<_OpeningApp>
    with SingleTickerProviderStateMixin {
  late final _pulse = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 1400))
    ..repeat();

  @override
  void initState() {
    super.initState();
    _go();
  }

  Future<void> _go() async {
    // Long enough to read who is being paid, short enough not to feel slow.
    await Future<void>.delayed(const Duration(milliseconds: 1300));
    final opened = await widget.open();
    if (mounted) Navigator.pop(context, opened);
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final still = MediaQuery.disableAnimationsOf(context);
    final fg = c.onAccent;
    return Scaffold(
      body: Container(
        width: double.infinity,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [c.accent, Color.lerp(c.accent, Colors.black, 0.35)!],
          ),
        ),
        child: SafeArea(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              SizedBox(
                width: 200,
                height: 200,
                child: AnimatedBuilder(
                  animation: _pulse,
                  builder: (_, __) => Stack(
                    alignment: Alignment.center,
                    children: [
                      if (!still)
                        for (var i = 0; i < 3; i++)
                          _ring((_pulse.value + i / 3) % 1, fg),
                      Container(
                        width: 84,
                        height: 84,
                        decoration: BoxDecoration(
                          color: fg,
                          shape: BoxShape.circle,
                        ),
                        child: Icon(Icons.currency_rupee,
                            size: 40, color: c.accent),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 24),
              Text(money(widget.amount),
                  style: AppTheme.display(40, height: 48, color: fg)),
              const SizedBox(height: 6),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Text('to ${widget.payee}',
                    textAlign: TextAlign.center,
                    style: context.text.titleMedium?.copyWith(color: fg)),
              ),
              const SizedBox(height: 32),
              Text('Opening ${widget.app.label}…',
                  style: context.text.bodyLarge
                      ?.copyWith(color: fg.withValues(alpha: 0.85))),
              const SizedBox(height: 12),
              SizedBox(
                width: 140,
                child: LinearProgressIndicator(
                  color: fg,
                  backgroundColor: fg.withValues(alpha: 0.25),
                ),
              ),
              const SizedBox(height: 40),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.lock_outline,
                        size: 14, color: fg.withValues(alpha: 0.7)),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                          'You confirm with your UPI PIN in ${widget.app.label}',
                          style: context.text.bodySmall
                              ?.copyWith(color: fg.withValues(alpha: 0.7))),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// An expanding, fading ring at [t] (0 → 1) of its cycle.
  Widget _ring(double t, Color color) => Container(
        width: 84 + 116 * t,
        height: 84 + 116 * t,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(
              color: color.withValues(alpha: (1 - t) * 0.6), width: 2),
        ),
      );
}
