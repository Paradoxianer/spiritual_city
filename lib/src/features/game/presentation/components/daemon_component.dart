import 'dart:math' as math;
import 'package:flame/components.dart';
import 'package:flutter/material.dart';
import '../../domain/models/daemon_kind.dart';
import '../../domain/models/daemon_model.dart';
import '../../domain/services/spirit_waves.dart';
import '../../domain/services/combat_abilities.dart';
import '../../domain/services/daemon_combat_rules.dart';
import '../../domain/models/city_cell.dart';
import '../../../menu/domain/models/difficulty.dart';
import '../../domain/services/faith_calculator_service.dart';
import '../../domain/models/prayer_combat.dart';
import '../spirit_world_game.dart';
import 'cell_component.dart';
import 'strike_burst_component.dart';
import '../../../../core/audio/game_sound.dart';

/// Visual and logic component for a Daemon NPC in the invisible world.
///
/// Movement is a pure pixel-space orbit around the player – like a vulture
/// circling its prey.  The radius shrinks continuously so the player is
/// gradually encircled.  Prayer accelerates the inward spiral.
///
/// The daemon leaves a visible slime trail by draining the `spiritualState`
/// of the cell it occupies every frame (proportional to `dt`).  Energy
/// management is decoupled onto its own 2-second tick.
///
/// Lastenheft Issue #31
class DaemonComponent extends PositionComponent with HasGameReference<SpiritWorldGame> {
  final DaemonModel model;

  static const double _baseSize = 18.0;

  /// Body size: base × type × tier (tier 3 is 50 % bigger than tier 1).
  final double _daemonSize;

  static double _sizeOf(DaemonModel m) => _baseSize * m.kind.sizeFactor * DaemonCombatRules.tierSize(m.tier);

  /// The core darkens with the 🌊 wave: the deeper the red, the stronger.
  late final Color _coreRed = _darkened(_coreNormal);
  late final Color _coreKind = _darkened(model.kind.color.withValues(alpha: 0.95));

  Color _darkened(Color c) => model.wave > 0
      ? Color.lerp(c, const Color(0xF2140000), SpiritWaves.darkness(model.wave) * 0.85)!
      : c;

  /// A 🦇 leech closer than this pulls faith from the pastor.
  static const double leechReach = 140.0;

  /// Faith per second a leech pulls while in reach.
  static const double leechFaithPerSecond = 1.5;

  /// Short white flash when the Slow → Drain → Rebuke chain completes.
  double _chainFlashTimer = 0.0;

  /// Insight awarded for actually defeating a daemon (Liberation explode or
  /// Drain absorb – not for a daemon that merely decays naturally, and not
  /// for one that strikes the player). Scaled by the daemon's starting
  /// energy, like the Drain faith gain below, so stronger daemons are worth
  /// a little more; kept small since kills are frequent and repeatable.
  double get _killInsightReward =>
      (model.initialEnergy.abs() / 300.0).clamp(0.05, 0.3);

  double _cellDrainMultiplier = 1.0;

  // Active effect tracking (Issue #9)
  final Map<PrayerMode, double> _activeEffects = {};

  double _knockbackVelocity = 0.0;

  // ── Pure orbital movement ─────────────────────────────────────────────────

  /// Angular velocity (rad/s) – controls how fast the daemon circles the player.
  double _angularSpeed = 1.2;

  static const double _angularSpeedEasy   = 0.8;  // ~7.9 s / full orbit
  static const double _angularSpeedNormal = 1.2;  // ~5.2 s / full orbit
  static const double _angularSpeedHard   = 1.8;  // ~3.5 s / full orbit

  double _orbitAngle  = 0.0;
  double _orbitRadius = 260.0;

  /// Orbit radius at which the daemon strikes the player on contact.
  static const double _orbitRadiusMin = 50.0;

  /// How fast the orbit shrinks per second (continuous inward spiral).
  static const double _spiralSpeedNormal = 4.0;  // px/s
  static const double _spiralSpeedPrayer = 22.0; // px/s – faster during prayer

