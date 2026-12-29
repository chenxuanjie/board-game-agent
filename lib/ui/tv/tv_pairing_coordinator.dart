import 'dart:async';

import 'package:app_client/app_client.dart';
import 'package:app_identity/app_identity.dart';
import 'package:flutter/foundation.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../features/identity/services/tv_pairing_client.dart';
import '../../features/television/tv_controller.dart';
import '../../features/television/tv_lan_protocol.dart';
import '../../features/television/tv_receiver_session.dart';

/// Encodes [data] as a compact row-major bitstring (`0`/`1`) with ECC Level H
/// for the shared TV interface.
({int size, String matrix}) encodeTvQrMatrix(String data) {
  final qrCode = QrCode.fromData(
    data: data,
    errorCorrectLevel: QrErrorCorrectLevel.H,
  );
  final image = QrImage(qrCode);
  final size = image.moduleCount;
  final buffer = StringBuffer();
  for (var row = 0; row < size; row++) {
    for (var col = 0; col < size; col++) {
      buffer.write(image.isDark(row, col) ? '1' : '0');
    }
  }
  return (size: size, matrix: buffer.toString());
}

enum TvPairingMode { account, lan }

/// Owns TV account QR sign-in polling and Android TV LAN pairing codes,
/// publishing serializable snapshots to the unified `tv-web` stage.
class TvPairingCoordinator extends ChangeNotifier {
  TvPairingCoordinator({
    required this.account,
    required this.isWeb,
    this.lanSession,
    this.isActive,
  }) {
    lanSession?.addListener(_onLanChanged);
    _lastLanPaired = lanSession?.paired ?? 0;
  }

  final TvController account;
  final bool isWeb;
  final TvReceiverSession? lanSession;
  final bool Function()? isActive;

  TvPairingMode _mode = TvPairingMode.account;
  bool _pairingOpen = false;
  bool _disposed = false;

  // Account pairing state
  TvPairingTicket? _ticket;
  ({int size, String matrix})? _accountQr;
  String? _notice;
  String? _confirmation;
  bool _loading = false;
  bool _approved = false;
  Timer? _pollTimer;
  final _elapsed = Stopwatch();
  int _accountIntent = 0;

  // LAN pairing state (Android TV)
  TvLanPairing? _lanTicket;
  ({int size, String matrix})? _lanQr;
  Timer? _lanRenewTimer;
  Object? _lastLanReceiver;
  int _lastLanPaired = 0;
  int _lanPairedEvents = 0;
  bool _lanConnected = false;
  String? _lanNotice;

  // Online phone remote connection state (from TvOnlineStatus)
  bool _phoneConnected = false;
  String? _onlineLabel;

  TvPairingMode get mode => _mode;
  bool get pairingOpen => _pairingOpen;
  bool get phoneConnected => _phoneConnected;
  String? get onlineLabel => _onlineLabel;
  int get lanPairedEvents => _lanPairedEvents;

  bool get _canContinue => !_disposed && (isActive?.call() ?? true);

  void updateOnlineStatus({required bool connected, String? label}) {
    if (_disposed) return;
    if (_phoneConnected == connected && _onlineLabel == label) return;
    _phoneConnected = connected;
    _onlineLabel = label;
    notifyListeners();
  }

  /// Syncs account state changes (e.g., sign-out or sign-in completed).
  void syncAccountState() {
    if (_disposed) return;
    if (!account.isSignedIn) {
      _phoneConnected = false;
      _onlineLabel = null;
      _approved = false;
    } else if (!_approved) {
      _loading = false;
      _notice = null;
      if (_ticket != null) {
        _stopAccountPairing(cancelRemote: true, notify: false);
      }
    }
    notifyListeners();
  }

  /// Opens the pairing view and starts the appropriate pairing ticket.
  void openPairing({TvPairingMode? preferredMode}) {
    if (_disposed) return;
    final nextMode = _resolveMode(preferredMode);
    _pairingOpen = true;
    _mode = nextMode;
    _lanNotice = null;
    if (nextMode == TvPairingMode.lan) {
      _stopAccountPairing(cancelRemote: true, notify: false);
      _renewLan(notify: false);
      notifyListeners();
      return;
    }
    _stopLanCode(notify: false);
    if (!account.isSignedIn) {
      unawaited(_startAccountPairing());
    } else {
      _approved = false;
      _notice = null;
      notifyListeners();
    }
  }

