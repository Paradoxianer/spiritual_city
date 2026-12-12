part of '../spirit_world_game.dart';

/// Neighbourhoods as stage goals (§3.3, #125): status for the HUD, the
/// 🏰 stronghold in the invisible world and the awakening.
/// The Salvation Army officer who congratulates on a neighbourhood prayed
/// free (playtest 2026-11-14): Kenney's bald figure in navy uniform with
/// the red-banded cap, docs/art/pastor_sprite/README.md.
const String officerFigure = 'assets/images/officer_front_16px.png';

extension GameQuarters on SpiritWorldGame {
  /// Not a Christian yet and among the last few of their neighbourhood
  /// ([Awakening.lastSeekers] or fewer left) – marked on both maps.
  bool isLastSeeker(NPCModel npc) {
    if (npc.isChristian) return false;
    const cs = CellComponent.cellSize;
    final q = Quarter.ofCell((npc.homePosition.x / cs).floor(), (npc.homePosition.y / cs).floor());
    return (openPeople[q.key] ?? Awakening.lastSeekers + 1) <= Awakening.lastSeekers;
  }

  /// The closest of the [isLastSeeker]s in the whole city (playtest
  /// 2026-12-12: everything green, four times through the city, and the
  /// last seven not found) – the minimap points to them.
  Vector2? get nearestLastSeeker {
    Vector2? best;
    var bestD = double.infinity;
    for (final c in chunkManager.allActiveNPCs) {
      if (!isLastSeeker(c.model)) continue;
      final d = c.position.distanceToSquared(player.position);
      if (d < bestD) {
        bestD = d;
        best = c.position;
      }
    }
    return best;
  }

  Quarter get currentQuarter => Quarter.ofCell(
        (player.position.x / CellComponent.cellSize).floor(),
        (player.position.y / CellComponent.cellSize).floor(),
      );

  /// Recomputes the status of the current neighbourhood from the people
  /// who live there (their home position) and keeps its stronghold present
  /// in the invisible world. Called about once a second.
  void _updateQuarter() {
    final q = currentQuarter;
    var people = 0;
    var christians = 0;
    for (final npc in chunkManager.allNPCModels) {
      final cx = (npc.homePosition.x / CellComponent.cellSize).floor();
      final cy = (npc.homePosition.y / CellComponent.cellSize).floor();
      if (!q.containsCell(cx, cy)) continue;
      people++;
      if (npc.isChristian) {
        christians++;
        // Christians from before the church existed join it (old saves).
        if (!progress.church.members.containsKey(npc.id)) progress.church.join(npc);
      }
    }
    final status = QuarterStatus(
      quarter: q,
      christians: christians,
      people: people,
      awakened: progress.awakenedQuarters.contains(q.key),
    );
    final before = quarterStatus.value;
    if (before != status) {
      // No permanent HUD line (playtest): only announce the moment the
      // neighbourhood's stronghold becomes attackable.
      if (before != null && before.quarter == q && !before.strongholdOpen &&
          status.strongholdOpen && !status.awakened) {
        _toast('🏘️✝️ ➡️ 🏰⚔️', 'strongholdOpen');
      }
      quarterStatus.value = status;
    }

    _checkCityQuarters();
    _checkCityPrayedFree();
    // Strongholds only in the city's neighbourhoods.
    if (isSpiritualWorld && CityLayout.current.containsQuarter(q)) _ensureStronghold(status);
    _updateCityProgress(q);
  }

  /// Liberated ground of [q] and of every known chunk – generated ones
  /// live, the rest from the save – plus all known people. Only the
  /// chunks of [q], new ones and a rotating few others are counted again
  /// per call; the rest keep their last tally.
  void _updateCityProgress(Quarter q) {
    final tallies = _chunkTallies ??= Liberation.savedByChunk(_savedCellStates ?? const {});
    final chunks = cityChunks;
    void count(CityChunk chunk) {
      if (chunk.cells.isEmpty) return;
      final key = chunk.id;
      tallies[key] = Liberation.ofStates(chunk.cells.values.map((c) => c.spiritualState));
      _liveTallied.add(key);
    }

    for (final chunk in chunks) {
      if (!_liveTallied.contains(chunk.id) ||
          Liberation.quarterOfChunk(chunk.chunkX, chunk.chunkY) == q) {
        count(chunk);
      }
    }
    if (chunks.isNotEmpty) {
      for (var i = 0; i < _tallyRefreshPerCall; i++) {
        count(chunks[_tallyCursor++ % chunks.length]);
      }
    }

    var quarter = Tally.zero;
    var city = Tally.zero;
    for (final e in tallies.entries) {
      final comma = e.key.indexOf(',');
      final cx = int.parse(e.key.substring(0, comma)), cy = int.parse(e.key.substring(comma + 1));
      if (CityLayout.current.containsChunk(cx, cy)) city += e.value;
    }
    const side = Quarter.chunksPerSide;
    for (var dy = 0; dy < side; dy++) {
      for (var dx = 0; dx < side; dx++) {
        quarter += tallies['${q.qx * side + dx},${q.qy * side + dy}'] ?? Tally.zero;
      }
    }
    final people = knownNpcCounts;
    cityProgress.value = CityProgress(
      quarterCells: quarter,
      cityCells: city,
      cityPeople: Tally(people.converted, people.total),
      spiritWorld: isSpiritualWorld,
    );
  }

