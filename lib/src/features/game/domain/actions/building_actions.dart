import '../../../menu/domain/models/difficulty.dart';
import '../models/building_model.dart';
import '../models/cell_object.dart';
import '../services/building_interaction_service.dart';
import '../models/skills.dart';
import 'game_action.dart';
import 'practice.dart';
import 'resource.dart';

/// All actions available inside buildings, per building type, in keyboard
/// order. Costs here are the single source of truth: the UI shows and checks
/// them, and `SpiritWorldGame.handleBuildingAction` refuses before the
/// service runs. A test keeps them in line with the deltas of
/// [BuildingInteractionService].
abstract final class BuildingActions {
  // ── Locks (playtest 2026-11-26) ────────────────────────────────────────
  // How often the pastor came never locks anything: actions are held back by
  // what they cost and by the interaction points of a visit (●●○, like with
  // people); ♥ relationship only makes them easier. The few locks left
  // each say what is missing, in emojis the HUD already uses:
  //   🔒✝️          a Christian has to live / work here (groups)
  //   🔒⛪👥 12/20   your church is not big enough yet (big events)
  //   🔒🏫 🔒⚰️      the step before first (talk to the director, funeral)

  /// `🔒✝️` until someone here is a Christian – a group needs a believer
  /// on the spot to carry it.
  /// Nobody lives here – no one to gather with (playtest 2026-12-21: these
  /// stayed 🔒✝️ forever in empty houses of a large city).
  static bool _inhabited(BuildingModel b) => b.residents.isNotEmpty;

  static String? _needsChristian(BuildingModel b) =>
      b.residents.any((n) => n.isChristian) ? null : '🔒✝️';

  /// `🔒⛪👥 have/n` until the pastor's church has [n] members.
  static String? _needsChurch(ResourceWallet w, int n) {
    final have = w is PastorProgress ? (w as PastorProgress).congregation : 0;
    return have >= n ? null : '🔒⛪👥 $have/$n';
  }

  /// Church members a prayer circle in a school needs.
  static const int prayerCircleChurch = 5;

  /// Church members a stadium event needs – a crowd has to carry it.
  static const int majorEventChurch = 20;

  static ResourceCost Function(Difficulty) _c(Map<Resource, double> m) =>
      (_) => ResourceCost(m);

  // ── Pastor house ────────────────────────────────────────────────────────

  static const readBible = GameAction<BuildingModel>(
    id: ActionId.readBible,
    type: 'readBible',
    emoji: '📖',
    effect: '+½🙏',
    baseSeconds: BuildingInteractionService.pastorHouseReadBibleSeconds,
    discipline: Discipline.bible,
  );
  static const eat = GameAction<BuildingModel>(
    id: ActionId.eat,
    type: 'eat',
    emoji: '🍽️',
    effect: '+50🍞',
    baseSeconds: BuildingInteractionService.pastorHouseEatSeconds,
  );
  static const sleep = GameAction<BuildingModel>(
    id: ActionId.sleep,
    type: 'sleep',
    emoji: '😴',
    effect: '+❤️💯',
    baseSeconds: BuildingInteractionService.pastorHouseSleepSeconds,
  );
  static final homePray = GameAction<BuildingModel>(
    id: ActionId.homePray,
    type: 'pray',
    emoji: '🙏',
    effect: '+${BuildingInteractionService.pastorHousePrayFaith.round()}🙏 🕊️¼🌍',
    baseSeconds: BuildingInteractionService.pastorHousePraySeconds,
    discipline: Discipline.prayer,
  );
  static const missions = GameAction<BuildingModel>(
    id: ActionId.missions,
    type: 'missions',
    emoji: '📋',
    effect: '📜',
  );

  // ── Homes ───────────────────────────────────────────────────────────────