  /// Switches between account QR and LAN QR (on Android TV).
  void switchMode(TvPairingMode nextMode) {
    if (_disposed || !_pairingOpen) return;
    final resolved = _resolveMode(nextMode);
    if (resolved == _mode) return;
    openPairing(preferredMode: resolved);
  }

  /// Closes the pairing view and cancels any pending ticket/code.
  void closePairing() {
    if (_disposed) return;
    if (!_pairingOpen && _ticket == null && _lanTicket == null) return;
    _pairingOpen = false;
    _approved = false;
    _lanNotice = null;
    _stopAccountPairing(cancelRemote: !account.isSignedIn, notify: false);
    _stopLanCode(notify: false);
    notifyListeners();
  }

  /// Requests a fresh QR code for the active pairing mode.
  void refresh() {
    if (_disposed || !_pairingOpen || _loading) return;
    _lanNotice = null;
    if (_mode == TvPairingMode.lan) {
      _renewLan(notify: true);
    } else if (!account.isSignedIn) {
      unawaited(_startAccountPairing());
    }
  }

  /// Revokes all paired LAN remotes on Android TV and issues a new LAN code.
  Future<void> revokeAllLan() async {
    final receiver = lanSession?.receiver;
    if (_disposed || receiver == null) return;
    _lanNotice = null;
    try {
      await receiver.revokeAll();
      if (_disposed) return;
      _lanConnected = false;
      _lanNotice = account.copy.localized(
        '已解除全部局域网配对',
        'All LAN pairings revoked',
      );
      if (_pairingOpen && _mode == TvPairingMode.lan) {
        _renewLan(notify: false);
      }
      notifyListeners();
    } catch (_) {
      if (_disposed) return;
      _lanNotice = account.copy.localized(
        '解除失败，请重试',
        'Could not revoke LAN pairings. Try again.',
      );
      notifyListeners();
    }
  }

  /// Signs out the TV account and refreshes pairing state.
  Future<void> signOutAccount() async {
    if (_disposed || !account.isSignedIn) return;
    await account.signOut();
    if (_disposed) return;
    _phoneConnected = false;
    _onlineLabel = null;
    _approved = false;
    if (_pairingOpen) {
      openPairing(preferredMode: TvPairingMode.account);
    } else {
      notifyListeners();
    }
  }

  TvPairingMode _resolveMode(TvPairingMode? requested) {
    if (isWeb || lanSession == null) return TvPairingMode.account;
    if (requested != null) return requested;
    return account.isSignedIn ? TvPairingMode.lan : TvPairingMode.account;
  }

  bool _isCurrentAccountIntent(int intent) =>
      _canContinue && intent == _accountIntent;

  Future<void> _startAccountPairing() async {
    if (account.isSignedIn) {
      syncAccountState();
      return;
    }
    final intent = ++_accountIntent;
    final previous = _ticket;
    _pollTimer?.cancel();
    _pollTimer = null;
    _ticket = null;
    _accountQr = null;
    _confirmation = null;
    _notice = null;
    _approved = false;
    _loading = true;
    notifyListeners();

    if (previous != null) unawaited(_cancelTicket(previous));

    try {
      final next = await account.startTvPairing();
      if (!_isCurrentAccountIntent(intent)) {
        unawaited(_cancelTicket(next));
        return;
      }
      _elapsed
        ..reset()
        ..start();
      _ticket = next;
      _accountQr = encodeTvQrMatrix(next.qrData);
      _loading = false;
      _notice = null;
      notifyListeners();
      _schedulePoll(next, intent);
    } catch (error) {
      if (!_isCurrentAccountIntent(intent)) return;
      if (account.isSignedIn) {
        _loading = false;
        _notice = null;
        syncAccountState();
        return;
      }
      _loading = false;
      final copy = account.copy;
      _notice = switch (error) {
        AppClientFailure(code: 'invalid_origin') => copy.localized(
          '请通过 HTTPS 或本机地址开启电视登录',
          'Open over HTTPS or localhost to enable TV sign-in.',
        ),
        AppClientFailure(status: 409) => copy.localized(
          '登录会话冲突，请刷新页面后重试',
          'Session conflict. Reload and try again.',
        ),
        AppClientFailure(status: 429) => copy.localized(
          '请求过于频繁，请稍后重试',
          'Too many requests. Try again later.',
        ),
        AppClientFailure(status: 401 || 403) => copy.localized(
          '登录验证失败，请刷新页面后重试',
          'Session check failed. Reload and try again.',
        ),
        AppClientFailure(code: 'network' || 'timeout') => copy.localized(
          '无法连接登录服务，请检查网络后重试',
          'Check your network and try again.',
        ),
        AppClientFailure(status: final status?) when status >= 500 =>
          copy.localized(
            '登录服务暂时不可用，请稍后重试',
            'Sign-in service is temporarily unavailable. Try again later.',
          ),
        IdentityFailure(code: IdentityFailureCode.network) => copy.localized(
          '无法连接登录服务，请检查网络后重试',
          'Check your network and try again.',
        ),
        IdentityFailure(code: IdentityFailureCode.sessionRejected) =>
          copy.localized(
            '账号状态同步中，请稍后重试',
            'Account status is updating. Try again shortly.',
          ),
        StateError() => copy.localized(
          '账号服务尚未就绪，请检查网络后重试',
          'Account service is not ready yet. Check network and try again.',
        ),
        _ => copy.localized(
          '暂时无法开启电视登录，请重试',
          'Could not start TV sign-in. Try again.',
        ),
      };
      notifyListeners();
    }
  }

