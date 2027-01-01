import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import '../../../core/i18n/app_language.dart';
import '../../../core/i18n/app_strings.dart';
import '../../../core/i18n/narrator.dart';
import '../data/menu_repository.dart';
import '../../game/domain/services/city_crossing.dart';
import '../../../core/audio/game_sound.dart';
import 'legal_texts.dart';
import 'models/app_settings.dart';
import 'models/difficulty.dart';
import 'models/game_save.dart';
import 'save_transfer.dart';
import '../../multiplayer/mp_session.dart';

// Re-export for convenience (Directives must appear before any declarations)
export 'models/difficulty.dart';
export 'models/game_save.dart';
export 'models/app_settings.dart';

/// Business logic for the main menu: language, difficulty and save/load.
class MenuService {
  final MenuRepository _repository;
  final LanguageNotifier languageNotifier;
  final ValueNotifierDifficulty difficultyNotifier;

  final _log = Logger('MenuService');

  MenuService({
    required MenuRepository repository,
    required this.languageNotifier,
    required this.difficultyNotifier,
  }) : _repository = repository;

  // --------------- Initialization -------------------------------------------

  Future<void> init() async {
    final settings = await _repository.loadSettings();
    languageNotifier.setLanguage(settings.language);
    difficultyNotifier.value = settings.lastDifficulty;
    _isTutorialCompleted = settings.tutorialCompleted;
    GameSound.enabled = settings.soundOn;
    GameSound.musicOn = settings.musicOn;
    _consentVersion = settings.consentVersion;
    TextMode.enabled.value = settings.showTexts;
    _relayUrl = settings.relayUrl;
    Narrator.persist = () => _persistSettings();
    pastor = await _repository.loadPastor();
    _log.info('MenuService init: lang=${settings.language}, '
        'difficulty=${settings.lastDifficulty}, '
        'tutorialCompleted=$_isTutorialCompleted');
  }

  // --------------- Tutorial -------------------------------------------------

  bool _isTutorialCompleted = false;

  /// Whether the player has ever completed (or skipped) the tutorial.
  bool get isTutorialCompleted => _isTutorialCompleted;

  /// Marks the tutorial as globally completed so new saves skip it.
  Future<void> markTutorialCompleted() async {
    if (_isTutorialCompleted) return; // already persisted
    _isTutorialCompleted = true;
    await _persistSettings();
  }

  // --------------- First-start notice (#153) -------------------------------

  int _consentVersion = 0;

  /// The first-start notice must be shown (first start or new version).
  bool get needsConsent => _consentVersion < LegalTexts.consentVersion;

  Future<void> acceptConsent() async {
    _consentVersion = LegalTexts.consentVersion;
    await _persistSettings();
  }

  // --------------- Sound ----------------------------------------------------

  bool get soundOn => GameSound.enabled;

  Future<void> setSoundOn(bool on) async {
    GameSound.enabled = on;
    if (!on) GameAmbience.stop();
    await _persistSettings();
  }

  bool get musicOn => GameSound.musicOn;

  /// Music off: the invisible world keeps its quiet sound instead.
  Future<void> setMusicOn(bool on) async {
    GameSound.musicOn = on;
    await GameAmbience.refresh();
    await _persistSettings();
  }

  // --------------- Texts besides the emoji ---------------------------------

  bool get showTexts => TextMode.on;

  Future<void> setShowTexts(bool on) async {
    TextMode.enabled.value = on;
    await _persistSettings();
  }

  // --------------- 🤝 Multiplayer relay ------------------------------------

  String _relayUrl = '';

  /// The relay last used, or the default.
  String get relayUrl => _relayUrl.isEmpty ? MpSession.defaultRelay : _relayUrl;

  Future<void> setRelayUrl(String url) async {
    _relayUrl = url.trim();
    await _persistSettings();
  }

  // --------------- Language -------------------------------------------------

