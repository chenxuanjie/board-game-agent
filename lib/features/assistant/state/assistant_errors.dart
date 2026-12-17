part of 'ai_run_provider.dart';

extension AssistantErrors on AiRunController {
  String _safeStatusError(Object error) {
    return AiErrorPresentation.from(error, language: language).message;
  }

  String _streamFailureReason(
    BoardGameAiStreamEvent event, {
    String? fallback,
  }) {
    final String value = (event.errorMessage ?? fallback ?? '').trim();
    if (value.isEmpty) {
      return language == AppLanguage.zhHans
          ? '服务暂时不可用'
          : 'The service is temporarily unavailable';
    }
    if (value.startsWith('模型不可用') ||
        value.startsWith('服务商暂时不可用') ||
        value.startsWith('网络请求超时') ||
        value.startsWith('网络连接不可用') ||
        value.startsWith('鉴权失败') ||
        value.startsWith('服务返回格式无法解析')) {
      return value;
    }
    return AiErrorPresentation.from(value, language: language).message;
  }

  int _runAttemptCount(_ChatGenerationState generation) {
    int attempts = 1;
    for (final AiRunEvent event in generation.runEvents) {
      final int reported = event.attempt ?? 0;
      if (reported > attempts) attempts = reported;
    }
    return attempts;
  }

  String _failureNotice(
    String base, {
    required String reason,
    required int attempts,
    List<String> progressLines = const <String>[],
    bool partialOutputRetained = false,
  }) {
    final String attemptText = language == AppLanguage.zhHans
        ? '尝试 $attempts 次'
        : 'Attempted $attempts time${attempts == 1 ? '' : 's'}';
    final String reasonText = language == AppLanguage.zhHans
        ? '失败原因：$reason'
        : 'Reason: $reason';
    final List<String> lines = <String>['$base\n$reasonText · $attemptText'];
    if (partialOutputRetained) {
      lines.add(
        language == AppLanguage.zhHans
            ? '已保留已生成的部分答案，可点击重试继续。'
            : 'The generated partial answer was kept. Retry to continue.',
      );
    }
    if (progressLines.isNotEmpty) {
      lines.add(
        '${language == AppLanguage.zhHans ? '已确认进度：' : 'Confirmed progress:'}\n'
        '${progressLines.join('\n')}',
      );
    }
    return lines.join('\n');
  }

  List<RuleCitation> _confirmedCitations(
    _ChatGenerationState generation, {
    AiRunResult? runResult,
    List<RuleCitation> existing = const <RuleCitation>[],
  }) {
    final List<AiStageResult> stageResults = <AiStageResult>[];
    if (runResult != null) {
      stageResults.addAll(runResult.stages);
    }
    if (stageResults.isEmpty) {
      for (final AiRunEvent event in generation.runEvents) {
        final AiStageResult? result = event.stageResult;
        if (event.type != AiRunEventType.stageCompleted || result == null) {
          continue;
        }
        stageResults.add(result);
      }
    }
    final Map<String, AiStageResult> latestByStage = <String, AiStageResult>{
      for (final AiStageResult result in stageResults) result.stageId: result,
    };
    final List<RuleCitation> out = <RuleCitation>[];
    final Set<String> seen = <String>{};
    void addCitation(RuleCitation c) {
      final String key =
          '${c.evidenceId ?? ''}|${c.sourceType}|${c.sourceId}|'
          '${c.resourceId ?? ''}|${c.page ?? ''}|${c.section ?? ''}|'
          '${c.url ?? ''}|${c.quote ?? ''}';
      if (seen.add(key)) out.add(c);
    }

    for (final RuleCitation c in existing) {
      addCitation(c);
    }
    for (final AiStageResult result in latestByStage.values) {
      for (final RuleCitation c in result.citations) {
        addCitation(c);
      }
    }
    return out.isEmpty
        ? const <RuleCitation>[]
        : List<RuleCitation>.unmodifiable(out);
  }