  static final practicalHelp = GameAction<BuildingModel>(
    id: ActionId.practicalHelp,
    type: 'practicalHelp',
    emoji: '🛠️',
    effect: '✝️+5',
    cost: _c({Resource.materials: 10}),
    discipline: Discipline.service,
  );
  static final housePray = GameAction<BuildingModel>(
    id: ActionId.housePray,
    type: 'pray',
    emoji: '🙏',
    effect: '🕊️🏠?',
    cost: _c({Resource.faith: 10}),
    discipline: Discipline.prayer,
  );
  static const houseVisit = GameAction<BuildingModel>(
    id: ActionId.houseVisit,
    type: 'houseVisit',
    emoji: '☕',
    effect: '+❤️🍞',
    baseSeconds: BuildingInteractionService.houseVisitSeconds,
    discipline: Discipline.conversation,
  );
  static final discipleshipGroup = GameAction<BuildingModel>(
    id: ActionId.discipleshipGroup,
    type: 'discipleshipGroup',
    emoji: '📖👥',
    effect: '+0.5📖',
    cost: _c({Resource.faith: 50}),
    discipline: Discipline.bible,
    lockedBy: (b, _) => _needsChristian(b),
    visible: _inhabited,
  );
  /// 🙏👥 Praying with the brothers and sisters in a house where everyone
  /// is a Christian (Mt 18:20, Acts 2:46): faith like at home – a converted
  /// household becomes a place to draw strength (playtest 2026-11-03: the
  /// way home to refill was most of the walking).
  static final fellowship = GameAction<BuildingModel>(
    id: ActionId.fellowship,
    type: 'fellowship',
    emoji: '🙏👥',
    effect: '+🙏',
    baseSeconds: BuildingInteractionService.fellowshipSeconds,
    discipline: Discipline.prayer,
    lockedBy: (b, _) => BuildingInteractionService.isChristianHousehold(b) ? null : '🔒✝️',
    visible: _inhabited,
  );
  static final blessHousehold = GameAction<BuildingModel>(
    id: ActionId.blessHousehold,
    type: 'blessHousehold',
    emoji: '🏢',
    effect: '✝️👥',
    cost: _c({Resource.faith: 10}),
    discipline: Discipline.prayer,
  );

  // ── Church ──────────────────────────────────────────────────────────────

  static final sundayService = GameAction<BuildingModel>(
    id: ActionId.sundayService,
    type: 'sundayService',
    emoji: '⛪',
    effect: '+${BuildingInteractionService.sundayServiceFaith.round()}🙏🔥',
    cost: _c({
      Resource.materials: 50,
      Resource.health: BuildingInteractionService.sundayServiceHealthCost,
    }),
    baseSeconds: BuildingInteractionService.sundayServiceSeconds,
    discipline: Discipline.worship,
  );
  static const worship = GameAction<BuildingModel>(
    id: ActionId.worship,
    type: 'worship',
    emoji: '🤲',
    effect: '+¼🙏',
    baseSeconds: BuildingInteractionService.worshipSeconds,
    discipline: Discipline.worship,
  );

  // ── Hospital ────────────────────────────────────────────────────────────

  static final medicalHelp = GameAction<BuildingModel>(
    id: ActionId.medicalHelp,
    type: 'medicalHelp',
    emoji: '🏥',
    effect: '+❤️🍞💯',
    cost: _c({Resource.materials: 15}),
  );
  static const counseling = GameAction<BuildingModel>(
    id: ActionId.counseling,
    type: 'counseling',
    emoji: '👂',
    effect: '✝️👥',
    baseSeconds: BuildingInteractionService.counselingSeconds,
    discipline: Discipline.counsel,
  );
  static final chapelService = GameAction<BuildingModel>(
    id: ActionId.chapelService,
    type: 'chapelService',
    emoji: '⛪',
    effect: '✝️+15👥',
    cost: _c({Resource.faith: 30}),
    discipline: Discipline.worship,
  );

  // ── School / university ─────────────────────────────────────────────────

