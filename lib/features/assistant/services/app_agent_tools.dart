import 'dart:async';
import 'dart:convert';

import 'package:app_ai_assistant/logic.dart'
    show AgentTool, AgentToolDispatcher, AgentToolHandler, AgentToolResult;
import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/state/workspace_lifecycle.dart';
import '../../../core/localization/app_language.dart';
import '../../../ui/shared/assistant/agent_write_confirmation.dart';
import '../../../ui/shared/ranking_navigation.dart';
import '../../community/models/game_comment.dart';
import '../../community/services/game_comments_service.dart';
import '../../community/state/game_comments_provider.dart';
import '../../games/models/game_info.dart';
import '../../games/state/browsing_history_provider.dart';
import '../../games/state/catalog_provider.dart';
import '../../games/state/favorites_provider.dart';
import '../../games/state/rankings_provider.dart';
import '../../identity/state/auth_session_provider.dart';
import '../../library/models/asset_source_config.dart';
import '../../library/services/remote_asset_service.dart';
import '../../library/state/library_source_provider.dart';
import '../../library/state/service_connectivity_provider.dart';
import '../models/ai_conversation.dart';
import '../models/chat_message.dart';
import '../state/ai_run_provider.dart';
import '../state/conversations_provider.dart';

import 'ag_ui_conversation.dart';
import 'app_navigation_intent.dart';
import 'app_query_tools.dart';
import 'app_write_tools.dart';
import 'rule_evidence_client.dart';
import 'rule_knowledge_retriever.dart';

final appAgentToolContextProvider = Provider(AppAgentToolContext._);

/// A tool receives only the queries and commands used by its handlers.
/// Recheck the live account and run on both sides of any confirmation.
final class AppAgentToolContext {
  AppAgentToolContext._(this._ref);
  final Ref _ref;
  List<GameInfo> get games => _ref.read(catalogSnapshotProvider);
  bool get hasGames => games.isNotEmpty;
  GameInfo get selectedGame => _ref.read(selectedGameProvider);
  LibraryLoadState get catalogState =>
      _ref.read(catalogProvider.notifier).gameCatalogLoadState;
  Favorites get favorites => _ref.read(favoritesProvider.notifier);
  Rankings get rankings => _ref.read(rankingsProvider);
  RecentGames get recent => _ref.read(recentGamesProvider.notifier);
  GameCommentsService? get comments => _ref.read(commentsControllerProvider);
  AiConversation? get selectedConversation =>
      _ref.read(conversationListProvider).selectedConversation;
  bool get globalUseCurrentGameKnowledge =>
      _ref.read(conversationListProvider).globalUseCurrentGameKnowledge;
  List<AssetSourceConfig> get assetSources =>
      _ref.read(serviceConnectivityProvider.notifier).assetSourceConfigs;
  bool isCurrentAgentRun(String? id, {String? messageId}) =>
      _ref.mounted &&
      _ref
          .read(aiRunControllerProvider)
          .isCurrentAgentRun(id, messageId: messageId);
  void Function()? openAssistant(String source, String? gameId) =>
      isCurrentAgentRun(source)
      ? _ref
            .read(conversationListProvider)
            .openAssistantFromAgent(source, gameId: gameId)
      : null;

  String? get accountScope {
    if (!_ref.mounted || _ref.read(workspaceIdentityUnavailableProvider)) {
      return null;
    }
    final scope = _ref.read(authSessionProvider).scopeKey;
    return scope == _ref.read(activeAccountScopeProvider).scopeKey
        ? scope
        : null;
  }
}