  /// Builds user-readable progress from validated stage results only.
  ///
  /// Raw JSON, tool arguments and partial structured output are intentionally
  /// excluded. This preserves useful work after a failed run without making
  /// an unvalidated intermediate response look like an answer. The summary
  /// line is followed by every validated source and citation detail so a
  /// failed run does not hide work that was already confirmed.
  List<String> _confirmedProgressLines(
    _ChatGenerationState generation, {
    AiRunResult? runResult,
  }) {
    final List<AiStageResult> stageResults = <AiStageResult>[];
    if (runResult != null) {
      stageResults.addAll(runResult.stages);
    }
    if (stageResults.isEmpty) {
      for (final AiRunEvent event in generation.runEvents) {
        final AiStageResult? result = event.stageResult;
        if (event.type != AiRunEventType.stageCompleted || result == null) {
          continue;
        }
        stageResults.add(result);
      }
    }

    final Map<String, AiStageResult> latestByStage = <String, AiStageResult>{
      for (final AiStageResult result in stageResults) result.stageId: result,
    };
    final List<String> lines = <String>[];
    final Set<String> seenStageSummaries = <String>{};
    void addSummary(String value) {
      final String normalized = value.trimRight();
      if (normalized.isNotEmpty && seenStageSummaries.add(normalized)) {
        lines.add(normalized);
      }
    }

    String citationKey(RuleCitation c, {required bool confirmed}) =>
        '${confirmed ? 1 : 0}|${c.sourceType}|${c.sourceId}|${c.resourceId}|'
        '${c.title}|${c.path}|${c.section}|${c.page}|${c.pageEnd}|'
        '${c.quote}|${c.url}';

    for (final AiStageResult result in latestByStage.values) {
      final String label = _progressStageLabel(result.stageId);
      final int inspected = result.inspectedSources.length;
      final int citations = result.citations.length;
      bool summaryMentionedInspected = false;
      switch (result.status) {
        case AiStageStatus.answered:
          addSummary(
            citations > 0
                ? language == AppLanguage.zhHans
                      ? '$label：已确认 $citations 条依据'
                      : '$label: $citations verified references'
                : language == AppLanguage.zhHans
                ? '$label：已得到阶段结果'
                : '$label: stage result confirmed',
          );
        case AiStageStatus.insufficient:
          summaryMentionedInspected = true;
          addSummary(
            language == AppLanguage.zhHans
                ? '$label：已检查 $inspected 份资料，未找到可直接引用的内容'
                : '$label: checked $inspected source(s), no directly citable result',
          );
        case AiStageStatus.unavailable:
          addSummary(
            language == AppLanguage.zhHans
                ? '$label：资料暂时不可用'
                : '$label: sources were temporarily unavailable',
          );
        case AiStageStatus.skipped:
          addSummary(
            language == AppLanguage.zhHans
                ? '$label：按当前知识范围跳过'
                : '$label: skipped by the active knowledge scope',
          );
        case AiStageStatus.failed:
        case AiStageStatus.incomplete:
        case AiStageStatus.cancelled:
          if (inspected == 0 && citations == 0) continue;
          if (citations == 0) summaryMentionedInspected = true;
          addSummary(
            citations > 0
                ? language == AppLanguage.zhHans
                      ? '$label：阶段未完成，但已确认 $citations 条依据'
                      : '$label: incomplete, but $citations references were verified'
                : language == AppLanguage.zhHans
                ? '$label：阶段未完成，但已保留 $inspected 份已检查资料'
                : '$label: incomplete, but $inspected inspected source(s) were kept',
          );
      }

      // Keep the compact stage summary, then expose every confirmed item.
      // These are already validated RuleCitation values, never raw provider
      // payloads or unparsed structured output. Deduplicate per citation item
      // so shared lines like the same page number are preserved across items.
      final bool canDescribeInspectedSources =
          result.status != AiStageStatus.unavailable &&
          result.status != AiStageStatus.skipped;
      final Set<String> seenStageCitations = <String>{};
      if (canDescribeInspectedSources && result.inspectedSources.isNotEmpty) {
        if (!summaryMentionedInspected) {
          addSummary(
            language == AppLanguage.zhHans
                ? '$label：已检查 ${result.inspectedSources.length} 份资料'
                : '$label: checked ${result.inspectedSources.length} source(s)',
          );
        }
        for (final RuleCitation citation in result.inspectedSources) {
          if (!seenStageCitations.add(
            citationKey(citation, confirmed: false),
          )) {
            continue;
          }
          for (final String detail in _confirmedCitationLines(
            citation,
            confirmed: false,
          )) {
            final String normalized = detail.trimRight();
            if (normalized.isNotEmpty) lines.add('  $normalized');
          }
        }
      }
      if (result.citations.isNotEmpty) {
        int displayIndex = 0;
        for (final RuleCitation citation in result.citations) {
          if (!seenStageCitations.add(citationKey(citation, confirmed: true))) {
            continue;
          }
          displayIndex++;
          final List<String> citationLines = _confirmedCitationLines(
            citation,
            confirmed: true,
            index: displayIndex,
          );
          for (final String detail in citationLines) {
            final String normalized = detail.trimRight();
            if (normalized.isNotEmpty) lines.add('  $normalized');
          }
        }
      }
    }
    return List<String>.unmodifiable(lines);
  }