  static final letterToManagement = GameAction<BuildingModel>(
    id: ActionId.letterToManagement,
    type: 'letterToManagement',
    emoji: '✉️',
    effect: '✝️+2',
    cost: _c({Resource.materials: 5}),
  );
  static const talkDirector = GameAction<BuildingModel>(
    id: ActionId.talkDirector,
    type: 'talkDirector',
    emoji: '🏫',
    effect: '✝️+5🎤',
    baseSeconds: BuildingInteractionService.talkDirectorSeconds,
    discipline: Discipline.conversation,
  );
  static final valueLecture = GameAction<BuildingModel>(
    id: ActionId.valueLecture,
    type: 'valueLecture',
    emoji: '🎤',
    effect: '✝️👥',
    baseSeconds: BuildingInteractionService.valueLectureSeconds,
    discipline: Discipline.bible,
    lockedBy: (b, _) => b.isLecturePrepared ? null : '🔒🏫',
  );
  static final prayerCircle = GameAction<BuildingModel>(
    id: ActionId.prayerCircle,
    type: 'prayerCircle',
    emoji: '⭕',
    effect: '+0.5📖',
    cost: _c({Resource.faith: 60}),
    discipline: Discipline.prayer,
    lockedBy: (_, w) => _needsChurch(w, prayerCircleChurch),
  );

  // ── Cemetery ────────────────────────────────────────────────────────────

  static const funeral = GameAction<BuildingModel>(
    id: ActionId.funeral,
    type: 'funeral',
    emoji: '⚰️',
    effect: '✝️👥',
    baseSeconds: BuildingInteractionService.funeralSeconds,
    discipline: Discipline.counsel,
  );
  static final comfort = GameAction<BuildingModel>(
    id: ActionId.comfort,
    type: 'comfort',
    emoji: '🤝',
    effect: '✝️!',
    cost: _c({Resource.health: 75, Resource.hunger: 75}),
    discipline: Discipline.counsel,
    lockedBy: (b, _) => b.hasFuneralCompleted ? null : '🔒⚰️',
  );

  // ── Police / city hall / station / stadium ──────────────────────────────

  static final blessPolice = GameAction<BuildingModel>(
    id: ActionId.blessPolice,
    type: 'blessPolice',
    emoji: '👮',
    effect: '🌍',
    cost: _c({Resource.faith: 15}),
    discipline: Discipline.prayer,
  );
  static const mayorAudience = GameAction<BuildingModel>(
    id: ActionId.mayorAudience,
    type: 'mayorAudience',
    emoji: '🏛️',
    effect: '✝️+3',
    baseSeconds: BuildingInteractionService.mayorAudienceSeconds,
    discipline: Discipline.conversation,
  );
  static final prayForPoliticians = GameAction<BuildingModel>(
    id: ActionId.prayForPoliticians,
    type: 'prayForPoliticians',
    emoji: '🙏🏛️',
    effect: '🌍',
    cost: _c({Resource.faith: 100, Resource.health: 50, Resource.hunger: 50}),
    baseSeconds: BuildingInteractionService.prayForPoliticiansSeconds,
    discipline: Discipline.prayer,
  );
  static final travel = GameAction<BuildingModel>(
    id: ActionId.travel,
    type: 'travel',
    emoji: '🚂',
    effect: '🗺️',
    cost: _c({Resource.materials: 10}),
  );
  static final majorEvent = GameAction<BuildingModel>(
    id: ActionId.majorEvent,
    type: 'majorEvent',
    emoji: '🏟️',
    effect: '+0.5📖',
    cost: _c({Resource.faith: 100, Resource.materials: 100}),
    discipline: Discipline.worship,
    lockedBy: (_, w) => _needsChurch(w, majorEventChurch),
  );

  // ── Commercial ──────────────────────────────────────────────────────────

  static const talkBoss = GameAction<BuildingModel>(
    id: ActionId.talkBoss,
    type: 'talkBoss',
    emoji: '💼',
    effect: '✝️+3',
    baseSeconds: BuildingInteractionService.talkBossSeconds,
    discipline: Discipline.conversation,
  );
  static final shopping = GameAction<BuildingModel>(
    id: ActionId.shopping,
    type: 'shopping',
    emoji: '🛒',
    effect: '+🍞❤️',
    cost: _c({Resource.materials: 5}),
  );
  static final bless = GameAction<BuildingModel>(
    id: ActionId.bless,
    type: 'bless',
    emoji: '🕊️',
    effect: '✝️+2',
    cost: _c({Resource.faith: 15}),
    discipline: Discipline.prayer,
  );
  static final requestDonation = GameAction<BuildingModel>(
    id: ActionId.requestDonation,
    type: 'requestDonation',
    emoji: '🤲',
    effect: '+📦?',
    cost: _c({Resource.health: 10, Resource.hunger: 10}),
  );

