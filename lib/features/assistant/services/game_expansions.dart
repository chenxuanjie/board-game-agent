import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../games/models/game_info.dart';

typedef ExpansionSnapshot = ({int version, List<String> ids});

class GameExpansions {
  GameExpansions(this.game, String conversation)
    : session = sha256.convert(utf8.encode(conversation)).toString();

  final GameInfo game;
  final String session;
  String get _key => 'game_expansions.v1.$session.${game.id}';
  static Future<void> _writes = Future.value();

  Future<ExpansionSnapshot> load() async {
    final raw = await SharedPreferencesAsync().getString(_key);
    if (raw == null) return (version: 0, ids: <String>[]);
    final data = jsonDecode(raw) as Map;
    return (
      version: data['version'] as int,
      ids: List<String>.from(data['ids'] as List),
    );
  }

  List<String> resolve(Iterable<String> requested) {
    final all = {for (final item in game.expansions) item.id: item};
    final active = requested.toSet();
    final pending = active.toList();
    while (pending.isNotEmpty) {
      final item = all[pending.removeLast()];
      if (item == null) throw const FormatException('expansion_unavailable');
      if (item.defaultRuleset != null &&
          item.compatible.isNotEmpty &&
          !item.compatible.contains('all') &&
          !item.compatible.contains(item.defaultRuleset)) {
        throw const FormatException('expansion_ruleset_unavailable');
      }
      for (final dep in item.requires) {
        if (active.add(dep)) pending.add(dep);
      }
    }
    if (active.length > 16) throw const FormatException('expansion_limit');
    for (final id in active) {
      final item = all[id]!;
      for (final other in item.incompatible.where(active.contains)) {
        final refs = item.references[other] as List?;
        if (refs == null ||
            refs.any(
              (r) => r['scope'] == 'all' || r['scope'] == item.defaultRuleset,
            )) {
          throw FormatException('incompatible_expansions', [id, other]);
        }
      }
    }
    return active.toList()..sort();
  }

  Future<Map<String, dynamic>> save(
    Map<String, dynamic> args, {
    bool Function()? current,
  }) {
    final result = _writes
        .then((_) async {
          if (args['session_id'] != session ||
              args['edition_id'] != game.id ||
              args['enabled_expansion_ids'] is! List ||
              args['configuration_version'] is! int) {
            return <String, dynamic>{
              'status': 'failed',
              'code': 'invalid_configuration',
            };
          }
          final ids = resolve(
            List<String>.from(args['enabled_expansion_ids'] as List),
          );
          final before = await load();
          if (before.version != args['configuration_version'] ||
              current?.call() == false) {
            return <String, dynamic>{
              'status': 'failed',
              'code': 'stale_configuration',
            };
          }
          final version = before.version + 1;
          await SharedPreferencesAsync().setString(
            _key,
            jsonEncode({'version': version, 'ids': ids}),
          );
          return <String, dynamic>{
            'status': 'succeeded',
            'code': 'expansions_saved',
            'data': {
              'edition_id': game.id,
              'enabled_expansion_ids': ids,
              'configuration_version': version,
            },
          };
        })
        .catchError(
          (Object error) => <String, dynamic>{
            'status': 'failed',
            'code': error is FormatException ? error.message : 'save_failed',
          },
        );
    _writes = result.then<void>((_) {});
    return result;
  }
}
