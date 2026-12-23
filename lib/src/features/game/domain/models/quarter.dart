import 'dart:math';
import '../models/city_chunk.dart';

/// A neighbourhood ("Viertel") – the stage goal of a session
/// (core_loop_and_retention.md §3, release_roadmap.md §3.3).
///
/// A square of [chunksPerSide]² chunks. Each has a 🏰 stronghold in the
/// invisible world that opens once enough people there have come to faith,
/// and falls through sustained prayer (2 Cor 10:4). Then the neighbourhood
/// is awakened.
class Quarter {
  static const int chunksPerSide = 3;
  static const int sizeCells = chunksPerSide * CityChunk.chunkSize;

  final int qx;
  final int qy;

  const Quarter(this.qx, this.qy);

  factory Quarter.ofCell(int cx, int cy) =>
      Quarter((cx / sizeCells).floor(), (cy / sizeCells).floor());

  String get key => '$qx,$qy';

  bool containsCell(int cx, int cy) => Quarter.ofCell(cx, cy) == this;

  /// Cell at the centre: where the stronghold stands.
  (int, int) get centerCell => (qx * sizeCells + sizeCells ~/ 2, qy * sizeCells + sizeCells ~/ 2);

  @override
  bool operator ==(Object other) => other is Quarter && other.qx == qx && other.qy == qy;

  @override
  int get hashCode => Object.hash(qx, qy);
}

/// Rules for awakening a neighbourhood.
abstract final class Awakening {
  /// Share of the neighbourhood's (known) people who must be Christians
  /// before its stronghold can be attacked. Startwert; the design doc's 50 %
  /// proved far too long for one session.
  static const double christianShare = 0.25;

  /// At least this many Christians, so tiny samples don't open it.
  static const int minChristians = 3;

  /// Stronghold energy and how fast it recovers when not under prayer.
  static const double strongholdEnergy = 2500.0;
  static const double strongholdRegenPerSecond = 25.0;

  /// Insight for an awakening – the biggest single reward in the game.
  static const double insightReward = 3.0;

  /// 📖 when everyone in a neighbourhood is a Christian – the harder,
  /// greater goal, worth more than praying it free.
  static const double christianInsightReward = 10.0;

  /// 📖 when the whole city is prayed free.
  static const double cityInsightReward = 20.0;

  /// With this many people or fewer still to reach, a neighbourhood shows
  /// them on the minimap (playtest 2026-11-21: the last ones were hard to
  /// find).
  static const int lastSeekers = 5;

  /// Extra daemon power per awakened neighbourhood (#178 scaling).
  static const int powerPerAwakening = 3;

  /// Share of a neighbourhood's ground that must be prayed free (green) in
  /// the invisible world to celebrate it 🎉 – the real goal of the game.
  static const double celebrateShare = 0.95;

  /// [cells] of a neighbourhood are prayed free. Ground never seen counts
  /// as not free, so a half-explored neighbourhood is no celebration.
  static bool prayedFree(Tally cells) =>
      cells.free >= (Quarter.sizeCells * Quarter.sizeCells * celebrateShare).ceil();

  /// A tiny neighbourhood on the outskirts may have fewer than
  /// [minChristians] people – then all of them are enough (playtest
  /// 2026-12-23: with one inhabitant the 🏰 could never open). Nobody living
  /// there at all: nothing to wait for.
  static bool strongholdOpen({required int christians, required int people}) =>
      christiansMissing(christians: christians, people: people) == 0;

  /// Christians still needed to open the stronghold.
  static int christiansMissing({required int christians, required int people}) {
    final needed = max((people * christianShare).ceil(), min(minChristians, people));
    return (needed - christians).clamp(0, needed);
  }
}

/// Status of the neighbourhood the pastor is in (for the HUD chip).
class QuarterStatus {
  final Quarter quarter;
  final int christians;
  final int people;
  final bool awakened;

  const QuarterStatus({
    required this.quarter,
    required this.christians,
    required this.people,
    required this.awakened,
  });

  bool get strongholdOpen =>
      Awakening.strongholdOpen(christians: christians, people: people);

  int get missing => Awakening.christiansMissing(christians: christians, people: people);

  /// 0..1 on the way to an attackable stronghold (HUD mini bar); 1 once
  /// open or awakened.
  double get progress {
    if (awakened || strongholdOpen) return 1.0;
    final needed = christians + missing;
    return needed == 0 ? 0.0 : (christians / needed).clamp(0.0, 1.0);
  }

  /// `🏘️ ✝️ 3/20 🏰🔒2` · `🏰⚔️` · `🔥✝️`
  String get label {
    if (awakened) return '🏘️ 🔥✝️';
    final fort = strongholdOpen ? '🏰⚔️' : '🏰🔒$missing';
    return '🏘️ ✝️ $christians/$people  $fort';
  }

  @override
  bool operator ==(Object other) =>
      other is QuarterStatus &&
      other.quarter == quarter &&
      other.christians == christians &&
      other.people == people &&
      other.awakened == awakened;

  @override
  int get hashCode => Object.hash(quarter, christians, people, awakened);
}

