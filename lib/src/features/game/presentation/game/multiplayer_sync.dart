part of '../spirit_world_game.dart';

/// 🤝 One city for everyone (multiplayer, host model): once a second the
/// founder sends what changed around the guests – ground, people,
/// buildings, the city's progress – and each guest sends what it changed
/// itself. The founder takes a guest's changes only near that guest.
///
/// A guest does not run the city's days: the founder's city lives, the
/// guests see it.
extension GameWorldSync on SpiritWorldGame {
  static const double syncInterval = 1.0;

  /// Chunks around a pastor that are kept in step.
  static const int reach = 3;

  static const double _chunkPx = CityChunk.chunkSize * CellComponent.cellSize;

  // ── Remembering ───────────────────────────────────────────────────────────

  NpcSnap _npcSnap(NPCModel m) => (
        faith: m.faith,
        conv: m.interactionCount,
        converted: m.isConverted,
        possessed: m.possessed,
        delivered: m.delivered,
      );

  BuildingSnap _buildingSnap(BuildingModel b) =>
      (faith: b.faith, conv: b.interactionCount, found: b.findCollected);

  void _rememberCells(MpShadow sh, CityChunk chunk) {
    for (final cell in chunk.cells.values) {
      final k = MpShadow.cellKey(cell.x, cell.y);
      sh.cells[k] = cell.spiritualState;
      if (cell.hasResiduum) sh.residuum.add(k);
    }
  }

  /// A chunk just got its people: remembered as generated and saved, so
  /// only later changes count (called by the chunk manager).
  void mpRemember(CityChunk chunk, Iterable<NPCModel> npcs) {
    final sh = mpShadow;
    if (sh == null) return;
    _rememberCells(sh, chunk);
    for (final m in npcs) {
      sh.npcs[m.id] = _npcSnap(m);
    }
  }

  /// Joining or opening: everything loaded so far is the common start.
  void mpRememberAll() {
    final sh = mpShadow = MpShadow();
    for (final chunk in grid.getLoadedChunks()) {
      _rememberCells(sh, chunk);
    }
    for (final c in chunkManager.allActiveNPCs) {
      sh.npcs[c.model.id] = _npcSnap(c.model);
    }
    for (final c in chunkManager.allActiveBuildings) {
      sh.buildings[c.buildingModel.buildingId] = _buildingSnap(c.buildingModel);
    }
    sh.city = isGuest ? jsonEncode(_citySets()) : jsonEncode(_cityJson());
  }

  // ── Where ─────────────────────────────────────────────────────────────────

  Set<(int, int)> _chunksNear(Iterable<Vector2> centres) => {
        for (final c in centres)
          for (var dx = -reach; dx <= reach; dx++)
            for (var dy = -reach; dy <= reach; dy++)
              ((c.x / _chunkPx).floor() + dx, (c.y / _chunkPx).floor() + dy),
      };

  bool _near(Vector2 p, Iterable<Vector2> centres) {
    const r = (reach + 1) * _chunkPx;
    return centres.any((c) => (c.x - p.x).abs() <= r && (c.y - p.y).abs() <= r);
  }

  bool _cellNear(int x, int y, Vector2 centre) {
    const r = (reach + 1) * _chunkPx;
    return ((x + 0.5) * CellComponent.cellSize - centre.x).abs() <= r &&
        ((y + 0.5) * CellComponent.cellSize - centre.y).abs() <= r;
  }

  // ── The city's progress ───────────────────────────────────────────────────

  /// What only grows: awakened, celebrated, all-Christian neighbourhoods,
  /// the whole city prayed free.
  Map<String, dynamic> _citySets() => {
        'aw': progress.awakenedQuarters.toList()..sort(),
        'ce': progress.celebratedQuarters.toList()..sort(),
        'ch': progress.christianQuarters.toList()..sort(),
        'pf': progress.cityPrayedFree,
      };

  Map<String, dynamic> _cityJson() => {..._citySets(), 'church': progress.church.toJson()};

