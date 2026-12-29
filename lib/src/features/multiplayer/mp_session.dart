import 'dart:async';

import '../menu/domain/models/city_size.dart';
import '../menu/domain/models/difficulty.dart';
import '../menu/domain/models/game_save.dart';
import 'mp_link.dart';

/// 🤝 Joining a shared city: connect, receive the city, start the game.
abstract final class MpSession {
  /// A guest's link, handed from the join dialog to the game it starts.
  static MpLink? pending;

  /// Default relay while it only runs on the developer's computer.
  static const String defaultRelay = 'ws://localhost:8787';

  /// Joins [code] and waits for the host's city. The returned save is not
  /// stored – a guest's game lives in the host's city.
  static Future<GameSave> join(Uri relay, String code) async {
    final link = await MpLink.join(relay, code);
    try {
      final snap = await link.messages
          .firstWhere((m) => m['t'] == 'snap' || m['t'] == 'closed')
          .timeout(const Duration(seconds: 30));
      if (snap['t'] != 'snap') throw MpException('closed');
      final save = (snap['save'] as Map).cast<String, dynamic>();
      pending = link;
      return GameSave(
        id: 'mp_${link.code}_${link.myId}',
        name: '🤝 ${link.code}',
        createdAt: DateTime.now(),
        difficulty: Difficulty.values[save['difficulty'] as int],
        seed: save['seed'] as int,
        citySize: CitySize.values[save['citySize'] as int],
        gameState: (save['state'] as Map).cast<String, dynamic>(),
      );
    } catch (_) {
      await link.close();
      rethrow;
    }
  }

  /// Takes the pending link (once).
  static MpLink? take() {
    final l = pending;
    pending = null;
    return l;
  }
}