  // ── Slime trail ───────────────────────────────────────────────────────────

  /// Darkness drained from the current cell per second.  Applied every frame
  /// via `dt` so the trail is pixel-accurate and clearly visible.
  static const double _slimeDrainRate = 0.30;

  // ── Energy tick ───────────────────────────────────────────────────────────

  double _energyTimer = 0.0;
  static const double _energyInterval = 2.0;

  // ── Hit flicker ───────────────────────────────────────────────────────────

  double _hitFlickerTimer = 0.0;
  static const double _hitFlickerDuration = 0.3;

  // ── Cached paint objects (never allocate Paint() in render()) ────────────

  /// Aura paint – colour is updated each render() call; maskFilter set once.
  late final Paint _auraPaint;
  final Paint _corePaint = Paint();
  final Paint _arcPaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 2.0;

  // Pre-computed static colours that don't change (allocated once).
  static final Color _auraFlicker   = Colors.white.withValues(alpha: 0.8);
  static final Color _coreFlicker   = Colors.white.withValues(alpha: 0.9);
  static final Color _coreNormal    = Colors.red[800]!.withValues(alpha: 0.9);
  static final Color _arcColor      = Colors.deepOrange.withValues(alpha: 0.7);
  // Lerp endpoints pre-allocated so Color.lerp() doesn't box them each frame.
  static final Color _auraLerpFrom  = Colors.red[900]!.withValues(alpha: 0.6);
  static final Color _auraLerpTo    = Colors.black.withValues(alpha: 0.9);

  DaemonComponent(this.model)
      : _daemonSize = _sizeOf(model),
        super(
          position: model.position.clone(),
          size: Vector2.all(_sizeOf(model)),
          anchor: Anchor.center,
          priority: 95,
        );

  @override
  Future<void> onLoad() async {
    _angularSpeed = switch (game.difficulty) {
          Difficulty.easy   => _angularSpeedEasy,
          Difficulty.normal => _angularSpeedNormal,
          Difficulty.hard   => _angularSpeedHard,
        } *
        model.kind.speedFactor *
        (model.wave > 0 ? SpiritWaves.speed(model.wave) : 1.0);
    _cellDrainMultiplier =
        1.0 / FaithCalculatorService.difficultyFactorFor(game.difficulty);

    // Initialise paint that requires a const expression (can't be done in field).
    _auraPaint = Paint()..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8);
    // Arc color never changes.
    _arcPaint.color = _arcColor;