  /// Formats only fields that were supplied by a validated [RuleCitation].
  ///
  /// A source can be inspected without becoming a citation, so both kinds of
  /// detail are retained. Missing title/page/section/quote fields are omitted
  /// rather than replaced with guessed values.
  List<String> _confirmedCitationLines(
    RuleCitation citation, {
    required bool confirmed,
    int? index,
  }) {
    final List<String> lines = <String>[];
    final String title = citation.title?.trim() ?? '';
    final String path = citation.path?.trim() ?? '';
    final String? label = title.isNotEmpty
        ? title
        : path.isNotEmpty
        ? path.substring(path.lastIndexOf(RegExp(r'[\\/]')) + 1)
        : null;
    final String prefix = confirmed
        ? language == AppLanguage.zhHans
              ? '已确认依据${index == null ? '' : ' $index'}'
              : 'Verified basis${index == null ? '' : ' $index'}'
        : language == AppLanguage.zhHans
        ? '已检查资料'
        : 'Inspected source';
    if (label != null && label.isNotEmpty) {
      lines.add('$prefix：$label');
    } else {
      // A source ID is an internal join key, not a user-facing citation.
      // Keep the confirmed item visible without leaking that identifier.
      lines.add(prefix);
    }
    final String section = citation.section?.trim() ?? '';
    if (section.isNotEmpty) {
      lines.add(
        language == AppLanguage.zhHans ? '章节：$section' : 'Section: $section',
      );
    }
    if (citation.page != null) {
      lines.add(
        language == AppLanguage.zhHans
            ? '页码：第 ${citation.page} 页'
            : 'Page: ${citation.page}',
      );
    }
    final String quote = citation.quote?.trim() ?? '';
    if (quote.isNotEmpty) {
      lines.add(language == AppLanguage.zhHans ? '引用：$quote' : 'Quote: $quote');
    }
    final Uri? uri = Uri.tryParse(citation.url?.trim() ?? '');
    if (uri != null && uri.host.isNotEmpty) {
      lines.add(
        language == AppLanguage.zhHans
            ? '来源：${uri.host}'
            : 'Domain: ${uri.host}',
      );
    }
    return lines;
  }

  String _progressStageLabel(String stageId) => switch (stageId) {
    'official' => language == AppLanguage.zhHans ? '官方资料' : 'Official sources',
    'community' =>
      language == AppLanguage.zhHans ? '社区资料' : 'Community sources',
    'web' => language == AppLanguage.zhHans ? '联网搜索' : 'Web search',
    'general' ||
    'fallback' ||
    'answering' => language == AppLanguage.zhHans ? '回答整理' : 'Answer drafting',
    _ => language == AppLanguage.zhHans ? '阶段 $stageId' : 'Stage $stageId',
  };
}
