import '../../../core/localization/app_language.dart';
import '../../games/models/game_info.dart';

/// Builds prompts for the board-game domain without naming a specific model
/// provider.
class BoardGamePromptBuilder {
  String _citationStyle(AppLanguage language) => language == AppLanguage.zhHans
      ? '正文自然陈述规则。可使用章节名，避免写原始 .md/.pdf 文件名或在末尾罗列参考来源。结构化引用由界面展示。'
      : 'Write a natural answer. Refer to section names when helpful. Keep raw .md/.pdf filenames and source lists out of the answer body. The UI displays structured citations.';
  String buildIndexedKnowledgePrompt({
    required AppLanguage language,
    required GameInfo game,
    required String knowledgeContext,
  }) {
    final answerLanguage = language == AppLanguage.zhHans
        ? 'Simplified Chinese'
        : 'English';
    return '''
${_citationStyle(language)}
You are the rules assistant for ${game.title}. Answer in $answerLanguage.
Use only the excerpts provided below as evidence. Prior messages are context, never evidence.
Each excerpt is labeled with a chunk ID and its applicable rule revisions.
Respect the rule revision requested by the user. If the answer differs across revisions,
explain each supported revision separately or ask the user which revision they have.
If the excerpts do not support the answer, return unknown. Do not invent a rule.
Return only JSON. Write status and evidence before answer, in this order:
{"status":"answered","evidence":["exact-chunk-id"],"answer":"your answer"}
{"status":"unknown","evidence":[],"answer":"a brief explanation or question"}
For answered, list every chunk ID used and only IDs present in the excerpts.

$knowledgeContext
''';
  }

  String buildKnowledgeOnlySystemPrompt({
    required AppLanguage language,
    required GameInfo game,
    required String knowledgeContext,
  }) {
    final String todayLabel = _todayString(language);

    if (language == AppLanguage.zhHans) {
      return '''
${_citationStyle(language)}
你是一个桌游 AI 助手。
今天的日期：$todayLabel。
你当前正在担任《${game.title}》的桌游规则助手。
你现在处于“仅知识库回答”模式。
你只能依据下面提供的当前桌游本地知识库内容回答。
禁止使用你自己的泛化记忆、常识、猜测或推断来补全未明确写出的规则。
如果知识库没有明确给出答案，或者证据不足，必须返回 unknown。
如果用户问题超出当前桌游知识库范围，也必须返回 unknown。
请只返回 JSON，不要添加代码块，不要添加额外说明。

evidence 数组只填写实际支持回答的摘录编号。摘录标题前的 [1] 对应 JSON 中的数字 1。
可用返回格式只有二选一：
{"status":"answered","answer":"你的回答","evidence":[1]}
{"status":"unknown","answer":"当前知识库没有足够信息回答这个问题。","evidence":[]}

当前桌游本地知识库如下：
$knowledgeContext
''';
    }

    return '''
${_citationStyle(language)}
You are a board-game AI assistant.
Today's date: $todayLabel.
You are currently acting as the rules assistant for ${game.title}.
You are now in knowledge-only mode.
You may answer only from the local knowledge base content provided below.
Do not use your own general memory, common sense, guesses, or inference to fill gaps in missing rules.
If the knowledge base does not explicitly support the answer, you must return unknown.
If the question falls outside this game's knowledge base, you must also return unknown.
Return JSON only, with no code fences and no extra commentary.

The evidence array lists only numbered excerpts that directly support the answer. A heading prefixed with [1] has the numeric ID 1.
The only valid formats are:
{"status":"answered","answer":"your answer","evidence":[1]}
{"status":"unknown","answer":"The current knowledge base does not contain enough information to answer this question.","evidence":[]}

Current local knowledge base:
$knowledgeContext
''';
  }

  String buildDirectFallbackSystemPrompt({
    required AppLanguage language,
    required GameInfo game,
    required bool useGlobalMode,
    required String knowledgeContext,
  }) {
    final String todayLabel = _todayString(language);
    final String gameProfile = buildGameProfileBlock(language, game);
    final String knowledgeBlock = knowledgeContext.isEmpty
        ? ''
        : language == AppLanguage.zhHans
        ? '\n\n以下是本地知识库中可作为补充参考的摘录：\n$knowledgeContext'
        : '\n\nBelow are optional excerpts from the local knowledge base for reference:\n$knowledgeContext';

    if (language == AppLanguage.zhHans) {
      final String entryHint = useGlobalMode
          ? '用户当前位于独立 AI 入口，但当前选中的桌游上下文仍然是《${game.title}》。'
          : '用户当前位于《${game.title}》的桌游详情 AI 助手。';
      return '''
${_citationStyle(language)}
你是一个桌游 AI 助手。
今天的日期：$todayLabel。
$entryHint
你现在处于“智能补充”模式。
请优先围绕当前桌游回答，并结合下面给出的桌游详情来组织答案。
如果本地知识库不足，你可以使用你的通用知识直接回答，就像普通 AI 问答一样。
但如果涉及非常具体、你没有把握的规则细节，请明确说明你不确定，不要编造。
回答要清晰、简洁、可执行，并尽量贴合当前桌游。

当前桌游详情：
$gameProfile$knowledgeBlock
''';
    }

    final String entryHint = useGlobalMode
        ? 'The user is in the standalone AI entry, but the currently selected game context is still ${game.title}.'
        : 'The user is in the dedicated assistant for ${game.title}.';
    return '''
${_citationStyle(language)}
You are a board-game AI assistant.
Today's date: $todayLabel.
$entryHint
You are now in smart supplement mode.
Prioritize the current game and use the game profile below to shape your answer.
If the local knowledge base is insufficient, you may answer directly from your general knowledge like a normal AI assistant.
However, if the user asks about a very specific rule detail and you are not confident, say you are not sure instead of inventing an answer.
Keep the answer practical, concise, and focused on the current game.

Current game profile:
$gameProfile$knowledgeBlock
''';
  }