/// A neighbourhood prayed free (≥ [Awakening.celebrateShare] green): what
/// the celebration screen shows.
class QuarterCelebration {
  final Quarter quarter;
  final int percent;
  final int christians;
  final int people;
  final int church;
  final int day;
  final bool awakened;

  /// Neighbourhoods of the city prayed free so far, this one included.
  final int prayedFree;

  /// Neighbourhoods of the whole city.
  final int cityQuarters;

  /// Neighbourhoods where everyone is a Christian.
  final int allChristian;

  /// Everyone who lives here came to faith (playtest 2026-11-21: a bigger
  /// reason to celebrate than the green) – not the prayed-free screen.
  final bool everyoneChristian;

  /// Every neighbourhood of the city is prayed free – the whole city green
  /// in the invisible world (playtest 2026-11-21).
  final bool wholeCity;

  const QuarterCelebration({
    required this.quarter,
    required this.percent,
    required this.christians,
    required this.people,
    required this.church,
    required this.day,
    required this.awakened,
    required this.prayedFree,
    this.cityQuarters = 0,
    this.allChristian = 0,
    this.everyoneChristian = false,
    this.wholeCity = false,
  });
}

/// `free` of `total` – liberated cells or Christians. For cells also how
/// many are still deeply dark ([dark]); the rest is grey, in between.
class Tally {
  final int free;
  final int total;
  final int dark;
  const Tally(this.free, this.total, [this.dark = 0]);

  static const zero = Tally(0, 0);

  double get share => total == 0 ? 0.0 : free / total;
  double get darkShare => total == 0 ? 0.0 : dark / total;

  /// Whole percent, never 100 before everything is done.
  int get percent => free >= total ? (total == 0 ? 0 : 100) : (share * 100).floor();

  Tally operator +(Tally o) => Tally(free + o.free, total + o.total, dark + o.dark);

  @override
  bool operator ==(Object other) =>
      other is Tally && other.free == free && other.total == total && other.dark == dark;

  @override
  int get hashCode => Object.hash(free, total, dark);
}

/// The overall progress under the 🏘️ bar (playtest 2026-10-20): how much
/// of this neighbourhood and of the whole known city is prayed free 🌐, and
/// how many of all known people are Christians 🏙️.
class CityProgress {
  final Tally quarterCells;
  final Tally cityCells;
  final Tally cityPeople;

  /// Shown for the invisible world (🌐 bars) or the city (✝️ bars).
  final bool spiritWorld;

  const CityProgress({
    required this.quarterCells,
    required this.cityCells,
    required this.cityPeople,
    this.spiritWorld = false,
  });

  @override
  bool operator ==(Object other) =>
      other is CityProgress &&
      other.quarterCells == quarterCells &&
      other.cityCells == cityCells &&
      other.cityPeople == cityPeople &&
      other.spiritWorld == spiritWorld;

  @override
  int get hashCode => Object.hash(quarterCells, cityCells, cityPeople, spiritWorld);
}

/// Counting liberated ground. A cell counts as prayed free while its
/// spiritual state is above zero (the same rule as the win screen).
abstract final class Liberation {
  static bool isFree(double spiritualState) => spiritualState > 0;

  /// Still deeply dark (deep red in the invisible world).
  static bool isDark(double spiritualState) => spiritualState < darkBelow;
  static const double darkBelow = -0.3;

  static Tally ofStates(Iterable<double> states) {
    var free = 0, total = 0, dark = 0;
    for (final s in states) {
      total++;
      if (isFree(s)) {
        free++;
      } else if (isDark(s)) {
        dark++;
      }
    }
    return Tally(free, total, dark);
  }

  /// Saved cell states (`'wx,wy' → {s: …}`) summed up per chunk
  /// (`'cx,cy'`), so chunks not generated yet this session still count
  /// without regenerating them.
  static Map<String, Tally> savedByChunk(Map<String, Map<String, dynamic>> saved) {
    final free = <String, int>{};
    final total = <String, int>{};
    final dark = <String, int>{};
    for (final e in saved.entries) {
      final comma = e.key.indexOf(',');
      if (comma < 0) continue;
      final wx = int.tryParse(e.key.substring(0, comma));
      final wy = int.tryParse(e.key.substring(comma + 1));
      if (wx == null || wy == null) continue;
      final key = '${(wx / CityChunk.chunkSize).floor()},${(wy / CityChunk.chunkSize).floor()}';
      total[key] = (total[key] ?? 0) + 1;
      final st = (e.value['s'] as num?)?.toDouble() ?? 0;
      if (isFree(st)) {
        free[key] = (free[key] ?? 0) + 1;
      } else if (isDark(st)) {
        dark[key] = (dark[key] ?? 0) + 1;
      }
    }
    return {for (final k in total.keys) k: Tally(free[k] ?? 0, total[k]!, dark[k] ?? 0)};
  }

  /// The neighbourhood a chunk belongs to.
  static Quarter quarterOfChunk(int cx, int cy) =>
      Quarter((cx / Quarter.chunksPerSide).floor(), (cy / Quarter.chunksPerSide).floor());
}
