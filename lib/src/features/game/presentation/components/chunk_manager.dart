import 'package:flame/components.dart';
import 'package:logging/logging.dart';
import '../../domain/models/building_model.dart';
import '../../domain/models/cell_object.dart';
import '../../domain/models/city_grid.dart';
import '../../domain/city_generator.dart';
import '../../domain/models/city_chunk.dart';
import '../../domain/models/npc_model.dart';
import '../../domain/models/spatial_grid.dart';
import '../../domain/npc_registry.dart';
import '../../domain/services/performance_monitor.dart';
import 'building_component.dart';
import 'cell_component.dart';
import 'chunk_component.dart';
import 'npc_component.dart';
import '../spirit_world_game.dart';

class ChunkManager extends Component with HasGameReference<SpiritWorldGame> {
  static final _log = Logger('ChunkManager');

  final CityGrid grid;
  final CityGenerator generator;
  final PositionComponent target;
  final NPCRegistry npcRegistry;

  final Map<String, ChunkComponent> _renderedChunks = {};

  /// All NPC components ever created – they live in the world permanently.
  final List<NPCComponent> _allNPCs = [];

  /// All building components ever created – persist like NPCs.
  final List<BuildingComponent> _allBuildings = [];

  /// Persistent map of buildingId → BuildingModel across all loaded chunks.
  final Map<String, BuildingModel> _buildingModels = {};

  /// Chunks that have already had their NPCs created (to avoid duplicates).
  final Set<String> _chunksWithNPCs = {};

  /// Spatial grid for efficient distance queries (LOD assignment).
  final SpatialGrid<NPCComponent> _spatialGrid = SpatialGrid(cellSize: 256);

  /// Performance tracker.
  final PerformanceMonitor _perfMonitor = PerformanceMonitor();

  /// How many chunks in each direction to render around the target.
  final int renderDistance = 2;

  /// One extra ring of chunks preloaded ahead of renderDistance.
  final int preloadDistance = 3;

  int? _lastChunkX;
  int? _lastChunkY;

  /// Chunks of the preload ring still to generate, one per frame.
  final List<(int, int)> _preloadQueue = [];

  /// Throttle timer for LOD + spatial-grid refresh.
  double _lodSpatialTimer = 0.0;

  /// How often (seconds) LOD levels and the spatial grid are refreshed.
  /// 10 Hz is plenty – NPCs move slowly and LOD doesn't need frame accuracy.
  static const double _lodSpatialInterval = 0.1;

  ChunkManager({
    required this.grid,
    required this.generator,
    required this.target,
    int? seed,
  }) : npcRegistry = NPCRegistry(seed: seed);

  @override
  void update(double dt) {
    super.update(dt);
    _perfMonitor.startFrame();

    final currentChunkX =
        (target.position.x / (CityChunk.chunkSize * CellComponent.cellSize))
            .floor();
    final currentChunkY =
        (target.position.y / (CityChunk.chunkSize * CellComponent.cellSize))
            .floor();

    if (currentChunkX != _lastChunkX || currentChunkY != _lastChunkY) {
      _lastChunkX = currentChunkX;
      _lastChunkY = currentChunkY;
      _updateChunks(currentChunkX, currentChunkY);
      _queuePreload(currentChunkX, currentChunkY);
    }
    _preloadNext();

    // LOD + spatial grid: skipped entirely in the spiritual world (NPCs are
    // frozen there, so these operations are wasted work that creates dt spikes
    // and makes daemon orbital movement appear jerky).
    // Outside the spiritual world, throttle to 10 Hz – LOD doesn't need
    // frame-rate accuracy.
    if (!game.isSpiritualWorld) {
      _lodSpatialTimer += dt;
      if (_lodSpatialTimer >= _lodSpatialInterval) {
        _lodSpatialTimer = 0.0;
        _updateNPCDetailLevels();
        _spatialGrid.update(_allNPCs);
      }
    }

    _perfMonitor.updateCounters(
      activeNPCs: _allNPCs.length,
      loadedChunks: _renderedChunks.length,
    );
    _perfMonitor.endFrame(dt);
  }

  /// Generates the chunks around [target] before the world shows, one per
  /// frame, so the loading spinner keeps turning.
  Future<void> pregenerate() async {
    const span = CityChunk.chunkSize * CellComponent.cellSize;
    final cx = (target.position.x / span).floor();
    final cy = (target.position.y / span).floor();
    for (int x = cx - renderDistance; x <= cx + renderDistance; x++) {
      for (int y = cy - renderDistance; y <= cy + renderDistance; y++) {
        final chunk = grid.getOrCreateChunk(x, y);
        if (chunk.cells.isNotEmpty) continue;
        await Future<void>.delayed(Duration.zero);
        generator.generateChunk(chunk);
        game.applySavedCellStatesToChunk(chunk);
      }
    }
  }

