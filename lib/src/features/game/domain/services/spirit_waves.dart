import 'dart:math';

import '../../../menu/domain/models/difficulty.dart';
import '../models/daemon_kind.dart';
import '../models/stronghold_kind.dart';

/// The waves of one visit to the invisible world – second attempt
/// (playtest 2026-11-15, docs/game_design/daemons_and_combat.md "Notizen
/// für einen zweiten Anlauf"). Readable like the missions:
///
/// - a wave is a fixed set of daemons, all there at once – nothing spawns
///   while it runs, so `🌊2 👹 3/5` always tells what is left;
/// - the next wave is known ahead ([next]) and shown as a preview;
/// - beaten, a green wave rolls from the pastor ([breakthroughCells]),
///   then a real pause ([pauseSeconds]) before the next wave;
/// - the first waves are very easy, later ones harder – and the
///   breakthrough grows with them, without a cap.
///
/// Leaving keeps what was won; the next visit starts at 🌊1.
class SpiritWaves {
  /// The wave running (or, during the pause, coming) now.
  int wave = 1;

  /// The daemons of [wave].
  List<DaemonKind> current = const [];

  /// The daemons of the wave after – the preview.
  List<DaemonKind> next = const [];

  /// Breath left before [wave] comes (0 = it runs).
  double pause = 0;

  static const double pauseSeconds = 6;

  /// Waves skipped (⏩ while one ran) since the last one beaten.
  int skipped = 0;

  /// Daemons of skipped waves still in the field when the next came: they
  /// join [wave] – it is beaten when they are gone too, and `👹 7/12`
  /// counts them (playtest 2026-12-11: 7/7 although more were there).
  int carried = 0;

  /// All daemons [wave] has to beat.
  int get total => current.length + carried;

  /// Strength (initial energy) of the wave daemons since the last wave
  /// beaten, and how much of it was defeated in prayer – a daemon that
  /// strikes the pastor is gone too, but earns nothing (playtest
  /// 2026-12-11: letting them hit you still paid the full wave).
  double spawnedEnergy = 0;
  double defeatedEnergy = 0;

  /// Share of the wave's strength defeated in prayer (0 … 1).
  double get defeatedShare =>
      spawnedEnergy <= 0 ? 1.0 : (defeatedEnergy / spawnedEnergy).clamp(0.0, 1.0);

  /// The wave is paid: count afresh.
  void resetEnergy() {
    spawnedEnergy = 0;
    defeatedEnergy = 0;
  }

  /// Courage pays (playtest 2026-12-05): skipping costs 🙏, forfeits the
  /// skipped wave's 📖 and leaves its daemons in the field – so the next
  /// wave beaten gives more 📖, growing ever slower but without a cap (the
  /// limit is the daemons' strength and speed, [speed]): 1.125, 1.23,
  /// 1.32, 1.41, 1.49, 1.57 … 1.89 for ten.
  static double skipFactor(int skipped) =>
      skipped <= 0 ? 1.0 : 1 + 0.125 * pow(skipped, 0.85);

  /// How fast a daemon of [wave] moves: +1.5 % each wave (🌊5 1.06×, 🌊9
  /// 1.12×), at most 1.4× from 🌊27 (playtests 2026-12-06 and -11: +4 %
  /// up to 1.6×, then +2.5 % each wave still got fast quickly).
  static double speed(int wave) => min(1.4, 1 + 0.015 * (wave - 1));

  /// The order in which the kinds join: the slow 🪨 first (easy to hit),
  /// then the quick 🐍, from wave 3 the 🦇 that drains faith.
  static const List<DaemonKind> joining = [DaemonKind.brute, DaemonKind.lurker, DaemonKind.leech];

  /// Daemons in [wave]: 1 / 2 / 3 to start, growing with the square
  /// (playtests 2026-11-18 and -20: easier at first, far more later) –
  /// normal: 2 2 3 4 6 8 11 14 18 22 27 32 in 🌊12.
  static int size(int wave, Difficulty d) =>
      switch (d) {
        Difficulty.easy => 1,
        Difficulty.normal => 2,
        Difficulty.hard => 3,
      } +
      (wave - 1) * (wave - 1) ~/ 4;

  /// Energy factor of the daemons in [wave]: 30 % in the first, +30 % each
  /// wave – full strength in 🌊6, 2.4× in 🌊9, 5.4× in 🌊12.
  static double energy(int wave) => 0.3 * pow(1.3, wave - 1);

