import 'package:flutter/material.dart';

/// One curated category in the lightweight high-frequency emoji catalog.
class CommunityEmojiCategory {
  const CommunityEmojiCategory({
    required this.id,
    required this.label,
    required this.icon,
    required this.emojis,
  });

  final String id;
  final String label;
  final IconData icon;
  final List<String> emojis;
}

/// Curated ~200 high-frequency board-game & community Unicode emojis.
/// Every glyph in this list is 100% covered by the Web subset font
/// `web/fonts/BoardEmoji.ttf` so Flutter Web CanvasKit never renders tofu `☒`.
class CommunityEmojiCatalog {
  const CommunityEmojiCatalog._();

  /// Eight ultra-frequent emojis shown in the Xiaohongshu-style mobile dock strip.
  static const List<String> quickRow = <String>[
    '😂',
    '👍',
    '🔥',
    '😍',
    '🤔',
    '😭',
    '👏',
    '🎉',
  ];

  static const List<CommunityEmojiCategory> categories = <CommunityEmojiCategory>[
    CommunityEmojiCategory(
      id: 'smileys',
      label: '表情',
      icon: Icons.sentiment_satisfied_alt_rounded,
      emojis: <String>[
        '😀', '😁', '😂', '🤣', '😃', '😄', '😅', '😆',
        '😉', '😊', '😋', '😎', '😍', '😘', '🥰', '😗',
        '🙂', '🤗', '🤩', '🤔', '🫡', '🤨', '😐', '😑',
        '😶', '🙄', '😏', '😣', '😥', '😮', '🤐', '😯',
        '😪', '😫', '🥱', '😴', '😌', '😛', '😜', '😝',
        '🤤', '😒', '😓', '😔', '😕', '🙃', '🫠', '🤑',
        '😲', '🙁', '😖', '😞', '😟', '😤', '😢', '😭',
        '😦', '😧', '😨', '😩', '🤯', '😬', '😰', '😱',
        '🥵', '🥶', '😳', '🤪', '😵', '😡', '😠', '🤬',
        '😷', '🤒', '🤕', '🤢', '🤮', '🤧', '😇', '🥳',
        '🥸', '🥺', '🥹', '🤠', '🤡', '🤥', '🤫', '🤭',
        '🫢', '🫣', '🧐', '🤓', '😈', '💀', '👻', '🤖',
      ],
    ),
    CommunityEmojiCategory(
      id: 'gestures',
      label: '手势',
      icon: Icons.thumb_up_alt_outlined,
      emojis: <String>[
        '👍', '👎', '🖕', '👏', '🙌', '🫶', '🤝', '🙏',
        '👌', '🤌', '🤏', '✌️', '🤞', '🫰', '🤟', '🤘',
        '🤙', '👈', '👉', '👆', '👇', '☝️', '👋', '🤚',
        '✋', '🖖', '💪', '✍️', '👀', '🧠', '❤️', '🧡',
        '💛', '💚', '💙', '💜', '🖤', '🤍', '💔', '❤️‍🔥',
        '💯', '💢', '💬', '💭', '💤', '💥', '💦', '💨',
      ],
    ),
    CommunityEmojiCategory(
      id: 'boardgames',
      label: '桌游',
      icon: Icons.casino_outlined,
      emojis: <String>[
        '🎲', '♟️', '🃏', '🀄', '🎴', '🧩', '🎯', '🎳',
        '🎮', '🕹️', '🏆', '🥇', '🥈', '🥉', '🎖️', '👑',
        '💎', '🪙', '💰', '💵', '⚔️', '🛡️', '🏹', '🪄',
        '🔮', '🏰', '🧭', '🗺️', '⏳', '⏰', '💡', '📈',
        '📉', '🔥', '⚡', '✨', '🌟', '🎉', '🎊', '🎈',
      ],
    ),
    CommunityEmojiCategory(
      id: 'animals',
      label: '动物',
      icon: Icons.pets_outlined,
      emojis: <String>[
        '🐶', '🐱', '🐭', '🐹', '🐰', '🦊', '🐻', '🐼',
        '🐨', '🐯', '🦁', '🐮', '🐷', '🐸', '🐵', '🙈',
        '🙉', '🙊', '🐔', '🐧', '🐦', '🦆', '🦉', '🦅',
        '🐺', '🦄', '🐝', '🦋', '🐢', '🐍', '🦖', '🐙',
        '🦈', '🐳', '🐬', '🐉',
      ],
    ),
    CommunityEmojiCategory(
      id: 'life',
      label: '生活',
      icon: Icons.local_cafe_outlined,
      emojis: <String>[
        '☕', '🧋', '🍵', '🍺', '🍻', '🥂', '🍷', '🍹',
        '🍕', '🍔', '🍟', '🌮', '🍜', '🍣', '🥟', '🍰',
        '🎂', '🍩', '🍪', '🍿', '🍫', '🍎', '🍓', '🍉',
        '🍑', '🍋', '🌸', '🌹', '🌻', '🍀', '🌵', '☀️',
        '🌙', '⭐', '🌈', '☁️', '🌧️', '❄️', '🎵', '🎁',
      ],
    ),
  ];

  static final List<String> all = List<String>.unmodifiable([
    for (final category in categories) ...category.emojis,
  ]);
}
