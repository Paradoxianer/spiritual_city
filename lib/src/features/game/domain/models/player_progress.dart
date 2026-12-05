import 'package:flutter/foundation.dart';
import '../actions/practice.dart';
import 'prayer_combat.dart';
import 'church.dart';
import 'day_stats.dart';
import 'skills.dart';
import '../services/learning_service.dart';

/// Tracks the progression of a single resource (Faith, Materials, etc.).
/// Issue #61
class ResourceStage {
  int stage = 1;
  double totalAccumulated = 0;

  /// Total at which [s] begins: 0, 250, 750, 1750, 3500, 6500, then
  /// 6500 × 1.5 × (s − 5).
  static double thresholdOf(int s) => switch (s) {
        <= 1 => 0,
        2 => 250,
        3 => 750,
        4 => 1750,
        5 => 3500,
        6 => 6500,
        _ => 6500 * (s - 5) * 1.5,
      };

  /// Returns the threshold for the NEXT stage.
  double get nextThreshold => thresholdOf(stage + 1);

  /// Returns the threshold of the CURRENT stage (for progress bar
  /// calculation). From stage 6 on this used to stay at 3500, so the cyan
  /// strip did not start over after a level-up (playtest 2026-12-05).
  double get currentThreshold => thresholdOf(stage);

  double get progress => ((totalAccumulated - currentThreshold) / (nextThreshold - currentThreshold)).clamp(0.0, 1.0);

  bool add(double amount) {
    totalAccumulated += amount.abs();
    var up = false;
    while (totalAccumulated >= nextThreshold) {
      stage++;
      up = true; // Level up!
    }
    return up;
  }

  Map<String, dynamic> toJson() => {
    'stage': stage,
    'total': totalAccumulated,
  };

  void fromJson(Map<String, dynamic> json) {
    stage = (json['stage'] ?? 1) as int;
    totalAccumulated = (json['total'] ?? 0).toDouble();
  }
}

/// Tracks player activity counters used to unlock modifiers.
///
/// Counters are updated from NPC interactions, prayer combats, and missions.
/// Lastenheft §5.4
class PlayerProgress extends ChangeNotifier {
  // --- Combat tracking ---
  int prayerCombatsCompleted = 0;
  int bibleReadingsCompleted = 0;
  int npcsConverted = 0;
  int conversationsHeld = 0;
  int territoriesPartiallyTaken = 0;
  int territoriesFullyTaken = 0;

  // --- Geistliche Erkenntnis (Spiritual Insight) – Issue #124 ─────────────
  /// Accumulated fractional insight from building actions.
  /// Grows in 0.5-point steps; only whole points are "displayed" / usable.
  double pendingInsight = 0.0;

  /// Total whole-point insight unlocked so far.
  int insight = 0;

  /// Add [amount] of insight (typically 0.5).  Whole points are cashed out
  /// immediately and accumulated into [insight].
  void addInsight(double amount) {
    pendingInsight += amount;
    if (pendingInsight >= 1.0) {
      final wholePoints = pendingInsight.floor();
      insight += wholePoints;
      pendingInsight -= wholePoints.toDouble();
      notifyListeners();
    }
  }

  /// Reduces [insight] by 10% (rounded up, minimum loss of 1) as a faint penalty.
  /// Does nothing when [insight] is already 0.
  void applyFaintInsightPenalty() {
    if (insight <= 0) return;
    final loss = (insight * 0.1).ceil().clamp(1, insight);
    insight = (insight - loss).clamp(0, insight);
    notifyListeners();
  }

  // --- Resource Stages (Issue #61) ---
  final ResourceStage faithStage = ResourceStage();
  final ResourceStage materialsStage = ResourceStage();
  final ResourceStage healthStage = ResourceStage();
  final ResourceStage hungerStage = ResourceStage();

  double get maxFaith => 100.0 + (faithStage.stage - 1) * 20.0;
  double get maxMaterials => 100.0 + (materialsStage.stage - 1) * 20.0;
  double get maxHealth => 100.0 + (healthStage.stage - 1) * 10.0;
  double get maxHunger => 100.0 + (hungerStage.stage - 1) * 10.0;

