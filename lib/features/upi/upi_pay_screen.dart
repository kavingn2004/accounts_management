import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../core/formatters.dart';
import '../../core/theme.dart';
import '../../services/providers.dart';
import '../../services/upi/upi_payment.dart';

/// Pay by UPI: open Google Pay / Amazon Pay / Paytm and pay there (scanning
/// the shop's QR in that app). Picking the payee here first is optional; it
/// fills in the name later and copies their UPI ID / number to paste. On
/// return the user is asked whether they paid (see AccountsApp).
class UpiPayScreen extends ConsumerStatefulWidget {
  const UpiPayScreen({super.key});

  @override
  ConsumerState<UpiPayScreen> createState() => _UpiPayScreenState();
}

enum _PayeeKind { mobile, upiId }

class _UpiPayScreenState extends ConsumerState<UpiPayScreen> {
  /// Who is being paid, when picked here (optional).
  UpiQr? _qr;

  /// Optional: typed here so the "did you pay?" card needs only Save.
  final _amount = TextEditingController();

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  double? get _typedAmount {
    final v = double.tryParse(_amount.text.trim());
    return v != null && v > 0 ? v : null;
  }

  bool _scanning = false;
  bool _notUpi = false;

  /// Back out of the scanner to the main screen.
  void _stopScanning() => setState(() {
        _scanning = false;
        _notUpi = false;
      });

