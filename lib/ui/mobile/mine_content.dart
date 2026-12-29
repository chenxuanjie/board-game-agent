import '../shared/comments/interaction_panel.dart';
import '../../features/community/state/comment_inbox.dart';
import '../../features/community/state/game_comments_provider.dart';
import '../../features/activities/state/activities_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/localization/app_copy.dart';
import '../../core/theme/app_motion.dart';
import '../../core/theme/app_palette.dart';
import '../../core/theme/ui_tokens.dart';
import '../../features/assistant/state/conversations_provider.dart';
import '../../features/games/models/game_info.dart';
import '../../features/games/models/recent_game_record.dart';
import '../../features/games/state/browsing_history_provider.dart';
import '../../features/games/state/catalog_provider.dart';
import '../../features/games/state/favorites_provider.dart';
import '../../features/identity/state/account_runtime.dart';
import '../../features/settings/state/app_settings_provider.dart';
import '../../features/skins/state/skin_shop_provider.dart';
import '../shared/account_screen.dart';
import '../shared/app_modals.dart';
import '../shared/content_cards.dart';
import '../shared/game_ranking_screen.dart';
import '../shared/hover_horizontal_scrollbar.dart';
import '../shared/skin_shop_screen.dart';
import 'game_cover.dart';
import 'scan_placeholder.dart';

const _assetRoot = 'assets/mobile/mine';

/// The lowered right shoulder reveals the header artwork. Content in the
/// raised portion must stay to the left of the beginning of this curve.
class _ProfilePanelShape extends ShapeBorder {
  const _ProfilePanelShape({required this.outline});

  final Color outline;

  static double shoulderDrop(double width) => (width * .15).clamp(44.0, 64.0);

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.zero;

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) {
    const radius = 24.0;
    final drop = shoulderDrop(rect.width);
    final start = rect.width * .62;
    final end = rect.width * .80;
    return (Path()
          ..moveTo(radius, 0)
          ..lineTo(start, 0)
          ..cubicTo(
            start + (end - start) * .48,
            0,
            start + (end - start) * .52,
            drop,
            end,
            drop,
          )
          ..lineTo(rect.width - radius, drop)
          ..quadraticBezierTo(rect.width, drop, rect.width, drop + radius)
          ..lineTo(rect.width, rect.height - radius)
          ..quadraticBezierTo(
            rect.width,
            rect.height,
            rect.width - radius,
            rect.height,
          )
          ..lineTo(radius, rect.height)
          ..quadraticBezierTo(0, rect.height, 0, rect.height - radius)
          ..lineTo(0, radius)
          ..quadraticBezierTo(0, 0, radius, 0)
          ..close())
        .shift(rect.topLeft);
  }

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) =>
      getOuterPath(rect, textDirection: textDirection);

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {
    canvas.drawPath(
      getOuterPath(rect.deflate(.5), textDirection: textDirection),
      Paint()
        ..color = outline
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
  }

  @override
  ShapeBorder scale(double t) =>
      _ProfilePanelShape(outline: outline.withValues(alpha: outline.a * t));
}

class MobileMineContent extends ConsumerStatefulWidget {
  const MobileMineContent({
    super.key,
    required this.onOpenGame,
    required this.onFavorites,
    required this.onRecentAll,
    required this.onExplore,
    required this.onActivities,
    required this.onSettings,
    this.onConversations,
  });

  final ValueChanged<GameInfo> onOpenGame;
  final VoidCallback onFavorites;
  final VoidCallback onRecentAll;
  final VoidCallback onExplore;
  final VoidCallback onActivities;
  final VoidCallback onSettings;
  final VoidCallback? onConversations;

  @override
  ConsumerState<MobileMineContent> createState() => _MobileMineContentState();
}

class _GuestNicknameDialog extends StatefulWidget {
  const _GuestNicknameDialog({required this.nickname, required this.copy});

  final String nickname;
  final AppCopy copy;

  @override
  State<_GuestNicknameDialog> createState() => _GuestNicknameDialogState();
}

class _GuestNicknameDialogState extends State<_GuestNicknameDialog> {
  late final TextEditingController _input;

  @override
  void initState() {
    super.initState();
    _input = TextEditingController(text: widget.nickname);
  }

