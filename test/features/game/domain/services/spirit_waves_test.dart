import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:spiritual_city/src/features/game/domain/models/daemon_kind.dart';
import 'package:spiritual_city/src/features/game/domain/models/stronghold_kind.dart';
import 'package:spiritual_city/src/features/game/domain/services/combat_abilities.dart';
import 'package:spiritual_city/src/features/game/domain/services/spirit_waves.dart';
import 'package:spiritual_city/src/features/menu/domain/models/difficulty.dart';

// Playtest 2026-11-15: waves readable like missions, the first very easy,
// later harder – and the breakthrough grows without a cap.
void main() {
  test('the first wave is small, one kind and weak', () {
    final w = SpiritWaves()..start(Difficulty.normal, Random(1));
    expect(w.wave, 1);
    expect(w.current, hasLength(2));
    expect(w.current.toSet(), {DaemonKind.brute});
    expect(SpiritWaves.energy(1), lessThan(0.5));
  });

  test('the preview is the wave that comes next', () {
    final w = SpiritWaves()..start(Difficulty.easy, Random(2));
    final preview = w.next;
    w.cleared(Difficulty.easy, Random(3));
    expect(w.wave, 2);
    expect(w.current, preview);
    expect(w.pause, SpiritWaves.pauseSeconds);
  });

  test('later waves are bigger, stronger and mixed', () {
    final plan = SpiritWaves.plan(5, Difficulty.normal, Random(4));
    expect(plan, hasLength(6));
    expect(plan.toSet(), SpiritWaves.joining.toSet());
    expect(SpiritWaves.size(9, Difficulty.normal), 18);
    expect(SpiritWaves.energy(9), greaterThan(2.4));
  });

  test('waves grow ever steeper (playtest 2026-11-18)', () {
    int step(int w) => SpiritWaves.size(w + 1, Difficulty.normal) - SpiritWaves.size(w, Difficulty.normal);
    expect(step(10), greaterThan(step(4)));
    expect(SpiritWaves.energy(10) - SpiritWaves.energy(9),
        greaterThan(SpiritWaves.energy(3) - SpiritWaves.energy(2)));
  });

  test('the breakthrough grows without a cap', () {
    expect(SpiritWaves.breakthroughCells(20), greaterThan(SpiritWaves.breakthroughCells(10)));
    expect(SpiritWaves.breakthroughStrength(20), greaterThan(SpiritWaves.breakthroughStrength(10)));
    expect(SpiritWaves.openness(20), greaterThan(SpiritWaves.openness(10)));
  });

  test('every beaten wave gives more wisdom, without a cap', () {
    expect(SpiritWaves.insight(1), closeTo(0.7, 1e-9));
    expect(SpiritWaves.insight(9), closeTo(18.9, 1e-9));
    expect(SpiritWaves.insight(30), greaterThan(SpiritWaves.insight(20)));
  });

  test('🪫 tires within a visit, down to 5 %, and costs 🍞', () {
    expect(CombatAbilities.drainFatigue(0), 1.0);
    expect(CombatAbilities.drainFatigue(5), closeTo(0.44, 0.01));
    expect(CombatAbilities.drainFatigue(100), 0.05);
    expect(CombatAbilities.drainHunger, greaterThan(0));
  });

  // Playtest 2026-11-21: draining stayed endless while starving.
  test('🪫 draws nothing on an empty stomach, starving hurts', () {
    expect(CombatAbilities.drainFed(CombatAbilities.drainHunger), isTrue);
    expect(CombatAbilities.drainFed(2), isFalse);
    expect(160 / CombatAbilities.starveHealthPerSecond, lessThan(6 * 60));
  });

  // Playtest 2026-11-20: high waves strike far harder, look darker, and
  // calling one early costs.
  test('later waves strike harder and look darker', () {
    expect(SpiritWaves.might(1), 1.0);
    expect(SpiritWaves.might(9), closeTo(3.06, 0.01));
    expect(SpiritWaves.might(12), greaterThan(4.5));
    expect(SpiritWaves.darkness(1), 0.0);
    expect(SpiritWaves.darkness(12), 1.0);
    expect(SpiritWaves.darkness(40), 1.0);
    expect(SpiritWaves.callCost(10), greaterThan(SpiritWaves.callCost(2)));
  });

  // Playtest 2026-11-26: „🌊1 👹 1/1 – aber 7 Dämonen umgeben einen“.
  test('a wave out of a stronghold is a little bigger, capped', () {
    final plan = SpiritWaves.plan(1, Difficulty.normal, Random(1));
    expect(SpiritWaves.fromFortress(plan, StrongholdKind.fort).length, plan.length + 1);
    expect(SpiritWaves.fromFortress(plan, StrongholdKind.greatFortress).length, plan.length + 2);
    for (final k in StrongholdKind.values) {
      expect(k.waveExtra, inInclusiveRange(1, 2));
    }
    expect(SpiritWaves.fortressTierBonus, 1);
  });

  // Playtest 2026-12-05: skipping is brave – the next beaten wave pays more.
  test('skipping waves raises the next wave\'s wisdom, ever slower, no cap', () {
    expect(SpiritWaves.skipFactor(0), 1.0);
    expect(SpiritWaves.skipFactor(1), 1.125);
    for (var n = 1; n < 20; n++) {
      final gain = SpiritWaves.skipFactor(n + 1) - SpiritWaves.skipFactor(n);
      expect(gain, greaterThan(0), reason: 'always more for $n');
      expect(gain, lessThan(SpiritWaves.skipFactor(n) - SpiritWaves.skipFactor(n - 1)));
    }
    expect(SpiritWaves.skipFactor(10), greaterThan(1.8));
    expect(SpiritWaves.speed(1), 1.0);
    expect(SpiritWaves.speed(9), closeTo(1.12, 1e-9));
    expect(SpiritWaves.speed(27), closeTo(1.39, 1e-9));
    expect(SpiritWaves.speed(40), 1.4);
  });

  // Playtest 2026-12-11: skipping four and beating them all gives more
  // than beating the five one by one – 📖, breakthrough and openness.
  test('skipped waves are paid when the next is beaten, with a bonus', () {
    for (final per in [SpiritWaves.insight, SpiritWaves.breakthroughStrength, SpiritWaves.openness]) {
      var waited = 0.0;
      for (var w = 1; w <= 5; w++) {
        waited += per(w);
      }
      expect(SpiritWaves.chain(5, 4, per), closeTo(waited * SpiritWaves.skipFactor(4), 1e-9));
      expect(SpiritWaves.chain(5, 4, per), greaterThan(waited));
      expect(SpiritWaves.chain(5, 0, per), per(5));
    }
  });

  // Playtest 2026-12-11: letting the daemons strike you must not pay the
  // full wave – only what was defeated in prayer counts.
  test('the wave pays the share of its strength defeated in prayer', () {
    final w = SpiritWaves();
    expect(w.defeatedShare, 1.0, reason: 'nothing spawned (tutorial)');
    w.spawnedEnergy = 300;
    w.defeatedEnergy = 100;
    expect(w.defeatedShare, closeTo(1 / 3, 1e-9));
    w.defeatedEnergy = 400;
    expect(w.defeatedShare, 1.0);
    w.resetEnergy();
    expect(w.spawnedEnergy, 0);
    expect(w.defeatedEnergy, 0);
  });
}
