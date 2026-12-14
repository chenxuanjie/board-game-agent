import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/settings/state/app_settings_provider.dart';
import 'assistant_chat_screen.dart';

class UniversalAiScreen extends ConsumerWidget {
  const UniversalAiScreen({super.key, this.keyboardVisible});

  final bool? keyboardVisible;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(appLanguageProvider);

    return AssistantChatScreen(
      customTitle: ref.read(appSettingsProvider.notifier).copy.globalAiTitle,
      useGlobalMode: true,
      keyboardVisible: keyboardVisible,
    );
  }
}