  // ─── Synchronous chunk management ─────────────────────────────────────────

  void _updateChunks(int centerX, int centerY) {
    final Set<String> activeKeys = {};

    for (int x = centerX - renderDistance; x <= centerX + renderDistance; x++) {
      for (int y = centerY - renderDistance; y <= centerY + renderDistance; y++) {
        final key = '$x,$y';
        activeKeys.add(key);
        if (!_renderedChunks.containsKey(key)) {
          _loadChunk(x, y);
        }
      }
    }

    final keysToRemove =
        _renderedChunks.keys.where((k) => !activeKeys.contains(k)).toList();
    for (final key in keysToRemove) {
      _unloadChunk(key);
    }
  }

  void _loadChunk(int cx, int cy) {
    final chunk = _populate(cx, cy);
    final chunkComp = ChunkComponent(chunk);
    _renderedChunks[chunk.id] = chunkComp;
    parent?.add(chunkComp);
  }

  /// Generates the chunk if needed and, the first time, its people and
  /// buildings – without drawing it (the founder keeps the city alive
  /// around guests this way, multiplayer).
  CityChunk _populate(int cx, int cy) {
    final chunk = grid.getOrCreateChunk(cx, cy);

    if (chunk.cells.isEmpty) {
      generator.generateChunk(chunk);
      // Apply any saved spiritual-state overrides for these cells.
      game.applySavedCellStatesToChunk(chunk);
    }

    // Create NPC components only the first time this chunk is loaded.
    // They stay in the world permanently and walk around.
    if (!_chunksWithNPCs.contains(chunk.id)) {
      _chunksWithNPCs.add(chunk.id);
      final npcs = npcRegistry.getNPCsInChunk(cx, cy, chunk: chunk);

      // Restore saved NPC states (faith, conversation counts, etc.).
      for (final npcModel in npcs) {
        game.applySavedNPCState(npcModel);
      }

      // Group NPCs by their home building for BuildingModel construction.
      final Map<String, List<NPCModel>> npcsByBuilding = {};
      for (final npc in npcs) {
        if (npc.homeBuildingId != null) {
          npcsByBuilding
              .putIfAbsent(npc.homeBuildingId!, () => [])
              .add(npc);
        }
      }

      // Spawn NPC components.
      for (final npcModel in npcs) {
        final npcComp = NPCComponent(model: npcModel);
        // Restore last-saved wander position when available; fall back to
        // homePosition (set in the NPCComponent constructor).
        if (npcModel.savedPosition != null) {
          npcComp.position.setFrom(npcModel.savedPosition!);
        }
        _allNPCs.add(npcComp);
        parent?.add(npcComp);
      }

      // Spawn building entrance components.
      _spawnBuildingComponents(chunk, npcsByBuilding);

      // 🤝 As generated and saved – before the missed days change it.
      game.mpRemember(chunk, npcs);

      // Days this part of the city missed since the save (#194).
      game.catchUpChunk(chunk);

      _log.fine('Created ${npcs.length} NPCs for chunk (${chunk.id})');
    }
    return chunk;
  }

  /// Chunks to populate around other pastors, one per frame.
  final List<(int, int)> _aroundQueue = [];

  /// 🤝 Keeps the city alive around another pastor at [pos]: the chunks
  /// within [renderDistance] get their people and buildings.
  void keepAround(Vector2 pos) {
    const span = CityChunk.chunkSize * CellComponent.cellSize;
    final cx = (pos.x / span).floor(), cy = (pos.y / span).floor();
    for (int x = cx - renderDistance; x <= cx + renderDistance; x++) {
      for (int y = cy - renderDistance; y <= cy + renderDistance; y++) {
        if (_chunksWithNPCs.contains('$x,$y') || _aroundQueue.contains((x, y))) continue;
        _aroundQueue.add((x, y));
      }
    }
  }

  void _unloadChunk(String key) {
    // Only remove the visual tile chunk – NPCs stay in the world.
    _renderedChunks[key]?.removeFromParent();
    _renderedChunks.remove(key);
  }

  // ── Building spawning ─────────────────────────────────────────────────────