  void _schedulePoll(TvPairingTicket ticket, int intent, {int seconds = 3}) {
    final remaining = ticket.lifetime - _elapsed.elapsed;
    if (remaining <= Duration.zero) {
      _expireAccount(intent);
      return;
    }
    final wait = Duration(seconds: seconds);
    if (wait >= remaining) {
      _pollTimer = Timer(remaining, () => _expireAccount(intent));
      return;
    }
    _pollTimer = Timer(wait, () {
      if (!_isCurrentAccountIntent(intent)) return;
      if (_elapsed.elapsed >= ticket.lifetime) {
        _expireAccount(intent);
      } else {
        unawaited(_pollAccount(ticket, intent));
      }
    });
  }

  Future<void> _pollAccount(TvPairingTicket ticket, int intent) async {
    bool isCurrent() => _isCurrentAccountIntent(intent);
    try {
      final result = await account.pollTvPairing(
        ticket,
        isCurrent: isCurrent,
        confirmationId: _confirmation,
      );
      if (!isCurrent()) return;
      if (result.status == 'pending') {
        if (_notice != null) {
          _notice = null;
          notifyListeners();
        }
        _schedulePoll(ticket, intent);
      } else if (result.request case final request?) {
        if (ticket.discoveryId == null || _confirmation != null) {
          _failAccount(intent);
          return;
        }
        if (_elapsed.elapsed >= ticket.lifetime) {
          _expireAccount(intent);
          return;
        }
        _confirmation = request.id;
        _notice = null;
        notifyListeners();
        unawaited(_pollAccount(ticket, intent));
      } else if (result.status == 'approved') {
        _pollTimer?.cancel();
        _pollTimer = null;
        _ticket = null;
        _accountQr = null;
        _confirmation = null;
        _loading = false;
        _notice = null;
        _approved = true;
        notifyListeners();
      } else {
        _expireAccount(intent);
      }
    } on AppClientFailure catch (error) {
      if (!isCurrent()) return;
      if (error.code == 'network' ||
          error.code == 'timeout' ||
          error.status == 429) {
        _notice = account.copy.localized(
          '连接暂时中断，正在重试',
          'Connection interrupted. Retrying…',
        );
        notifyListeners();
        _schedulePoll(ticket, intent, seconds: error.status == 429 ? 12 : 5);
        return;
      }
      _failAccount(intent);
    } catch (_) {
      if (isCurrent()) _failAccount(intent);
    }
  }

  void _expireAccount(int intent) {
    if (!_isCurrentAccountIntent(intent)) return;
    final ticket = _ticket;
    if (ticket != null && !account.isSignedIn) unawaited(_cancelTicket(ticket));
    _pollTimer?.cancel();
    _pollTimer = null;
    _ticket = null;
    _accountQr = null;
    _confirmation = null;
    _loading = false;
    _notice = account.copy.localized(
      '登录请求已过期，请重试',
      'The sign-in request expired. Try again.',
    );
    notifyListeners();
  }