  // --- Practice ("Übung", release_roadmap.md §3.4) ---
  final Practice practice = Practice();

  // --- Learned skills (learning missions, release_roadmap.md §3.9) ---
  final LearnedSkills skills = LearnedSkills();
  late final LessonState lesson = LessonState(skills);

  // --- The current day and what happened in it (§3.3) ---
  final DayStats dayStats = DayStats();

  // --- The church: members and roles (#181) ---
  final Church church = Church();

  // --- Awakened neighbourhoods (Quarter keys "qx,qy", §3.3) ---
  final Set<String> awakenedQuarters = {};

  // --- Neighbourhoods prayed free and celebrated 🎉 (keys "qx,qy") ---
  final Set<String> celebratedQuarters = {};

  // --- Neighbourhoods where everyone is a Christian ✝️ – all of the city's
  //     is the big goal (playtest 2026-11-13) ---
  final Set<String> christianQuarters = {};

  // --- The whole city prayed free 🏙️🟩 and celebrated (playtest 2026-11-21) ---
  bool cityPrayedFree = false;

  // --- Daemon scaling with grace period (#178, daemons_and_combat.md §5) ---

  /// Player power the daemons currently scale with. Lags behind the real
  /// [combatPower] for [graceVisits] spirit-world visits after an upgrade, so
  /// an upgrade first feels like a win.
  int daemonPower = 0;

  /// Spirit-world visits left before [daemonPower] catches up.
  int graceVisitsLeft = 0;

  static const int graceVisits = 3;

  /// Sum of all combat upgrade levels plus [extraPower] (e.g. awakened
  /// districts).
  int combatPower({int extraPower = 0}) {
    var p = combatProfile.shieldLevel + combatProfile.helmLevel + extraPower;
    for (final m in PrayerMode.values) {
      final s = combatProfile.getFor(m);
      p += s.radiusLevel + s.strengthLevel + s.durationLevel + s.speedLevel;
    }
    return p;
  }

  /// Call after buying an upgrade: the next [graceVisits] visits keep the
  /// old daemon strength.
  void onUpgradeBought() => graceVisitsLeft = graceVisits;

  /// Call when entering the spirit world; returns the power to scale with.
  int onSpiritWorldEntered({int extraPower = 0}) {
    if (graceVisitsLeft > 0) {
      graceVisitsLeft--;
    } else {
      daemonPower = combatPower(extraPower: extraPower);
    }
    return daemonPower;
  }

  // --- Combat Upgrades (Issue #4 / #9) ---
  final CombatProfile combatProfile = CombatProfile();

  // --- Territory tracking ---
  int maxChristiansInOneCell = 0;

  void recordPrayerCombat() => prayerCombatsCompleted++;
  void recordBibleReading() => bibleReadingsCompleted++;
  void recordConversion() {
    npcsConverted++;
    notifyListeners();
  }
  void recordConversation() => conversationsHeld++;
  void recordTerritoryTaken({bool full = false}) {
    territoriesPartiallyTaken++;
    if (full) territoriesFullyTaken++;
    notifyListeners();
  }

  /// Explicitly notify listeners that the max values or stages have changed.
  void notifyLevelUp() => notifyListeners();

  Map<String, dynamic> toJson() => {
    'prayerCombats': prayerCombatsCompleted,
    'bibleReadings': bibleReadingsCompleted,
    'npcsConverted': npcsConverted,
    'conversations': conversationsHeld,
    'territoriesPartially': territoriesPartiallyTaken,
    'territoriesFully': territoriesFullyTaken,
    'maxChristians': maxChristiansInOneCell,
    'insight': insight,
    'pendingInsight': pendingInsight,
    'combatProfile': combatProfile.toJson(),
    'practice': practice.toJson(),
    'daemonPower': daemonPower,
    'skills': skills.toJson(),
    'lesson': lesson.toJson(),
    'awakened': awakenedQuarters.toList(),
    'celebrated': celebratedQuarters.toList(),
    'christianQuarters': christianQuarters.toList(),
    if (cityPrayedFree) 'cityPrayedFree': true,
    'day': dayStats.toJson(),
    'church': church.toJson(),
    'graceVisitsLeft': graceVisitsLeft,
    'stages': {
      'faith': faithStage.toJson(),
      'materials': materialsStage.toJson(),
      'health': healthStage.toJson(),
      'hunger': hungerStage.toJson(),
    },
  };