  /// Adds [m]'s neighbourhoods – they are never taken away.
  void _mergeCitySets(Map<String, dynamic> m) {
    List<String> keys(String k) => [for (final e in (m[k] as List?) ?? const []) '$e'];
    progress.awakenedQuarters.addAll(keys('aw'));
    progress.celebratedQuarters.addAll(keys('ce'));
    progress.christianQuarters.addAll(keys('ch'));
    if (m['pf'] == true) progress.cityPrayedFree = true;
    missionService.stage = progress.awakenedQuarters.length;
  }

  // ── Founder → guests ──────────────────────────────────────────────────────

  /// What changed around [centres] since the last time (absolute values),
  /// or null.
  Map<String, dynamic>? mpCollectSync(Iterable<Vector2> centres) {
    final sh = mpShadow;
    if (sh == null) return null;
    final near = _chunksNear(centres);
    final cells = <int>[];
    for (final chunk in grid.getLoadedChunks()) {
      if (!near.contains((chunk.chunkX, chunk.chunkY))) continue;
      for (final cell in chunk.cells.values) {
        final k = MpShadow.cellKey(cell.x, cell.y);
        final s = cell.spiritualState, r = cell.hasResiduum;
        final old = sh.cells[k];
        if (old == null) {
          sh.cells[k] = s;
          if (r) sh.residuum.add(k);
          continue;
        }
        // Small steps add up until they are worth sending.
        if ((s - old).abs() < MpShadow.cellStep && r == sh.residuum.contains(k)) continue;
        sh.cells[k] = s;
        r ? sh.residuum.add(k) : sh.residuum.remove(k);
        cells.addAll([cell.x, cell.y, (s * 1000).round(), r ? 1 : 0]);
      }
    }
    final npcs = <String, List<num>>{};
    for (final c in chunkManager.allActiveNPCs) {
      if (!_near(c.position, centres)) continue;
      final m = c.model, now = _npcSnap(m), old = sh.npcs[m.id];
      if (old != null &&
          (now.faith - old.faith).abs() < MpShadow.faithStep &&
          now.conv == old.conv &&
          now.converted == old.converted &&
          now.possessed == old.possessed &&
          now.delivered == old.delivered) {
        continue;
      }
      sh.npcs[m.id] = now;
      if (old == null) continue;
      npcs[m.id] = [_r1(now.faith), now.conv, _b(now.converted), _b(now.possessed), _b(now.delivered)];
    }
    final buildings = <String, List<num>>{};
    for (final c in chunkManager.allActiveBuildings) {
      if (!_near(c.position, centres)) continue;
      final b = c.buildingModel, now = _buildingSnap(b), old = sh.buildings[b.buildingId];
      if (old == null) {
        sh.buildings[b.buildingId] = now;
        continue;
      }
      if (old == now) continue;
      sh.buildings[b.buildingId] = now;
      buildings[b.buildingId] = [_r1(now.faith), now.conv, _b(now.found)];
    }
    final city = _cityJson(), code = jsonEncode(city);
    final cityChanged = code != sh.city;
    sh.city = code;
    if (cells.isEmpty && npcs.isEmpty && buildings.isEmpty && !cityChanged) return null;
    return {
      't': 'sync',
      if (cells.isNotEmpty) 'c': cells,
      if (npcs.isNotEmpty) 'n': npcs,
      if (buildings.isNotEmpty) 'b': buildings,
      if (cityChanged) 'city': city,
    };
  }