  void _failAccount(int intent) {
    if (!_isCurrentAccountIntent(intent)) return;
    final ticket = _ticket;
    if (ticket != null) unawaited(_cancelTicket(ticket));
    _pollTimer?.cancel();
    _pollTimer = null;
    _ticket = null;
    _accountQr = null;
    _confirmation = null;
    _loading = false;
    _notice = account.copy.localized(
      '电视登录未完成，请重试',
      'TV sign-in could not finish. Try again.',
    );
    notifyListeners();
  }

  void _stopAccountPairing({required bool cancelRemote, required bool notify}) {
    ++_accountIntent;
    _pollTimer?.cancel();
    _pollTimer = null;
    final ticket = _ticket;
    _ticket = null;
    _accountQr = null;
    _confirmation = null;
    _loading = false;
    _notice = null;
    if (cancelRemote && ticket != null) {
      unawaited(_cancelTicket(ticket));
    }
    if (notify && !_disposed) notifyListeners();
  }

  Future<void> _cancelTicket(TvPairingTicket ticket) async {
    try {
      await account.cancelTvPairing(ticket);
    } catch (_) {
      // Server expires requests even if the TV is unreachable.
    }
  }

  void _onLanChanged() {
    if (_disposed) return;
    final session = lanSession;
    if (session == null) return;
    if (session.paired != _lastLanPaired) {
      _lastLanPaired = session.paired;
      _lanPairedEvents++;
      _lanConnected = true;
      if (_pairingOpen && _mode == TvPairingMode.lan) {
        _lanRenewTimer?.cancel();
        _lanRenewTimer = null;
      }
      notifyListeners();
      return;
    }
    if (_pairingOpen &&
        _mode == TvPairingMode.lan &&
        (!identical(_lastLanReceiver, session.receiver) ||
            _lanTicket?.peer.host != session.receiver?.peer?.host)) {
      _renewLan(notify: true);
    }
  }

  void _renewLan({required bool notify}) {
    _lanRenewTimer?.cancel();
    _lanRenewTimer = null;
    final receiver = lanSession?.receiver;
    _lastLanReceiver = receiver;
    final peer = receiver?.peer;
    if (peer == null) {
      _lanTicket = null;
      _lanQr = null;
    } else {
      final ticket = TvLanPairing(peer, receiver!.newCode());
      _lanTicket = ticket;
      _lanQr = encodeTvQrMatrix(ticket.link());
      _lanRenewTimer = Timer(
        const Duration(seconds: 115),
        () => _renewLan(notify: true),
      );
    }
    if (notify && !_disposed) notifyListeners();
  }

  void _stopLanCode({required bool notify}) {
    _lanRenewTimer?.cancel();
    _lanRenewTimer = null;
    _lanTicket = null;
    _lanQr = null;
    lanSession?.receiver?.cancelCode();
    if (notify && !_disposed) notifyListeners();
  }

  Map<String, Object?> toPayload({required String initialView}) {
    final ticket = _ticket;
    final lanTicket = _lanTicket;
    return {
      'platform': isWeb ? 'web' : 'android',
      'initialView': initialView,
      'signedIn': account.isSignedIn,
      'displayName': account.displayName,
      'phoneConnected': _phoneConnected || _lanConnected,
      'onlineLabel': _onlineLabel,
      'mode': _mode.name,
      'lanSupported': !isWeb && lanSession != null,
      'accountPairing': {
        'active': _pairingOpen && _mode == TvPairingMode.account,
        'loading': _loading,
        'connecting': _confirmation != null,
        'approved': _approved,
        'displayCode': ticket?.displayCode,
        'discoveryLabel': ticket?.discoveryId == null
            ? null
            : NearbyTv.label(ticket!.discoveryId!),
        'qrSize': _accountQr?.size,
        'qrMatrix': _accountQr?.matrix,
        'notice': _notice,
      },
      'lanPairing': {
        'active': _pairingOpen && _mode == TvPairingMode.lan,
        'available': lanTicket != null,
        'address': lanTicket?.peer.address,
        'code': lanTicket?.code,
        'qrSize': _lanQr?.size,
        'qrMatrix': _lanQr?.matrix,
        'pairedEvents': _lanPairedEvents,
        'notice': _lanNotice,
      },
    };
  }

  @override
  void dispose() {
    _disposed = true;
    lanSession?.removeListener(_onLanChanged);
    _stopAccountPairing(
      cancelRemote: !_approved && !account.isSignedIn,
      notify: false,
    );
    _stopLanCode(notify: false);
    super.dispose();
  }
}