  void _onDetect(BarcodeCapture capture) {
    if (!_scanning) return;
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
    // Loaded here: nothing else on this screen watches the list, so it may
    // not have been fetched yet. A failed load just means no suggestions.
    final all = await ref
        .read(knownPayeesProvider.future)
        .catchError((_) => <KnownPayee>[]);
    if (!mounted) return;
    final known = [
      for (final k in all)
        if (k.phone == mobile) k,
    ];
    final idC = TextEditingController();
    final nameC = TextEditingController();
    String? error;
    // The name we filled in ourselves, so typing on can replace it but a name
    // the user typed is never overwritten.
    String? filled;

    KnownPayee? exact(String typed) {
      final p = parsePayee(typed, '');
      if (p == null) return null;
      return known
          .where((k) => k.to.toLowerCase() == p.vpa.toLowerCase())
          .firstOrNull;
    }

    final payee = await showDialog<UpiQr>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSt) {
          final q = idC.text.trim().toLowerCase().replaceAll(' ', '');
          final matches = q.isEmpty
              ? known.take(5).toList()
              : known
                  .where((k) =>
                      k.to.toLowerCase().contains(q) ||
                      k.name.toLowerCase().contains(q))
                  .take(5)
                  .toList();
          return AlertDialog(
            title: Text(mobile ? 'Pay to mobile number' : 'Pay to UPI ID'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: idC,
                    autofocus: true,
                    keyboardType: mobile
                        ? TextInputType.phone
                        : TextInputType.emailAddress,
                    decoration: InputDecoration(
                      labelText: mobile ? 'Mobile number' : 'UPI ID',
                      hintText: mobile ? '98765 43210' : 'name@okaxis',
                      errorText: error,
                    ),
                    onChanged: (v) => setSt(() {
                      error = null;
                      final k = exact(v);
                      if (k != null &&
                          (nameC.text.isEmpty || nameC.text == filled)) {
                        nameC.text = filled = k.name;
                      } else if (k == null && nameC.text == filled) {
                        nameC.clear();
                        filled = null;
                      }
                    }),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: nameC,
                    textCapitalization: TextCapitalization.words,
                    decoration: InputDecoration(
                      labelText: 'Name',
                      helperText: nameC.text.isNotEmpty && nameC.text == filled
                          ? 'From your past payments'
                          : 'Saved for next time',
                    ),
                  ),
                  if (matches.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    for (final k in matches)
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: _Initial(k.name),
                        title: Text(k.name),
                        subtitle: Text(k.to),
                        onTap: () => Navigator.pop(ctx, k.payee),
                      ),
                  ],
                ],
              ),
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
          );
        },
      ),
    );
    // Not disposed here: the dialog's closing animation still builds the
    // fields after showDialog returns. They are garbage-collected with it.
    if (payee != null && mounted) setState(() => _qr = payee);
  }

  Future<void> _pay(UpiApp app) async {
    final qr = _qr;
    final messenger = ScaffoldMessenger.of(context);
    // The payment app opens empty (banks refuse filled-in payments from other
    // apps). A payee picked here goes on the clipboard to paste there.
    // Started inside the tap (Safari only copies on a user action) but not
    // awaited: a refused copy must not stop the payment; the ID is on screen.
    if (qr != null) {
      unawaited(Clipboard.setData(ClipboardData(text: qr.vpa))
          .catchError((Object _) {}));
    }
    final opened = await Navigator.of(context).push<bool>(PageRouteBuilder(
      transitionDuration: const Duration(milliseconds: 250),
      pageBuilder: (_, __, ___) => _OpeningApp(
        app: app,
        payee: qr?.name,
        amount: qr?.amount ?? _typedAmount,
        open: () => ref
            .read(upiRecorderProvider)
            .pay(app, payee: qr, amount: _typedAmount),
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
    return PopScope(
      canPop: !_scanning,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _stopScanning();
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('Pay')),
        body: _scanning ? _scanner() : _main(),
      ),
    );
  }

  Widget _main() {
    final c = context.colors;
    final qr = _qr;
    return ListView(
      padding: const EdgeInsets.all(AppTheme.screenPad),
      children: [
        TextField(
          controller: _amount,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
          ],
          // A QR that fixes its own amount shows it and can't be changed.
          readOnly: qr?.amount != null,
          decoration: const InputDecoration(
            labelText: 'Amount (optional)',
            prefixText: '₹ ',
            helperText: 'Saved with the payment. Enter it in the payment app '
                'too: it can\'t be filled in there for you.',
            helperMaxLines: 2,
          ),
        ),
        const SizedBox(height: 24),
        Text('Pay with', style: context.text.titleMedium),
        const SizedBox(height: 12),
        Row(
          children: [
            for (final app in UpiApp.values) ...[
              if (app != UpiApp.values.first) const SizedBox(width: 12),
              Expanded(
                child: InkWell(
                  borderRadius: BorderRadius.circular(AppTheme.rCard),
                  onTap: () => _pay(app),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: Column(
                      children: [
                        _Tile.app(app),
                        const SizedBox(height: 8),
                        Text(app.label,
                            textAlign: TextAlign.center,
                            style: context.text.labelMedium),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 12),
        Text(
          qr == null
              ? 'Scan the QR and pay in the app as usual. When you come back, '
                  'you\'ll be asked to save the payment.'
              : 'The app opens with ${qr.phone ? 'the number' : 'the UPI ID'} '
                  'copied: paste it there (or scan the QR in the app), pay, '
                  'then come back to save it.',
          style: context.text.bodySmall?.copyWith(color: c.textSecondary),
        ),
        const SizedBox(height: 28),
        if (qr != null)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              border: Border.all(color: c.border),
              borderRadius: BorderRadius.circular(AppTheme.rCard),
            ),
            child: Row(
              children: [
                _Initial(qr.name),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(qr.name,
                          style: context.text.titleSmall,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis),
                      Text(qr.vpa,
                          style: context.text.bodySmall
                              ?.copyWith(color: c.textSecondary)),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Clear',
                  icon: const Icon(Icons.close, size: 20),
                  onPressed: () => setState(() {
                    // An amount the QR fixed goes with it.
                    if (_qr?.amount != null) _amount.clear();
                    _qr = null;
                  }),
                ),
              ],
            ),
          )
        else ...[
          Text('Paying someone specific? (optional)',
              style: context.text.titleSmall),
          const SizedBox(height: 4),
          Text('Fills in their name when you save, and copies their UPI ID.',
              style: context.text.bodySmall?.copyWith(color: c.textSecondary)),
          const SizedBox(height: 12),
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
        ],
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
}

/// A payee's first letter in a tinted circle.
class _Initial extends StatelessWidget {
  const _Initial(this.name);
  final String name;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return CircleAvatar(
      radius: 18,
      backgroundColor: c.accent.withValues(alpha: c.chipAlpha + 0.04),
      child: Text(name.characters.first.toUpperCase(),
          style: TextStyle(color: c.accentText, fontWeight: FontWeight.w600)),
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

/// Full-screen hand-off moment: a spinning gold ₹ coin slides out of the
/// Accounflow logo, rides a curved track and slips into the payment app's
/// tile, which bounces. Then the app opens. Pops `true` when it opened.
class _OpeningApp extends StatefulWidget {
  const _OpeningApp({
    required this.app,
    this.payee,
    this.amount,
    required this.open,
  });

  final UpiApp app;

  /// Shown when picked before paying; otherwise the amount is asked on return.
  final String? payee;
  final double? amount;
  final Future<bool> Function() open;

  @override
  State<_OpeningApp> createState() => _OpeningAppState();
}

class _OpeningAppState extends State<_OpeningApp>
    with TickerProviderStateMixin {
  static const _flightTime = Duration(milliseconds: 1300);

  /// 0 → 1 over the flight: coin position, gold trail, landing bounce.
  late final _flight = AnimationController(vsync: this, duration: _flightTime);

  /// Loops: the coin's spin and the dashes flowing along the track.
  late final _loop = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 550))
    ..repeat();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _go());
  }

  Future<void> _go() async {
    if (MediaQuery.disableAnimationsOf(context)) {
      // Reduce Motion: no flight, just a short beat to read the screen.
      _loop.stop();
      _flight.value = 1;
      await Future<void>.delayed(const Duration(milliseconds: 600));
    } else {
      await _flight.forward();
    }
    final opened = await widget.open();
    if (mounted) Navigator.pop(context, opened);
  }

  @override
  void dispose() {
    _flight.dispose();
    _loop.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final fg = c.onAccent;
    final name = widget.app.label;
    return Scaffold(
      body: Container(
        width: double.infinity,
        decoration: BoxDecoration(
          gradient: RadialGradient(
            center: const Alignment(0, -0.4),
            radius: 1.2,
            colors: [
              Color.lerp(c.accent, Colors.white, 0.18)!,
              c.accent,
              Color.lerp(c.accent, Colors.black, 0.35)!,
            ],
            stops: const [0, 0.45, 1],
          ),
        ),
        child: SafeArea(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              FittedBox(
                child: AnimatedBuilder(
                  animation: Listenable.merge([_flight, _loop]),
                  builder: (_, __) => _CoinFlight(
                    app: widget.app,
                    t: Curves.easeInOutCubic.transform(_flight.value),
                    raw: _flight.value,
                    loop: _loop.value,
                    track: fg,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                  widget.amount != null
                      ? money(widget.amount)
                      : 'Scan & pay in ${widget.app.label}',
                  textAlign: TextAlign.center,
                  style: widget.amount != null
                      ? AppTheme.display(40, height: 48, color: fg)
                      : context.text.headlineSmall?.copyWith(color: fg)),
              if (widget.payee != null) ...[
                const SizedBox(height: 6),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: Text('to ${widget.payee}',
                      textAlign: TextAlign.center,
                      style: context.text.titleMedium?.copyWith(color: fg)),
                ),
              ],
              const SizedBox(height: 28),
              Text('Opening $name…',
                  style: context.text.bodyLarge
                      ?.copyWith(color: fg.withValues(alpha: 0.85))),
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
                      child: Text('Confirm with your UPI PIN in $name',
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
}

/// The 280×160 flight stage. The track and the coin share one curve.
class _CoinFlight extends StatelessWidget {
  const _CoinFlight({
    required this.app,
    required this.t,
    required this.raw,
    required this.loop,
    required this.track,
  });

  final UpiApp app;

  /// Eased flight progress (position and trail); [raw] is linear, for timing.
  final double t;
  final double raw;

  /// 0 → 1, repeating: spin and dash flow.
  final double loop;
  final Color track;

  static const from = Offset(36, 96);
  static const ctrl = Offset(140, 36);
  static const to = Offset(244, 96);

  static Offset at(double t) {
    final u = 1 - t;
    return from * (u * u) + ctrl * (2 * u * t) + to * (t * t);
  }

  @override
  Widget build(BuildContext context) {
    final coin = at(t);
    // Landing bounce on the app tile in the last ~15% of the flight.
    final land = ((raw - 0.85) / 0.15).clamp(0.0, 1.0);
    final bounce = 1 + 0.18 * (land < 0.4 ? land / 0.4 : (1 - land) / 0.6);
    return SizedBox(
      width: 280,
      height: 160,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: CustomPaint(
                painter: _TrackPainter(t: t, flow: loop, color: track)),
          ),
          // The coin is under the tiles, so it comes out of one and goes
          // into the other.
          if (raw > 0 && raw < 1)
            Positioned(
              left: coin.dx - 20,
              top: coin.dy - 20,
              child: Transform(
                alignment: Alignment.center,
                transform: Matrix4.identity()
                  ..setEntry(3, 2, 0.002)
                  ..rotateY(loop * 2 * 3.14159),
                child: const _Coin(),
              ),
            ),
          _tile(from, _Tile.logo()),
          _tile(to, Transform.scale(scale: bounce, child: _Tile.app(app))),
          if (land > 0 && land < 1) ..._sparks(land),
          _caption(from, 'Accounflow'),
          _caption(to, app.label),
        ],
      ),
    );
  }

  Widget _tile(Offset c, Widget child) =>
      Positioned(left: c.dx - 30, top: c.dy - 30, child: child);

  Widget _caption(Offset c, String text) => Positioned(
        left: c.dx - 50,
        top: c.dy + 36,
        width: 100,
        child: Text(text,
            textAlign: TextAlign.center,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.visible,
            style: TextStyle(
                color: track, fontSize: 11, fontWeight: FontWeight.w600)),
      );

  List<Widget> _sparks(double p) => [
        for (final d in const [
          Offset(-18, -20),
          Offset(16, -22),
          Offset(22, 6),
          Offset(-20, 10),
          Offset(0, -28),
        ])
          Positioned(
            left: to.dx + d.dx * p - 3,
            top: to.dy + d.dy * p - 3,
            child: Opacity(
              opacity: 1 - p,
              child: Container(
                width: 6,
                height: 6,
                decoration: const BoxDecoration(
                    color: Color(0xFFFFE29A), shape: BoxShape.circle),
              ),
            ),
          ),
      ];
}

/// Rail, flowing dashes, and the gold trail that fills in behind the coin.
class _TrackPainter extends CustomPainter {
  _TrackPainter({required this.t, required this.flow, required this.color});
  final double t;
  final double flow;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(_CoinFlight.from.dx, _CoinFlight.from.dy)
      ..quadraticBezierTo(_CoinFlight.ctrl.dx, _CoinFlight.ctrl.dy,
          _CoinFlight.to.dx, _CoinFlight.to.dy);
    final metric = path.computeMetrics().first;

    canvas.drawPath(
        path,
        Paint()
          ..color = color.withValues(alpha: 0.22)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 10
          ..strokeCap = StrokeCap.round);

    // Dashes moving toward the app.
    final dash = Paint()
      ..color = color.withValues(alpha: 0.75)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round;
    const gap = 11.0;
    for (var d = flow * gap; d < metric.length; d += gap) {
      canvas.drawPath(metric.extractPath(d, d + 2), dash);
    }

    if (t > 0) {
      canvas.drawPath(
          metric.extractPath(0, metric.length * t),
          Paint()
            ..shader = const LinearGradient(
                    colors: [Color(0x4DFFE7A8), Color(0xFFFFD36E)])
                .createShader(Offset.zero & size)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 5
            ..strokeCap = StrokeCap.round
            ..maskFilter = const MaskFilter.blur(BlurStyle.solid, 3));
    }
  }

  @override
  bool shouldRepaint(_TrackPainter old) =>
      old.t != t || old.flow != flow || old.color != color;
}

class _Coin extends StatelessWidget {
  const _Coin();

  @override
  Widget build(BuildContext context) => Container(
        width: 40,
        height: 40,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: const RadialGradient(
            center: Alignment(-0.3, -0.4),
            colors: [Color(0xFFFFF1C4), Color(0xFFE2B04A), Color(0xFFA87A1E)],
            stops: [0, 0.45, 1],
          ),
          boxShadow: const [
            BoxShadow(
                color: Color(0x4D000000), blurRadius: 10, offset: Offset(0, 4)),
          ],
          border: Border.all(color: const Color(0x59FFFFFF), width: 3),
        ),
        child: const Text('₹',
            style: TextStyle(
                color: Color(0xFF6B4A0E),
                fontSize: 20,
                fontWeight: FontWeight.w700)),
      );
}

/// The two 60×60 tiles at the ends of the track.
class _Tile extends StatelessWidget {
  const _Tile._(this.child, this.background, {this.outlined = false});

  /// The Accounflow logo mark.
  factory _Tile.logo() => _Tile._(
        Image.asset('assets/icon/mark.png', fit: BoxFit.cover),
        Colors.white,
        outlined: true,
      );

  /// A lettermark in the payment app's colours (a stand-in for its logo).
  factory _Tile.app(UpiApp app) => switch (app) {
        UpiApp.gpay => const _Tile._(
            Text.rich(
                TextSpan(children: [
                  TextSpan(
                      text: 'G', style: TextStyle(color: Color(0xFF4285F4))),
                  TextSpan(
                      text: ' Pay',
                      style: TextStyle(
                          color: Color(0xFF5F6368),
                          fontWeight: FontWeight.w500)),
                ]),
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            Colors.white),
        UpiApp.amazonPay => const _Tile._(
            Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text('pay',
                    style: TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.w700)),
                SizedBox(
                  width: 30,
                  height: 4,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: Color(0xFFFF9900),
                      borderRadius:
                          BorderRadius.vertical(bottom: Radius.circular(8)),
                    ),
                  ),
                ),
              ],
            ),
            Color(0xFF232F3E)),
        UpiApp.paytm => const _Tile._(
            Text.rich(
                TextSpan(children: [
                  TextSpan(
                      text: 'Pay', style: TextStyle(color: Color(0xFF002E6E))),
                  TextSpan(
                      text: 'tm', style: TextStyle(color: Color(0xFF00BAF2))),
                ]),
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
            Colors.white),
      };

  final Widget child;
  final Color background;
  final bool outlined;

  @override
  Widget build(BuildContext context) => Container(
        width: 60,
        height: 60,
        alignment: Alignment.center,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(16),
          border: outlined
              ? Border.all(color: const Color(0xD9FFF8F2), width: 2)
              : null,
          boxShadow: const [
            BoxShadow(
                color: Color(0x47000000), blurRadius: 16, offset: Offset(0, 6)),
          ],
        ),
        child: child,
      );
}