  /// Creates [BuildingComponent] instances for every unique building in
  /// [chunk] the first time that chunk is loaded.
  ///
  /// Prefers placing the component at the nearest walkable (road) cell so that
  /// the player detects it while walking along the street.  Falls back to the
  /// building's footprint centre if no road neighbour is found.
  void _spawnBuildingComponents(
    CityChunk chunk,
    Map<String, List<NPCModel>> npcsByBuilding,
  ) {
    // Collect the footprint cells of every unique building in the chunk.
    final Map<String, _ChunkBuildingInfo> buildings = {};
    for (int y = 0; y < CityChunk.chunkSize; y++) {
      for (int x = 0; x < CityChunk.chunkSize; x++) {
        final cell = chunk.cells['$x,$y'];
        if (cell == null) continue;
        final data = cell.data;
        if (data is BuildingData) {
          final info = buildings.putIfAbsent(
            data.buildingId,
            () => _ChunkBuildingInfo(data.type, data.buildingId),
          );
          // Multiple cells in the same lot share a buildingId.  The first cell
          // encountered sets the type via putIfAbsent, but lot cells are scanned
          // in raster order so an ordinary cell (house, shop…) may register
          // before the one designated cell that carries a special type
          // (e.g. pastorHouse).  Promote the type whenever a later cell reveals
          // a more specific classification so the BuildingModel is always
          // created with the correct type.
          if ((_isSpecialBuildingType(data.type) && !_isSpecialBuildingType(info.type)) ||
              data.type == BuildingType.pastorHouse) {
            info.type = data.type;
          }
          info.cells.add([x, y]);
        }
      }
    }

    for (final bInfo in buildings.values) {
      // Skip buildings that already have a component (e.g. spanning two chunks).
      if (_buildingModels.containsKey(bInfo.buildingId)) continue;

      // Prefer an entrance on the adjacent road; fall back to footprint centre.
      final Vector2 pos;
      final entrance = _findWalkableNeighbour(chunk, bInfo.cells);
      if (entrance != null) {
        final wx = chunk.getWorldX(entrance[0]);
        final wy = chunk.getWorldY(entrance[1]);
        pos = Vector2(
          wx * CellComponent.cellSize + CellComponent.cellSize / 2,
          wy * CellComponent.cellSize + CellComponent.cellSize / 2,
        );
      } else {
        // Fallback: use the building cell closest to any chunk boundary, since
        // the road entrance is most likely in the adjacent chunk.  This keeps
        // the interaction point at the building wall rather than deep inside.
        final edgeCell = bInfo.cells
            .reduce((a, b) => _distToChunkEdge(a) <= _distToChunkEdge(b) ? a : b);
        final wx = chunk.getWorldX(edgeCell[0]);
        final wy = chunk.getWorldY(edgeCell[1]);
        pos = Vector2(
          wx * CellComponent.cellSize + CellComponent.cellSize / 2,
          wy * CellComponent.cellSize + CellComponent.cellSize / 2,
        );
      }

      final residents = bInfo.type == BuildingType.pastorHouse
          ? <NPCModel>[]
          : npcsByBuilding[bInfo.buildingId] ?? [];
      final model = BuildingModel(
        buildingId: bInfo.buildingId,
        type: bInfo.type,
        residents: residents,
        isHomebase: bInfo.type == BuildingType.pastorHouse,
        // Pastor house starts fully sanctified so the faith bar is immediately visible.
        // Churches and cathedrals start at 50% faith – they are already active
        // congregations before the pastor arrives.
        faith: bInfo.type == BuildingType.pastorHouse
            ? 100.0
            : (bInfo.type == BuildingType.church ||
                      bInfo.type == BuildingType.cathedral)
                ? 50.0
                : 0.0,
      );
      game.applySavedBuildingState(model);
      _buildingModels[bInfo.buildingId] = model;

      final comp = BuildingComponent(buildingModel: model, position: pos);
      _allBuildings.add(comp);
      parent?.add(comp);

      // Notify the game once we know where the pastor's house is.
      if (model.isHomebase && !game.pastorhouseDoorKnown) {
        game.pastorhouseDoorKnown = true;
        game.pastorhousePosition.value = pos.clone();
        _log.info(
          'Pastor house placed at pixel (${pos.x.toInt()}, ${pos.y.toInt()}) '
          '= grid cell (${(pos.x / CellComponent.cellSize).floor()}, '
          '${(pos.y / CellComponent.cellSize).floor()})',
        );
      }
    }
  }

  /// Finds the first walkable (road / nature) cell adjacent to any cell in
  /// [buildingCells] within [chunk].
  List<int>? _findWalkableNeighbour(
    CityChunk chunk,
    List<List<int>> buildingCells,
  ) {
    const dirs = [
      [0, 1], [0, -1], [1, 0], [-1, 0],
    ];
    for (final cell in buildingCells) {
      for (final d in dirs) {
        final nx = cell[0] + d[0];
        final ny = cell[1] + d[1];
        if (nx < 0 || ny < 0 || nx >= CityChunk.chunkSize || ny >= CityChunk.chunkSize) {
          continue;
        }
        final neighbour = chunk.cells['$nx,$ny'];
        if (neighbour == null) continue;
        final data = neighbour.data;
        if (data is RoadData || data is NatureData) return [nx, ny];
      }
    }
    return null;
  }