  void loadFromJson(Map<String, dynamic> json) {
    prayerCombatsCompleted = (json['prayerCombats'] as num?)?.toInt() ?? 0;
    bibleReadingsCompleted = (json['bibleReadings'] as num?)?.toInt() ?? 0;
    npcsConverted = (json['npcsConverted'] as num?)?.toInt() ?? 0;
    conversationsHeld = (json['conversations'] as num?)?.toInt() ?? 0;
    territoriesPartiallyTaken = (json['territoriesPartially'] as num?)?.toInt() ?? 0;
    territoriesFullyTaken = (json['territoriesFully'] as num?)?.toInt() ?? 0;
    maxChristiansInOneCell = (json['maxChristians'] as num?)?.toInt() ?? 0;
    insight = (json['insight'] as num?)?.toInt() ?? 0;
    pendingInsight = (json['pendingInsight'] as num?)?.toDouble() ?? 0.0;
    daemonPower = (json['daemonPower'] as num?)?.toInt() ?? 0;
    skills.loadFromJson(json['skills']);
    lesson.loadFromJson(json['lesson']);
    dayStats.loadFromJson(json['day']);
    church.loadFromJson(json['church']);
    awakenedQuarters
      ..clear()
      ..addAll([for (final k in (json['awakened'] as List?) ?? const []) '$k']);
    celebratedQuarters
      ..clear()
      ..addAll([for (final k in (json['celebrated'] as List?) ?? const []) '$k']);
    christianQuarters
      ..clear()
      ..addAll([for (final k in (json['christianQuarters'] as List?) ?? const []) '$k']);
    cityPrayedFree = json['cityPrayedFree'] == true;
    graceVisitsLeft = (json['graceVisitsLeft'] as num?)?.toInt() ?? 0;
    final practiceRaw = json['practice'];
    practice.loadFromJson(
        practiceRaw is Map ? practiceRaw.cast<String, dynamic>() : const {});
    
    if (json.containsKey('stages')) {
      final stagesRaw = json['stages'];
      if (stagesRaw is Map) {
        final s = stagesRaw.cast<String, dynamic>();
        if (s.containsKey('faith') && s['faith'] is Map) {
          faithStage.fromJson((s['faith'] as Map).cast<String, dynamic>());
        }
        if (s.containsKey('materials') && s['materials'] is Map) {
          materialsStage.fromJson((s['materials'] as Map).cast<String, dynamic>());
        }
        if (s.containsKey('health') && s['health'] is Map) {
          healthStage.fromJson((s['health'] as Map).cast<String, dynamic>());
        }
        if (s.containsKey('hunger') && s['hunger'] is Map) {
          hungerStage.fromJson((s['hunger'] as Map).cast<String, dynamic>());
        }
      }
    }

    if (json.containsKey('combatProfile')) {
      final profileRaw = json['combatProfile'];
      if (profileRaw is Map) {
        final profileJson = profileRaw.cast<String, dynamic>();
        final loadedProfile = CombatProfile.fromJson(profileJson);
        // Copy loaded level values into the existing instance.
        combatProfile.shieldLevel = loadedProfile.shieldLevel;
        combatProfile.helmLevel   = loadedProfile.helmLevel;
        for (var mode in PrayerMode.values) {
          final loadedStats  = loadedProfile.getFor(mode);
          final currentStats = combatProfile.getFor(mode);
          currentStats.radiusLevel   = loadedStats.radiusLevel;
          currentStats.strengthLevel = loadedStats.strengthLevel;
          currentStats.durationLevel = loadedStats.durationLevel;
          currentStats.speedLevel    = loadedStats.speedLevel;
        }
      }
    }
  }

  /// Spend [amount] whole-point Insight as upgrade currency.
  /// Returns `true` and deducts the cost if sufficient Insight is available,
  /// otherwise returns `false` without modifying anything.
  bool spendInsight(int amount) {
    if (insight < amount) return false;
    insight -= amount;
    notifyListeners();
    return true;
  }
}