    // Give each daemon a unique starting angle and radius so they spread out.
    final rng = math.Random(model.id.hashCode);
    _orbitAngle  = rng.nextDouble() * math.pi * 2;
    _orbitRadius = 180.0 + rng.nextDouble() * 180.0; // 180–360 px
  }

  @override
  void update(double dt) {
    super.update(dt);

    if (!game.isSpiritualWorld) return;
    if (model.dissolved) {
      removeFromParent();
      return;
    }

    if (_hitFlickerTimer > 0) _hitFlickerTimer -= dt;
    if (_chainFlashTimer > 0) _chainFlashTimer -= dt;

    // ── Update active effects (Issue #9) ──────────────────────────────────────
    _activeEffects.removeWhere((mode, remaining) => remaining <= 0);
    _activeEffects.updateAll((mode, remaining) => remaining - dt);

    // ── Advance orbit angle every frame ───────────────────────────────────────
    double effectiveAngularSpeed = _angularSpeed;
    if (_activeEffects.containsKey(PrayerMode.slow)) {
      // ⚡ of ⏳ binds harder (playtest 2026-11-13: ⚡ only raised damage,
      // which the control modes hardly do).
      effectiveAngularSpeed *= (0.4 / _upgradeStrength(PrayerMode.slow)).clamp(0.1, 0.4);
    }
    _orbitAngle += effectiveAngularSpeed * dt;

    // ── Shrink orbit radius (faster during prayer) ────────────────────────────
    double spiralSpeed = (game.spiritualDynamics.isPrayerAttractionActive
            ? _spiralSpeedPrayer
            : _spiralSpeedNormal) *
        model.kind.speedFactor *
        (model.wave > 0 ? SpiritWaves.speed(model.wave) : 1.0);
    
    if (_activeEffects.containsKey(PrayerMode.slow)) {
      spiralSpeed *= (0.5 / _upgradeStrength(PrayerMode.slow)).clamp(0.15, 0.5); // Shrink slower
    }

    // Persistent Rebuke resistance (Option 2)
    if (_activeEffects.containsKey(PrayerMode.rebuke)) {
      // Base resistance + strength bonus. Higher faith/strength = stronger push
      final resistance = (15.0 + (game.faith / 5.0)) * _upgradeStrength(PrayerMode.rebuke);
      spiralSpeed -= resistance; // Reduces or reverses the approach speed
    }

    // Apply and decay knockback impulse (The "Impact")
    final knockbackStep = _knockbackVelocity * dt;
    _knockbackVelocity *= math.pow(0.01, dt); // Very fast decay (0.2s)
    if (_knockbackVelocity < 1.0) _knockbackVelocity = 0;

    final newRadius = (_orbitRadius - spiralSpeed * dt) + knockbackStep;

    // ── Contact strike: daemon reached the player ─────────────────────────────
    if (newRadius <= _orbitRadiusMin) {
      _strikePlayer();
      return; // component is removed inside _strikePlayer
    }
    _orbitRadius = newRadius;

    // ── Position = exact orbit point around the player ────────────────────────
    final p = game.player.position;
    position.setValues(
      p.x + math.cos(_orbitAngle) * _orbitRadius,
      p.y + math.sin(_orbitAngle) * _orbitRadius,
    );
    model.position.setFrom(position);

    // ── Slime trail: drain current cell every frame ───────────────────────────
    _drainCurrentCell(dt);

    // ── 🦇 Leech: pulls faith from the pastor while close ──────────────────
    if (model.kind == DaemonKind.leech &&
        _orbitRadius < leechReach &&
        !_activeEffects.containsKey(PrayerMode.drain)) {
      game.spendFaith(leechFaithPerSecond * dt);
    }

    // ── Energy tick ───────────────────────────────────────────────────────────
    _energyTimer += dt;
    if (_energyTimer >= _energyInterval) {
      _energyTimer = 0.0;
      _tickEnergy();
    }
  }

  // ── Slime trail ────────────────────────────────────────────────────────────

  /// Drains the cell the daemon currently occupies by `_slimeDrainRate × dt`.
  /// This is called every frame, producing a clearly visible dark trail.
  void _drainCurrentCell(double dt) {
    // Liberation effect stops the daemon from draining the ground (Issue #9)
    if (_activeEffects.containsKey(PrayerMode.liberation)) return;

    final gx = (position.x / CellComponent.cellSize).floor();
    final gy = (position.y / CellComponent.cellSize).floor();
    final cell = game.grid.getCell(gx, gy);
    if (cell == null) return;
    cell.spiritualState =
        (cell.spiritualState -
                _slimeDrainRate *
                    _cellDrainMultiplier *
                    model.kind.trailFactor *
                    DaemonCombatRules.tierSize(model.tier) *
                    dt)
            .clamp(-1.0, 1.0);
  }

  // ── Energy tick ────────────────────────────────────────────────────────────

  /// Drains the daemon's energy every [_energyInterval] seconds based on the
  /// spiritual state of the cell it currently occupies.
  void _tickEnergy() {
    final gx = (position.x / CellComponent.cellSize).floor();
    final gy = (position.y / CellComponent.cellSize).floor();
    final cell = game.grid.getCell(gx, gy);
    if (cell == null) return;

    final double energyDrain;
    if (cell.spiritualState < -0.5) {
      energyDrain = 1.0; // dark territory – daemon barely costs energy
    } else if (cell.spiritualState.abs() < 0.3) {
      energyDrain = 2.0; // neutral
    } else {
      energyDrain = 6.0; // positive territory – daemon weakened fast
    }

    model.energy += energyDrain;
    if (model.energy >= 0) _dissolve(cell);
  }

  // ── Combat ─────────────────────────────────────────────────────────────────

  /// Called by the prayer combat system when this daemon is within range.
  /// Weakness and combo rules: [DaemonCombatRules.hit].
  void takeDamage(double amount, {PrayerMode? mode, double duration = 0}) {
    if (model.dissolved) return;
    _hitFlickerTimer = _hitFlickerDuration;

    if (mode == null) {
      model.energy += amount;
      if (model.energy >= 0) _explode(null);
      return;
    }

    final hit = DaemonCombatRules.hit(
      kind: model.kind,
      mode: mode,
      damage: amount,
      duration: duration,
      active: _activeEffects.keys.toSet(),
      initialEnergy: model.initialEnergy,
      abilityTier: game.combatAbilityTiers,
    );

    if (hit.effectDuration > 0) {
      _activeEffects[mode] = hit.effectDuration;
      if (mode == PrayerMode.rebuke) {
        // Initial physical push, scaled by weight (heavier = harder to push).
        final weight = (model.initialEnergy.abs() / 50.0).clamp(1.0, 5.0);
        _knockbackVelocity =
            (120.0 + (game.faith / 2.0)) / weight * hit.knockbackFactor *
                _upgradeStrength(PrayerMode.rebuke); // ⚡ of 🫸 pushes further
      }
    }
    if (hit.chainCompleted) {
      _chainFlashTimer = 0.4;
      game.onDaemonChain();
    }

    model.energy += hit.damage;
    if (model.energy >= 0) {
      // Every player-caused kill cleanses the area around it, whichever
      // mode landed the final blow.
      if (mode == PrayerMode.drain) {
        _absorb();
      } else {
        _explode(mode);
      }
    }
  }

  /// Daemon killed by Liberation, Rebuke or Slow: cleanses a 3-cell radius
  /// around the death point.
  void _explode(PrayerMode? mode) {
    model.dissolved = true;
    game.progress.addInsight(_killInsightReward);
    game.onDaemonKilled(model);
    _cleanseAroundDeathPoint();
    removeFromParent();
  }

  /// Daemon killed by Drain: Pastor absorbs its energy as Faith – and, like
  /// every other player-caused kill, the area around it is cleansed too.
  /// The ⚡ upgrade of [mode] (1.0 = none): for the control modes it
  /// strengthens what they do, not their (small) damage.
  double _upgradeStrength(PrayerMode mode) => game.progress.combatProfile.getFor(mode).strength;

  void _absorb() {
    model.dissolved = true;
    final fed = CombatAbilities.drainFed(game.hunger);
    // Energy transfer: Pastor gains 5-15 Faith depending on daemon strength
    final faithGain = !fed ? 0.0 : (model.initialEnergy.abs() / 10.0).clamp(5.0, 15.0) *
        ((game.combatAbilityTiers[PrayerMode.drain] ?? 0) >= 1
            ? CombatAbilities.drainKillFaith
            : 1.0) *
        _upgradeStrength(PrayerMode.drain) * // ⚡ of 🪫 draws more
        CombatAbilities.drainFatigue(game.drainedThisVisit++);
    if (fed) {
      game.gainFaith(faithGain);
      game.spendHunger(CombatAbilities.drainHunger);
    } else {
      game.drainStarved();
    }
    game.progress.addInsight(_killInsightReward);
    game.onDaemonKilled(model);
    _cleanseAroundDeathPoint();
    removeFromParent();
  }

  /// Liberates a 3-cell radius around the daemon's position, strongest at
  /// the centre. Shared by every player-caused kill, regardless of mode.
  void _cleanseAroundDeathPoint() {
    final int radius = (game.combatAbilityTiers[PrayerMode.liberation] ?? 0) >= 1
        ? CombatAbilities.liberationCleanseRadius
        : 3;
    final gx = (position.x / CellComponent.cellSize).floor();
    final gy = (position.y / CellComponent.cellSize).floor();

    for (int dy = -radius; dy <= radius; dy++) {
      for (int dx = -radius; dx <= radius; dx++) {
        final d = math.sqrt(dx * dx + dy * dy);
        if (d > radius) continue;
        final cell = game.grid.getCell(gx + dx, gy + dy);
        if (cell != null) {
          final falloff = 1.0 - (d / radius).clamp(0.0, 1.0);
          cell.spiritualState =
              (cell.spiritualState + 0.4 * falloff).clamp(-1.0, 1.0);
        }
      }
    }
  }

  /// Natural dissolution: daemon's energy ran out; leaves a residuum marker.
  void _dissolve(CityCell cell) {
    model.dissolved = true;
    cell.spiritualState = (cell.spiritualState - 0.05).clamp(-1.0, 1.0);
    cell.hasResiduum = true;
    removeFromParent();
  }

  /// Contact strike: daemon spiralled all the way to the player without being
  /// destroyed by prayer.  Damages the player and paints the surrounding area
  /// dark red.
  ///
  /// Damage is scaled by the fraction of energy remaining (0.0–1.0), so a
  /// daemon that has been weakened by positive territory deals less damage.
  /// All three player stats are affected: ❤️ HP, 🙏 faith, 🍞 hunger.
  void _strikePlayer() {
    model.dissolved = true;

    // Strength fraction: 1.0 = full energy, 0.0 = almost dissolved.
    final strength =
        (model.energy.abs() / model.initialEnergy.abs()).clamp(0.0, 1.0);

    // Difficulty amplifier: hard daemons hit harder – and bigger ones too
    // (kind × tier, playtest 2026-11-15: a 🪨 tier 3 hit like a small 🐍).
    final amp = _cellDrainMultiplier * // easy=0.67, normal=1.0, hard=2.0
        DaemonCombatRules.strikeFactor(model.kind, model.tier);
    // Later 🌊 waves strike far harder (playtest 2026-11-20).
    final might = model.wave > 0 ? SpiritWaves.might(model.wave) : 1.0;

    final share = DaemonCombatRules.strikeShare(strength: strength, amp: amp, might: might);
    final p = game.progress;
    final hpDamage     = p.maxHealth * share;
    final faithDamage  = p.maxFaith * share * (1.0 - p.combatProfile.shieldDamageReduction);
    final hungerDamage = p.maxHunger * share * 1.2 * (1.0 - p.combatProfile.helmHungerReduction);

    game.spendHealth(hpDamage);
    game.spendFaith(faithDamage);
    game.spendHunger(hungerDamage);

    // Visible: the daemon bursts in red shards, the red edge flares
    // (playtest 2026-11-15: a hit was not to be seen at all).
    game.world.add(StrikeBurstComponent(
      position: game.player.position.clone(),
      daemonAt: position.clone(),
      radius: 4 * CellComponent.cellSize * DaemonCombatRules.strikeFactor(model.kind, model.tier).clamp(0.7, 2.0),
    ));
    game.hitFlash.value++;
    GameSound.play(Sfx.denied, volume: 0.6);

    // Paint a 4-cell radius around the player dark red (negative influence).
    _darken((game.player.position.x / CellComponent.cellSize).floor(),
        (game.player.position.y / CellComponent.cellSize).floor(), 4, 0.35 * strength);

    removeFromParent();
  }

  /// Cells a daemon left behind roams before it bursts: 4 … 14.
  static const int roamMin = 4, roamRange = 11;

  /// Radius of that burst in cells – wider than a strike on the pastor, so
  /// the red spreads instead of only thickening one ring.
  static const int leftBehindRadius = 7;

  /// Left behind when the pastor leaves the invisible world (playtest
  /// 2027-01-01: skipped waves were simply gone on the next visit). The
  /// daemon roams a few cells in a random direction and bursts there; the
  /// ground around turns red – fleeing leaves it to them (Mt 12,43–45).
  void burstLeftBehind(math.Random rng) {
    model.dissolved = true;
    final strength = (model.energy.abs() / model.initialEnergy.abs()).clamp(0.0, 1.0);
    final angle = rng.nextDouble() * 2 * math.pi;
    final roam = roamMin + rng.nextInt(roamRange);
    _darken((position.x / CellComponent.cellSize).floor() + (math.cos(angle) * roam).round(),
        (position.y / CellComponent.cellSize).floor() + (math.sin(angle) * roam).round(),
        leftBehindRadius, 0.35 * strength);
    removeFromParent();
  }

  /// Turns the cells within [radius] of ([gx], [gy]) red by [amount],
  /// fading to the edge.
  void _darken(int gx, int gy, int radius, double amount) {
    for (int dy = -radius; dy <= radius; dy++) {
      for (int dx = -radius; dx <= radius; dx++) {
        final dist = math.sqrt(dx * dx + dy * dy);
        if (dist > radius) continue;
        final cell = game.grid.getCell(gx + dx, gy + dy);
        if (cell == null) continue;
        final falloff = 1.0 - dist / radius;
        cell.spiritualState = (cell.spiritualState - amount * falloff).clamp(-1.0, 1.0);
      }
    }
  }

  // ── Rendering ──────────────────────────────────────────────────────────────

  /// Glyph painters per kind, laid out once (never in render()).
  static final Map<DaemonKind, TextPainter> _glyphs = {};

  static TextPainter _glyphFor(DaemonKind kind) => _glyphs.putIfAbsent(
        kind,
        () => TextPainter(
          text: TextSpan(text: kind.glyph, style: const TextStyle(fontSize: 11)),
          textDirection: TextDirection.ltr,
        )..layout(),
      );

  @override
  void render(Canvas canvas) {
    if (!game.isSpiritualWorld) return;

    final center = Offset(_daemonSize / 2, _daemonSize / 2);
    final discern = game.canDiscernSpirits;

    // Simple color pulse driven by the orbit angle – no extra variable needed.
    final t = (math.sin(_orbitAngle * 2) + 1) / 2;
    final isFlickering = _hitFlickerTimer > 0 || _chainFlashTimer > 0;

    // Aura – reuse pre-allocated paint; only update the color.
    _auraPaint.color = isFlickering
        ? _auraFlicker
        : Color.lerp(_auraLerpFrom, _auraLerpTo, t)!;
    canvas.drawCircle(center, _daemonSize * 0.7, _auraPaint);

    // Core: with 👁️ discernment each kind shows its own colour; without it
    // all daemons look alike (only size tells the tier).
    _corePaint.color = isFlickering
        ? _coreFlicker
        : (discern ? _coreKind : _coreRed);
    canvas.drawCircle(center, _daemonSize * 0.35, _corePaint);

    if (discern) {
      final g = _glyphFor(model.kind);
      g.paint(canvas, center - Offset(g.width / 2, g.height / 2));
    }

    // Active Effect Auras (Issue #9)
    if (_activeEffects.isNotEmpty) {
      final effectModes = _activeEffects.keys.toList();
      for (int i = 0; i < effectModes.length; i++) {
        final mode = effectModes[i];
        final auraRadius = _daemonSize * (0.8 + (i * 0.25));
        final effectPaint = Paint()
          ..color = mode.color.withValues(alpha: 0.4)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0;
        
        // Pulsing ring
        final pulse = 1.0 + math.sin(_orbitAngle * 5 + i) * 0.1;
        canvas.drawCircle(center, auraRadius * pulse, effectPaint);
      }
    }

    // Energy arc (shows remaining life, always starts full)
    final energyFraction =
        (model.energy.abs() / model.initialEnergy.abs()).clamp(0.0, 1.0);
    // _arcPaint color is set once in onLoad() and never changes.
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: _daemonSize * 0.45),
      -math.pi / 2,
      math.pi * 2 * energyFraction,
      false,
      _arcPaint,
    );
  }
}
