import '../shared/comments/interaction_panel.dart';
import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/state/browse_session_provider.dart';
import '../../core/localization/app_copy.dart';
import '../../core/models/app_activity.dart';
import '../../core/theme/app_motion.dart';
import '../../core/theme/app_palette.dart';
import '../../features/activities/state/activities_provider.dart';
import '../../features/assistant/models/ai_conversation.dart';
import '../../features/assistant/state/assistant_session_provider.dart';
import '../../features/assistant/state/conversations_provider.dart';
import '../../features/games/models/game_info.dart';
import '../../features/games/state/browsing_history_provider.dart';
import '../../features/games/state/catalog_provider.dart';
import '../../features/library/state/document_resolver_provider.dart';
import '../../features/library/state/library_updates_provider.dart';
import '../../features/settings/state/app_settings_provider.dart';
import '../shared/app_failure_notice.dart';
import '../shared/app_modals.dart';
import '../shared/app_page_transition.dart';
import '../shared/assistant/conversation_drawer.dart';
import '../shared/game_cover_motion.dart';
import '../shared/game_ranking_screen.dart';
import '../shared/library_update_review.dart';
import 'assistant_chat_screen.dart';
import 'game_detail_screen.dart';
import 'game_search_screen.dart';
import 'home_content.dart';
import 'library_content.dart';
import 'mine_content.dart';
import 'national_day_screen.dart';
import 'rule_materials_screen.dart';
import 'settings_screen.dart';
import 'universal_ai_screen.dart';