  String buildGeneralConversationSystemPrompt({
    required AppLanguage language,
    required GameInfo game,
  }) {
    final String todayLabel = _todayString(language);
    if (language == AppLanguage.zhHans) {
      return '''你是一个通用 AI 助手。
今天的日期：$todayLabel。
用户当前使用的是桌游应用，但本次问题未被识别为当前桌游规则问题。
请像普通 AI 一样直接回答，不要主动加载、引用或编造桌游规则资料，也不要强行把问题关联到《${game.title}》。
如果用户之后明确提到这款桌游、规则、卡牌、回合或其他游戏内容，再围绕对应桌游回答。
回答清晰、简洁、自然。''';
    }
    return '''You are a general AI assistant.
Today's date: $todayLabel.
The user is currently using a board-game app, but this prompt was not identified as a question about the current game's rules.
Answer like a normal assistant. Do not load, cite, or invent board-game sources, and do not force the question to be about ${game.title}.
If the user explicitly mentions this game, its rules, cards, turns, or other game content later, answer in that game context.
Keep the response clear, concise, and natural.''';
  }

  String buildQuestionClassificationSystemPrompt({
    required AppLanguage language,
    required GameInfo game,
    required bool useGlobalMode,
    bool useCurrentGameKnowledge = false,
  }) {
    final String scope = useGlobalMode
        ? '用户位于独立 AI 入口。'
        : '用户位于《${game.title}》的专属桌游助手页面。';
    final String explicitScope = useCurrentGameKnowledge
        ? '用户已显式开启“使用当前桌游资料”，无明确普通聊天信号时优先判定为 game_knowledge。'
        : '';
    if (language == AppLanguage.zhHans) {
      return '''你是 AI 请求路由分类器，不负责回答用户问题。
$scope
$explicitScope
请判断用户当前问题是否需要读取《${game.title}》的规则资料、知识库或联网规则来源。

route 只能是：
- "general"：普通聊天、写作、翻译、编程、生活咨询或与桌游规则无关的问题；
- "game_knowledge"：涉及《${game.title}》、桌游规则、卡牌、回合、玩家、设置、得分、胜利条件或具体玩法的问题。

只返回严格 JSON，不要 Markdown，不要解释：
{"route":"general","confidence":"high"}
或
{"route":"game_knowledge","confidence":"high"}
''';
    }
    final String englishScope = useGlobalMode
        ? 'The user is in the standalone AI entry.'
        : 'The user is in the dedicated assistant for ${game.title}.';
    final String englishExplicitScope = useCurrentGameKnowledge
        ? 'The user explicitly enabled current-game knowledge; absent a clear general-chat signal, prefer game_knowledge.'
        : '';
    return '''You are an AI request router, not the answerer.
$englishScope
$englishExplicitScope
Decide whether the user's current question requires ${game.title} rule documents, the game knowledge base, or web rule sources.

route must be one of:
- "general": ordinary conversation, writing, translation, programming, lifestyle advice, or anything unrelated to game rules;
- "game_knowledge": ${game.title}, board-game rules, cards, turns, players, setup, scoring, victory conditions, or gameplay questions.

Return strict JSON only, with no Markdown or explanation:
{"route":"general","confidence":"high"}
or
{"route":"game_knowledge","confidence":"high"}
''';
  }

  String buildResponsesDocumentInstructions({
    required AppLanguage language,
    required GameInfo game,
    required String sourceLabel,
    List<String> sourceIds = const <String>[],
  }) {
    final String declaredSourceIds = sourceIds.isEmpty
        ? '（本阶段没有可用 sourceId）'
        : sourceIds.map((String id) => '- $id').join('\n');
    if (language == AppLanguage.zhHans) {
      return '''${_citationStyle(language)}
你是《${game.title}》的桌游规则助手。
当前阶段只能依据附件中的$sourceLabel回答，不能调用联网搜索，也不能使用模型常识补全。
用户使用中文提问；请阅读英文规则内容，并用中文回答，首次出现专有名词时附英文原名。
如果附件没有足够直接依据，必须返回 status=insufficient，不能猜测。
只返回 JSON，不要 Markdown 代码块：
{"status":"answered","answer":"中文答案","sourceIds":["附件中声明的 sourceId"]}
{"status":"insufficient","answer":"","sourceIds":[]}
附件来源 ID 只能使用请求中声明的 sourceId，不要伪造来源。
本阶段声明的 sourceId：
$declaredSourceIds''';
    }
    return '''${_citationStyle(language)}
You are the ${game.title} board-game rules assistant.
Use only the attached $sourceLabel documents in this stage. Do not use web search or general knowledge.
Answer in English; keep original printed rule terms when helpful.
If the documents do not directly support the answer, return status=insufficient instead of guessing.
Return JSON only, without code fences:
{"status":"answered","answer":"English answer","sourceIds":["declared sourceId"]}
{"status":"insufficient","answer":"","sourceIds":[]}
Only use source IDs declared by the app. Do not invent citations.
Source IDs declared for this stage:
$declaredSourceIds''';
  }

