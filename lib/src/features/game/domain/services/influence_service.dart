import 'dart:math' as math;

import '../models/city_cell.dart';
import '../models/city_grid.dart';

// ─────────────────────────────────────────────────────────────────────────────
// Influence System (Issues #59 + #118)
//
// This service manages Area-of-Effect spiritual influence events.  Each call
// to [applyAoE] immediately nudges the cell spiritualState values in a
// radius around the origin and – for non-permanent effects – registers a
// timed entry so the effect fades or reverses over time.
//
// Duration types:
//   permanent – applied once, never reversed (e.g. discipleship group).
//   temporary – applied once, instantly reversed when timer expires.
//   decaying  – applied once, linearly reduced back to zero over the duration.
//
// Cell-Glow (Issue #118):
//   Every cell touched by applyAoE gets its glowTimer reset to [glowDuration]
//   and glowStrength set proportional to the applied delta.  ChunkComponent
//   draws a coloured overlay while glowTimer > 0.
// ─────────────────────────────────────────────────────────────────────────────

/// How long (seconds) the visual glow persists on a cell.
const double kCellGlowDuration = 2.0;

/// Duration category for an influence effect.
enum InfluenceDurationType {
  /// Effect is permanent: applied once, never reversed.
  permanent,

  /// Effect is temporary: applied once, instantly reversed after [durationSeconds].
  temporary,

  /// Effect decays linearly over [durationSeconds] back to zero.
  decaying,
}

// ── Internal effect entry ─────────────────────────────────────────────────────

class _ActiveEffect {
  /// What each cell really received. A cell that was already at ±1 got less
  /// than the nominal delta (clamping) – only that may be taken back later,
  /// otherwise the expiry darkens cells that were bright before (playtest
  /// 2026-12-16: a green church turned red after a service).
  final Map<CityCell, double> applied;
  final InfluenceDurationType durationType;
  final double totalSeconds;
  double remainingSeconds;

  _ActiveEffect({
    required this.applied,
    required this.durationType,
    required this.totalSeconds,
  }) : remainingSeconds = totalSeconds;

  /// Takes back [fraction] of what was applied (never more than is left).
  void takeBack(double fraction) {
    for (final e in applied.entries) {
      final cell = e.key;
      cell.spiritualState = (cell.spiritualState - e.value * fraction).clamp(-1.0, 1.0);
    }
  }

  bool get isExpired => remainingSeconds <= 0;
}

// ── Service ──────────────────────────────────────────────────────────────────

/// Manages all active AoE influence effects and their decay over time.
///
/// Wire this into the main game loop by calling [update] every frame.
/// Create effects with [applyAoE].
class InfluenceService {
  final List<_ActiveEffect> _effects = [];

  // ── Public API ─────────────────────────────────────────────────────────────

  /// Returns the number of currently tracked (non-permanent) active effects.
  int get activeEffectCount => _effects.length;

  /// Apply an AoE spiritual influence around ([originX], [originY]).
  ///
  /// [delta]            – base spiritual-state delta per cell at the origin
  ///                      (positive = light, negative = dark; scaled by falloff).
  /// [radius]           – influence radius in grid cells.
  /// [durationType]     – how the effect evolves over time.
  /// [durationSeconds]  – lifetime of the effect (ignored for [permanent]).
  /// [buildingMultiplier] – named-constant multiplier from [BuildingInfluenceConstants].
  ///
  /// Cells within radius receive an immediate spiritualState nudge and a
  /// glow trigger.  Non-permanent effects are stored for timed reversal /
  /// decay via [update].
  void applyAoE({
    required CityGrid grid,
    required int originX,
    required int originY,
    required double delta,
    required double radius,
    required InfluenceDurationType durationType,
    double durationSeconds = 0.0,
    double buildingMultiplier = 1.0,
  }) {
    final effectiveDelta = delta * buildingMultiplier;

    final applied = _applyToCells(
      grid,
      originX,
      originY,
      effectiveDelta,
      radius,
    );

    if (durationType != InfluenceDurationType.permanent &&
        durationSeconds > 0) {
      _effects.add(_ActiveEffect(
        applied: applied,
        durationType: durationType,
        totalSeconds: durationSeconds,
      ));
    }
  }

  /// Tick the influence service; call once per game frame.
  ///
  /// Advances all active effect timers.  Expired temporary effects are
  /// reversed; decaying effects receive a proportional negative nudge each
  /// tick.
  void update(double dt, CityGrid grid) {
    _effects.removeWhere((effect) {
      effect.remainingSeconds -= dt;

      if (effect.isExpired) {
        if (effect.durationType == InfluenceDurationType.temporary) {
          // Instantly reverse what was applied when time is up. No glow: the
          // reversal is a silent backend correction, not a player action.
          effect.takeBack(1.0);
        }
        return true; // remove expired effects
      }

      if (effect.durationType == InfluenceDurationType.decaying) {
        // Linear decay: remove a proportional slice each frame.
        effect.takeBack(dt / effect.totalSeconds);
      }

      return false;
    });
  }

  // ── Internal helpers ──────────────────────────────────────────────────────

  /// Apply [delta] to all cells within [radius] of ([cx], [cy]).
  ///
  /// The delta is scaled linearly with distance so the centre receives the
  /// full [delta] and cells at the edge receive ~0.
  ///
  /// Each affected cell's glow timer is reset. Returns what each cell really
  /// received after clamping.
  Map<CityCell, double> _applyToCells(
    CityGrid grid,
    int cx,
    int cy,
    double delta,
    double radius,
  ) {
    final applied = <CityCell, double>{};
    final radiusInt = radius.ceil();
    final radiusSq = radius * radius;

    for (int dy = -radiusInt; dy <= radiusInt; dy++) {
      for (int dx = -radiusInt; dx <= radiusInt; dx++) {
        final distSq = (dx * dx + dy * dy).toDouble();
        if (distSq > radiusSq) continue;

        final cell = grid.getCell(cx + dx, cy + dy);
        if (cell == null) continue;

        // Linear falloff: 1.0 at centre → 0.0 at radius edge.
        final falloff = 1.0 - math.sqrt(distSq) / radius;
        final cellDelta = delta * falloff;

        final before = cell.spiritualState;
        cell.spiritualState = (before + cellDelta).clamp(-1.0, 1.0);
        final got = cell.spiritualState - before;
        if (got != 0) applied[cell] = got;

        if (cellDelta.abs() > 0.001) {
          cell.glowTimer = kCellGlowDuration;
          // Accumulate glow strength; clamp so successive effects don't
          // produce out-of-range values.
          cell.glowStrength = (cell.glowStrength + cellDelta).clamp(-1.0, 1.0);
        }
      }
    }
    return applied;
  }
}
