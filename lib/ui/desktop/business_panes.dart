import '../shared/comments/interaction_panel.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/state/workspace_lifecycle.dart';
import '../../features/activities/state/activities_provider.dart';
import '../../features/assistant/state/ai_run_provider.dart';
import '../../features/assistant/state/assistant_turn_diagnostics.dart';
import '../../features/assistant/state/conversations_provider.dart';
import '../../features/assistant/services/citation_text_sanitizer.dart';
import '../../features/assistant/state/voice_provider.dart';
import '../../features/games/state/catalog_provider.dart';
import '../../features/identity/state/account_runtime.dart';
import '../../features/library/state/document_resolver_provider.dart';
import '../../features/library/models/resource_language.dart';
import '../../features/library/state/library_resources_provider.dart';
import '../../features/library/state/library_source_provider.dart';
import '../../features/settings/state/app_settings_provider.dart';

import 'package:app_ai_assistant/app_ai_assistant.dart'
    show
        AssistantConversationActions,
        AssistantHeaderTitle,
        AssistantReferenceFrame,
        AssistantHistorySearchController,
        AssistantHistoryButton,
        assistantDesktopHeaderHeight,
        assistantDesktopToolbarStyle,
        AssistantScrollToBottomButton,
        AssistantVectorIcon,
        AssistantVectorGlyph;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pdfrx/pdfrx.dart' show PdfViewerController;
import 'package:url_launcher/url_launcher.dart' show launchUrl, LaunchMode;

import '../../core/localization/app_copy.dart';
import '../../core/models/app_activity.dart';
import '../../core/theme/app_motion.dart';
import '../../core/theme/app_palette.dart';
import '../../features/assistant/models/ai_conversation.dart';
import '../../features/assistant/models/ai_run.dart' show AiRunStatus;
import '../../features/assistant/models/chat_message.dart';
import '../../features/assistant/models/rule_citation.dart';
import '../../features/assistant/models/rule_document_title.dart';
import '../../features/games/models/game_info.dart';
import '../../features/library/models/desktop_library_resource.dart';
import '../../features/library/models/resolved_document.dart';
import '../shared/account_screen.dart';
import '../shared/app_failure_notice.dart';
import '../shared/assistant/ai_run_activity.dart';
import '../shared/assistant/assistant_context_menu.dart';
import '../shared/assistant/assistant_presentation.dart';
import '../shared/assistant/assistant_reference.dart';
import '../shared/assistant/assistant_theme.dart';
import '../shared/assistant/assistant_workspace.dart';
import '../shared/assistant/citation_reference_card.dart';
import '../shared/assistant/conversation_drawer.dart';
import '../shared/assistant/conversation_save_notice.dart';
import '../shared/assistant/desktop_assistant_colors.dart';
import '../shared/assistant/message_bubble.dart';
import '../shared/assistant/rule_source_location.dart';
import '../shared/assistant/sky_scene.dart';
import '../shared/documents/document_viewer_launcher.dart';
import '../shared/documents/markdown_document_screen.dart';
import '../shared/documents/pdf_document_screen.dart';
import '../shared/documents/structured_faq_screen.dart';
import 'desktop_responsive.dart';

part 'activity_popup.dart';
part 'assistant/assistant_pane.dart';
part 'assistant/rule_sources_panel.dart';
part 'library/library_pane.dart';

class _DesktopNoGamesPane extends ConsumerStatefulWidget {
  const _DesktopNoGamesPane({this.title, this.message});

  final String? title;
  final String? message;

  @override
  ConsumerState<_DesktopNoGamesPane> createState() =>
      _DesktopNoGamesPaneState();
}

class _DesktopNoGamesPaneState extends ConsumerState<_DesktopNoGamesPane> {
  bool _loading = false;
  String? _error;

  Future<void> _reload() async {
    if (_loading) return;
    final AppCopy copy = ref.read(appSettingsProvider.notifier).copy;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await ref.read(catalogProvider.notifier).reloadGames();
      if (mounted && ref.read(catalogSnapshotProvider).isEmpty) {
        setState(() => _error = copy.desktopNoGamesMissing);
      }
    } catch (error) {
      if (mounted) {
        setState(() => _error = copy.desktopNoGamesLoadFailed(error));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(appLanguageProvider);
    ref.watch(catalogProvider);
    ref.watch(catalogSnapshotProvider);

    final AppPalette palette = AppPalette.of(context);
    final AppCopy copy = ref.read(appSettingsProvider.notifier).copy;
    final String title = widget.title ?? copy.desktopNoGamesTitle;
    final String message = widget.message ?? copy.desktopNoGamesMessage;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.all(28),
            decoration: BoxDecoration(
              color: palette.surface,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: palette.outline),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(
                  Icons.inventory_2_outlined,
                  size: 48,
                  color: palette.primary,
                ),
                const SizedBox(height: 16),
                Text(
                  title,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                    color: palette.textPrimary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 9),
                Text(
                  message,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: palette.textSecondary,
                    height: 1.45,
                  ),
                ),
                if (_error != null) ...<Widget>[
                  const SizedBox(height: 12),
                  Text(
                    _error!,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: palette.error,
                      height: 1.4,
                    ),
                  ),
                ],
                const SizedBox(height: 20),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 10,
                  runSpacing: 10,
                  children: <Widget>[
                    FilledButton.icon(
                      onPressed: _loading ? null : _reload,
                      icon: _loading
                          ? const SizedBox(
                              width: 17,
                              height: 17,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.refresh_rounded),
                      label: Text(
                        _loading
                            ? copy.desktopNoGamesLoading
                            : copy.desktopNoGamesRetry,
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => ScaffoldMessenger.of(context)
                        ..hideCurrentSnackBar()
                        ..showSnackBar(
                          SnackBar(
                            content: Text(copy.desktopCheckSettingsHint),
                          ),
                        ),
                      icon: const Icon(Icons.settings_outlined),
                      label: Text(copy.desktopCheckSettings),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
