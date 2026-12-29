import 'connect_tv_screen.dart';
import '../../features/television/tv_controller.dart';
import 'connected_tv_card.dart';
import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/localization/app_copy.dart';
import '../../core/theme/app_motion.dart';
import '../../core/theme/app_palette.dart';
import '../../core/theme/ui_tokens.dart';
import '../../features/assistant/models/ai_conversation.dart';
import '../../features/assistant/state/conversations_provider.dart';
import '../../features/games/models/game_info.dart';
import '../../features/games/state/browsing_history_provider.dart';
import '../../features/settings/state/app_settings_provider.dart';
import '../shared/catalog_empty_state.dart';
import '../shared/content_cards.dart';
import '../shared/content_entrance.dart';
import '../shared/hover_carousel_controls.dart';
import '../shared/library_catalog_status.dart';
import 'game_content_card.dart';

class MobileHomeContent extends ConsumerStatefulWidget {
  const MobileHomeContent({
    super.key,
    required this.onSearch,
    required this.onOpenGame,
    required this.onOpenConversation,
    required this.onOpenAi,
    required this.onSkinShop,
    required this.onFavorites,
    required this.onRules,
    required this.onOpenNationalDay,
  });

  final VoidCallback onSearch;
  final ValueChanged<GameInfo> onOpenGame;
  final ValueChanged<AiConversation> onOpenConversation;
  final VoidCallback onOpenAi;
  final VoidCallback onSkinShop;
  final VoidCallback onFavorites;
  final VoidCallback onRules;
  final VoidCallback onOpenNationalDay;

  @override
  ConsumerState<MobileHomeContent> createState() => _MobileHomeContentState();
}

class _MobileHomeContentState extends ConsumerState<MobileHomeContent> {
  final PageController _bannerController = PageController();
  Timer? _bannerTimer;
  int _banner = 0;
  int _recommendationOffset = 0;
  bool _bannerInteracting = false;

  @override
  void initState() {
    super.initState();
    _bannerTimer = Timer.periodic(const Duration(seconds: 7), (_) {
      if (!mounted ||
          !_bannerController.hasClients ||
          _bannerInteracting ||
          AppMotion.reduced(context)) {
        return;
      }
      _goToBanner((_banner + 1) % 3);
    });
  }

