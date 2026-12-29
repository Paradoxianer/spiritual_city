import 'dart:math';

import '../../../../core/utils/stable_hash.dart';
import '../models/cell_object.dart';

/// 🕰️ Daily routine (#248): people alternate between home and an errand
/// nearby – shop, school, church, work … – in both worlds.
///
/// Pure function of the person's id and the world clock, so every device
/// (and later a server) sends the same person to the same place.
abstract final class DailyRoutine {
  /// Real seconds one leg (at home / out) lasts.
  static const double legSeconds = 45;

  /// Cells around home in which a person looks for errands.
  static const int errandRadius = 12;

  /// Leg number at [clock]; odd legs are spent out. Each person has their
  /// own offset so the town doesn't move in lockstep.
  static int leg(String npcId, double clock) =>
      ((clock + _mix(npcId).nextDouble() * legSeconds) / legSeconds).floor();

  static bool isOut(String npcId, double clock) => leg(npcId, clock).isOdd;

  /// The errand for [leg] among [options] (in a stable order).
  static T pick<T>(String npcId, int leg, List<T> options) =>
      options[_mix(npcId, leg).nextInt(options.length)];

  /// Similar ids (npc_b_3_7_0, npc_b_4_7_0 …) hash to similar numbers;
  /// a seeded Random spreads them out.
  static Random _mix(String npcId, [int salt = 0]) => Random(stableStringHash(npcId) ^ (salt * 7919));

  /// Somewhere people go during the day (not someone else's home).
  static bool isErrand(BuildingType t) =>
      t != BuildingType.house && t != BuildingType.apartment && t != BuildingType.pastorHouse;
}
