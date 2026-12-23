import 'dart:typed_data';
import 'dart:math';
import 'package:flame/components.dart';
import 'package:flame/collisions.dart';
import 'package:flutter/material.dart';
import '../../../../core/utils/stable_hash.dart';
import '../../../../core/utils/text_cache.dart';
import '../../domain/actions/npc_actions.dart';
import '../../domain/models/church.dart';
import '../../domain/services/daily_routine.dart';
import '../../domain/services/learning_service.dart';
import 'character_sprites.dart';
import 'daemon_component.dart';
import '../../domain/models/npc_model.dart';
import '../../domain/models/discipleship.dart';
import '../../domain/models/cell_object.dart';
import '../../domain/models/interactions.dart';
import '../../domain/services/npc_interaction_service.dart';
import '../spirit_world_game.dart';
import 'cell_component.dart';

/// Level-of-detail setting for an NPC.
///
/// * [high]   – full AI, animation and spiritual-influence updates (≤200 u)
/// * [medium] – simplified movement only, no spiritual influence (200–500 u)
/// * [low]    – static/invisible, no logic (>500 u)
enum NPCDetailLevel { high, medium, low }

class NPCComponent extends PositionComponent
    with HasGameReference<SpiritWorldGame>
    implements Interactable {
  NPCModel _model;

  /// Current active data model.  Updated by [assignModel] when the component
  /// is recycled from the [NPCPool].
  NPCModel get model => _model;

  static const double npcSize = 20.0;

  final Random _random = Random();

  /// Sprite figure and walk animation (real world).
  late int _figure = CharacterSprites.figureFor(stableStringHash(model.id));
  final CharacterAnimator _anim = CharacterAnimator();

  /// Dialog type for a life-talk step carried by a 🩹 wounded healer.
  static const String healerTalkType = 'healertalk';

  late final NpcInteractionService _interactions;


  /// LOD level assigned by the NPC manager based on distance to the player.
  NPCDetailLevel detailLevel = NPCDetailLevel.high;

  // ─── Movement ─────────────────────────────────────────────────────────────

  double _currentSpeed = 40.0;
  Vector2? _targetPosition;

  /// 📢🎺 Seconds left in the prayer circle around the pastor after an
  /// open-air meeting (disciples only, see Discipleship.gatherSeconds).
  double gatherLeft = 0;
  bool get isGathered => gatherLeft > 0;

  /// Their place in the circle: a fixed angle per person.
  late final double _circleAngle = (stableStringHash(model.id) % 360) * pi / 180;
  static const double _circleRadius = 52;
  double _aiUpdateTimer = 0;
  static const double _aiUpdateInterval = 2.0;
  // If no wander target can be found for this long, we treat the NPC as
  // trapped and relocate it to a nearby valid tile.
  double _stuckTimer = 0.0;
  static const double _stuckRecoveryDelay = 4.0;
  // Search radius for trapped-NPC recovery. If no safe tile is found, the NPC
  // keeps its current position and retries on the next recovery cycle.
  static const int _recoverySearchRadius = 6;

  // ─── Pre-allocated paints (never create Paint() in render()) ─────────────

  /// Body fill – colour updated each render, object reused.
  final Paint _bodyPaint = Paint();

  /// Christian cross stroke – style/width set once.
  final Paint _crossPaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.2;

  /// Spiritual aura in the invisible world – blur set once, colour per render.
  final Paint _auraPaint = Paint()
    ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5);

  /// Mission marker – pre-allocated paint for the background circle.
  final Paint _missionBadgePaint = Paint()..color = const Color(0xFFFFD700);
  final Paint _missionBadgeBorderPaint = Paint()
    ..color = const Color(0xFF8B6914)
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.0;

  // ─────────────────────────────────────────────────────────────────────────

  NPCComponent({required NPCModel model})
      : _model = model,
        super(
          position: model.homePosition.clone(),
          size: Vector2.all(npcSize),
          anchor: Anchor.center,
          priority: 90,
        );

  // ─── Pool helpers ──────────────────────────────────────────────────────────

  /// Reassign this component to [newModel].  Called by [NPCPool.borrow] when
  /// recycling an existing component.
  void assignModel(NPCModel newModel) {
    _model = newModel;
    _figure = CharacterSprites.figureFor(stableStringHash(newModel.id));
    position.setFrom(newModel.homePosition);
    _targetPosition = null;
    _errands = null;
    _aiUpdateTimer = 0;
    _stuckTimer = 0.0;
    detailLevel = NPCDetailLevel.high;
  }

  /// Prepare the component for return to the pool.  Removes it from the scene
  /// graph if it still has a parent and resets all per-session state so a
  /// future [assignModel] call gets a clean slate.
  void deactivateForPool() {
    _stuckTimer = 0.0;
    detailLevel = NPCDetailLevel.high;
    removeFromParent();
  }

  @override
  String get interactionLabel => model.name;

  @override
  String get interactionEmoji => _getNPCEmoji();

  @override
  Vector2 get interactionPosition => position;

  String _getNPCEmoji() {
    if (model.isShakenChristian) return '✝️💔'; // #194: needs a visit
    if (model.isChristian) return '✝️'; // Geändert von 🕊️ zu ✝️
    if (model.faith < -30) return '😠';
    if (model.faith < 30) return '👤';
    return '🤔';
  }

  @override
  void onInteract() {
    model.resetSession();
    game.showDialog(model.name, _getNPCEmoji(), model);
  }

  /// Runs a dialog action through [NpcInteractionService] and applies
  /// everything outside the NPC: player resources, cells, counters, practice.
  @override
  String handleInteraction(String type) {
    final gx = (position.x / CellComponent.cellSize).floor();
    final gy = (position.y / CellComponent.cellSize).floor();
    final cell = game.grid.getCell(gx, gy);
    // 🩹 A wounded healer from the church takes this life-talk step.
    ChurchMember? healer;
    if (type == healerTalkType) {
      final ch = model.backstory.currentChallenge;
      healer = ch == null ? null : game.progress.church
          .healerFor(ch.event.id, game.dayStats.day, exceptNpcId: model.id);
      if (healer == null) return '🚫🩹';
    }
    final discipline =
        healer != null ? null : NpcActions.byType(type)?.discipline;

    final r = _interactions.perform(
      healer != null ? NpcActions.lifeTalk.type : type,
      model,
      freeLifeTalk: healer != null,
      spiritualState: cell?.spiritualState ?? 0.0,
      playerFaith: game.faith,
      playerHealth: game.health,
      playerMaterials: game.materials,
      practiceMultiplier: game.progress.practice.multiplier(discipline) * _intercessionFactor,
      christianFaith: model.isChristian && !model.isShakenChristian
          ? NpcInteractionService.prayWithChristianFaith(game.progress.maxFaith, game.baseStabilityOf(model))
          : 0.0,
    );

    if (r.playerFaithDelta != 0) game.gainFaith(r.playerFaithDelta);
    if (r.playerHealthDelta != 0) game.gainHealth(r.playerHealthDelta);
    if (r.playerMaterialsDelta < 0) game.spendMaterials(-r.playerMaterialsDelta);
    if (r.insightDelta > 0) game.progress.addInsight(r.insightDelta);
    if (r.cellDelta != 0 && cell != null) {
      cell.spiritualState = (cell.spiritualState + r.cellDelta).clamp(-1.0, 1.0);
    }
    if (healer != null && r.performed) healer.lastHelpDay = game.dayStats.day;
    if (r.conversationHeld) game.recordConversation();
    if (r.serviceCompleted) game.missionService.onServiceCompleted();
    if (r.converted) {
      game.progress.church.join(model);
      game.recordConversion();
      _lightUpAround(gx, gy);
    }
    if (r.performed && discipline != null) game.recordPractice(discipline);
    if (r.performed) {
      if (type == 'counsel') game.recordLessonTask(LessonTask.counsel);
      if (type == 'pray') game.recordLessonTask(LessonTask.pray);
      // A life-story challenge fully worked through (it pays insight).
      // 👂 counselling can come to it by chance too.
      if ((type == 'lifetalk' || type == 'counsel' || healer != null) && r.insightDelta > 0) {
        game.dayStats.storiesHealed++;
        game.progress.church.recordHealed(model);
      }
    }
    if (healer != null && r.performed) {
      return '🩹${healer.name.split(' ').first} ${r.reaction}';
    }
    return r.reaction;
  }

  /// 🙏🏠 The pastor interceded for this person's home today.
  double get _intercessionFactor {
    final home = model.homeBuildingId;
    if (home == null) return 1.0;
    final b = game.chunkManager.getBuildingModel(home);
    return b != null && b.intercededDay == game.dayStats.day
        ? SpiritWorldGame.intercessionGainFactor
        : 1.0;
  }

  /// Strong positive spiritual area effect on conversion (radius 5); cells
  /// closer to the NPC are affected more strongly.
  void _lightUpAround(int gx, int gy) {
    const radius = 5;
    for (int dx = -radius; dx <= radius; dx++) {
      for (int dy = -radius; dy <= radius; dy++) {
        final distSq = dx * dx + dy * dy;
        if (distSq > radius * radius) continue;
        final c = game.grid.getCell(gx + dx, gy + dy);
        if (c == null) continue;
        final distanceFactor = 1.0 - distSq / (radius * radius);
        c.spiritualState = (c.spiritualState + 0.35 * distanceFactor).clamp(-1.0, 1.0);
      }
    }
  }

  @override
  Future<void> onLoad() async {
    _interactions =
        NpcInteractionService(difficulty: game.difficulty, rng: _random);
    add(CircleHitbox());
  }

  @override
  void update(double dt) {
    super.update(dt);
    _anim.update(dt, position);
    if (_flash != null && (_flashLeft -= dt) <= 0) _flash = null;
    if (game.paused) return;

    if (isGathered) {
      _followPastor(dt);
      return;
    }

    // People keep their 🕰️ daily routine in both worlds (#248).
    if (game.isSpiritualWorld && model.possessed) _updatePossessor(dt);

    switch (detailLevel) {
      // Their influence on the ground runs once a day for everyone in the
      // world simulation (#194), not here.
      case NPCDetailLevel.high:
      case NPCDetailLevel.medium:
        _updateAI(dt);
      case NPCDetailLevel.low:
        // Static placeholder – no logic executed
        break;
    }
  }

  // ── Possession (#180) ──────────────────────────────────────────────────────

  double _possessorTimer = 0.0;

  /// How often a possessed person sends out a new 👁️ possessor while the
  /// pastor is near and none of theirs is around.
  static const double possessorInterval = 10.0;

  /// Possessed people only act when the pastor is this close (px).
  static const double possessorReach = 420.0;

  /// Cells a person wanders freely around their home; beyond it they head
  /// back.
  static const double homeRange = 8;

  /// Cells a person lingers around an errand before it counts as reached.
  static const double errandRange = 2;

  /// Walkable spots next to errand buildings around home, one per building
  /// (scanned once, in a stable order).
  List<Vector2>? _errands;

  /// Where the daily routine sends this person right now, or null for home.
  Vector2? _currentErrand() {
    final leg = DailyRoutine.leg(model.id, game.worldClock);
    if (leg.isEven) return null;
    // Nothing found yet (the area wasn't loaded): look again next time out.
    if (_errands?.isEmpty ?? false) {
      if (_errandsLeg == leg) return null;
      _errands = null;
    }
    final errands = _errands ??= _findErrands();
    _errandsLeg = leg;
    if (errands.isEmpty) return null;
    return DailyRoutine.pick(model.id, leg, errands);
  }

  int _errandsLeg = 0;

  List<Vector2> _findErrands() {
    const cs = CellComponent.cellSize;
    const r = DailyRoutine.errandRadius;
    final hx = (model.homePosition.x / cs).floor();
    final hy = (model.homePosition.y / cs).floor();
    final seen = <String>{};
    final spots = <Vector2>[];
    for (int y = hy - r; y <= hy + r; y++) {
      for (int x = hx - r; x <= hx + r; x++) {
        final data = game.grid.getCell(x, y)?.data;
        if (data is! BuildingData || !DailyRoutine.isErrand(data.type)) continue;
        if (seen.contains(data.buildingId)) continue;
        for (final (dx, dy) in const [(0, 1), (0, -1), (1, 0), (-1, 0)]) {
          final cell = game.grid.getCell(x + dx, y + dy);
          if (cell == null || !game.grid.isWalkable(x + dx, y + dy)) continue;
          seen.add(data.buildingId);
          spots.add(Vector2((x + dx + 0.5) * cs, (y + dy + 0.5) * cs));
          break;
        }
      }
    }
    return spots;
  }

  void _updatePossessor(double dt) {
    _possessorTimer += dt;
    if (_possessorTimer < possessorInterval) return;
    _possessorTimer = 0.0;
    if (position.distanceTo(game.player.position) > possessorReach) return;
    final hasOne = game.world.children
        .whereType<DaemonComponent>()
        .any((d) => d.model.hostNpcId == model.id && !d.model.dissolved);
    if (!hasOne) game.spiritualDynamics.spawnPossessor(position, model.id);
  }

  void _updateAI(double dt) {
    _aiUpdateTimer -= dt;
    if (_aiUpdateTimer <= 0) {
      _aiUpdateTimer = _aiUpdateInterval + _random.nextDouble();

      final gx = (position.x / CellComponent.cellSize).floor();
      final gy = (position.y / CellComponent.cellSize).floor();
      final cell = game.grid.getCell(gx, gy);
      final state = cell?.spiritualState ?? 0;

      // Slow down in dark zones for non-Christians
      _currentSpeed = (state < -0.5 && !model.isChristian)
          ? 15.0
          : 35.0 + (model.faith / 10.0).clamp(-10.0, 20.0);

      if (_targetPosition == null ||
          position.distanceTo(_targetPosition!) < 4) {
        _targetPosition = _findNextWanderTarget(gx, gy);
      }
    }

    if (_targetPosition != null) {
      _stuckTimer = 0.0;
      _moveTowardsTarget(dt);
    } else {
      _stuckTimer += dt;
      if (_stuckTimer >= _stuckRecoveryDelay) {
        _stuckTimer = 0.0;
        final gx = (position.x / CellComponent.cellSize).floor();
        final gy = (position.y / CellComponent.cellSize).floor();
        _recoverFromTrap(gx, gy);
      }
    }
  }

  Vector2? _findNextWanderTarget(int gx, int gy) {
    final directions = [
      Vector2(0, 1),
      Vector2(0, -1),
      Vector2(1, 0),
      Vector2(-1, 0)
    ];
    directions.shuffle(_random);
    // Prefer road cells so NPCs walk along streets, not through buildings
    directions.sort((a, b) {
      final cellA = game.grid.getCell(gx + a.x.toInt(), gy + a.y.toInt());
      final cellB = game.grid.getCell(gx + b.x.toInt(), gy + b.y.toInt());
      final isRoadA = cellA?.data is RoadData ? 1 : 0;
      final isRoadB = cellB?.data is RoadData ? 1 : 0;
      return isRoadB.compareTo(isRoadA);
    });
    // Far from where the 🕰️ daily routine sends them (home or an errand):
    // mostly steps that way. A random walk alone drifted people out of
    // their quarter – and its light with them (playtest 2026-11-18).
    final errand = _currentErrand();
    final goal = errand ?? model.homePosition;
    const cs = CellComponent.cellSize;
    final range = errand != null ? errandRange : homeRange;
    if (position.distanceTo(goal) > range * cs && _random.nextDouble() < 0.8) {
      double toGoal(Vector2 d) =>
          Vector2((gx + d.x + 0.5) * cs, (gy + d.y + 0.5) * cs).distanceTo(goal);
      directions.sort((a, b) => toGoal(a).compareTo(toGoal(b)));
    }
    for (final dir in directions) {
      final tx = gx + dir.x.toInt();
      final ty = gy + dir.y.toInt();
      if (game.grid.isWalkable(tx, ty)) {
        return Vector2(
          tx * CellComponent.cellSize + CellComponent.cellSize / 2,
          ty * CellComponent.cellSize + CellComponent.cellSize / 2,
        );
      }
    }
    return null;
  }

  /// Walks to their place in the circle around the pastor and stays there.
  void _followPastor(double dt) {
    gatherLeft -= dt;
    const cs = CellComponent.cellSize;
    bool walkable(Vector2 p) => game.grid.isWalkable((p.x / cs).floor(), (p.y / cs).floor());
    var spot = game.player.position + Vector2(cos(_circleAngle), sin(_circleAngle)) * _circleRadius;
    // Their place in the circle lies in a house (the pastor walks along
    // one): they come to the pastor instead – never glide through walls
    // (playtest 2026-11-12: they hovered behind at a fixed distance).
    final toPastor = !walkable(spot);
    if (toPastor) spot = game.player.position.clone();
    final d = (spot - position).length;
    if (d >= (toPastor ? _circleRadius : 3)) {
      // Hurry from far away, step along once close.
      final speed = d > 200 ? 160.0 : 90.0;
      final next = position + (spot - position).normalized() * min(d, speed * dt);
      if (d <= cs * 1.5 && walkable(next)) {
        // The last steps into the circle.
        _gatherPath = null;
        position.setFrom(next);
      } else {
        // Along streets and lawns, not over the roofs (playtest 2026-11-03).
        _replanIn -= dt;
        if (_gatherPath == null || _replanIn <= 0) {
          _gatherPath = _walkablePath(position, spot);
          _replanIn = 2.0;
        }
        final path = _gatherPath;
        if (path != null && path.isNotEmpty) {
          final step = path.first - position;
          if (step.length <= speed * dt) {
            position.setFrom(path.first);
            path.removeAt(0);
          } else {
            position.add(step.normalized() * speed * dt);
          }
        }
      }
    }
    if (!isGathered) {
      _gatherPath = null;
      _targetPosition = null;
      _aiUpdateTimer = 0;
    }
  }

  /// Way to the open-air meeting, cell centre by cell centre.
  List<Vector2>? _gatherPath;
  double _replanIn = 0;

  /// Shortest way over walkable cells from [from] to (next to) [to] – a
  /// breadth-first search in the box around both (gatherRadius ≈ 40
  /// cells, so at most ~10 000 cells); null if there is none.
  List<Vector2>? _walkablePath(Vector2 from, Vector2 to) {
    const cs = CellComponent.cellSize;
    final sx = (from.x / cs).floor(), sy = (from.y / cs).floor();
    final tx = (to.x / cs).floor(), ty = (to.y / cs).floor();
    const margin = 8;
    final x0 = min(sx, tx) - margin, y0 = min(sy, ty) - margin;
    final w = (sx - tx).abs() + 2 * margin + 1, h = (sy - ty).abs() + 2 * margin + 1;
    if (w * h > 20000) return null;
    final prev = Int32List(w * h)..fillRange(0, w * h, -2);
    int idx(int x, int y) => (y - y0) * w + (x - x0);
    final queue = <int>[idx(sx, sy)];
    prev[queue.first] = -1;
    int? goal;
    for (var head = 0; head < queue.length; head++) {
      final i = queue[head];
      final x = x0 + i % w, y = y0 + i ~/ w;
      // Next to the spot is enough: it may be a house the pastor stands by.
      if ((x - tx).abs() + (y - ty).abs() <= 1) {
        goal = i;
        break;
      }
      for (final (dx, dy) in const [(1, 0), (-1, 0), (0, 1), (0, -1)]) {
        final nx = x + dx, ny = y + dy;
        if (nx < x0 || ny < y0 || nx >= x0 + w || ny >= y0 + h) continue;
        final n = idx(nx, ny);
        if (prev[n] != -2 || !game.grid.isWalkable(nx, ny)) continue;
        prev[n] = i;
        queue.add(n);
      }
    }
    if (goal == null) return null;
    final path = <Vector2>[];
    for (var i = goal; prev[i] != -1; i = prev[i]) {
      path.add(Vector2((x0 + i % w + 0.5) * cs, (y0 + i ~/ w + 0.5) * cs));
    }
    return path.reversed.toList();
  }

  void _moveTowardsTarget(double dt) {
    final diff = _targetPosition! - position;
    if (diff.length < _currentSpeed * dt) {
      position.setFrom(_targetPosition!);
      _targetPosition = null;
    } else {
      diff.normalize();
      position.add(diff * _currentSpeed * dt);
    }
  }

  void _recoverFromTrap(int gx, int gy) {
    final recoveryPos = _findNearestRecoveryTarget(gx, gy);
    if (recoveryPos == null) return;
    position.setFrom(recoveryPos);
    _targetPosition = null;
    _aiUpdateTimer = 0.0;
  }

  Vector2? _findNearestRecoveryTarget(int originX, int originY) {
    if (_isSafeStandingCell(originX, originY)) {
      return Vector2(
        originX * CellComponent.cellSize + CellComponent.cellSize / 2,
        originY * CellComponent.cellSize + CellComponent.cellSize / 2,
      );
    }

    for (int r = 1; r <= _recoverySearchRadius; r++) {
      for (int dy = -r; dy <= r; dy++) {
        for (int dx = -r; dx <= r; dx++) {
          if (dx.abs() != r && dy.abs() != r) continue; // ring only
          final tx = originX + dx;
          final ty = originY + dy;
          if (!_isSafeStandingCell(tx, ty)) continue;
          return Vector2(
            tx * CellComponent.cellSize + CellComponent.cellSize / 2,
            ty * CellComponent.cellSize + CellComponent.cellSize / 2,
          );
        }
      }
    }

    for (int r = 1; r <= _recoverySearchRadius; r++) {
      for (int dy = -r; dy <= r; dy++) {
        for (int dx = -r; dx <= r; dx++) {
          if (dx.abs() != r && dy.abs() != r) continue; // ring only
          final tx = originX + dx;
          final ty = originY + dy;
          if (!_isWalkableLoadedCell(tx, ty)) continue;
          if (_countWalkableCardinalNeighbours(tx, ty) < 1) continue;
          return Vector2(
            tx * CellComponent.cellSize + CellComponent.cellSize / 2,
            ty * CellComponent.cellSize + CellComponent.cellSize / 2,
          );
        }
      }
    }

    return null;
  }

  bool _isSafeStandingCell(int gx, int gy) {
    if (!_isWalkableLoadedCell(gx, gy)) return false;
    if (_countWalkableCardinalNeighbours(gx, gy) < 2) return false;

    var openMooreNeighbours = 0;
    for (int dy = -1; dy <= 1; dy++) {
      for (int dx = -1; dx <= 1; dx++) {
        if (dx == 0 && dy == 0) continue;
        if (_isWalkableLoadedCell(gx + dx, gy + dy)) openMooreNeighbours++;
      }
    }
    return openMooreNeighbours >= 4;
  }

  int _countWalkableCardinalNeighbours(int gx, int gy) {
    var walkable = 0;
    for (final d in const [
      [0, 1],
      [0, -1],
      [1, 0],
      [-1, 0],
    ]) {
      if (_isWalkableLoadedCell(gx + d[0], gy + d[1])) walkable++;
    }
    return walkable;
  }

  bool _isWalkableLoadedCell(int gx, int gy) {
    final cell = game.grid.getCell(gx, gy);
    if (cell == null) return false;
    final data = cell.data;
    if (data is BuildingData) return false;
    if (data is NatureData && data.blocks) return false;
    return true;
  }

  /// In the invisible world a Christian's gold deepens with how firmly
  /// they stand (WorldSimulation.baseStability 0 … 0.9: worked-through
  /// life challenges 🌱, care, church, discipleship) – light gold for a
  /// new Christian, deep gold for a healed, rooted one.
  static Color stabilityGold(double stability) =>
      Color.lerp(Colors.amber[300], Colors.amber[800], (stability / 0.9).clamp(0.0, 1.0))!;

  @override
  void render(Canvas canvas) {
    Color bodyColor;
    // Christians: a golden ring – unmistakable even when the people around
    // are almost as open (playtest 2026-11-18: after many 🌊 breakthroughs
    // light blue looked like white). Shaken ones a paler gold.
    if (model.isChristian) {
      bodyColor = model.isShakenChristian
          ? Colors.amber[200]!
          : game.isSpiritualWorld
              ? stabilityGold(game.baseStabilityOf(model))
              : Colors.amber;
    } else if (model.faith < 0) {
      bodyColor =
          Color.lerp(Colors.red[900]!, Colors.grey, (model.faith + 100) / 100)!;
    } else {
      bodyColor = Color.lerp(Colors.grey, Colors.blue[100]!, model.faith / 50)!;
    }
    // Real world: a Kenney figure (deterministic per person) with a small
    // faith-coloured ring at the feet; falls back to the drawn circle.
    final drewSprite = !game.isSpiritualWorld &&
        CharacterSprites.render(canvas, _figure, _anim, size);
    _bodyPaint.color = bodyColor;
    if (drewSprite) {
      canvas.drawOval(Rect.fromLTWH(size.x * 0.15, size.y * 0.82, size.x * 0.7, size.y * 0.22), _bodyPaint);
    } else {
      canvas.drawCircle((size / 2).toOffset(), size.x / 2, _bodyPaint);
    }

    if (model.isChristian && !drewSprite) {
      _crossPaint.color = Colors.white;
      final center = (size / 2).toOffset();
      canvas.drawLine(center + const Offset(0, -4), center + const Offset(0, 4),
          _crossPaint);
      canvas.drawLine(center + const Offset(-3, -1),
          center + const Offset(3, -1), _crossPaint);
    }

    if (game.isSpiritualWorld) _renderSpiritualAura(canvas);

    // Mission marker: small golden circle above the NPC head
    if (model.activeMissionDescription != null) {
      const r = 5.0;
      final cx = size.x / 2;
      const cy = -r - 3;
      canvas.drawCircle(Offset(cx, cy), r, _missionBadgePaint);
      canvas.drawCircle(Offset(cx, cy), r, _missionBadgeBorderPaint);
      // Draw the '!' character inside the badge using a simple line+dot.
      final linePaint = Paint()
        ..color = const Color(0xFF5A3A00)
        ..strokeWidth = 1.5
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(Offset(cx, cy - 2.5), Offset(cx, cy + 0.5), linePaint);
      canvas.drawCircle(
          Offset(cx, cy + 2.5), 0.8, Paint()..color = const Color(0xFF5A3A00));
    }

    // A short reaction over the head (e.g. at an open-air meeting).
    if (_flash != null) {
      final tp = TextCache.get(_flash!, const TextStyle(fontSize: 14));
      final rise = (1 - _flashLeft / _flashSeconds) * 8;
      tp.paint(canvas, Offset(size.x / 2 - tp.width / 2, -tp.height - 4 - rise));
    }
  }

  String? _flash;
  double _flashLeft = 0;
  static const double _flashSeconds = 2.5;

  /// Shows [emoji] over the head for a moment.
  void flash(String emoji) {
    _flash = emoji;
    _flashLeft = _flashSeconds;
  }

  void _renderSpiritualAura(Canvas canvas) {
    final faithFactor = (model.faith + 100) / 200.0;
    // Update only the color; the pre-allocated MaskFilter.blur stays intact.
    _auraPaint.color = Color.lerp(Colors.red, Colors.green, faithFactor)!
        .withValues(alpha: 0.3 + (faithFactor * 0.4));
    canvas.drawCircle((size / 2).toOffset(), size.x * 0.8, _auraPaint);

    // 🌱 A disciple: a ring in the colour of what they pray, thicker the
    // more they have been taught (#193).
    final gift = Discipleship.strongest(model.discipleProfile);
    if (gift != null) {
      final p = model.discipleProfile;
      _discipleRing
        ..color = gift.color.withValues(alpha: 0.85)
        ..strokeWidth = (1.0 + Discipleship.totalLevel(p) / 2).clamp(1.0, 5.0);
      canvas.drawCircle((size / 2).toOffset(), size.x * 0.95, _discipleRing);
    }

    // ✝️💔 A shaken Christian (#194): a small broken heart above them.
    if (model.isShakenChristian) {
      _shakenGlyph.paint(canvas, Offset(size.x / 2 - _shakenGlyph.width / 2, -14));
    }

    // Possessed: a dark ring; with 👁️ discernment also the possessor's sign.
    if (model.possessed) {
      canvas.drawCircle((size / 2).toOffset(), size.x * 0.75, _possessedPaint);
      if (game.canDiscernSpirits) {
        _possessedGlyph.paint(canvas, Offset(size.x / 2 - _possessedGlyph.width / 2, -14));
      }
    }
  }

  final Paint _discipleRing = Paint()..style = PaintingStyle.stroke;

  final Paint _possessedPaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 2.5
    ..color = const Color(0xDD000000);

  static final TextPainter _shakenGlyph = TextPainter(
    text: const TextSpan(text: '💔', style: TextStyle(fontSize: 11)),
    textDirection: TextDirection.ltr,
  )..layout();

  static final TextPainter _possessedGlyph = TextPainter(
    text: const TextSpan(text: '👁️', style: TextStyle(fontSize: 10)),
    textDirection: TextDirection.ltr,
  )..layout();
}