  // ── Generic ─────────────────────────────────────────────────────────────

  static const genericPray = GameAction<BuildingModel>(
    id: ActionId.genericPray,
    type: 'pray',
    emoji: '🙏',
    effect: '+🙏✝️',
    discipline: Discipline.prayer,
  );
  static final witness = GameAction<BuildingModel>(
    id: ActionId.witness,
    type: 'witness',
    emoji: '💬',
    effect: '✝️',
    cost: _c({Resource.materials: 3}),
    discipline: Discipline.conversation,
  );
  static final distribute = GameAction<BuildingModel>(
    id: ActionId.distribute,
    type: 'distribute',
    emoji: '📦',
    effect: '✝️',
    cost: _c({Resource.materials: 8}),
    discipline: Discipline.service,
  );

  // ── Civic & work places (playtest 2026-10-18) ──────────────────────────
  // A pastor serves here; it costs him something and strengthens the place
  // and its people. Only prayer gives a little faith back.

  /// 🚒🙏 Blessing the vehicles and the crew – a real tradition.
  static final blessVehicles = GameAction<BuildingModel>(
    id: ActionId.blessVehicles,
    type: 'blessVehicles',
    emoji: '🚒🙏',
    effect: '✝️👥',
    cost: _c({Resource.faith: 15}),
    discipline: Discipline.prayer,
  );

  /// 👂 Emergency chaplaincy after a hard call-out: draining, deep effect.
  static final chaplaincy = GameAction<BuildingModel>(
    id: ActionId.chaplaincy,
    type: 'chaplaincy',
    emoji: '👂🚒',
    effect: '✝️👥📖',
    cost: _c({Resource.health: 10, Resource.hunger: 8}),
    baseSeconds: 8,
    discipline: Discipline.counsel,
  );

  /// 🍲 Bringing a meal to the shift.
  static final bringMeal = GameAction<BuildingModel>(
    id: ActionId.bringMeal,
    type: 'bringMeal',
    emoji: '🍲',
    effect: '✝️👥',
    cost: _c({Resource.materials: 10}),
    discipline: Discipline.service,
  );

  /// ✉️ Writing encouragement cards to people in the quarter.
  static final sendCards = GameAction<BuildingModel>(
    id: ActionId.sendCards,
    type: 'sendCards',
    emoji: '✉️💌',
    effect: '✝️👥',
    cost: _c({Resource.materials: 5}),
    discipline: Discipline.service,
  );

  /// 📖 Quiet study: insight, no faith.
  static final study = GameAction<BuildingModel>(
    id: ActionId.study,
    type: 'study',
    emoji: '📚',
    effect: '+📖',
    cost: _c({Resource.hunger: 6}),
    optionalCost: '−≤${BuildingInteractionService.studyMaterials.round()}📦',
    baseSeconds: 8,
    discipline: Discipline.bible,
  );

  /// 💬 A reading circle with the visitors.
  static final bookCircle = GameAction<BuildingModel>(
    id: ActionId.bookCircle,
    type: 'bookCircle',
    emoji: '📖👥',
    effect: '✝️👥',
    cost: _c({Resource.materials: 3}),
    discipline: Discipline.conversation,
  );

  /// 🖼️ Church history in the exhibition: a little insight.
  static final churchHistory = GameAction<BuildingModel>(
    id: ActionId.churchHistory,
    type: 'churchHistory',
    emoji: '🖼️⛪',
    effect: '+📖',
    cost: _c({Resource.hunger: 4}),
    optionalCost: '−≤${(BuildingInteractionService.studyMaterials / 2).round()}📦',
    baseSeconds: 6,
    discipline: Discipline.bible,
  );

  /// 🛠️ Working a shift alongside the workers: earns supplies, costs strength.
  static final workShift = GameAction<BuildingModel>(
    id: ActionId.workShift,
    type: 'workShift',
    emoji: '🛠️',
    effect: '+📦',
    cost: _c({Resource.health: 12, Resource.hunger: 12}),
    baseSeconds: 6,
    discipline: Discipline.service,
  );