  /// Generated chunks outside the current neighbourhood counted again per
  /// call – the whole city line catches up within a minute or so.
  static const int _tallyRefreshPerCall = 12;

  void _ensureStronghold(QuarterStatus status) {
    final forts = world.children.whereType<StrongholdComponent>().toList();
    for (final f in forts) {
      if (f.quarter != status.quarter) f.removeFromParent();
    }
    if (status.awakened) return;
    if (forts.any((f) => f.quarter == status.quarter)) return;
    world.add(StrongholdComponent(
      status.quarter,
      StrongholdComponent.centerOf(status.quarter),
      kind: strongholdKind(status.quarter),
    ));
  }

  /// The stronghold fell: the neighbourhood is awakened.
  void onStrongholdFallen(StrongholdComponent fort) {
    progress.awakenedQuarters.add(fort.quarter.key);
    missionService.stage = progress.awakenedQuarters.length;
    progress.addInsight(Awakening.insightReward);
    _brightenspiritualAreaAroundPosition(fort.position, radius: 22, amount: 0.6);
    dayStats.awakenings++;
    GameSound.play(Sfx.awakening, volume: 0.8);
    quarterStatus.value = null; // recomputed on the next tick
    _toast('🏰💥 ➡️ 🏘️🔥✝️', 'awakened');
  }

  /// Everyone who lives in a neighbourhood is a Christian – once all of
  /// its houses are known (every chunk generated or open water). Every
  /// quarter of the city, not only the pastor's: the last person may come
  /// to faith elsewhere, and a quarter in a lake is never walked into. A
  /// neighbourhood without people (park, water) counts too. Christians are
  /// never lost, so it stays.
  void _checkCityQuarters() {
    final open = [
      for (final q in CityLayout.current.quarters)
        if (!progress.christianQuarters.contains(q.key)) q,
    ];
    if (open.isEmpty) return;
    final people = <String, int>{};
    final christians = <String, int>{};
    for (final npc in chunkManager.allNPCModels) {
      final key = Quarter.ofCell((npc.homePosition.x / CellComponent.cellSize).floor(),
              (npc.homePosition.y / CellComponent.cellSize).floor())
          .key;
      people[key] = (people[key] ?? 0) + 1;
      if (npc.isChristian) christians[key] = (christians[key] ?? 0) + 1;
    }
    openPeople = {
      for (final q in open)
        if ((people[q.key] ?? 0) > (christians[q.key] ?? 0)) q.key: people[q.key]! - (christians[q.key] ?? 0),
    };
    Quarter? celebrate;
    for (final q in open) {
      final n = people[q.key] ?? 0;
      if ((christians[q.key] ?? 0) < n || !_quarterKnown(q)) continue;
      progress.christianQuarters.add(q.key);
      if (n > 0) celebrate = q;
    }
    _checkWinCondition();
    if (celebrate != null && !isWon.value) _celebrateChristianQuarter(celebrate, people[celebrate.key]!);
  }

  /// Every neighbourhood of the city prayed free: once, in the visible
  /// world, after any other celebration – also for older saves where it
  /// already was.
  void _checkCityPrayedFree() {
    if (progress.cityPrayedFree || isSpiritualWorld || quarterCelebration.value != null || isWon.value) return;
    final quarters = CityLayout.current.quarters;
    if (quarters.isEmpty || !quarters.every((q) => progress.celebratedQuarters.contains(q.key))) return;
    progress.cityPrayedFree = true;
    progress.addInsight(Awakening.cityInsightReward);
    GameSound.play(Sfx.awakening);
    final cells = cityProgress.value?.cityCells ?? Tally.zero;
    // Counted here: right after loading, cityProgress is not there yet.
    final known = knownNpcCounts;
    final people = Tally(known.converted, known.total);
    quarterCelebration.value = QuarterCelebration(
      quarter: currentQuarter,
      percent: cells.total == 0 ? 100 : (cells.free * 100 ~/ cells.total).clamp(0, 100),
      christians: people.free,
      people: people.total,
      church: progress.church.members.length,
      day: progress.dayStats.day,
      awakened: false,
      prayedFree: quarters.length,
      cityQuarters: quarters.length,
      allChristian: quarters.where((q) => progress.christianQuarters.contains(q.key)).length,
      wholeCity: true,
    );
    Narrator.say('celebrate', '🏙️', '', HelpContent.toasts['cityPrayedFree']?.text,
        force: true, figure: officerFigure);
  }

