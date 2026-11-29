import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/formatters.dart';
import 'core/theme.dart';
import 'data/history.dart';
import 'features/auth/auth_gate.dart';
import 'features/upi/record_payment_sheet.dart';
import 'services/providers.dart';
import 'services/upi/upi_payment.dart';

class AccountsApp extends ConsumerStatefulWidget {
  const AccountsApp({super.key});

  @override
  ConsumerState<AccountsApp> createState() => _AccountsAppState();
}

class _AccountsAppState extends ConsumerState<AccountsApp>
    with WidgetsBindingObserver {
  final _messenger = GlobalKey<ScaffoldMessengerState>();
  final _navigator = GlobalKey<NavigatorState>();

  /// The "did you pay?" card is up; a second resume must not stack another.
  bool _asking = false;
  late final AppLifecycleListener _lifecycle;

  /// Set once the app has really left the screen. iOS also blips through
  /// inactive → resumed for system sheets, which must not count as "back from
  /// the payment app".
  bool _wentAway = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _lifecycle = AppLifecycleListener(
      onHide: () => _wentAway = true,
      onResume: () {
        if (_wentAway) _askPending();
        _wentAway = false;
      },
    );
    // Cold start: iOS may have killed us while the payment app was open, or
    // the Shortcut launched us.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _askPending();
      _handleLink(Uri.tryParse(
          WidgetsBinding.instance.platformDispatcher.defaultRouteName));
    });
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// The Shortcut's `accountsapp://expense?amount=…` while the app is running.
  @override
  Future<bool> didPushRouteInformation(RouteInformation info) =>
      _handleLink(info.uri);

  /// Last link handled, so a cold start that delivers it both as the initial
  /// route and as a pushed route records it once.
  (Uri, DateTime)? _lastLink;

  Future<bool> _handleLink(Uri? link) async {
    if (link == null || !link.queryParameters.containsKey('amount')) {
      return false;
    }
    final last = _lastLink;
    final now = DateTime.now();
    if (last != null &&
        // By query: the initial route may carry only path + query.
        last.$1.query == link.query &&
        now.difference(last.$2) < const Duration(seconds: 5)) {
      return true;
    }
    _lastLink = (link, now);
    // Web: take the link out of the address bar, or reloading the page would
    // record the payment again.
    if (kIsWeb) {
      SystemNavigator.routeInformationUpdated(
          uri: Uri(path: '/'), replace: true);
    }
    await _run(() => ref.read(upiRecorderProvider).recordFromLink(link),
        invalid: 'Shortcut sent no valid amount — nothing recorded');
    return true;
  }

  /// Back from the payment app: ask whether the user paid and what for.
  /// Only a confirmed payment is saved.
  Future<void> _askPending() async {
    final recorder = ref.read(upiRecorderProvider);
    final pending = recorder.pending;
    final context = _navigator.currentContext;
    if (pending == null || context == null || _asking) return;
    _asking = true;
    try {
      final details = await askRecordPayment(context, pending);
      if (details == null) {
        await recorder.discard();
        return;
      }
      await _run(() => recorder.confirm(
            pending,
            amount: details.amount,
            payee: details.payee,
            category: details.category,
            note: details.note,
          ));
    } finally {
      _asking = false;
    }
  }

  Future<void> _run(Future<RecordedUpi?> Function() record,
      {String? invalid}) async {
    final messenger = _messenger.currentState;
    try {
      final saved = await record();
      if (saved == null) {
        if (invalid != null) {
          messenger?.showSnackBar(SnackBar(content: Text(invalid)));
        }
        return;
      }
      ref.read(dataRevisionProvider.notifier).state++;
      ref.read(upiRecordedProvider.notifier).state++;
      messenger?.showSnackBar(SnackBar(
        duration: const Duration(seconds: 8),
        content: Text('Recorded ${money(saved.amount)} to ${saved.payee}'),
        action: saved.historyId == null
            ? null
            : SnackBarAction(
                label: 'Undo',
                onPressed: () => _undo(saved.historyId!),
              ),
      ));
    } catch (e) {
      messenger?.showSnackBar(
          SnackBar(content: Text('Could not record UPI payment: $e')));
    }
  }

  Future<void> _undo(String historyId) async {
    final repo = ref.read(repoProvider);
    if (repo is! HistoryRepository) return;
    try {
      await repo.undo(historyId);
      ref.read(dataRevisionProvider.notifier).state++;
      ref.read(upiRecordedProvider.notifier).state++;
    } catch (e) {
      _messenger.currentState
          ?.showSnackBar(SnackBar(content: Text('Could not undo: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Accounflow',
      debugShowCheckedModeBanner: false,
      scaffoldMessengerKey: _messenger,
      navigatorKey: _navigator,
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: ref.watch(themeModeProvider),
      // The Shortcut's link arrives as the initial route on a cold start; it
      // is handled above, not navigated to.
      initialRoute: Navigator.defaultRouteName,
      home: const AuthGate(),
    );
  }
}