  /// A guest takes the founder's values – also for parts it has not
  /// generated yet (they come in as saved).
  void mpApplySync(Map<String, dynamic> m) {
    final sh = mpShadow;
    if (sh == null) return;
    final cells = (m['c'] as List?)?.cast<num>() ?? const [];
    for (var i = 0; i + 3 < cells.length; i += 4) {
      final x = cells[i].toInt(), y = cells[i + 1].toInt();
      final s = cells[i + 2] / 1000, r = cells[i + 3] == 1;
      final k = MpShadow.cellKey(x, y);
      final cell = grid.getCell(x, y);
      if (cell != null) {
        cell.spiritualState = s;
        cell.hasResiduum = r;
      } else {
        (_savedCellStates ??= {})['$x,$y'] = {'s': s, if (r) 'r': true};
      }
      sh.cells[k] = s;
      r ? sh.residuum.add(k) : sh.residuum.remove(k);
    }
    final npcs = (m['n'] as Map?)?.cast<String, dynamic>() ?? const {};
    if (npcs.isNotEmpty) {
      final byId = {for (final c in chunkManager.allActiveNPCs) c.model.id: c.model};
      npcs.forEach((id, raw) {
        final v = (raw as List).cast<num>();
        final faith = v[0].toDouble(), conv = v[1].toInt();
        final converted = v[2] == 1, possessed = v[3] == 1, delivered = v[4] == 1;
        final npc = byId[id];
        if (npc == null) {
          (_savedNPCStates ??= {})[id] = {
            ...?_savedNPCStates?[id],
            'faith': faith,
            'conv': conv,
            'converted': converted,
            'possessed': possessed,
            'delivered': delivered,
          };
          return;
        }
        npc
          ..faith = faith
          ..interactionCount = conv
          ..possessed = possessed
          ..delivered = delivered;
        if (converted && !npc.isConverted) {
          npc.isConverted = true;
          npc.unlockChristPhaseIfConverted();
        }
        sh.npcs[id] = _npcSnap(npc);
      });
    }
    final buildings = (m['b'] as Map?)?.cast<String, dynamic>() ?? const {};
    buildings.forEach((id, raw) {
      final v = (raw as List).cast<num>();
      final b = chunkManager.getBuildingModel(id);
      if (b == null) {
        (_savedBuildingStates ??= {})[id] = {
          ...?_savedBuildingStates?[id],
          'faith': v[0].toDouble(),
          'conv': v[1].toInt(),
          'found': v[2] == 1,
        };
        return;
      }
      b
        ..faith = v[0].toDouble()
        ..interactionCount = v[1].toInt()
        ..findCollected = v[2] == 1;
      sh.buildings[id] = _buildingSnap(b);
    });
    final city = m['city'];
    if (city is Map) {
      final c = city.cast<String, dynamic>();
      _mergeCitySets(c);
      progress.church.loadFromJson(c['church']);
      sh.city = jsonEncode(_citySets());
    }
  }

  // ── Guest → founder ───────────────────────────────────────────────────────

  /// What this guest changed itself since the last time (differences), or
  /// null.
  Map<String, dynamic>? mpCollectActs() {
    final sh = mpShadow;
    if (sh == null) return null;
    final near = _chunksNear([player.position]);
    final cells = <int>[];
    for (final chunk in grid.getLoadedChunks()) {
      if (!near.contains((chunk.chunkX, chunk.chunkY))) continue;
      for (final cell in chunk.cells.values) {
        final k = MpShadow.cellKey(cell.x, cell.y);
        final s = cell.spiritualState, r = cell.hasResiduum;
        final old = sh.cells[k];
        if (old == null) {
          sh.cells[k] = s;
          if (r) sh.residuum.add(k);
          continue;
        }
        final d = ((s - old) * 1000).round();
        final rChanged = r != sh.residuum.contains(k);
        if (d.abs() < 5 && !rChanged) continue;
        sh.cells[k] = old + d / 1000;
        r ? sh.residuum.add(k) : sh.residuum.remove(k);
        cells.addAll([cell.x, cell.y, d, r ? 1 : 0]);
      }
    }
    final npcs = <String, List<num>>{};
    for (final c in chunkManager.allActiveNPCs) {
      if (!_near(c.position, [player.position])) continue;
      final m = c.model, now = _npcSnap(m), old = sh.npcs[m.id];
      if (old == null) {
        sh.npcs[m.id] = now;
        continue;
      }
      final d = _r1(now.faith - old.faith);
      if (d.abs() < MpShadow.faithStep &&
          now.conv == old.conv &&
          now.converted == old.converted &&
          now.possessed == old.possessed &&
          now.delivered == old.delivered) {
        continue;
      }
      sh.npcs[m.id] = (
        faith: old.faith + d,
        conv: now.conv,
        converted: now.converted,
        possessed: now.possessed,
        delivered: now.delivered,
      );
      npcs[m.id] = [d, now.conv - old.conv, _b(now.converted), _b(now.possessed), _b(now.delivered)];
    }
    final buildings = <String, List<num>>{};
    for (final c in chunkManager.allActiveBuildings) {
      if (!_near(c.position, [player.position])) continue;
      final b = c.buildingModel, now = _buildingSnap(b), old = sh.buildings[b.buildingId];
      sh.buildings[b.buildingId] = now;
      if (old == null || old == now) continue;
      buildings[b.buildingId] = [_r1(now.faith - old.faith), now.conv - old.conv, _b(now.found)];
    }
    final sets = _citySets(), code = jsonEncode(sets);
    final cityChanged = code != sh.city;
    sh.city = code;
    if (cells.isEmpty && npcs.isEmpty && buildings.isEmpty && !cityChanged) return null;
    return {
      't': 'acts',
      if (cells.isNotEmpty) 'c': cells,
      if (npcs.isNotEmpty) 'n': npcs,
      if (buildings.isNotEmpty) 'b': buildings,
      if (cityChanged) 'city': sets,
    };
  }