  @override
  void dispose() {
    // The route keeps this widget mounted throughout its exit transition.
    _input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.copy.localized('编辑资料', 'Edit profile')),
    content: TextField(
      controller: _input,
      maxLength: 24,
      autofocus: true,
      decoration: InputDecoration(
        labelText: widget.copy.localized('昵称', 'Nickname'),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(widget.copy.localized('取消', 'Cancel')),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, _input.text.trim()),
        child: Text(widget.copy.localized('保存', 'Save')),
      ),
    ],
  );
}

class _MobileMineContentState extends ConsumerState<MobileMineContent> {
  static const _nicknameKey = 'mobile_profile_nickname';
  String _nickname = '';
  String? _activeNicknameKey;
  bool _signedIn = false;
  int _nicknameGeneration = 0;
  BuildContext? _profileDialogContext;
  bool _profileRouteOpen = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final account = ref.read(accountStatusProvider)?.actions;
    final key = account?.nicknameKey ?? _nicknameKey;
    final signedIn = account?.isSignedIn ?? false;
    if (_activeNicknameKey == key && _signedIn == signedIn) return;
    _activeNicknameKey = key;
    _signedIn = signedIn;
    _nickname = '';
    final generation = ++_nicknameGeneration;
    if (_profileDialogContext != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final dialog = _profileDialogContext;
        if (mounted &&
            dialog != null &&
            dialog.mounted &&
            ModalRoute.of(dialog)?.isCurrent == true) {
          _profileDialogContext = null;
          Navigator.of(dialog).pop();
        }
      });
    }
    if (!signedIn) _loadNickname(key, generation);
  }

  Future<void> _loadNickname(String key, int generation) async {
    try {
      final preferences = await SharedPreferences.getInstance();
      final saved = preferences.getString(key)?.trim() ?? '';
      if (mounted && generation == _nicknameGeneration && !_signedIn) {
        setState(() => _nickname = saved);
      }
    } catch (_) {
      // A device nickname must not prevent the account entry from opening.
    }
  }

  Future<void> _openProfile() async {
    if (_profileRouteOpen) return;
    _profileRouteOpen = true;
    try {
      if (ref.read(accountStatusProvider)?.actions == null) {
        await _editProfile();
      } else {
        await Navigator.of(
          context,
        ).push<void>(MaterialPageRoute(builder: (_) => const AccountScreen()));
      }
    } finally {
      _profileRouteOpen = false;
    }
  }

  Future<void> _editProfile() async {
    final key = _activeNicknameKey ?? _nicknameKey;
    final generation = _nicknameGeneration;
    final copy = ref.read(appSettingsProvider.notifier).copy;
    final next = await showAppDialog<String>(
      context: context,
      animationStyle: AppMotion.menuStyle(context),
      builder: (context) {
        _profileDialogContext = context;
        return _GuestNicknameDialog(nickname: _nickname, copy: copy);
      },
    );
    _profileDialogContext = null;
    if (!mounted ||
        next == null ||
        next.isEmpty ||
        _signedIn ||
        generation != _nicknameGeneration) {
      return;
    }
    try {
      final preferences = await SharedPreferences.getInstance();
      if (!mounted || _signedIn || generation != _nicknameGeneration) return;
      final saved = await preferences.setString(key, next);
      if (mounted && !_signedIn && generation == _nicknameGeneration) {
        if (saved) {
          setState(() => _nickname = next);
        } else {
          _nicknameFailure(copy);
        }
      }
    } catch (_) {
      if (mounted && generation == _nicknameGeneration) _nicknameFailure(copy);
    }
  }

  void _nicknameFailure(AppCopy copy) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          copy.localized('昵称未保存，请重试', 'Could not save nickname. Retry.'),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(accountStatusProvider);
    ref.watch(appLanguageProvider);
    ref.watch(conversationListProvider);
    ref.watch(favoritesProvider);
    ref.watch(recentGamesProvider);
    ref.watch(catalogSnapshotProvider);

    final copy = ref.read(appSettingsProvider.notifier).copy;
    final recent = ref
        .read(recentGamesProvider.notifier)
        .recentlyViewedGames
        .take(8)
        .toList();
    final recentBySlug = <String, RecentGameRecord>{
      for (final record in ref.read(recentGamesProvider.notifier).items)
        record.normalizedGameSlug: record,
    };
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            AppPalette.of(context).pageBackground,
            AppPalette.of(context).pageBackground,
          ],
        ),
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: ListView(
            key: const ValueKey('mobile-mine-scroll'),
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
            children: [
              _integratedHeaderSection(copy),
              const SizedBox(height: UiTokens.sectionGap),
              _sectionTitle(
                '$_assetRoot/recent_play_gamepad_icon.png',
                copy.localized('最近浏览', 'Recently viewed'),
                action: recent.isEmpty
                    ? null
                    : copy.localized('查看全部', 'See all'),
                onAction: widget.onRecentAll,
              ),
              const SizedBox(height: 12),
              if (recent.isEmpty)
                _emptyRecent(copy)
              else
                _recentGames(recent, recentBySlug, copy),
              const SizedBox(height: UiTokens.sectionGap),
              _sectionTitle(null, copy.localized('我的服务', 'My services')),
              const SizedBox(height: 12),
              _services(copy),
              const SizedBox(height: 16),
              _promo(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _recentGames(
    List<GameInfo> games,
    Map<String, RecentGameRecord> records,
    AppCopy copy,
  ) => LayoutBuilder(
    builder: (context, constraints) {
      final width = ((constraints.maxWidth - 24) / 3).clamp(88.0, 112.0);
      final coverHeight = width * 88 / 77;
      final scaler = MediaQuery.textScalerOf(context);
      final titleStyle = ContentCardStyle.title(context).copyWith(fontSize: 13);
      double lineHeight(String text, TextStyle style) {
        final painter = TextPainter(
          text: TextSpan(text: text, style: style),
          textDirection: Directionality.of(context),
          textScaler: scaler,
          maxLines: 1,
        )..layout(maxWidth: width);
        final height = painter.height;
        painter.dispose();
        return height;
      }

      final titleHeight = games
          .map((game) => lineHeight(game.title, titleStyle))
          .reduce((a, b) => a > b ? a : b);
      final dateHeight = games
          .map(
            (game) => lineHeight(
              _relativeTime(records[game.slug.toLowerCase()]?.viewedAt, copy),
              ContentCardStyle.body(context),
            ),
          )
          .reduce((a, b) => a > b ? a : b);
      final height = coverHeight + 6 + titleHeight + dateHeight;
      return HoverHorizontalScrollbar(
        keyPrefix: 'mobile-mine-recent',
        builder: (scrollController) => SizedBox(
          height: height.ceilToDouble(),
          child: ListView.separated(
            controller: scrollController,
            scrollDirection: Axis.horizontal,
            itemCount: games.length,
            separatorBuilder: (_, _) =>
                const SizedBox(width: ContentCardStyle.gap),
            itemBuilder: (context, index) {
              final game = games[index];
              return SizedBox(
                width: width,
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    key: ValueKey('mobile-mine-recent-${game.id}'),
                    borderRadius: BorderRadius.circular(UiTokens.controlRadius),
                    onTap: () => widget.onOpenGame(game),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(
                            UiTokens.controlRadius,
                          ),
                          child: SizedBox(
                            width: width,
                            height: coverHeight,
                            child: MobileGameCover(game: game),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Tooltip(
                          message: game.title,
                          child: Text(
                            game.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: titleStyle,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          _relativeTime(
                            records[game.slug.toLowerCase()]?.viewedAt,
                            copy,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: ContentCardStyle.body(context),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      );
    },
  );

  Widget _integratedHeaderSection(AppCopy copy) => LayoutBuilder(
    builder: (context, constraints) {
      final width = constraints.maxWidth;
      final palette = AppPalette.of(context);
      final dark = Theme.of(context).brightness == Brightness.dark;
      // Match the artwork to the card width, then cap it on wider Web layouts
      // so the meeple and die stay inside the curved opening.
      final imageWidth = (width + 32).clamp(0.0, 420.0);
      final imageHeight = imageWidth * 763 / 2060;
      final imageRight = width * 0.126 - 55;
      return Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            top: 0,
            left: -16,
            right: -16,
            height: imageHeight + 120,
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    dark ? palette.surfaceContainer : const Color(0xFFFFF3E3),
                    dark ? palette.pageBackground : const Color(0xFFFFEDD8),
                    palette.pageBackground,
                  ],
                  stops: const [0, .45, 1],
                ),
              ),
            ),
          ),
          Positioned(
            top: 0,
            right: imageRight,
            child: ShaderMask(
              shaderCallback: (bounds) => const LinearGradient(
                colors: [Colors.transparent, Colors.black, Colors.black],
                stops: [0, 0.15, 1],
              ).createShader(bounds),
              blendMode: BlendMode.dstIn,
              child: Opacity(
                opacity: Theme.of(context).brightness == Brightness.dark
                    ? .18
                    : 1,
                child: ShaderMask(
                  shaderCallback: (bounds) => const LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.black, Colors.black, Colors.transparent],
                    stops: [0, .68, 1],
                  ).createShader(bounds),
                  blendMode: BlendMode.dstIn,
                  child: Image.asset(
                    '$_assetRoot/header_background_card.jpg',
                    width: imageWidth,
                    height: imageHeight,
                    fit: BoxFit.fill,
                  ),
                ),
              ),
            ),
          ),
          if (MediaQuery.textScalerOf(context).scale(16) <= 20)
            Positioned(
              top: 48,
              left: width * 0.57,
              width: width * 0.23,
              child: Transform.rotate(
                angle: -0.12,
                child: Text(
                  copy.localized(
                    '桌游\n让生活多一点\n乐趣 ♡',
                    'Games bring\nmore joy\nto life ♡',
                  ),
                  maxLines: 3,
                  style: TextStyle(
                    color: const Color(0xFFE97536),
                    fontSize: width < 340 ? 9 : 11,
                    fontWeight: FontWeight.w600,
                    fontStyle: FontStyle.italic,
                    height: 1.2,
                  ),
                ),
              ),
            ),
          Column(
            children: [
              _topNavRow(copy),
              const SizedBox(height: 24),
              _profileCard(copy),
            ],
          ),
        ],
      );
    },
  );

  Widget _topNavRow(AppCopy copy) => Padding(
    padding: const EdgeInsets.only(top: 14, bottom: 4),
    child: Row(
      children: [
        Image.asset('assets/desktop/home/logo.png', width: 44, height: 44),
        const SizedBox(width: 8),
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
            ],
          ),
        ),
        MobileScanPlaceholder(copy: copy),
      ],
    ),
  );

  Widget _profileCard(AppCopy copy) {
    final account = ref.read(accountStatusProvider)?.actions;
    final palette = AppPalette.of(context);
    final signedIn = account?.isSignedIn == true;
    final name = signedIn
        ? account!.displayName
        : _nickname.isNotEmpty
        ? _nickname
        : copy.localized('未登录', 'Not signed in');
    final status = signedIn
        ? copy.localized('已登录', 'Signed in')
        : account == null || !account.supportsSignIn
        ? copy.localized('本机资料', 'Local profile')
        : copy.localized('点击登录', 'Tap to sign in');
    final dark = Theme.of(context).brightness == Brightness.dark;
    final tint = Color.lerp(palette.surface, palette.secondaryContainer, .10)!;
    return LayoutBuilder(
      builder: (context, constraints) {
        final largeText = MediaQuery.textScalerOf(context).scale(16) > 20;
        final drop = _ProfilePanelShape.shoulderDrop(constraints.maxWidth);
        return Material(
          key: const ValueKey('mobile-mine-profile'),
          color: Colors.transparent,
          elevation: 2,
          surfaceTintColor: Colors.transparent,
          shadowColor: palette.shadow.withValues(alpha: .12),
          shape: _ProfilePanelShape(
            outline: palette.surface.withValues(alpha: dark ? .10 : .70),
          ),
          clipBehavior: Clip.antiAlias,
          child: Ink(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  palette.surface.withValues(alpha: .92),
                  tint.withValues(alpha: .88),
                ],
              ),
            ),
            child: Column(
              children: [
                Semantics(
                  button: true,
                  label: copy.localized(
                    '$name，${signedIn ? '账户详情' : status}',
                    '$name, ${signedIn ? 'Account details' : status}',
                  ),
                  child: InkWell(
                    key: const ValueKey('mobile-mine-account-entry'),
                    onTap: _openProfile,
                    child: Padding(
                      // At normal sizes the name stays on the raised shoulder.
                      // Enlarged text uses the full width below the curved opening.
                      padding: EdgeInsets.fromLTRB(
                        16,
                        largeText ? drop + 12 : 18,
                        largeText ? 16 : constraints.maxWidth * .40,
                        14,
                      ),
                      child: Row(
                        children: [
                          CircleAvatar(
                            key: const ValueKey('mobile-mine-avatar'),
                            radius: constraints.maxWidth < 340 ? 28 : 32,
                            backgroundColor: palette.secondaryContainer,
                            foregroundColor: palette.onSecondaryContainer,
                            child: const Icon(
                              Icons.person_outline_rounded,
                              size: 32,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        name,
                                        key: const ValueKey(
                                          'mobile-mine-profile-name',
                                        ),
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: ContentCardStyle.section(
                                          context,
                                        ).copyWith(fontSize: 22),
                                      ),
                                    ),
                                    Icon(
                                      Icons.chevron_right_rounded,
                                      size: 18,
                                      color: palette.textSecondary,
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  status,
                                  style: Theme.of(context).textTheme.bodySmall
                                      ?.copyWith(color: palette.textSecondary),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                Container(
                  key: const ValueKey('mobile-mine-statistics-panel'),
                  margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color:
                        (dark
                                ? Color.lerp(
                                    palette.surface,
                                    palette.surfaceContainer,
                                    .8,
                                  )!
                                : palette.surface)
                            .withValues(alpha: .96),
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: Row(
                    children: [
                      _stat(
                        '${ref.read(favoritesProvider.notifier).favoriteCount}',
                        copy.localized('我的喜欢', 'Liked games'),
                        key: const ValueKey('mobile-mine-favorites-stat'),
                        onTap: widget.onFavorites,
                      ),
                      _statDivider(),
                      _stat(
                        '${ref.read(conversationListProvider).conversations.length}',
                        copy.localized('AI 对话', 'AI chats'),
                        key: const ValueKey('mobile-mine-conversations-stat'),
                        onTap: widget.onConversations,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _statDivider() => Container(
    width: 1,
    height: 24,
    color: AppPalette.of(context).outline.withValues(alpha: .35),
  );

  Widget _stat(String value, String label, {Key? key, VoidCallback? onTap}) =>
      Expanded(
        child: InkWell(
          key: key,
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  value,
                  style: TextStyle(
                    fontSize: 19.5,
                    fontWeight: FontWeight.w700,
                    color: AppPalette.of(context).textPrimary,
                    height: 1.1,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: AppPalette.of(context).textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ),
      );

  Widget _sectionTitle(
    String? asset,
    String title, {
    String? action,
    VoidCallback? onAction,
  }) => Row(
    children: [
      Icon(
        asset == null ? Icons.grid_view_rounded : Icons.history_rounded,
        size: 24,
        color: AppPalette.of(context).primary,
      ),
      const SizedBox(width: 8),
      Expanded(child: Text(title, style: ContentCardStyle.section(context))),
      if (action != null)
        TextButton.icon(
          onPressed: onAction,
          style: TextButton.styleFrom(
            foregroundColor: AppPalette.of(context).textSecondary,
            padding: EdgeInsets.zero,
          ),
          iconAlignment: IconAlignment.end,
          icon: const Icon(Icons.chevron_right_rounded, size: 16),
          label: Text(action, style: ContentCardStyle.body(context)),
        ),
    ],
  );

  Widget _emptyRecent(AppCopy copy) => Container(
    key: const ValueKey('mobile-mine-empty-recent'),
    height: 105,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: AppPalette.of(context).surface,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: AppPalette.of(context).outline),
    ),
    child: TextButton(
      onPressed: widget.onExplore,
      child: Text(
        copy.localized('还没有浏览记录，去发现桌游', 'No recent games. Explore now'),
      ),
    ),
  );

  String _relativeTime(DateTime? date, AppCopy copy) {
    if (date == null) return '-';
    return ContentCardStyle.relativeDate(
      date,
      copy.localized('zh', 'en') == 'zh',
    );
  }

  Widget _services(AppCopy copy) {
    final palette = AppPalette.of(context);
    final count = ref.watch(unreadActivityCountProvider);
    final interactions =
        ref.watch(commentsControllerProvider)?.readOnly == false;
    final replies = interactions ? ref.watch(unreadCommentCountProvider) : 0;
    ref.watch(skinShopProvider);
    final skinShop = ref.read(skinShopProvider.notifier);
    final hasSkinOffer =
        skinShop.hasActiveSeasonalFreeSkin() || skinShop.canClaimFreeSkin;
    final skinBadgeLabel = skinShop.hasActiveSeasonalFreeSkin()
        ? copy.localized('限时免费', 'Limited free')
        : skinShop.canClaimFreeSkin
        ? copy.localized('首款免费', 'Free pick')
        : copy.localized(
            '${skinShop.skinCoins} 金币',
            '${skinShop.skinCoins} coins',
          );
    final skinBadgeColor = hasSkinOffer ? palette.success : palette.warning;
    final skinBadge = Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: skinBadgeColor.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        skinBadgeLabel,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: skinBadgeColor,
        ),
      ),
    );
    final entries =
        <
          ({
            Key key,
            IconData icon,
            String title,
            String subtitle,
            int badgeCount,
            Widget? trailing,
            VoidCallback onTap,
          })
        >[
          if (interactions)
            (
              key: const ValueKey('mobile-mine-service--1'),
              icon: Icons.chat_bubble_outline_rounded,
              title: copy.localized('互动消息', 'Interactions'),
              subtitle: copy.localized(
                '回复、@ 提及、赞与踩',
                'Replies, mentions and reactions',
              ),
              badgeCount: replies,
              trailing: null,
              onTap: () => showInteractions(context),
            ),
          (
            key: const ValueKey('mobile-mine-service-0'),
            icon: Icons.notifications_rounded,
            title: copy.localized('系统动态', 'System activity'),
            subtitle: copy.localized(
              '桌游上新、版本更新、AI 动态',
              'Library, app and AI updates',
            ),
            badgeCount: count,
            trailing: null,
            onTap: widget.onActivities,
          ),
          (
            key: const ValueKey('mobile-mine-skin-shop'),
            icon: Icons.storefront_rounded,
            title: copy.localized('皮肤商店', 'Skin Shop'),
            subtitle: copy.localized(
              '外观装扮与限时皮肤',
              'Cosmetics and seasonal skins',
            ),
            badgeCount: 0,
            trailing: skinBadge,
            onTap: () => Navigator.of(context).push<void>(
              MaterialPageRoute<void>(builder: (_) => const SkinShopScreen()),
            ),
          ),
          (
            key: const ValueKey('mobile-mine-service-2'),
            icon: Icons.leaderboard_rounded,
            title: copy.localized('排行榜', 'Rankings'),
            subtitle: copy.localized('收藏人数排名', 'Ranked by likes'),
            badgeCount: 0,
            trailing: null,
            onTap: () =>
                Navigator.of(context).pushNamed(GameRankingScreen.routeName),
          ),
          (
            key: const ValueKey('mobile-mine-service-1'),
            icon: Icons.settings_rounded,
            title: copy.localized('设置', 'Settings'),
            subtitle: copy.localized('语言、偏好设置', 'Language and preferences'),
            badgeCount: 0,
            trailing: null,
            onTap: widget.onSettings,
          ),
        ];
    return Container(
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(UiTokens.groupRadius),
        border: Border.all(color: palette.outline),
      ),
      child: Column(
        children: [
          for (var index = 0; index < entries.length; index++) ...[
            if (index > 0)
              Divider(
                height: 1,
                indent: 50,
                endIndent: 15,
                color: palette.outline,
              ),
            InkWell(
              key: entries[index].key,
              onTap: entries[index].onTap,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                child: Row(
                  children: [
                    Badge.count(
                      count: entries[index].badgeCount,
                      isLabelVisible: entries[index].badgeCount > 0,
                      child: Icon(
                        entries[index].icon,
                        size: 22,
                        color: palette.primary,
                      ),
                    ),
                    const SizedBox(width: 13),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            entries[index].title,
                            style: ContentCardStyle.title(context),
                          ),
                          if (entries[index].subtitle.isNotEmpty)
                            const SizedBox(height: 4),
                          if (entries[index].subtitle.isNotEmpty)
                            Text(
                              entries[index].subtitle,
                              style: ContentCardStyle.body(context),
                            ),
                        ],
                      ),
                    ),
                    if (entries[index].trailing case final trailing?) ...[
                      const SizedBox(width: 8),
                      trailing,
                    ],
                    Icon(
                      Icons.chevron_right_rounded,
                      color: palette.textSecondary,
                      size: 19,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _promo() => AspectRatio(
    aspectRatio: 3,
    child: InkWell(
      key: const ValueKey('mobile-mine-promo'),
      onTap: widget.onExplore,
      borderRadius: BorderRadius.circular(17),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(17),
        child: Image.asset('$_assetRoot/promo.png', fit: BoxFit.cover),
      ),
    ),
  );
}
