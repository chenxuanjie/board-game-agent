import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'workspace_lifecycle.dart';
import 'browse_session.dart';

final browseSessionProvider = Provider((ref) {
  ref.watch(activeAccountScopeProvider);
  return BrowseSession();
});