AgentToolDispatcher bindAppAgentTools({
  required AppAgentToolContext context,
  required RankingNavigation navigation,
  required AgentWriteConfirmation confirmation,
  required bool Function() accountReady,
  required String conversation,
  required String prompt,
  required AppLanguage language,
  required List<ChatMessage> history,
  required RemoteAssetService remoteAssets,
}) {
  String? accountScope() => accountReady() ? context.accountScope : null;
  final scope = accountScope();
  final userMessage = history.reversed
      .where(
        (message) =>
            message.role == ChatRole.user &&
            message.text.trim() == prompt.trim(),
      )
      .firstOrNull;
  bool current() =>
      scope != null &&
      scope == accountScope() &&
      context.isCurrentAgentRun(conversation, messageId: userMessage?.id);

  final queries = AppQueryTools(
    catalog: () =>
        context.hasGames || context.catalogState == LibraryLoadState.empty
        ? context.games
        : null,
    rankings: () => context.rankings.favoriteRankingHasData
        ? context.rankings.favoriteRankings
        : null,
    favorites: () =>
        context.rankings.favoriteRankingSourceReady &&
            (context.hasGames || context.favorites.favoriteCount == 0)
        ? context.favorites.favoriteGames
        : null,
    isCurrentRun: context.isCurrentAgentRun,
    accountScope: accountScope,
  );

  GameInfo? gameFor(Map<String, dynamic> args) {
    final id = args['game_id'] as String?;
    final name = args['name'] as String?;
    if (id != null && name != null) return null;
    final resolved =
        id ??
        (name == null
            ? context.selectedConversation?.gameId ??
                  (context.globalUseCurrentGameKnowledge
                      ? context.selectedGame.id
                      : navigation.gameId)
            : AppNavigationIntent.resolveGameId(name, context.games));
    return context.games.where((game) => game.id == resolved).firstOrNull;
  }

  AgentTool bind(
    String name,
    Map<String, bool Function(Object?)> fields,
    AgentToolHandler handler, {
    Duration timeout = const Duration(seconds: 10),
  }) => AgentTool(
    name: name,
    authorize: current,
    validate: (args) =>
        args.keys.every(fields.containsKey) &&
        fields.entries.every((field) => field.value(args[field.key])),
    execute: handler,
    timeout: timeout,
  );

  bool text(Object? value, [int max = 128]) =>
      value is String &&
      value.trim().isNotEmpty &&
      value.length <= max &&
      !value.contains('\u0000');
  bool optionalTarget(Object? value) => value == null || text(value);
  bool limit(Object? value) =>
      value == null || value is int && value >= 0 && value <= 10;
  bool offset(Object? value) =>
      value == null || value is int && value >= 0 && value <= 100000;
  final target = {'game_id': optionalTarget, 'name': optionalTarget};
  final paging = {'limit': limit, 'offset': offset};

  AgentToolResult page(
    Map<String, dynamic> args,
    List<Map<String, Object?>> rows,
    String source,
  ) {
    final start = args['offset'] as int? ?? 0;
    final count = args['limit'] as int? ?? 5;
    final items = rows.skip(start).take(count).toList();
    return AgentToolResult.success(
      'data_read',
      data: {
        'source': source,
        'total': rows.length,
        'items': items,
        if (count > 0 && start + items.length < rows.length)
          'next_offset': start + items.length,
      },
    );
  }

  AgentToolResult navigationReceipt(RankingOpenResult result) =>
      switch (result) {
        RankingOpenResult.opened => const AgentToolResult.success('opened'),
        RankingOpenResult.alreadyOpen => const AgentToolResult.success(
          'already_open',
        ),
        RankingOpenResult.unavailable => const AgentToolResult.failure(
          'unavailable',
        ),
      };

  final tools = [
    bind(
      'open_rankings',
      {},
      (_, abort) async => navigationReceipt(await navigation.open(abort)),
    ),
    ...queries.bind(
      conversationId: conversation,
      prompt: prompt,
      history: history,
    ),
    bind('navigate_to_page', {...target, 'page': text}, (args, abort) async {
      final destination = args['page'];
      if (destination == 'back') {
        return await navigation.back(abort)
            ? const AgentToolResult.success('went_back')
            : const AgentToolResult.failure('unavailable');
      }
      if (destination == 'rankings') {
        return navigationReceipt(await navigation.open(abort));
      }
      final key = switch (destination) {
        'library' => 'games',
        'focus_search' => 'search',
        _ => destination,
      };
      final selected = AppNavigationPage.values
          .where((item) => item.id == key)
          .firstOrNull;
      if (selected == null) {
        return const AgentToolResult.failure('invalid_arguments');
      }
      final game = gameFor(args);
      final intent = AppNavigationIntent(selected, gameId: game?.id);
      if (intent.needsGame && game == null) {
        return const AgentToolResult.failure('game_not_found_or_ambiguous');
      }
      return navigationReceipt(
        await navigation.openPage(
          intent,
          abort,
          game: game,
          canPresent: () =>
              context.isCurrentAgentRun(
                conversation,
                messageId: userMessage?.id,
              ) &&
              (!intent.needsGame ||
                  (game != null &&
                      context.games.any((current) => current.id == game.id))),
          prepareAssistant: () => context.openAssistant(conversation, game?.id),
          focusSearch: destination == 'focus_search',
        ),
      );
    }),
    bind('get_current_page', {}, (_, _) async {
      final id =
          context.selectedConversation?.gameId ??
          (context.globalUseCurrentGameKnowledge
              ? context.selectedGame.id
              : navigation.gameId);
      final game = context.games.where((item) => item.id == id).firstOrNull;
      return AgentToolResult.success(
        'data_read',
        data: {
          'page': switch (navigation.page) {
            null || 'workspace' => 'assistant',
            final page => page,
          },
          if (game != null) 'game': queries.summary(game),
        },
      );
    }),
    bind(
      'get_recent_games',
      paging,
      (args, _) async => page(
        args,
        context.recent.recentlyViewedGames.map(queries.summary).toList(),
        'recently_viewed',
      ),
    ),
    bind('get_vote_results', paging, (args, _) async {
      if (!context.rankings.gameVotes.hasCachedRemoteCounts) {
        return const AgentToolResult.failure('vote_totals_unavailable');
      }
      return page(args, [
        for (final game in context.rankings.nationalDayGames)
          {
            ...queries.summary(game),
            'votes': context.rankings.gameVotes.count(game.slug),
          },
      ], 'last_synced_event_ballot_plus_local_selection');
    }),
    bind('get_comments', {...target, ...paging}, (args, abort) async {
      final game = gameFor(args);
      if (game == null) {
        return const AgentToolResult.failure('game_not_found_or_ambiguous');
      }
      final comments = context.comments;
      if (comments == null) {
        return const AgentToolResult.failure('comments_unavailable');
      }
      comments.watchGame(game.slug);
      try {
        await comments.refreshGames([game.slug]);
      } finally {
        comments.unwatchGame(game.slug);
      }
      if (comments.error != null) {
        return const AgentToolResult.failure('comments_unavailable');
      }
      if (!current()) return const AgentToolResult.failure('cancelled');
      return page(args, [
        for (final entry in comments.projection.forGame(
          game.slug,
          comments.pendingIds,
          latest: true,
        ))
          if (!entry.deleted && !entry.pending)
            {
              'comment_id': entry.id,
              'text': AppQueryTools.excerpt(entry.operation.text, 450),
              'likes': entry.likes,
              'owned_by_user': entry.operation.uid == comments.uid,
              if (entry.operation.rating != null)
                'rating': entry.operation.rating,
            },
      ], 'visible_comments');
    }),
    bind(
      'get_rule_evidence',
      {...target, 'query': (value) => text(value, 400)},
      (args, abort) async {
        final game = gameFor(args);
        if (game == null) {
          return const AgentToolResult.failure('game_not_found_or_ambiguous');
        }
        if (game.id != explodingKittensEvidenceGameId) {
          const retriever = RuleKnowledgeRetriever();
          final chunks = await retriever.retrieveForQuery(
            game: game,
            query: args['query'] as String,
            assetSourceConfigs: context.assetSources,
            remoteAssetService: remoteAssets,
          );
          if (!current()) return const AgentToolResult.failure('cancelled');
          return buildRuleEvidenceToolResult([
            for (final chunk in chunks)
              {
                'excerpt': chunk.content,
                'citations': [retriever.citationFor(game, chunk).toMap()],
              },
          ]);
        }
        try {
          final matches = await searchRuleEvidence(
            transport: remoteAssets,
            query: args['query'] as String,
            abortTrigger: abort,
          );
          if (!current()) return const AgentToolResult.failure('cancelled');
          if (matches.isEmpty) {
            return const AgentToolResult.failure('no_rule_evidence');
          }
          return buildRuleEvidenceToolResult([
            for (final match in matches.values)
              {
                'excerpt': AppQueryTools.excerpt(match.chunk.content, 1500),
                'citations': match.citations
                    .take(6)
                    .map((citation) => citation.toMap(includeQuote: false))
                    .toList(),
              },
          ]);
        } on RuleEvidenceRevisionUnavailable {
          return const AgentToolResult.failure('ruleset_unavailable');
        }
      },
      timeout: const Duration(seconds: 25),
    ),
  ];

  for (final kind in AppWriteKind.values) {
    tools.add(
      bind(
        kind.tool,
        {
          ...target,
          if (kind == AppWriteKind.comment)
            'text': (value) =>
                value is String && GameCommentsService.validText(value),
          if (kind == AppWriteKind.deleteComment)
            'comment_id': (value) =>
                value is String && CommentOperation.idPattern.hasMatch(value),
        },
        (args, abort) async {
          final game = gameFor(args);
          if (game == null) {
            return const AgentToolResult.failure('game_not_found_or_ambiguous');
          }
          final matchingTitles = context.games.where(
            (candidate) => authorizesAgentWrite(
              kind,
              prompt: prompt,
              game: candidate,
              comment: args['text'] as String?,
            ),
          );
          if (matchingTitles.take(2).length > 1) {
            return const AgentToolResult.failure('game_not_found_or_ambiguous');
          }
          if (userMessage == null ||
              !authorizesAgentWrite(
                kind,
                prompt: userMessage.text,
                game: game,
                comment: args['text'] as String?,
              )) {
            return const AgentToolResult.failure('user_authorization_required');
          }
          final comments = context.comments;
          if ((kind == AppWriteKind.comment ||
                  kind == AppWriteKind.deleteComment) &&
              comments?.canWrite != true) {
            return const AgentToolResult.failure('comments_unavailable');
          }
          final String? commentId = args['comment_id'] as String?;
          final entry = commentId == null
              ? null
              : comments?.projection
                    .forGame(game.slug, comments.pendingIds)
                    .where(
                      (item) =>
                          item.id == commentId &&
                          !item.deleted &&
                          !item.pending &&
                          item.operation.uid == comments.uid,
                    )
                    .firstOrNull;
          if (kind == AppWriteKind.deleteComment && entry == null) {
            return const AgentToolResult.failure('owned_comment_not_found');
          }
          final body = args['text'] as String? ?? entry?.operation.text;
          var stopped = false;
          unawaited(abort.then((_) => stopped = true));
          bool allowed() => !stopped && current();
          bool onBallot() =>
              !kind.isVote ||
              context.rankings.nationalDayList.slugs.contains(game.slug);
          if (!onBallot()) {
            return const AgentToolResult.failure('not_on_ballot');
          }
          if (kind == AppWriteKind.addFavorite &&
                  context.favorites.isFavorite(game) ||
              kind == AppWriteKind.removeFavorite &&
                  !context.favorites.isFavorite(game) ||
              kind == AppWriteKind.castVote &&
                  context.rankings.gameVotes.hasVoted(game.slug) ||
              kind == AppWriteKind.withdrawVote &&
                  !context.rankings.gameVotes.hasVoted(game.slug)) {
            return const AgentToolResult.success('already_in_requested_state');
          }
          if (kind.requiresConfirmation) {
            final confirmed = await confirmation.showDeleteComment(
              gameTitle: game.title,
              comment: entry!.operation.text,
              language: language,
              abort: abort,
            );
            if (!allowed()) return const AgentToolResult.failure('cancelled');
            if (confirmed != true) {
              return AgentToolResult.failure(
                confirmed == null
                    ? 'confirmation_unavailable'
                    : 'not_confirmed',
              );
            }
          }
          if (!allowed()) return const AgentToolResult.failure('cancelled');
          bool canSave() => allowed() && onBallot();
          final (saved, code) = switch (kind) {
            AppWriteKind.addFavorite => (
              await context.favorites.setFavorite(
                game,
                true,
                stillAllowed: canSave,
              ),
              'favorite_saved_locally',
            ),
            AppWriteKind.removeFavorite => (
              await context.favorites.setFavorite(
                game,
                false,
                stillAllowed: canSave,
              ),
              'favorite_removed_locally',
            ),
            AppWriteKind.castVote => (
              await context.rankings.gameVotes.setVote(
                game.slug,
                true,
                stillAllowed: canSave,
              ),
              'vote_saved_locally',
            ),
            AppWriteKind.withdrawVote => (
              await context.rankings.gameVotes.setVote(
                game.slug,
                false,
                stillAllowed: canSave,
              ),
              'vote_withdrawn_locally',
            ),
            AppWriteKind.comment ||
            AppWriteKind.deleteComment => await () async {
              if (!identical(comments, context.comments) || !canSave()) {
                return (false, 'cancelled');
              }
              final key = sha256
                  .convert(
                    utf8.encode(
                      jsonEncode([
                        scope,
                        conversation,
                        userMessage.id,
                        kind.tool,
                        game.slug,
                        body,
                        commentId,
                      ]),
                    ),
                  )
                  .toString();
              if (entry == null) {
                await comments!.publish(
                  game: game.slug,
                  text: body!,
                  operationId: 'c${key.substring(0, 32)}',
                  stillAllowed: canSave,
                );
              } else {
                final operationId =
                    '${key.substring(0, 8)}-${key.substring(8, 12)}-4${key.substring(13, 16)}-8${key.substring(17, 20)}-${key.substring(20, 32)}';
                await comments!.delete(
                  entry,
                  operationId: operationId,
                  stillAllowed: canSave,
                  waitForSync: false,
                );
              }
              unawaited(comments.synchronize());
              return (
                true,
                entry == null ? 'comment_queued' : 'comment_deletion_queued',
              );
            }(),
          };
          return saved
              ? AgentToolResult.success(
                  code,
                  data: {'game_id': game.id, 'title': game.title},
                )
              : const AgentToolResult.failure('write_not_saved');
        },
        timeout: kind.requiresConfirmation
            ? const Duration(seconds: 120)
            : const Duration(seconds: 20),
      ),
    );
  }

  return AgentToolDispatcher(tools);
}

/// Keep the complete tool envelope within the AG-UI transport budget.
AgentToolResult buildRuleEvidenceToolResult(
  List<Map<String, Object?>> candidates,
) {
  final matches = <Map<String, Object?>>[];
  final result = AgentToolResult.success(
    'rule_evidence',
    data: {'matches': matches},
  );
  for (final candidate in candidates) {
    matches.add(candidate);
    if (utf8.encode(jsonEncode(result.toJson())).length > 72 * 1024) {
      matches.removeLast();
    }
  }
  return matches.isEmpty
      ? const AgentToolResult.failure('no_rule_evidence')
      : result;
}