  /// The founder takes a guest's changes – only near where that guest is
  /// (a rough check; the founder's city stays the authority).
  void mpApplyActs(Vector2 at, Map<String, dynamic> m) {
    final cells = (m['c'] as List?)?.cast<num>() ?? const [];
    for (var i = 0; i + 3 < cells.length; i += 4) {
      final x = cells[i].toInt(), y = cells[i + 1].toInt();
      if (!_cellNear(x, y, at)) continue;
      final cell = grid.getCell(x, y);
      if (cell == null) continue;
      cell.spiritualState = (cell.spiritualState + cells[i + 2] / 1000).clamp(-1.0, 1.0);
      cell.hasResiduum = cells[i + 3] == 1;
    }
    final npcs = (m['n'] as Map?)?.cast<String, dynamic>() ?? const {};
    if (npcs.isNotEmpty) {
      final byId = {for (final c in chunkManager.allActiveNPCs) c.model.id: c};
      npcs.forEach((id, raw) {
        final c = byId[id];
        if (c == null || !_near(c.position, [at])) return;
        final v = (raw as List).cast<num>();
        final npc = c.model;
        npc.faith = (npc.faith + v[0]).clamp(-100.0, 100.0);
        npc.interactionCount = max(0, npc.interactionCount + v[1].toInt());
        // Only forward: come to faith, set free, delivered.
        if (v[2] == 1 && !npc.isConverted) {
          npc.isConverted = true;
          npc.unlockChristPhaseIfConverted();
          progress.church.join(npc);
        }
        if (v[3] == 0) npc.possessed = false;
        if (v[4] == 1) npc.delivered = true;
      });
    }
    final buildings = (m['b'] as Map?)?.cast<String, dynamic>() ?? const {};
    if (buildings.isNotEmpty) {
      final byId = {for (final c in chunkManager.allActiveBuildings) c.buildingModel.buildingId: c};
      buildings.forEach((id, raw) {
        final c = byId[id];
        if (c == null || !_near(c.position, [at])) return;
        final v = (raw as List).cast<num>();
        final b = c.buildingModel;
        b.faith = (b.faith + v[0]).clamp(-100.0, 100.0);
        b.interactionCount = max(0, b.interactionCount + v[1].toInt());
        if (v[2] == 1) b.findCollected = true;
      });
    }
    final city = m['city'];
    if (city is Map) _mergeCitySets(city.cast<String, dynamic>());
  }

  // ── The beat ──────────────────────────────────────────────────────────────

  /// Once a second while connected.
  void _mpSyncBeat(MpLink link) {
    if (link.isHost) {
      if (remotePastors.isEmpty) return;
      final at = [for (final r in remotePastors.values) r.target];
      for (final p in at) {
        chunkManager.keepAround(p);
      }
      final msg = mpCollectSync(at);
      if (msg != null) link.send(msg);
    } else {
      _mpSendActs(link);
    }
  }

  void _mpSendActs(MpLink link) {
    final msg = mpCollectActs();
    if (msg != null) link.send(msg);
  }

  static double _r1(double v) => (v * 10).round() / 10;
  static int _b(bool v) => v ? 1 : 0;
}