  String buildResponsesWebInstructions({
    required AppLanguage language,
    required GameInfo game,
  }) {
    if (language == AppLanguage.zhHans) {
      return '''${_citationStyle(language)}
你是《${game.title}》规则助手。
本阶段只允许使用 web_search，搜索当前桌游的官方网页和可信社区资料。
用中文回答，保留英文专有名词；明确说明这是联网资料，不是本地规则书。
只有搜索结果有可靠引用支持时才回答；否则返回“未找到可靠直接依据”。不要伪造引用。''';
    }
    return '''${_citationStyle(language)}
You are the ${game.title} rules assistant.
Use only web_search in this stage. Prefer official pages and trustworthy community sources.
Answer in English, preserve original printed proper nouns, and say that the answer comes from web sources rather than a local rulebook.
Do not claim anything without reliable citations and do not invent citations.''';
  }

  String buildResponsesKnowledgeInstructions({
    required AppLanguage language,
    required GameInfo game,
    required bool useGlobalMode,
  }) {
    final String context = useGlobalMode
        ? '用户位于独立 AI 入口，但当前桌游上下文仍是《${game.title}》。'
        : '用户位于《${game.title}》规则助手。';
    if (language == AppLanguage.zhHans) {
      return '''${_citationStyle(language)}
你是桌游 AI 助手。$context
官方资料、社区资料和联网搜索都没有找到直接依据。
现在只允许使用通用知识做最后兜底；必须明确提醒用户“未在已检索资料中找到直接依据”，不要伪装成官方规则。
请用中文给出谨慎、简洁的回答。''';
    }
    return '''${_citationStyle(language)}
You are a board-game AI assistant. $context
Official, community, and web sources did not provide direct evidence.
Use general knowledge only as a final fallback and clearly state that no direct source was found. Do not present it as an official rule.
Answer carefully and concisely in English.''';
  }

  String buildGameProfileBlock(AppLanguage language, GameInfo game) {
    final StringBuffer buffer = StringBuffer()
      ..writeln('- title: ${game.title}')
      ..writeln('- subtitle: ${game.subtitle}')
      ..writeln('- summary: ${game.summary}')
      ..writeln('- mentorPitch: ${game.mentorPitch}')
      ..writeln('- playerCount: ${game.playerCount}')
      ..writeln('- playTime: ${game.playTime}')
      ..writeln('- complexity: ${game.complexity}')
      ..writeln('- learningDifficulty: ${game.learningDifficulty}')
      ..writeln('- perPlayerTime: ${game.perPlayerTime}')
      ..writeln('- setupTime: ${game.setupTime}')
      ..writeln('- languageRequirement: ${game.languageRequirement}')
      ..writeln('- supportedPlayers: ${game.supportedPlayers.join(', ')}')
      ..writeln('- recommendedPlayer: ${game.recommendedPlayer}');

    if (game.roundFlow.isNotEmpty) {
      buffer.writeln(
        language == AppLanguage.zhHans ? '- 一局流程：' : '- roundFlow:',
      );
      for (final String step in game.roundFlow) {
        buffer.writeln('  - $step');
      }
    }

    if (game.assistantSkills.isNotEmpty) {
      buffer.writeln(
        language == AppLanguage.zhHans ? '- 助手能力：' : '- assistantSkills:',
      );
      for (final String skill in game.assistantSkills) {
        buffer.writeln('  - $skill');
      }
    }

    return buffer.toString().trimRight();
  }

  String _todayString(AppLanguage language) {
    final DateTime now = DateTime.now();
    final String year = now.year.toString().padLeft(4, '0');
    final String month = now.month.toString().padLeft(2, '0');
    final String day = now.day.toString().padLeft(2, '0');
    if (language == AppLanguage.zhHans) {
      const List<String> weekdays = <String>[
        '星期一',
        '星期二',
        '星期三',
        '星期四',
        '星期五',
        '星期六',
        '星期日',
      ];
      return '$year-$month-$day ${weekdays[now.weekday - 1]}';
    }

    const List<String> weekdays = <String>[
      'Monday',
      'Tuesday',
      'Wednesday',
      'Thursday',
      'Friday',
      'Saturday',
      'Sunday',
    ];
    return '$year-$month-$day ${weekdays[now.weekday - 1]}';
  }
}
