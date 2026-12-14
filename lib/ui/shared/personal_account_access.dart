import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/identity/state/account_runtime.dart';
import 'account_screen.dart';

bool requirePersonalAccount(BuildContext context) {
  final account = ProviderScope.containerOf(
    context,
    listen: false,
  ).read(accountStatusProvider)?.actions;
  if (account == null || account.isSignedIn && account.dataScopeReady) {
    return true;
  }
  Navigator.of(
    context,
  ).push<void>(MaterialPageRoute(builder: (_) => const AccountScreen()));
  return false;
}
