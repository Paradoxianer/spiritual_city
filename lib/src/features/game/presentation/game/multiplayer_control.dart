part of '../spirit_world_game.dart';

/// 🤝 Multiplayer (host model, docs/game_design/multiplayer.md): the
/// founder's game is the city; guests get it on joining and everyone sees
/// where the other pastors are and in which world.
extension GameMultiplayer on SpiritWorldGame {
  /// How often positions go out (seconds).
  static const double posInterval = 0.2;

  bool get isHosting => mp?.isHost ?? false;
  bool get isGuest => mp != null && !mp!.isHost;

  /// Opens this city for friends: returns the room code.
  Future<String> openCity(Uri relay) async {
    if (mp != null) return mp!.code;
    attachLink(await MpLink.host(relay));
    return mp!.code;
  }

  void attachLink(MpLink link) {
    mp = link;
    mpCode.value = link.code;
    mpRememberAll();
    _mpSub = link.messages.listen(_onMpMessage);
  }

  Future<void> leaveMultiplayer() async {
    final link = mp;
    if (link == null) return;
    mp = null;
    mpShadow = null;
    mpCode.value = null;
    await _mpSub?.cancel();
    _mpSub = null;
    for (final r in remotePastors.values) {
      r.removeFromParent();
    }
    remotePastors.clear();
    await link.close();
  }

  void _onMpMessage(Map<String, dynamic> m) {
    switch (m['t']) {
      case 'guest+':
        _sendSnapshot(m['id'] as int);
      case 'guest-':
        remotePastors.remove(m['id'])?.removeFromParent();
      case 'pos':
        final from = m['from'];
        if (from is int) _placeRemote(from, m);
      case 'pastors':
        final seen = <int>{};
        for (final p in (m['list'] as List).cast<Map<String, dynamic>>()) {
          final id = p['id'] as int;
          if (id == mp?.myId) continue;
          seen.add(id);
          _placeRemote(id, p);
        }
        remotePastors.keys.where((id) => !seen.contains(id)).toList().forEach((id) {
          remotePastors.remove(id)?.removeFromParent();
        });
      case 'sync':
        final link = mp;
        if (link == null || link.isHost) return;
        _mpSendActs(link); // own changes first, then the founder's values
        mpApplySync(m);
      case 'acts':
        final at = remotePastors[m['from']]?.target;
        if (at != null && isHosting) mpApplyActs(at, m);
      case 'closed':
        if (mp != null) {
          wakeupMessage.value = '🤝❌';
          Future.delayed(const Duration(seconds: 4), () => wakeupMessage.value = null);
          leaveMultiplayer();
        }
    }
  }

  void _placeRemote(int id, Map<String, dynamic> p) {
    final x = (p['x'] as num).toDouble(), y = (p['y'] as num).toDouble();
    final r = remotePastors.putIfAbsent(id, () {
      final c = RemotePastorComponent(id, Vector2(x, y));
      world.add(c);
      return c;
    });
    r.moveTo(x, y, spirit: p['w'] == true);
  }

  void _sendSnapshot(int guest) {
    mp?.send({
      't': 'snap',
      'to': guest,
      'save': {
        'difficulty': difficulty.index,
        'seed': seedManager.seed,
        'citySize': CityLayout.current.size.index,
        'state': MpSnapshot.forGuest(captureGameState()),
      },
    });
  }

  /// Called every frame while connected.
  void _mpTick(double dt) {
    final link = mp;
    if (link == null) return;
    _mpSyncTimer += dt;
    if (_mpSyncTimer >= GameWorldSync.syncInterval) {
      _mpSyncTimer = 0;
      _mpSyncBeat(link);
    }
    _mpTimer += dt;
    if (_mpTimer < posInterval) return;
    _mpTimer = 0;
    // Inside a building the pastor stands at its door.
    final me = player.position;
    if (link.isHost) {
      link.send({
        't': 'pastors',
        'list': [
          {'id': 0, 'x': me.x, 'y': me.y, 'w': isSpiritualWorld},
          for (final r in remotePastors.values)
            {'id': r.id, 'x': r.target.x, 'y': r.target.y, 'w': r.inSpirit},
        ],
      });
    } else {
      link.send({'t': 'pos', 'x': me.x, 'y': me.y, 'w': isSpiritualWorld});
    }
  }
}