  /// Returns the minimum Manhattan distance from [cell] (chunk-local [x, y])
  /// to any edge of the chunk.  Used to find the building cell most likely to
  /// be adjacent to a road in a neighbouring chunk.
  static int _distToChunkEdge(List<int> cell) {
    final x = cell[0];
    final y = cell[1];
    const s = CityChunk.chunkSize - 1;
    return [x, s - x, y, s - y].reduce((m, v) => v < m ? v : m);
  }

  /// Returns true for building types placed by [SpecialBuildingRegistry] at a
  /// deterministic position rather than generated randomly from district rules.
  /// When multiple cells in the same lot share a [buildingId], the special
  /// type must win over any ordinary type recorded earlier in the scan.
  static bool _isSpecialBuildingType(BuildingType type) {
    switch (type) {
      case BuildingType.house:
      case BuildingType.apartment:
      case BuildingType.shop:
      case BuildingType.office:
      case BuildingType.skyscraper:
      case BuildingType.factory:
      case BuildingType.warehouse:
        return false; // ordinary / district-generated
      default:
        return true; // everything else is registry-placed
    }
  }

  // ─── Predictive preloading ────────────────────────────────────────────────

  /// Queues the chunks of the preload ring around the centre (outside the
  /// render zone, which loads at once) so their data is ready when the
  /// pastor walks in.
  void _queuePreload(int centerX, int centerY) {
    _preloadQueue.clear();
    for (int x = centerX - preloadDistance; x <= centerX + preloadDistance; x++) {
      for (int y = centerY - preloadDistance; y <= centerY + preloadDistance; y++) {
        if ((x - centerX).abs() <= renderDistance && (y - centerY).abs() <= renderDistance) continue;
        _preloadQueue.add((x, y));
      }
    }
  }

  /// Generates the next queued chunk – one per frame, so neither the game
  /// nor the loading spinner stalls (a microtask loop did both, playtest
  /// 2026-12-29).
  void _preloadNext() {
    if (_aroundQueue.isNotEmpty) {
      final (x, y) = _aroundQueue.removeAt(0);
      _populate(x, y);
      return;
    }
    while (_preloadQueue.isNotEmpty) {
      final (x, y) = _preloadQueue.removeAt(0);
      final chunk = grid.getOrCreateChunk(x, y);
      if (chunk.cells.isNotEmpty) continue;
      generator.generateChunk(chunk);
      game.applySavedCellStatesToChunk(chunk);
      return;
    }
  }

  // ─── LOD assignment ───────────────────────────────────────────────────────

  /// Distance thresholds (world units) for LOD transitions.
  static const double _lodHighThreshold = 200.0;
  static const double _lodMediumThreshold = 500.0;

  void _updateNPCDetailLevels() {
    final playerPos = target.position;
    for (final npc in _allNPCs) {
      final d = npc.position.distanceTo(playerPos);
      if (d < _lodHighThreshold) {
        npc.detailLevel = NPCDetailLevel.high;
      } else if (d < _lodMediumThreshold) {
        npc.detailLevel = NPCDetailLevel.medium;
      } else {
        npc.detailLevel = NPCDetailLevel.low;
      }
    }
  }

  // ─── Accessors (for tests / UI) ───────────────────────────────────────────

  /// All NPC components currently active in the world.
  List<NPCComponent> get allActiveNPCs => List.unmodifiable(_allNPCs);

  /// All NPC *models* currently tracked in the world (for save-state capture).
  List<NPCModel> get allNPCModels =>
      List.unmodifiable(_allNPCs.map((c) => c.model));

  /// The active NPC model with [id], or null if it is not loaded.
  NPCModel? findNpcModel(String id) {
    for (final c in _allNPCs) {
      if (c.model.id == id) return c.model;
    }
    return null;
  }

  /// The active NPC component with [id], or null.
  NPCComponent? findNpcComponent(String id) {
    for (final c in _allNPCs) {
      if (c.model.id == id) return c;
    }
    return null;
  }

  /// Number of NPCs created so far.
  int get npcCount => _allNPCs.length;

  /// All building components currently active in the world.
  List<BuildingComponent> get allActiveBuildings =>
      List.unmodifiable(_allBuildings);

  /// Returns the [BuildingModel] registered under [buildingId], or null.
  BuildingModel? getBuildingModel(String buildingId) =>
      _buildingModels[buildingId];
}

// ── Private helper ────────────────────────────────────────────────────────────

class _ChunkBuildingInfo {
  BuildingType type; // mutable so a later special-building cell can promote it
  final String buildingId;
  final List<List<int>> cells = [];
  _ChunkBuildingInfo(this.type, this.buildingId);
}