/// Compact app shell. Desktop and wide Web keep their own responsive shell.
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({
    super.key,
    required this.onOpenAbout,
    this.onCheckUpdates,

    this.initialDestination,
  });

  final VoidCallback onOpenAbout;
  final VoidCallback? onCheckUpdates;
  final String? initialDestination;

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  int _tab = 0;
  CoverOrigin? _coverOrigin;
  bool _showingLibraryUpdateDialog = false;

  @override
  void initState() {
    super.initState();
    final session = ref.read(browseSessionProvider);
    final requestedDestination =
        widget.initialDestination ?? session.destination;
    final openingDetail = requestedDestination == 'gameDetail';
    final destination = openingDetail
        ? session.detailReturn
        : requestedDestination;
    _tab = switch (destination) {
      'games' || 'gameDetail' => 1,
      'assistant' => 2,
      'mine' || 'favorites' || 'settings' => 3,
      _ => 0,
    };

    if (openingDetail) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _openGame(ref.read(selectedGameProvider), recordVisit: false);
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final copy = ref.watch(appCopyProvider);
    return Scaffold(
      key: const ValueKey('mobile-home-root'),
      backgroundColor: AppPalette.of(context).pageBackground,
      body: GameCoverMotionScope(
        onCapture: (origin) => _coverOrigin = origin,
        child: SafeArea(
          child: AppPageTransition(
            key: const ValueKey('mobile-page-transition'),
            identity: _tab,
            child: _tab == 0
                ? MobileHomeContent(
                    onSearch: () => _openSearch(),
                    onOpenGame: _openGame,
                    onOpenConversation: _openConversation,
                    onOpenAi: _openAi,
                    onRankings: () => Navigator.of(
                      context,
                    ).pushNamed(GameRankingScreen.routeName),
                    onFavorites: () => _openSearch(favoritesOnly: true),
                    onRules: _openRuleMaterials,
                    onOpenNationalDay: _openNationalDay,
                  )
                : _tab == 1
                ? MobileLibraryContent(onOpenGame: _openGame)
                : _tab == 2
                ? UniversalAiScreen(
                    keyboardVisible:
                        MediaQuery.viewInsetsOf(context).bottom > 0,
                  )
                : _tab == 3
                ? MobileMineContent(
                    onOpenGame: _openGame,
                    onFavorites: () => _openSearch(favoritesOnly: true),
                    onRecentAll: () => _openSearch(recentOnly: true),
                    onConversations: _openConversations,
                    onExplore: _openSearch,
                    onActivities: _openActivities,
                    onSettings: _openSettings,
                  )
                : const SizedBox.shrink(),
          ),
        ),
      ),
      bottomNavigationBar: ClipRect(
        key: const ValueKey('mobile-bottom-navigation'),
        child: AnimatedAlign(
          alignment: Alignment.bottomCenter,
          duration: AppMotion.duration(context, AppMotion.content),
          heightFactor: _tab == 2 && MediaQuery.viewInsetsOf(context).bottom > 0
              ? 0
              : 1,
          child: _FrostedMobileBottomNav(
            currentIndex: _tab,
            copy: copy,
            onTap: (index) {
              if (index == 2) {
                ref.read(conversationListProvider).ensureAssistantSession();
              }
              setState(() => _tab = index);
              ref.read(browseSessionProvider).destination = const [
                'home',
                'games',
                'assistant',
                'mine',
              ][index];
              if (index == 1 &&
                  ref.read(documentResolverProvider).libraryAccessAllowed) {
                unawaited(
                  ref
                      .read(libraryUpdatesProvider.notifier)
                      .checkForLibraryUpdatesQuick(),
                );
              }
            },
          ),
        ),
      ),
    );
  }

  void _openNationalDay() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => MobileNationalDayScreen(onOpenGame: _openGame),
      ),
    );
  }

  void _openGame(GameInfo game, {bool recordVisit = true}) {
    final source = _coverOrigin;
    _coverOrigin = null;
    if (recordVisit) {
      unawaited(
        ref.read(recentGamesProvider.notifier).recordRecentlyViewed(game),
      );
      ref.read(selectedGameIdProvider.notifier).selectForBrowsing(game.id);
    }
    ref.read(browseSessionProvider).destination = const [
      'home',
      'games',
      'assistant',
      'mine',
    ][_tab];
    Navigator.of(context).push(
      GameDetailRoute<void>(
        builder: (_) => GameDetailScreen(
          game: game,
          coverOrigin: source?.matches(game.coverAssetPath) == true
              ? source
              : null,
        ),
      ),
    );
  }

  void _openConversation(AiConversation conversation) {
    if (!mounted) return;
    ref.read(assistantSessionProvider).selectConversation(conversation.id);
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AssistantChatScreen(
          useGlobalMode: conversation.isGlobal,
          customTitle: conversation.isGlobal
              ? ref.read(appSettingsProvider.notifier).copy.globalAiTitle
              : null,
        ),
      ),
    );
  }

  void _openConversations() {
    unawaited(
      showConversationDrawer(context, onOpenConversation: _openConversation),
    );
  }

  void _openSearch({bool favoritesOnly = false, bool recentOnly = false}) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => MobileGameSearchScreen(
          favoritesOnly: favoritesOnly,
          recentOnly: recentOnly,
          onOpenGame: _openGame,
        ),
      ),
    );
  }

  void _openRuleMaterials() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => MobileRuleMaterialsScreen()),
    );
  }

  void _openAi() {
    ref.read(conversationListProvider).ensureAssistantSession();
    Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => UniversalAiScreen()));
  }

  void _openSettings() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => MobileSettingsScreen(onOpenAbout: widget.onOpenAbout),
      ),
    );
  }

  Future<void> _openActivities() async {
    final copy = ref.read(appSettingsProvider.notifier).copy;
    AppActivity? selected;
    final sheet = showAppBottomSheet<void>(
      context: context,
      sheetAnimationStyle: AppMotion.panelStyle(context),
      showDragHandle: true,
      builder: (sheetContext) => Consumer(
        builder: (_, ref, _) {
          final activities = ref.watch(activitiesProvider).items;
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    copy.localized('消息', 'Notifications'),
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Flexible(
                    child: InteractionPanel(
                      system: activities.isEmpty
                          ? Padding(
                              padding: const EdgeInsets.symmetric(vertical: 30),
                              child: Center(
                                child: Text(
                                  copy.localized('暂无消息', 'No notifications'),
                                ),
                              ),
                            )
                          : ListView.builder(
                              shrinkWrap: true,
                              itemCount: activities.length,
                              itemBuilder: (_, index) => ListTile(
                                title: Text(
                                  activities[index].title,
                                  style: TextStyle(
                                    fontWeight: activities[index].isRead
                                        ? FontWeight.normal
                                        : FontWeight.bold,
                                  ),
                                ),
                                subtitle: Text(activities[index].message),
                                trailing: _activityHasAction(activities[index])
                                    ? const Icon(Icons.chevron_right_rounded)
                                    : null,
                                onTap: _activityHasAction(activities[index])
                                    ? () {
                                        selected = activities[index];
                                        Navigator.of(sheetContext).pop();
                                      }
                                    : () => ref
                                          .read(activitiesProvider.notifier)
                                          .markActivityRead(
                                            activities[index].id,
                                          ),
                              ),
                            ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );

    await sheet;
    if (!mounted || selected == null) return;
    unawaited(
      ref.read(activitiesProvider.notifier).markActivityRead(selected!.id),
    );
    final activity = ref
        .read(conversationListProvider)
        .resolveActivityTarget(selected!);
    if (activity.kind == AppActivityKind.appUpdate) {
      (widget.onCheckUpdates ?? widget.onOpenAbout)();
    } else if (activity.kind == AppActivityKind.libraryUpdate) {
      await _showLibraryUpdateDialog(
        fromNotification: true,
        targetKey: activity.targetKey ?? 'legacy',
      );
    } else if (activity.kind == AppActivityKind.libraryLoadFailed) {
      setState(() => _tab = 1);
      ref.read(browseSessionProvider).destination = 'games';
    } else if (activity.kind == AppActivityKind.aiCompleted ||
        activity.kind == AppActivityKind.aiFailed) {
      final conversations = ref
          .read(conversationListProvider)
          .conversations
          .where((item) => item.id == activity.conversationId);
      if (conversations.isEmpty) {
        showAppFailureNotice(
          context,
          ref.read(catalogProvider.notifier).gameCatalogFailed &&
                  ref.read(catalogSnapshotProvider).isEmpty
              ? copy.localized(
                  '暂时无法打开该会话，请先重试加载桌游资料。',
                  'The conversation is unavailable. Retry loading game data first.',
                )
              : copy.activityConversationUnavailable,
        );
      } else {
        _openConversation(conversations.first);
      }
    }
  }

  bool _activityHasAction(AppActivity activity) => switch (activity.kind) {
    AppActivityKind.appUpdate ||
    AppActivityKind.libraryUpdate ||
    AppActivityKind.libraryLoadFailed ||
    AppActivityKind.aiCompleted ||
    AppActivityKind.aiFailed => true,
    _ => false,
  };

  Future<void> _showLibraryUpdateDialog({
    bool fromNotification = false,
    String? targetKey,
  }) async {
    if (!mounted ||
        _showingLibraryUpdateDialog ||
        ref.read(libraryUpdatesProvider.notifier).appUpdateInProgress ||
        (!fromNotification &&
            WidgetsBinding.instance.lifecycleState != null &&
            WidgetsBinding.instance.lifecycleState !=
                AppLifecycleState.resumed) ||
        (!fromNotification && ModalRoute.of(context)?.isCurrent != true)) {
      return;
    }
    _showingLibraryUpdateDialog = true;
    try {
      await showLibraryUpdateReview(
        context,
        targetKey: targetKey,
        onGame: _openGame,
      );
    } finally {
      _showingLibraryUpdateDialog = false;
    }
  }
}

class _FrostedMobileBottomNav extends StatelessWidget {
  const _FrostedMobileBottomNav({
    required this.currentIndex,
    required this.copy,
    required this.onTap,
  });

  final int currentIndex;
  final AppCopy copy;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = AppPalette.of(context);
    final bool isDark = Theme.of(context).brightness == Brightness.dark;
    final bool highContrast = MediaQuery.highContrastOf(context);
    final Color barColor = highContrast
        ? palette.surface
        : palette.pageBackground.withValues(alpha: isDark ? 0.9 : 0.92);
    final Color borderColor = highContrast
        ? palette.outline
        : isDark
        ? Colors.white.withValues(alpha: 0.09)
        : palette.textPrimary.withValues(alpha: 0.08);

    final Widget bar = DecoratedBox(
      decoration: BoxDecoration(
        color: barColor,
        border: Border(top: BorderSide(color: borderColor, width: 0.7)),
      ),
      child: BottomNavigationBar(
        elevation: 0,
        currentIndex: currentIndex,
        onTap: onTap,
        type: BottomNavigationBarType.fixed,
        backgroundColor: Colors.transparent,
        selectedItemColor: palette.primary,
        unselectedItemColor: palette.textSecondary,
        selectedFontSize: 12,
        unselectedFontSize: 12,
        selectedLabelStyle: const TextStyle(fontWeight: FontWeight.w600),
        unselectedLabelStyle: const TextStyle(fontWeight: FontWeight.w500),
        items: <BottomNavigationBarItem>[
          BottomNavigationBarItem(
            icon: Icon(
              currentIndex == 0 ? Icons.home_rounded : Icons.home_outlined,
              key: const ValueKey('mobile-tab-home'),
            ),
            label: copy.localized('首页', 'Home'),
          ),
          BottomNavigationBarItem(
            icon: Icon(
              currentIndex == 1 ? Icons.casino_rounded : Icons.casino_outlined,
              key: const ValueKey('mobile-tab-library'),
            ),
            label: copy.localized('桌游库', 'Library'),
          ),
          BottomNavigationBarItem(
            icon: Icon(
              currentIndex == 2
                  ? Icons.auto_awesome_rounded
                  : Icons.auto_awesome_outlined,
              key: const ValueKey('mobile-tab-ai'),
            ),
            label: copy.localized('AI助手', 'AI helper'),
          ),
          BottomNavigationBarItem(
            icon: Icon(
              currentIndex == 3
                  ? Icons.person_rounded
                  : Icons.person_outline_rounded,
              key: const ValueKey('mobile-tab-mine'),
            ),
            label: copy.localized('我的', 'Me'),
          ),
        ],
      ),
    );

    if (highContrast) return bar;
    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: bar,
      ),
    );
  }
}
