import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/material.dart';

import '../../features/television/tv_controller.dart';
import '../../features/identity/services/tv_pairing_client.dart';
import '../../features/identity/services/tv_remote_session.dart';
import 'tv_remote_screen.dart';

class ConnectedTvCard extends StatelessWidget {
  const ConnectedTvCard({super.key});

  @override
  Widget build(BuildContext context) {
    final account = ProviderScope.containerOf(
      context,
      listen: false,
    ).read(tvControllerProvider);

    return ListenableBuilder(
      listenable: account.tvRemote,
      builder: (context, _) {
        final connection = account.tvRemote.connection;
        if (connection == null) return const SizedBox.shrink();
        final copy = account.copy;
        final label =
            '${copy.localized('电视', 'TV')} · ${NearbyTv.label(connection.tvId)}';
        return Card(
          color: Theme.of(context).colorScheme.primaryContainer,
          child: ListTile(
            leading: const Icon(Icons.cast_connected),
            title: Text(copy.localized('电视遥控器', 'TV remote')),
            subtitle: Text(
              account.tvRemote.isConnected
                  ? account.tvRemote.transport == TvRemoteTransport.lan
                        ? copy.localized(
                            '局域网直连 · $label',
                            'Local connection · $label',
                          )
                        : copy.localized('已连接 · $label', 'Connected · $label')
                  : copy.localized('正在恢复连接…', 'Reconnecting…'),
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) => TvRemoteScreen(
                  account: account,
                  tvId: connection.tvId,
                  remoteId: connection.remoteId,
                  deviceLabel: label,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