  /// How hard a daemon of [wave] strikes (playtest 2026-11-20: in high
  /// waves a hit hardly hurt): +15 % each wave – 1.7× in 🌊5, 3× in 🌊9,
  /// 4.7× in 🌊12.
  static double might(int wave) => wave <= 1 ? 1.0 : pow(1.15, wave - 1).toDouble();

  /// How dark a daemon of [wave] is: 0 in 🌊1, 1 from 🌊12 on – the later
  /// waves are stronger and you see it (playtest 2026-11-20; growing in
  /// size looked worse than the two or three sizes of the tiers).
  static double darkness(int wave) => ((wave - 1) / 11).clamp(0.0, 1.0);

  /// 🙏 it costs to call the next wave while [wave] still runs – no
  /// tapping up to 🌊10 for free (playtest 2026-11-20). In the pause free.
  static double callCost(int wave) => 5.0 * wave;

  /// Radius (cells) of the breakthrough after [wave] – no cap: whoever
  /// holds out long is rewarded, never punished.
  static int breakthroughCells(int wave) => 6 * wave;

  /// How much it greens the ground.
  static double breakthroughStrength(int wave) => 50.0 + 10 * wave;

  /// Wisdom 📖 for beating [wave] – growing with the waves' steepness, no
  /// cap (playtests 2026-11-18, a touch less on -20): 0.7 for 🌊1, 18.9
  /// for 🌊9, about 77 up to there – later upgrades cost 100 📖 and more.
  static double insight(int wave) => 0.7 * pow(wave, 1.5);

  /// Faith people in the breakthrough gain – more open for the gospel.
  static double openness(int wave) => 2.0 * wave;

  /// [wave] beaten after [skipped] waves skipped before it: what the
  /// skipped ones would have given ([per] – 📖, breakthrough strength,
  /// openness) is paid now too, times [skipFactor] (playtest 2026-12-11:
  /// skipping four and beating them all must give more than waiting –
  /// before only the last wave counted, so skipping gave less).
  static double chain(int wave, int skipped, double Function(int wave) per) {
    var sum = 0.0;
    for (var w = max(1, wave - skipped); w <= wave; w++) {
      sum += per(w);
    }
    return sum * skipFactor(skipped);
  }

  /// The daemons of [wave]: one kind in wave 1, two in wave 2, from wave 3
  /// all three – each kind at least once, the rest at random.
  static List<DaemonKind> plan(int wave, Difficulty d, Random rng) {
    final kinds = joining.take(min(wave, joining.length)).toList();
    final n = size(wave, d);
    return [
      for (var i = 0; i < n; i++) i < kinds.length ? kinds[i] : kinds[rng.nextInt(kinds.length)],
    ]..sort((a, b) => a.index.compareTo(b.index));
  }

  /// [plan] coming out of a nearby stronghold of [kind] (playtest
  /// 2026-11-26): [StrongholdKind.waveExtra] more daemons – 🪨 and 🐍 like
  /// its old guards – and one tier stronger ([fortressTierBonus]).
  static List<DaemonKind> fromFortress(List<DaemonKind> plan, StrongholdKind kind) => [
        ...plan,
        for (var i = 0; i < kind.waveExtra; i++) i.isEven ? DaemonKind.brute : DaemonKind.lurker,
      ]..sort((a, b) => a.index.compareTo(b.index));

  /// Tiers a wave out of a stronghold is stronger.
  static const int fortressTierBonus = 1;

  /// On entering: 🌊1 runs at once.
  void start(Difficulty d, Random rng) {
    wave = 1;
    pause = 0;
    skipped = 0;
    carried = 0;
    resetEnergy();
    current = plan(1, d, rng);
    next = plan(2, d, rng);
  }

  /// [wave] is beaten: the pause, then the previewed one.
  void cleared(Difficulty d, Random rng) {
    wave++;
    pause = pauseSeconds;
    carried = 0;
    current = next;
    next = plan(wave + 1, d, rng);
  }
}

/// What the HUD shows: `🌊2 👹 3/5`, the next wave, the pause.
class WaveStatus {
  final int wave;
  final int left;
  final int total;
  final List<DaemonKind> next;

  /// Seconds until [wave] comes (0 = it runs).
  final int pause;

  const WaveStatus(this.wave, this.left, this.total, this.next, this.pause);

  @override
  bool operator ==(Object other) =>
      other is WaveStatus &&
      other.wave == wave &&
      other.left == left &&
      other.total == total &&
      other.pause == pause;

  @override
  int get hashCode => Object.hash(wave, left, total, pause);
}