  @override
  void dispose() {
    _bannerTimer?.cancel();
    _bannerController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(appLanguageProvider);
    ref.watch(conversationListProvider);
    final copy = ref.read(appSettingsProvider.notifier).copy;
    final recentConversations =
        ref
            .read(conversationListProvider)
            .conversations
            .where((conversation) => conversation.hasUserMessages)
            .toList()
          ..sort((left, right) => right.updatedAt.compareTo(left.updatedAt));
    final recommended = ref.watch(dailyRecommendedGamesProvider);
    final ordered = recommended.isEmpty
        ? const <GameInfo>[]
        : <GameInfo>[
            ...recommended.skip(_recommendationOffset % recommended.length),
            ...recommended.take(_recommendationOffset % recommended.length),
          ];
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: kIsWeb ? 1200 : 560),
        child: ListView(
          key: const ValueKey('mobile-home-scroll'),
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
          children: [
            _header(copy),
            const ConnectedTvCard(),
            const SizedBox(height: 18),
            LibraryCatalogStatus(home: true),
            _carousel(copy),
            const SizedBox(height: 22),
            _shortcuts(copy),
            const SizedBox(height: UiTokens.sectionGap),
            _sectionHeader(
              icon: Icons.chat_bubble_outline_rounded,
              title: copy.localized('最近AI对话', 'Recent AI chats'),
            ),
            const SizedBox(height: 12),
            if (recentConversations.isEmpty)
              _emptyAiConversations(copy)
            else
              ContentCardStrip(
                keyPrefix: 'mobile-home-recent-ai',
                itemCount: recentConversations.length,
                itemBuilder: (context, index, metrics) =>
                    _conversationCard(recentConversations[index], copy),
              ),
            const SizedBox(height: UiTokens.sectionGap),
            _sectionHeader(
              icon: Icons.star_rounded,
              iconSize: 30,
              title: copy.localized('推荐桌游', 'Recommended games'),
              action: copy.localized('换一批', 'Refresh'),
              onAction: recommended.length < 3
                  ? null
                  : () => setState(() => _recommendationOffset += 2),
            ),
            const SizedBox(height: 12),
            if (ordered.isEmpty)
              _emptyRecent(copy)
            else
              ContentCardStrip(
                keyPrefix: 'mobile-home-recommendations',
                recommendation: true,
                itemCount: ordered.length,
                metadata: ordered.map(
                  (game) => ContentCardStyle.attributes(game.categoryLine),
                ),
                itemBuilder: (context, index, metrics) => ContentEntrance(
                  key: ValueKey(
                    'mobile-recommendation-entrance-${ordered[index].id}',
                  ),
                  order: index,
                  animate: index < 6,
                  child: GameContentCard(
                    key: ValueKey('mobile-recommendation-${ordered[index].id}'),

                    game: ordered[index],
                    metrics: metrics,
                    onTap: () => widget.onOpenGame(ordered[index]),
                    attributesKey: ValueKey(
                      'mobile-recommendation-attributes-${ordered[index].id}',
                    ),
                    description: ordered[index].summary.trim().isNotEmpty
                        ? ordered[index].summary
                        : ordered[index].heroTagline,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _header(AppCopy copy) => Row(
    children: [
      Image.asset('assets/desktop/home/logo.png', width: 52, height: 52),
      const SizedBox(width: 5),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              copy.appTitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w700,
                color: AppPalette.of(context).textPrimary,
              ),
            ),
            Text(
              copy.localized('好游戏 · 好伙伴 · 好时光', 'Good games · Better people'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, color: Color(0xFFB89176)),
            ),
          ],
        ),
      ),
      IconButton(
        tooltip: copy.localized('连接电视', 'Connect TV'),
        icon: const Icon(Icons.cast),
        onPressed: () => Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (_) =>
                ConnectTvScreen(account: ref.read(tvControllerProvider)),
          ),
        ),
      ),
      IconButton(
        key: const ValueKey('mobile-home-search'),
        tooltip: copy.localized('搜索游戏', 'Search games'),
        onPressed: widget.onSearch,
        icon: Icon(
          Icons.search_rounded,
          color: AppPalette.of(context).textPrimary,
        ),
      ),
    ],
  );

  Widget _carousel(AppCopy copy) {
    final bool wideWeb = kIsWeb && MediaQuery.sizeOf(context).width >= 600;
    const pages = [
      ('assets/mobile/home/gathering_banner.png', '让每一次\n相聚都有好游戏', '发现桌游的更多乐趣'),
      (
        'assets/desktop/home/banner_gathering.png',
        '国庆聚会，\n一起玩桌游',
        '投票选出这次想玩的游戏',
      ),
      ('assets/desktop/home/banner_ai.png', '规则看不懂？\n直接问 AI', '桌游问题随时问'),
    ];
    return SizedBox(
      height:
          191 +
          (MediaQuery.textScalerOf(context).scale(24) - 24).clamp(
                0.0,
                double.infinity,
              ) *
              2.4 +
          (MediaQuery.textScalerOf(context).scale(14) - 14).clamp(
                0.0,
                double.infinity,
              ) *
              1.4,
      child: HoverCarouselControls(
        enabled: kIsWeb,
        keyPrefix: 'mobile-home-banner',
        onPrevious: () => _stepBanner(-1),
        onNext: () => _stepBanner(1),
        onInteractionChanged: (value) => _bannerInteracting = value,
        child: Stack(
          children: [
            PageView.builder(
              key: const ValueKey('mobile-home-banners'),
              controller: _bannerController,
              itemCount: pages.length,
              onPageChanged: (index) => setState(() => _banner = index),
              itemBuilder: (context, index) => ClipRRect(
                borderRadius: BorderRadius.circular(20),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Image.asset(
                      pages[index].$1,
                      fit: BoxFit.cover,
                      alignment: Alignment.centerRight,
                    ),
                    if (!wideWeb || index == 0)
                      const DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            colors: [
                              Color(0xF9FFF8EE),
                              Color(0xD7FFF4E6),
                              Color(0x00FFF4E6),
                            ],
                            stops: [0, .47, .82],
                          ),
                        ),
                      ),
                    if (index == 1)
                      Material(
                        color: Colors.transparent,
                        child: InkWell(
                          key: const ValueKey(
                            'mobile-home-national-day-banner',
                          ),
                          onTap: widget.onOpenNationalDay,
                          child: Semantics(button: true, label: '打开国庆专题'),
                        ),
                      ),
                    if (!wideWeb || index == 0)
                      IgnorePointer(
                        ignoring: index == 1,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(20, 18, 16, 20),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                copy.localized(
                                  pages[index].$2,
                                  index == 2
                                      ? 'Ask AI about\nthe rules'
                                      : 'Better games\ntogether',
                                ),
                                style: const TextStyle(
                                  fontSize: 24,
                                  height: 1.2,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF5D2419),
                                ),
                              ),
                              if (index == 1) ...[
                                const SizedBox(height: 6),
                                Text(
                                  copy.localized(
                                    pages[index].$3,
                                    'Discover your next favorite',
                                  ),
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: Color(0xFF945C45),
                                  ),
                                ),
                              ],
                              const Spacer(),
                              FilledButton.icon(
                                onPressed: index == 2
                                    ? widget.onOpenAi
                                    : index == 1
                                    ? widget.onOpenNationalDay
                                    : widget.onSearch,
                                style: FilledButton.styleFrom(
                                  backgroundColor: AppPalette.of(
                                    context,
                                  ).primary,
                                  foregroundColor: AppPalette.of(
                                    context,
                                  ).onPrimary,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                  ),
                                  minimumSize: const Size(48, 48),
                                ),
                                icon: const Icon(
                                  Icons.arrow_forward_rounded,
                                  size: 17,
                                ),
                                iconAlignment: IconAlignment.end,
                                label: Text(
                                  copy.localized(
                                    index == 2
                                        ? '立即提问'
                                        : index == 1
                                        ? '投票想玩'
                                        : '开始探索',
                                    index == 2
                                        ? 'Ask now'
                                        : index == 1
                                        ? 'Vote to play'
                                        : 'Explore',
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    if (wideWeb && index == 2)
                      Material(
                        color: Colors.transparent,
                        child: InkWell(
                          onTap: index == 2 ? widget.onOpenAi : widget.onSearch,
                          child: Semantics(
                            label: copy.localized(
                              index == 2 ? '立即提问' : '开始探索',
                              index == 2 ? 'Ask now' : 'Explore',
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            Positioned(
              right: 12,
              bottom: 10,
              child: Container(
                key: const ValueKey('mobile-home-banner-indicator'),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                decoration: BoxDecoration(
                  color: Colors.black45,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var index = 0; index < pages.length; index++)
                      InkWell(
                        key: ValueKey('mobile-home-banner-dot-$index'),
                        borderRadius: BorderRadius.circular(8),
                        onTap: () => _goToBanner(index),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            vertical: 2,
                            horizontal: 3,
                          ),
                          child: AnimatedContainer(
                            duration: AppMotion.duration(
                              context,
                              AppMotion.content,
                            ),
                            width: index == _banner ? 16 : 6,
                            height: 6,
                            decoration: BoxDecoration(
                              color: index == _banner
                                  ? AppPalette.of(context).primary
                                  : Colors.white.withValues(alpha: 0.88),
                              borderRadius: BorderRadius.circular(4),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _stepBanner(int delta) => _goToBanner((_banner + delta + 3) % 3);

  void _goToBanner(int page) {
    if (!_bannerController.hasClients) return;
    if (AppMotion.reduced(context)) {
      _bannerController.jumpToPage(page);
    } else {
      _bannerController.animateToPage(
        page,
        duration: AppMotion.scroll,
        curve: AppMotion.curve,
      );
    }
  }

  Widget _shortcuts(AppCopy copy) {
    final entries = <(Key?, IconData, String, Color, VoidCallback)>[
      (
        null,
        Icons.search_rounded,
        copy.localized('搜索游戏', 'Search'),
        const Color(0xFFFFEDE2),
        widget.onSearch,
      ),
      (
        null,
        Icons.menu_book_rounded,
        copy.localized('规则资料库', 'Rules'),
        const Color(0xFFFFF3D9),
        widget.onRules,
      ),
      (
        const ValueKey('mobile-home-skin-shop'),
        Icons.storefront_rounded,
        copy.localized('皮肤商店', 'Skin Shop'),
        const Color(0xFFFFEBE6),
        widget.onSkinShop,
      ),
      (
        null,
        Icons.favorite_rounded,
        copy.localized('我的喜欢', 'Favorites'),
        const Color(0xFFFFE9EC),
        widget.onFavorites,
      ),
    ];
    const double itemGap = 12;

    return LayoutBuilder(
      builder: (context, constraints) {
        // Keep the compact shortcut group in proportion to the banner on Web.
        final groupWidth = constraints.maxWidth.clamp(0.0, 520.0);
        final itemWidth =
            (groupWidth - itemGap * (entries.length - 1)) / entries.length;
        final tileSize = itemWidth.clamp(0.0, 88.0);
        final iconSize = (tileSize * 0.48).clamp(0.0, 40.0);
        final borderRadius = tileSize * 0.28;
        final labelSize = groupWidth >= 480 ? 13.0 : 12.0;

        return Center(
          child: SizedBox(
            width: groupWidth,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final entry in entries)
                  SizedBox(
                    width: itemWidth,
                    child: InkWell(
                      key: entry.$1,
                      onTap: entry.$5,
                      borderRadius: BorderRadius.circular(borderRadius),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: tileSize,
                            height: tileSize,
                            decoration: BoxDecoration(
                              color:
                                  Theme.of(context).brightness ==
                                      Brightness.dark
                                  ? AppPalette.of(context).surfaceContainer
                                  : entry.$4,
                              borderRadius: BorderRadius.circular(borderRadius),
                              border: Border.all(
                                color: AppPalette.of(context).outline,
                              ),
                            ),
                            alignment: Alignment.center,
                            child: Icon(
                              entry.$2,
                              size: iconSize,
                              color: AppPalette.of(context).primary,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            entry.$3,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: labelSize,
                              fontWeight: FontWeight.w700,
                              color: AppPalette.of(context).textPrimary,
                              height: 1.2,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _sectionHeader({
    required IconData icon,
    required String title,
    double iconSize = 22,
    String? action,
    VoidCallback? onAction,
  }) => Row(
    children: [
      Icon(icon, size: iconSize, color: AppPalette.of(context).primary),
      const SizedBox(width: 7),
      Expanded(child: Text(title, style: ContentCardStyle.section(context))),
      if (action != null && onAction != null)
        TextButton.icon(
          onPressed: onAction,
          label: Text(action),
          icon: const Icon(Icons.chevron_right_rounded, size: 17),
          iconAlignment: IconAlignment.end,
          style: TextButton.styleFrom(
            foregroundColor: AppPalette.of(context).textSecondary,
            padding: EdgeInsets.zero,
          ),
        ),
    ],
  );

  Widget _emptyRecent(AppCopy copy) => Container(
    constraints: const BoxConstraints(minHeight: 102),
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: AppPalette.of(context).surface,
      borderRadius: BorderRadius.circular(UiTokens.cardRadius),
      border: Border.all(color: AppPalette.of(context).outline),
    ),
    child: CatalogEmptyState(
      emptyMessage: copy.localized('暂无推荐桌游', 'No recommendations yet'),
      failureMessage: copy.localized(
        '暂时无法加载推荐桌游',
        'Recommendations are unavailable',
      ),
      onBrowse: widget.onSearch,
    ),
  );

  Widget _emptyAiConversations(AppCopy copy) {
    final palette = AppPalette.of(context);
    return Material(
      key: const ValueKey('mobile-home-empty-ai-strip'),
      color: palette.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(UiTokens.cardRadius),
        side: BorderSide(color: palette.outline),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: widget.onOpenAi,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 52),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              children: [
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: palette.primary.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    Icons.smart_toy_rounded,
                    size: 18,
                    color: palette.primary,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    copy.localized('向 AI 提一个问题', 'Ask AI a question'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: palette.textPrimary,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 20,
                  color: palette.textSecondary,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _conversationCard(AiConversation conversation, AppCopy copy) =>
      ContentCardSurface(
        key: ValueKey('mobile-recent-ai-${conversation.id}'),
        onTap: () => widget.onOpenConversation(conversation),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.smart_toy_rounded,
                    size: 22,
                    color: AppPalette.of(context).primary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      conversation.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: ContentCardStyle.title(context),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                conversation.messages.reversed
                    .map((message) => message.text.trim())
                    .firstWhere(
                      (text) => text.isNotEmpty,
                      orElse: () => copy.localized('继续对话', 'Continue chatting'),
                    ),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: ContentCardStyle.body(context),
              ),
              const Spacer(),
              Text(
                ContentCardStyle.relativeDate(
                  conversation.updatedAt,
                  copy.localized('zh', 'en') == 'zh',
                ),
                style: ContentCardStyle.body(context),
              ),
            ],
          ),
        ),
      );
}