  /// 🙏 Praying for the workers' safety.
  static const prayWorkers = GameAction<BuildingModel>(
    id: ActionId.prayWorkers,
    type: 'prayWorkers',
    emoji: '🙏👷',
    effect: '+🙏✝️',
    discipline: Discipline.prayer,
  );

  // ── Learned abilities (M3, §3.9) ────────────────────────────────────────

  /// 🙏🏠 Fürbitte für ein Haus (1 Tim 2:1): today the door opens more
  /// easily and every conversation with its residents achieves more.
  static const intercede = GameAction<BuildingModel>(
    id: ActionId.intercede,
    type: 'intercede',
    emoji: '🙏🏠',
    effect: '🚪✨',
    cost: _intercedeCost,
    discipline: Discipline.prayer,
    needsSkill: Skill.intercession,
  );
  static ResourceCost _intercedeCost(Difficulty _) =>
      const ResourceCost({Resource.faith: intercessionFaithCost});
  static const double intercessionFaithCost = 30;

  /// ➖🍞 Fasten (Matt 6:16–18): costs supplies now, makes prayer in the
  /// invisible world cheaper until the pastor returns.
  static const fast = GameAction<BuildingModel>(
    id: ActionId.fast,
    type: 'fast',
    emoji: '➖🍞',
    effect: '➖🙏⚔️',
    cost: _fastCost,
    discipline: Discipline.prayer,
    needsSkill: Skill.fasting,
  );
  static ResourceCost _fastCost(Difficulty _) => const ResourceCost({Resource.hunger: 30});

  /// 📢 Predigen (Rom 10:14): everyone nearby hears at once – broad but
  /// flat; conversion still needs the personal relationship (#172).
  static const preach = GameAction<BuildingModel>(
    id: ActionId.preach,
    type: 'preach',
    emoji: '📢',
    effect: '👥✝️',
    cost: _preachCost,
    baseSeconds: 6,
    discipline: Discipline.bible,
    needsSkill: Skill.preaching,
  );
  static ResourceCost _preachCost(Difficulty _) =>
      const ResourceCost({Resource.faith: 30, Resource.health: 10});

  /// Actions of a building type, in keyboard order (key 1 = first).
  static List<GameAction<BuildingModel>> forType(BuildingType type) =>
      switch (type) {
        BuildingType.pastorHouse => [readBible, eat, sleep, homePray, missions, fast],
        BuildingType.house => [practicalHelp, housePray, houseVisit, discipleshipGroup, intercede, fellowship],
        BuildingType.apartment => [
            practicalHelp,
            housePray,
            houseVisit,
            discipleshipGroup,
            blessHousehold,
            intercede,
            fellowship,
          ],
        BuildingType.church || BuildingType.cathedral => [sundayService, worship, preach],
        BuildingType.hospital => [medicalHelp, genericPray, counseling, chapelService],
        BuildingType.school || BuildingType.university => [
            letterToManagement,
            genericPray,
            talkDirector,
            valueLecture,
            prayerCircle,
          ],
        BuildingType.cemetery => [funeral, comfort],
        BuildingType.policeStation => [blessPolice, genericPray, witness],
        BuildingType.cityHall => [mayorAudience, prayForPoliticians],
        BuildingType.trainStation => [travel, genericPray],
        BuildingType.stadium => [genericPray, witness, majorEvent],
        BuildingType.shop ||
        BuildingType.supermarket ||
        BuildingType.mall ||
        BuildingType.office ||
        BuildingType.skyscraper =>
          [talkBoss, shopping, bless, requestDonation],
        BuildingType.fireStation => [blessVehicles, chaplaincy, bringMeal],
        BuildingType.postOffice => [sendCards, witness, genericPray],
        BuildingType.library => [study, bookCircle, witness],
        BuildingType.museum => [churchHistory, witness],
        BuildingType.factory ||
        BuildingType.warehouse ||
        BuildingType.powerPlant =>
          [workShift, prayWorkers, witness],
      };

  /// The action of [type] with wire type [actionType], if it exists there.
  static GameAction<BuildingModel>? find(BuildingType type, String actionType) {
    for (final a in forType(type)) {
      if (a.type == actionType) return a;
    }
    return null;
  }
}