  /// Everyone in [q] came to faith – the big 🎉 screen, not only a toast.
  void _celebrateChristianQuarter(Quarter q, int n) {
    progress.addInsight(Awakening.christianInsightReward);
    GameSound.play(Sfx.awakening, volume: 0.9);
    final quarters = CityLayout.current.quarters;
    quarterCelebration.value = QuarterCelebration(
      quarter: q,
      percent: 0,
      christians: n,
      people: n,
      church: progress.church.members.length,
      day: progress.dayStats.day,
      awakened: progress.awakenedQuarters.contains(q.key),
      prayedFree: quarters.where((q) => progress.celebratedQuarters.contains(q.key)).length,
      cityQuarters: quarters.length,
      allChristian: quarters.where((q) => progress.christianQuarters.contains(q.key)).length,
      everyoneChristian: true,
    );
    Narrator.say('celebrate', '🏘️', '', HelpContent.toasts['allChristian']?.text,
        force: true, figure: officerFigure);
  }

  /// All houses of [q] are known: each chunk generated, or open water.
  bool _quarterKnown(Quarter q) {
    const side = Quarter.chunksPerSide;
    for (var dy = 0; dy < side; dy++) {
      for (var dx = 0; dx < side; dx++) {
        final cx = q.qx * side + dx, cy = q.qy * side + dy;
        if (chunkManager.npcRegistry.hasGeneratedChunk(cx, cy)) continue;
        if (!_waterChunks.putIfAbsent('$cx,$cy', () => _isWaterChunk(cx, cy))) return false;
      }
    }
    return true;
  }

  bool _isWaterChunk(int cx, int cy) {
    final d = _districts ??= DistrictSelector(seed: seedManager.seed);
    const n = CityChunk.chunkSize;
    for (var y = cy * n; y < (cy + 1) * n; y++) {
      for (var x = cx * n; x < (cx + 1) * n; x++) {
        if (!d.isWater(x, y)) return false;
      }
    }
    return true;
  }

  /// Back from the invisible world: is this neighbourhood prayed free
  /// (≥ 95 % green)? Then it is celebrated 🎉 – once per neighbourhood.
  void _checkQuarterPrayedFree() {
    final q = currentQuarter;
    if (progress.celebratedQuarters.contains(q.key)) return;
    _updateQuarter();
    final cells = cityProgress.value?.quarterCells ?? Tally.zero;
    final status = quarterStatus.value;
    if (status == null || !Awakening.prayedFree(cells)) return;
    progress.celebratedQuarters.add(q.key);
    progress.addInsight(Awakening.insightReward);
    GameSound.play(Sfx.awakening, volume: 0.8);
    final percent = (cells.free * 100 ~/ (Quarter.sizeCells * Quarter.sizeCells)).clamp(0, 100);
    quarterCelebration.value = QuarterCelebration(
      quarter: q,
      percent: percent,
      christians: status.christians,
      people: status.people,
      church: progress.church.members.length,
      day: progress.dayStats.day,
      awakened: status.awakened,
      prayedFree: CityLayout.current.quarters.where((q) => progress.celebratedQuarters.contains(q.key)).length,
      cityQuarters: CityLayout.current.quarters.length,
      allChristian: CityLayout.current.quarters.where((q) => progress.christianQuarters.contains(q.key)).length,
    );
    Narrator.say('celebrate', '🎉', '', HelpContent.toasts['prayedFree']?.text
        .replaceAll('{p}', '$percent')
        .replaceAll('{c}', '${status.christians}')
        .replaceAll('{n}', '${status.people}'),
        force: true, figure: officerFigure);
  }

  /// 🏰 / 🏰🏰 / 🏯 of [q] – decided by the city (district, city hall, home).
  StrongholdKind strongholdKind(Quarter q) => StrongholdKind.of(
        q,
        district: (_districts ??= DistrictSelector(seed: seedManager.seed)).getDistrictType,
        homeCell: SpecialBuildingRegistry.pastorHouseCell,
        cityHallCell: SpecialBuildingRegistry.cityHallCell,
      );

  /// Extra daemon power from awakened neighbourhoods (#178 scaling).
  int get awakeningPower => progress.awakenedQuarters.length * Awakening.powerPerAwakening;
}