  Future<void> setLanguage(String lang) async {
    languageNotifier.setLanguage(lang);
    await _persistSettings();
  }

  // --------------- Difficulty -----------------------------------------------

  Future<void> setDifficulty(Difficulty difficulty) async {
    difficultyNotifier.value = difficulty;
    await _persistSettings();
  }

  // --------------- Saves ----------------------------------------------------

  Future<List<GameSave>> loadSaves() => _repository.loadAllSaves();

  Future<void> createSave(String name, Difficulty difficulty) async {
    final save = GameSave(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      name: name,
      createdAt: DateTime.now(),
      difficulty: difficulty,
    );
    await _repository.writeSave(save);
    _log.info('Created save: ${save.id}');
  }

  /// Persists a fully constructed [GameSave] directly.
  Future<void> writeSave(GameSave save) async {
    await _repository.writeSave(save);
    _log.info('Wrote save: ${save.id}');
  }

  Future<void> deleteSave(String id) => _repository.deleteSave(id);

  /// Renames the save identified by [id] to [newName].
  ///
  /// If the save no longer exists this is a no-op.
  /// Reads an exported save file (#192) as a new save and stores it.
  /// Throws [SaveImportException] for files the game cannot read.
  Future<GameSave> importSave(String text, {required int maxSchemaVersion}) async {
    final save = SaveTransfer.import(text,
        newId: DateTime.now().millisecondsSinceEpoch.toString(),
        maxSchemaVersion: maxSchemaVersion);
    await _repository.writeSave(save);
    _log.info('Imported save ${save.id} ("${save.name}")');
    return save;
  }

  Future<void> renameSave(String id, String newName) async {
    final saves = await _repository.loadAllSaves();
    final existing = saves.where((s) => s.id == id).firstOrNull;
    if (existing == null) {
      _log.warning('renameSave: save $id not found – skipping');
      return;
    }
    await _repository.writeSave(existing.copyWithName(newName));
    _log.info('Renamed save ${existing.id} to "$newName"');
  }

  /// Updates the [gameState] of an existing save identified by [id].
  ///
  /// If the save no longer exists (deleted in another session), this is a
  /// no-op so the game can still exit cleanly.
  Future<void> updateSaveState(String id, Map<String, dynamic> gameState) async {
    await _keepPastor(gameState);
    final saves = await _repository.loadAllSaves();
    final existing = saves.where((s) => s.id == id).firstOrNull;
    if (existing == null) {
      _log.warning('updateSaveState: save $id not found – skipping');
      return;
    }
    await _repository.writeSave(existing.copyWithState(gameState));
    _log.info('Updated save state for ${existing.id}');
  }

  // --------------- The pastor ----------------------------------------------

  /// The one pastor of this device – levels, skills, prayer upgrades,
  /// wisdom – that goes into every city (playtest 2026-12-31). Null until
  /// the first save; then the pastor of the first city played is kept.
  Map<String, dynamic>? pastor;

  Future<void> _keepPastor(Map<String, dynamic> gameState) async {
    final progress = gameState['progress'];
    if (progress is! Map) return;
    pastor = CityCrossing.carry(progress.cast<String, dynamic>());
    await _repository.savePastor(pastor!);
  }

  // --------------- Internal -------------------------------------------------

  Future<void> _persistSettings() async {
    final settings = AppSettings(
      language: AppStrings.currentLanguage,
      lastDifficulty: difficultyNotifier.value,
      tutorialCompleted: _isTutorialCompleted,
      soundOn: GameSound.enabled,
      musicOn: GameSound.musicOn,
      consentVersion: _consentVersion,
      showTexts: TextMode.on,
      relayUrl: _relayUrl,
    );
    await _repository.saveSettings(settings);
  }
}

/// Typed [ValueNotifier] for [Difficulty] to make injection explicit.
class ValueNotifierDifficulty extends ValueNotifier<Difficulty> {
  ValueNotifierDifficulty(super.value);
}
